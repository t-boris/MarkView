import Foundation
import MarkViewCore

/// Writing the documents of features and bugs: the overview, bug reports, the plan and the discussion log.
extension FeatureStore {
    /// Writes a plain text file of the feature (the discussion log), creating its folder.
    private func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try AtomicFile.write(text, to: url)
    }

    /// Create a feature: its folder and overview. Returns its slug.
    @discardableResult
    func createFeature(title: String, idea: String) -> String? {
        guard let folder = featuresFolder else { return nil }
        var slug = featureSlug(title)
        if slug.isEmpty { slug = "feature" }
        var candidate = slug
        var n = 2
        while FileManager.default.fileExists(atPath: folder.appendingPathComponent(candidate).path) {
            candidate = "\(slug)-\(n)"; n += 1
        }
        var front = FrontMatter()
        front.set("type", "feature")
        front.set("id", candidate)
        front.set("title", title)
        front.set("status", entryFeatureStatus(preferring: idea.isEmpty ? "idea" : "exploring"))
        front.set("owner", defaultOwner)
        front.set("created", Self.today)
        front.set("provenance", "Created manually")
        front["understanding"] = .map(FeatureVocabulary.understanding.map { ($0, YAMLValue.string("unknown")) })
        let body = "# \(title)\n\n## Idea\n\n\(idea.isEmpty ? "_Describe the idea._" : idea)\n\n## Problem\n\n## Scope\n"
        do {
            try front.writeFile(body: body, to: folder.appendingPathComponent(candidate).appendingPathComponent("overview.md"))
        } catch {
            lastError = "Could not create the feature: \(error.localizedDescription)"
            return nil
        }
        activeSlug = candidate
        reloadSync()
        return candidate
    }

    /// Change the overview (status, understanding…).
    func updateFeature(_ slug: String, _ change: (inout FrontMatter, inout String) -> Void) {
        guard let feature = feature(slug) else { return }
        // A hand-written feature gets its overview.md the first time the app records something;
        // its own documents are left as they are.
        let text = (try? String(contentsOf: feature.overviewURL, encoding: .utf8)) ?? adoptedOverview(feature)
        var (front, body) = FrontMatter.split(text)
        guard front.isLossless else {
            lastError = "The overview of \(feature.title) has YAML the app cannot rewrite safely — change it in the editor."
            return
        }
        change(&front, &body)
        do { try front.writeFile(body: body, to: feature.overviewURL) } catch {
            lastError = "Could not save the overview: \(error.localizedDescription)"
        }
        reloadSync(slug)
    }

    /// Rewrite a bug report in docs/bugs/. A hand-written report without front matter gets one;
    /// front matter the app cannot rewrite safely is left alone. Returns false when nothing was written.
    @discardableResult
    func updateBug(_ url: URL, _ change: (inout FrontMatter, inout String) -> Void) -> Bool {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            lastError = "Could not read \(url.lastPathComponent)."
            return false
        }
        var (front, body) = FrontMatter.split(text)
        guard front.isLossless else {
            lastError = "\(url.lastPathComponent) has YAML the app cannot rewrite safely — change it in the editor."
            return false
        }
        change(&front, &body)
        do { try front.writeFile(body: body, to: url) } catch {
            lastError = "Could not save the bug report: \(error.localizedDescription)"
            return false
        }
        reloadSync()
        return true
    }

    /// Writes a new numbered bug report in docs/bugs/ through `BugReportWriter`, for the `markview_create_bug` tool and UI
    /// Studio's change tracking (REQ-012). Returns its id and file.
    func createBug(_ draft: BugReportDraft) throws -> (id: String, url: URL) {
        guard let folder = bugsFolder else { throw BugReportWriter.Failure(message: "This window has no project folder open.") }
        let id = FeatureAssistant.nextNumbered("BUG", in: folder)
        let url = try BugReportWriter.write(draft, id: id, slug: featureSlug(draft.title), created: Self.today, in: folder)
        reloadSync()
        return (id, url)
    }

    private func adoptedOverview(_ feature: Feature) -> String {
        var front = FrontMatter()
        front.set("type", "feature")
        front.set("id", feature.slug)
        front.set("title", feature.title)
        front.set("status", entryFeatureStatus(preferring: "draft"))
        front.set("owner", defaultOwner)
        front.set("created", Self.today)
        front.set("provenance", "Adopted existing feature documents")
        front["understanding"] = .map(FeatureVocabulary.understanding.map { ($0, YAMLValue.string("unknown")) })
        let list = feature.documents.map { "- [\($0.lastPathComponent)](\($0.lastPathComponent))" }.joined(separator: "\n")
        return front.join(body: "# \(feature.title)\n\n## Documents\n\n\(list)\n")
    }

    func setUnderstanding(_ slug: String, _ states: [String: String]) {
        updateFeature(slug) { front, _ in
            var current = front["understanding"]?.entries ?? []
            for (dimension, state) in states where FeatureVocabulary.understandingStates.contains(state) {
                if let i = current.firstIndex(where: { $0.key == dimension }) { current[i].value = .string(state) }
                else if FeatureVocabulary.understanding.contains(dimension) { current.append((dimension, .string(state))) }
            }
            front["understanding"] = .map(current)
        }
    }

    /// Replace the implementation plan (issues and the epic's GitHub number).
    func savePlan(_ slug: String, title: String, issues: [PlannedIssue], epic: Int?) {
        guard let feature = feature(slug) else { return }
        var front = feature.planFront
        front.set("type", "plan")
        front.set("feature", slug)
        front.set("title", title)
        front.set("epic", epic.map(String.init))
        front["issues"] = .list(issues.map(\.yaml))
        front.set("updated", Self.today)
        var body = "# Implementation plan — \(feature.title)\n\n"
        for issue in issues {
            body += "## \(issue.id): \(issue.title)\(issue.github.map { " (#\($0))" } ?? "")\n\n\(issue.summary)\n\n"
            body += "Requirements: \(issue.requirements.joined(separator: ", "))\n"
            if !issue.decisions.isEmpty { body += "Decisions: \(issue.decisions.joined(separator: ", "))\n" }
            body += "\n"
        }
        do { try front.writeFile(body: body, to: feature.planURL) } catch {
            lastError = "Could not save the plan: \(error.localizedDescription)"
        }
        reloadSync(slug)
        linkPlanIssues(slug, numbers: issues.compactMap(\.github) + [epic].compactMap { $0 })
    }

    /// Record the GitHub issues and epic created from the plan in the overview's `issues`, so the
    /// feature names them where a person or an agent reads it. Existing entries are kept.
    private func linkPlanIssues(_ slug: String, numbers: [Int]) {
        guard !numbers.isEmpty, let feature = feature(slug) else { return }
        let known = Set(feature.front.strings("issue") + feature.front.strings("issues"))
            .compactMap { Int($0.filter(\.isNumber)) }
        guard !Set(numbers).isSubset(of: Set(known)) else { return }
        updateFeature(slug) { front, _ in
            let existing = front.strings("issues")
            let added = numbers.filter { !known.contains($0) }.map { "#\($0)" }
            front.set("issues", list: existing + added)
        }
    }

    /// Add a turn to the feature's discussion log (discussion.md).
    func appendDiscussion(_ slug: String, speaker: String, text: String) {
        guard let feature = feature(slug) else { return }
        let url = feature.discussionURL
        var existing = (try? String(contentsOf: url, encoding: .utf8)) ?? "# Discussion — \(feature.title)\n"
        existing += "\n### \(speaker) · \(Self.today)\n\n\(text.trimmingCharacters(in: .whitespacesAndNewlines))\n"
        do {
            try write(existing, to: url)
        } catch {
            // The turn is missing from the log only; the answer it records is already shown to the person.
            AppLog.store.error("The discussion log could not be written: error \((error as NSError).code)")
        }
    }

    /// Last turns of the discussion (for the AI's context).
    func discussion(_ slug: String, limit: Int = 12_000) -> String {
        guard let feature = feature(slug), let text = try? String(contentsOf: feature.discussionURL, encoding: .utf8) else { return "" }
        return String(text.suffix(limit))
    }
}
