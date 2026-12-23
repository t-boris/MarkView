import Foundation

/// The tools that add to the project: features, their objects and bug reports.
extension ProjectToolRunner {
    // MARK: - Writing

    static func provenance(_ source: String) -> String {
        "Created by an AI agent through MarkView" + (source.isEmpty ? "" : " from \(source)")
    }

    static func createFeature(_ store: FeatureStore, _ args: [String: Any]) throws -> BrowserAgentTools.Reply {
        let title = try ProjectAgentTools.text(args, "title", required: true)
        guard title.count <= 200 else { throw ProjectAgentTools.Invalid(message: "`title` is too long (200 characters at most).") }
        let idea = try ProjectAgentTools.text(args, "idea")
        let requested = try ProjectAgentTools.choice(args, "status", in: ProjectAgentTools.agentFeatureStatuses, default: idea.isEmpty ? "idea" : "exploring")
        // A project on a board has no idea or exploring stage: the feature starts where the board lets work wait (REQ-004).
        let status = store.entryFeatureStatus(preferring: requested)
        let states = try understandingStates(args)
        let origin = FeatureOrigin(source: try ProjectAgentTools.text(args, "source"), related: try issueReference(store, args, "related"),
                                   priority: try ProjectAgentTools.priority(args, clearable: false), changesUI: args["changes_ui"] as? Bool)
        guard let slug = store.createFeature(title: title, idea: idea) else {
            return .error(store.lastError ?? "The feature could not be created.")
        }
        record(origin, on: slug, store: store)
        let refusal = move(slug, to: status, store: store)
        if !states.isEmpty { store.setUnderstanding(slug, states) }
        let reached = store.feature(slug)?.status ?? status
        return .init(text: "Created feature \(slug) (\(FeatureStore.folderName)/\(slug)/overview.md), status \(reached).\(refusal) Add requirements with markview_add_requirement.")
    }

    /// What a new feature records about where it came from.
    private struct FeatureOrigin {
        let source: String
        let related: String?
        let priority: String?
        let changesUI: Bool?
    }

    private static func understandingStates(_ args: [String: Any]) throws -> [String: String] {
        var states: [String: String] = [:]
        for (dimension, value) in args["understanding"] as? [String: Any] ?? [:] {
            guard FeatureVocabulary.understanding.contains(dimension) else {
                throw ProjectAgentTools.Invalid(message: "Unknown understanding dimension \"\(dimension)\". Dimensions: \(FeatureVocabulary.understanding.joined(separator: ", ")).")
            }
            guard let state = (value as? String)?.lowercased(), FeatureVocabulary.understandingStates.contains(state) else {
                throw ProjectAgentTools.Invalid(message: "`understanding.\(dimension)` must be one of: \(FeatureVocabulary.understandingStates.joined(separator: ", ")).")
            }
            states[dimension] = state
        }
        return states
    }

    private static func record(_ origin: FeatureOrigin, on slug: String, store: FeatureStore) {
        store.updateFeature(slug) { front, _ in
            front.set("provenance", provenance(origin.source))
            if let related = origin.related, !related.isEmpty { front.set("related", related) }
            if let changesUI = origin.changesUI { FeaturePreview.record(changesUI, in: &front) }
            if let priority = origin.priority { front.set(FeatureVocabulary.priorityKey, priority) }
        }
    }

    /// Moves the new feature to `status` and returns what to say when the lifecycle refuses (ready without the HTML preview of a
    /// UI feature): the feature then stays where it was created.
    private static func move(_ slug: String, to status: String, store: FeatureStore) -> String {
        guard let created = store.feature(slug), created.status != status else { return "" }
        let moved = store.moveFeature(slug, to: status, by: .ai("AI agent"), surface: false)
        return moved.reachedStatus ? "" : " It was not moved to \(status): \(moved.explanation)"
    }

    /// The ids that `key` lists must all exist in the feature as `kind`.
    private static func references(_ args: [String: Any], _ key: String, kind: FeatureObjectKind, in feature: Feature) throws -> [String] {
        let ids = try ProjectAgentTools.list(args, key)
        for id in ids where feature.list(kind).first(where: { $0.id == id }) == nil {
            throw ProjectAgentTools.Invalid(message: "`\(key)`: \(feature.slug) has no \(kind.rawValue) \(id).")
        }
        return ids
    }

