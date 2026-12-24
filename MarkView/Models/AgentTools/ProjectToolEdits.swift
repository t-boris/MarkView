import Foundation

/// The corrections the project tools make to what exists. Each type reads and checks the arguments of one tool, then
/// writes what was asked into the front matter and body the store hands it.

/// A new title, in the front matter and in the first heading of the body.
@MainActor
private func retitle(_ title: String, _ front: inout FrontMatter, _ body: inout String) {
    front.set("title", title)
    var lines = body.components(separatedBy: "\n")
    guard let heading = lines.firstIndex(where: { $0.hasPrefix("# ") }) else { return }
    lines[heading] = "# " + title
    body = lines.joined(separator: "\n")
}

/// A map argument whose values are text.
private func texts(_ args: [String: Any], _ key: String) throws -> [String: String] {
    guard let raw = args[key] else { return [:] }
    guard let map = raw as? [String: Any] else { throw ProjectAgentTools.Invalid(message: "`\(key)` must be an object.") }
    var out: [String: String] = [:]
    for (name, value) in map {
        guard let text = value as? String else { throw ProjectAgentTools.Invalid(message: "`\(key).\(name)` must be text.") }
        out[name] = text
    }
    return out
}

/// What `markview_update_feature` changes.
@MainActor
struct FeatureEdit {
    private typealias Invalid = ProjectAgentTools.Invalid

    let title: String
    let idea: String
    let understanding: [String: String]
    let changesUI: Bool?
    let preview: String
    /// nil: unchanged; "": cleared.
    let priority: String?

    var touchesPreview: Bool { changesUI != nil || !preview.isEmpty }

    init(_ args: [String: Any]) throws {
        title = try ProjectAgentTools.text(args, "title")
        idea = try ProjectAgentTools.text(args, "idea")
        guard title.count <= 200 else { throw Invalid(message: "`title` is too long (200 characters at most).") }
        understanding = try Self.states(args)
        changesUI = args["changes_ui"] as? Bool
        preview = try ProjectAgentTools.text(args, "preview")
        priority = try ProjectAgentTools.priority(args, clearable: true)
        guard !title.isEmpty || !idea.isEmpty || !understanding.isEmpty || changesUI != nil || !preview.isEmpty || priority != nil else {
            throw Invalid(message: "Nothing to change: give `title`, `idea`, `understanding`, `priority`, `changes_ui` or `preview`.")
        }
    }

    private static func states(_ args: [String: Any]) throws -> [String: String] {
        var states: [String: String] = [:]
        for (dimension, value) in args["understanding"] as? [String: Any] ?? [:] {
            guard FeatureVocabulary.understanding.contains(dimension), let state = (value as? String)?.lowercased(),
                  FeatureVocabulary.understandingStates.contains(state) else {
                throw Invalid(message: "`understanding`: dimension (\(FeatureVocabulary.understanding.joined(separator: ", "))) → \(FeatureVocabulary.understandingStates.joined(separator: ", ")).")
            }
            states[dimension] = state
        }
        return states
    }

    /// The preview link is written only when it opens a local HTML file of the feature.
    func checkPreview(of feature: Feature) throws {
        guard !preview.isEmpty else { return }
        guard changesUI != false else { throw Invalid(message: "`preview` is for a feature that changes the UI; do not pass changes_ui: false with it.") }
        let linked = FeaturePreview.settingLink(preview, in: feature.overviewBody)
        guard FeaturePreview.link(in: linked) == preview else { throw Invalid(message: "`preview` must be the path of an .html file inside the feature folder, e.g. \(FeaturePreview.entryLink).") }
        if let problem = FeaturePreview.check(overview: linked, folder: feature.folder).problem { throw Invalid(message: problem) }
    }

    func apply(to slug: String, in store: FeatureStore) {
        if touchesPreview { store.updateFeature(slug) { writePreview(&$0, &$1) } }
        if !title.isEmpty || !idea.isEmpty { store.updateFeature(slug) { writeText(&$0, &$1) } }
        if !understanding.isEmpty { store.setUnderstanding(slug, understanding) }
        if let priority { store.setPriority(slug, priority.isEmpty ? nil : priority) }
    }

    private func writePreview(_ front: inout FrontMatter, _ body: inout String) {
        if let changesUI { FeaturePreview.record(changesUI, in: &front) }
        if !preview.isEmpty {
            FeaturePreview.record(true, in: &front)
            body = FeaturePreview.settingLink(preview, in: body)
        }
        front.set("updated", FeatureStore.today)
    }

    private func writeText(_ front: inout FrontMatter, _ body: inout String) {
        if !title.isEmpty { retitle(title, &front, &body) }
        if !idea.isEmpty { body = FeatureObject.replacingSection("Idea", in: body, with: idea) }
        front.set("updated", FeatureStore.today)
    }
}

/// What `markview_update_object` changes in a requirement, decision, question or finding.
@MainActor
struct ObjectEdit {
    private typealias Invalid = ProjectAgentTools.Invalid

    let title: String
    let sections: [String: String]
    let links: [String: [String]]
    let type: String
    let severity: String
    let dismissed: String
    /// The 1-based numbers of the met acceptance criteria; nil when they are unchanged.
    let criteriaDone: Set<Int>?