    static func addRequirement(_ store: FeatureStore, _ args: [String: Any]) throws -> BrowserAgentTools.Reply {
        let feature = try featureNamed(store, args)
        let title = try ProjectAgentTools.text(args, "title", required: true)
        let statement = try ProjectAgentTools.text(args, "statement", required: true)
        let criteria = try ProjectAgentTools.list(args, "acceptance_criteria")
        guard !criteria.isEmpty else { throw ProjectAgentTools.Invalid(message: "`acceptance_criteria` needs at least one testable criterion.") }
        let type = try ProjectAgentTools.choice(args, "req_type", in: FeatureVocabulary.requirementTypes, default: "functional")
        let status = try ProjectAgentTools.choice(args, "status", in: ["draft", "approved"], default: "draft")
        let depends = try references(args, "depends_on", kind: .requirement, in: feature)
        let decisions = try references(args, "decisions", kind: .decision, in: feature)
        if feature.list(.requirement).contains(where: { $0.title.lowercased() == title.lowercased() }) {
            throw ProjectAgentTools.Invalid(message: "\(feature.slug) already has a requirement titled \"\(title)\". Read it with markview_get_feature, or choose another title.")
        }
        let source = try ProjectAgentTools.text(args, "source")
        guard let object = store.create(.requirement, in: feature.slug, FeatureObjectDraft(
            title: title,
            fields: [("status", .string(status)), ("req_type", .string(type)),
                     ("depends_on", .list(depends.map { .string($0) })), ("decisions", .list(decisions.map { .string($0) })),
                     ("sources", .list([])), ("issues", .list([]))],
            body: FeatureObject.requirementBody(statement: statement, criteria: criteria),
            provenance: provenance(source))) else {
            return .error(store.lastError ?? "The requirement could not be written.")
        }
        return .init(text: "Added \(object.id) \"\(title)\" to \(feature.slug) [\(status), \(type)].")
    }

    static func addDecision(_ store: FeatureStore, _ args: [String: Any]) throws -> BrowserAgentTools.Reply {
        let feature = try featureNamed(store, args)
        let title = try ProjectAgentTools.text(args, "title", required: true)
        let body = ProjectAgentTools.decisionBody(context: try ProjectAgentTools.text(args, "context"),
                                                  alternatives: try ProjectAgentTools.list(args, "alternatives"),
                                                  decision: try ProjectAgentTools.text(args, "decision", required: true),
                                                  reason: try ProjectAgentTools.text(args, "reason", required: true),
                                                  consequences: try ProjectAgentTools.text(args, "consequences"))
        let status = try ProjectAgentTools.choice(args, "status", in: ["proposed", "accepted"], default: "proposed")
        guard let object = store.create(.decision, in: feature.slug, FeatureObjectDraft(
            title: title,
            fields: [("status", .string(status)), ("sources", .list([])), ("produces", .list([]))],
            body: body, provenance: provenance(""))) else {
            return .error(store.lastError ?? "The decision could not be written.")
        }
        return .init(text: "Added \(object.id) \"\(title)\" to \(feature.slug) [\(status)].")
    }

    static func addQuestion(_ store: FeatureStore, _ args: [String: Any]) throws -> BrowserAgentTools.Reply {
        let feature = try featureNamed(store, args)
        let text = try ProjectAgentTools.text(args, "question", required: true)
        let title = String(text.prefix(140))
        if feature.list(.question).contains(where: { $0.title.lowercased() == title.lowercased() }) {
            throw ProjectAgentTools.Invalid(message: "\(feature.slug) already has this question.")
        }
        let type = try ProjectAgentTools.choice(args, "q_type", in: FeatureVocabulary.questionTypes, default: "clarification")
        let options = (args["options"] as? [[String: Any]] ?? []).prefix(8).compactMap { option -> (label: String, text: String)? in
            let label = (option["label"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let text = (option["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return label.isEmpty || text.isEmpty ? nil : (label, text)
        }
        let recommended = try ProjectAgentTools.text(args, "recommended")
        let fields: [(String, YAMLValue)] = [
            ("q_type", .string(type)), ("priority", .string(args["blocking"] as? Bool == true ? "blocking" : "normal")),
            ("origin", .string("agent")), ("dimension", .string("")), ("blocking", .list([])),
            ("options", .list(options.map { .map([("label", .string($0.label)), ("text", .string($0.text)), ("pros", .list([])), ("cons", .list([]))]) })),
        ] + (recommended.isEmpty ? [] : [("recommended", YAMLValue.string(recommended)), ("recommended_why", YAMLValue.string(""))])
        guard let object = store.create(.question, in: feature.slug, FeatureObjectDraft(
            title: title, fields: fields,
            body: ProjectAgentTools.questionBody(question: text, why: try ProjectAgentTools.text(args, "why"),
                                                 options: options, recommended: recommended),
            provenance: provenance(""))) else {
            return .error(store.lastError ?? "The question could not be written.")
        }
        return .init(text: "Added \(object.id) to \(feature.slug) (open). The user answers it in MarkView's Explore.")
    }

    static func createBug(_ store: FeatureStore, _ args: [String: Any]) throws -> BrowserAgentTools.Reply {
        guard store.bugsFolder != nil else { return .error("This window has no project folder open.") }
        let title = try ProjectAgentTools.text(args, "title", required: true)
        guard title.count <= 200 else { throw ProjectAgentTools.Invalid(message: "`title` is too long (200 characters at most).") }
        let summary = try ProjectAgentTools.text(args, "summary", required: true)
        let severity = try ProjectAgentTools.choice(args, "severity", in: FeatureVocabulary.severities.filter { $0 != "blocker" } + ["critical"], default: "medium")
        let description = ProjectAgentTools.BugDescription(
            summary: summary, steps: try ProjectAgentTools.list(args, "steps"), expected: try ProjectAgentTools.text(args, "expected"),
            actual: try ProjectAgentTools.text(args, "actual"), environment: try ProjectAgentTools.text(args, "environment"))
        let body = ProjectAgentTools.bugBody(title: title, description: description)
        guard let initial = store.bugStatus(role: .notStarted) else {
            return .error("This project's bug workflow has no status with the role \"Not started\", so a new bug has no status to start in.")
        }
        var draft = BugReportDraft(title: title, body: body, status: initial, severity: severity, reporter: store.defaultOwner,
                                   provenance: provenance(""))
        for key in ["regression_of", "related"] {
            if let target = try issueReference(store, args, key), !target.isEmpty { draft.fields.append((key: key, value: target)) }
        }
        let written: (id: String, url: URL)
        do {
            written = try store.createBug(draft)
        } catch {
            return .error("Could not write the bug report: \(error.localizedDescription)")
        }
        return .init(text: "Created \(written.id) \"\(title)\" [\(severity)] at docs/bugs/\(written.url.lastPathComponent).")
    }

    /// The status of one object of a feature. A feature's own status (no `id`) is the lifecycle's: LifecycleToolRunner.
    static func setObjectStatus(_ store: FeatureStore, _ args: [String: Any]) throws -> BrowserAgentTools.Reply {
        let feature = try featureNamed(store, args)
        let status = try ProjectAgentTools.text(args, "status", required: true).lowercased()
        let id = try ProjectAgentTools.text(args, "id", required: true)
        guard feature.object(id) != nil else { throw ProjectAgentTools.Invalid(message: "\(feature.slug) has no object \(id).") }
        guard let allowed = ProjectAgentTools.statuses(forObjectID: id), allowed.contains(status) else {
            throw ProjectAgentTools.Invalid(message: "\(id) can be set to: \((ProjectAgentTools.statuses(forObjectID: id) ?? []).joined(separator: ", ")).")
        }
        if ProjectAgentTools.personsStatuses.contains(status), args["by_user"] as? Bool != true {
            throw ProjectAgentTools.Invalid(message: "\(status) records the person's decision. Ask them, and call again with by_user: true only when they said so in the conversation.")
        }
        if status == "rejected", id.hasPrefix("DEC-") {
            store.rejectDecision(id, in: feature.slug)
        } else {
            store.setStatus(id, in: feature.slug, to: status)
        }
        return .init(text: "\(id) is now \(status).")
    }
}