    init(_ args: [String: Any], object: FeatureObject, in feature: Feature) throws {
        title = try ProjectAgentTools.text(args, "title")
        sections = try texts(args, "sections")
        links = try Self.links(args, in: feature)
        type = try ProjectAgentTools.text(args, "req_type").lowercased()
        severity = try ProjectAgentTools.text(args, "severity").lowercased()
        dismissed = try ProjectAgentTools.text(args, "dismissed_reason")
        try Self.check(type: type, for: object)
        try Self.check(severity: severity, dismissed: dismissed, for: object)
        criteriaDone = try Self.criteria(args, of: object)
        guard !title.isEmpty || !sections.isEmpty || !links.isEmpty || !type.isEmpty || !severity.isEmpty || !dismissed.isEmpty || criteriaDone != nil else {
            throw Invalid(message: "Nothing to change: give `title`, `sections`, `links`, `criteria_done` or a field.")
        }
    }

    private static func links(_ args: [String: Any], in feature: Feature) throws -> [String: [String]] {
        var links: [String: [String]] = [:]
        for (key, value) in args["links"] as? [String: Any] ?? [:] {
            guard ProjectAgentTools.linkKeys.contains(key) else { throw Invalid(message: "Unknown link `\(key)`. Links: \(ProjectAgentTools.linkKeys.joined(separator: ", ")).") }
            guard let ids = value as? [String] else { throw Invalid(message: "`links.\(key)` must be a list of ids.") }
            if let missing = ids.first(where: { feature.object($0) == nil }) { throw Invalid(message: "`links.\(key)`: \(feature.slug) has no \(missing).") }
            links[key] = ids
        }
        return links
    }

    private static func check(type: String, for object: FeatureObject) throws {
        guard !type.isEmpty else { return }
        guard object.kind == .requirement, FeatureVocabulary.requirementTypes.contains(type) else {
            throw Invalid(message: "`req_type` is for a requirement: \(FeatureVocabulary.requirementTypes.joined(separator: ", ")).")
        }
    }

    private static func check(severity: String, dismissed: String, for object: FeatureObject) throws {
        guard !severity.isEmpty || !dismissed.isEmpty else { return }
        guard object.kind == .finding, severity.isEmpty || FeatureVocabulary.severities.contains(severity) else {
            throw Invalid(message: "`severity` and `dismissed_reason` are for a finding; severities: \(FeatureVocabulary.severities.joined(separator: ", ")).")
        }
    }

    private static func criteria(_ args: [String: Any], of object: FeatureObject) throws -> Set<Int>? {
        guard let given = args["criteria_done"] as? [Any] else { return nil }
        guard object.kind == .requirement else { throw Invalid(message: "`criteria_done` is for a requirement.") }
        let numbers = given.compactMap { ($0 as? Int) ?? ($0 as? Double).map(Int.init) }
        guard numbers.count == given.count, numbers.allSatisfy({ (1...max(object.acceptanceCriteria.count, 1)).contains($0) }) else {
            throw Invalid(message: "`criteria_done`: numbers from 1 to \(object.acceptanceCriteria.count).")
        }
        return Set(numbers)
    }

    func apply(_ front: inout FrontMatter, _ body: inout String) {
        if !title.isEmpty { front.set("title", title) }
        for (name, text) in sections { body = FeatureObject.replacingSection(name, in: body, with: text) }
        for (key, ids) in links { front.set(key, list: ids) }
        if !type.isEmpty { front.set("req_type", type) }
        if !severity.isEmpty { front.set("severity", severity) }
        if !dismissed.isEmpty { front.set("dismissed_reason", dismissed) }
        if let criteriaDone { tick(criteriaDone, in: &body) }
    }

    private func tick(_ done: Set<Int>, in body: inout String) {
        let lines = FeatureObject.acceptanceCriteria(in: body).enumerated().map { "- [\(done.contains($0.offset + 1) ? "x" : " ")] \($0.element.text)" }
        body = FeatureObject.replacingSection("Acceptance Criteria", in: body, with: lines.joined(separator: "\n"))
    }
}

/// What `markview_update_bug` changes.
@MainActor
struct BugEdit {
    private typealias Invalid = ProjectAgentTools.Invalid

    /// nil: unchanged; "": cleared.
    let regression: String?
    let title: String
    let severity: String
    let sections: [String: String]
    /// The feature the bug belongs to. nil: unchanged; "": detached.
    let feature: String?
    let readyToFix: Bool?

    init(_ args: [String: Any], regression: String?, store: FeatureStore) throws {
        self.regression = regression
        title = try ProjectAgentTools.text(args, "title")
        severity = try ProjectAgentTools.choice(args, "severity", in: ["critical", "high", "medium", "low"], default: "")
        sections = try texts(args, "sections")
        feature = args["feature"] as? String
        if let feature, !feature.isEmpty, !ProjectAgentTools.isPlainName(feature) || store.feature(feature) == nil {
            throw Invalid(message: "No feature \"\(feature)\" in this project.")
        }
        readyToFix = args["ready_to_fix"] as? Bool
        guard !title.isEmpty || !severity.isEmpty || !sections.isEmpty || feature != nil || readyToFix != nil || regression != nil else {
            throw Invalid(message: "Nothing to change: give `title`, `severity`, `feature`, `ready_to_fix`, `regression_of` or `sections`.")
        }
    }

    func apply(_ front: inout FrontMatter, _ body: inout String) {
        if !title.isEmpty { retitle(title, &front, &body) }
        if !severity.isEmpty { front.set("severity", severity) }
        if let feature { front.set("feature", feature.isEmpty ? nil : feature) }
        if let readyToFix { front.set("ready_to_fix", readyToFix ? "true" : "false") }
        if let regression { front.set("regression_of", regression.isEmpty ? nil : regression) }
        for (name, text) in sections { body = FeatureObject.replacingSection(name, in: body, with: text) }
        front.set("updated", FeatureStore.today)
    }
}
