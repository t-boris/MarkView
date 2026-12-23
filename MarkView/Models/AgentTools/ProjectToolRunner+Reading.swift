import Foundation

/// The tools that show the project as the app understands it: the workflow, features and bugs.
extension ProjectToolRunner {
    /// The workflow of the project, as the file and in words (feature assistants-confirm-delivery-with-evidence-and-propose-workflow, REQ-002).
    static func getWorkflow(_ store: FeatureStore) -> BrowserAgentTools.Reply {
        let load = store.lifecycle.workflowLoad
        guard load.isEditable else {
            return .error((load.problem ?? "The workflow file of this project cannot be used.") + " It has to be repaired by the person before it can be read or changed.")
        }
        let workflow = store.lifecycle.workflow
        var parts = [clip(WorkflowDescription.describe(workflow)),
                     "The file (.dde/workflow/workflow.json), revision \(workflow.revision):\n" + ProjectWorkflowStore.text(of: workflow),
                     "To change it, learn the format from markview_guide topic workflow-format, then send the whole changed workflow to markview_propose_workflow."]
        if let waiting = store.lifecycle.workflowProposal {
            parts.insert("A proposal by \(waiting.proposedBy) is already waiting for the person: \u{201C}\(waiting.summary)\u{201D}. A new proposal replaces it.", at: 0)
        }
        return .init(text: parts.joined(separator: "\n\n"))
    }

    /// An assistant proposes a changed workflow: checked, held for the person, never saved (REQ-003, DEC-001).
    static func proposeWorkflow(_ store: FeatureStore, _ args: [String: Any]) throws -> BrowserAgentTools.Reply {
        let summary = try ProjectAgentTools.text(args, "summary", required: true)
        let tool = try ProjectAgentTools.text(args, "tool")
        switch store.lifecycle.proposeWorkflow(args["workflow"], summary: summary, by: tool.isEmpty ? "An assistant" : tool) {
        case .failure(let refusal):
            return .error("The proposal was not accepted; nothing was changed.\n" + refusal.problems.map { "- " + $0 }.joined(separator: "\n"))
        case .success(let proposal):
            let impact = store.lifecycle.workflowImpact(of: proposal.workflow)
            return .init(text: clip(WorkflowProposalChecker.reply(proposal, needsReplacement: WorkflowProposalChecker.replacementLines(impact))))
        }
    }

    // MARK: - Reading

    static func project(_ store: FeatureStore, _ root: URL) -> String {
        let statuses = Dictionary(grouping: store.features, by: \.status).map { "\($0.key): \($0.value.count)" }.sorted().joined(separator: ", ")
        return """
        Project folder: \(root.path)
        Features: \(store.features.count)\(statuses.isEmpty ? "" : " (\(statuses))")
        Bugs: \(store.bugs.count) (\(store.bugs.filter { !store.lifecycle.workflow.isFinished(.bug, IssueStatus.normalize($0.status)) }.count) not closed)
        Prototypes: \(PrototypeFiles.existingSlugs(root: root).count)
        Discussions: \(((try? FileManager.default.contentsOfDirectory(atPath: DiscussionStore.base(root: root).path)) ?? []).filter { !$0.hasPrefix(".") }.count) (markview_discussions)
        Deployments: markview_deployments
        Features folder: \(FeatureStore.folderName)/
        """
    }

    static func listFeatures(_ store: FeatureStore, status: String) -> String {
        let features = store.features.filter { status.isEmpty || $0.status == status }
        guard !features.isEmpty else { return status.isEmpty ? "No features yet." : "No features with status \(status)." }
        return clip(features.map { f in
            let counts = FeatureObjectKind.allCases.compactMap { kind -> String? in
                let n = f.list(kind).count
                return n == 0 ? nil : "\(n) \(kind.prefix)"
            }.joined(separator: ", ")
            let priority = f.front.string(FeatureVocabulary.priorityKey)
            return "\(f.slug) — \(f.title) [\(f.status)]" + (priority.isEmpty ? "" : " priority \(priority)")
                + " readiness \(f.readiness)%" + (counts.isEmpty ? "" : " · \(counts)")
        }.joined(separator: "\n"))
    }

    static func featureNamed(_ store: FeatureStore, _ args: [String: Any]) throws -> Feature {
        let slug = try ProjectAgentTools.text(args, "feature", required: true)
        guard ProjectAgentTools.isPlainName(slug), let feature = store.feature(slug) else {
            let known = store.features.map(\.slug).prefix(30).joined(separator: ", ")
            throw ProjectAgentTools.Invalid(message: "No feature \"\(slug)\" in this project." + (known.isEmpty ? " There are no features yet." : " Features: \(known)"))
        }
        return feature
    }

    /// What the feature records about changing the UI and how its HTML preview stands, as the lifecycle will read it.
    static func previewLine(_ store: FeatureStore, _ feature: Feature) -> String {
        let record: String
        switch FeaturePreview.changesUI(feature.front) {
        case true?: record = "yes"
        case false?: record = "no"
        case nil: record = "not recorded"
        }
        let state: String
        switch store.lifecycle.previewEvidence(.feature, feature.slug) {
        case .working(let link)?: state = "HTML preview \(link) (the link opens)"
        case .broken(let problem)?: state = "HTML preview missing or broken: \(problem)"
        case .notRequired(let why)?: state = "no HTML preview needed (\(why))"
        case nil: state = "no HTML preview"
        }
        return "Changes the UI: \(record) · \(state)"
    }

    static func getFeature(_ store: FeatureStore, _ args: [String: Any]) throws -> BrowserAgentTools.Reply {
        let feature = try featureNamed(store, args)
        let id = try ProjectAgentTools.text(args, "id")
        if !id.isEmpty {
            guard let object = feature.object(id) else { throw ProjectAgentTools.Invalid(message: "\(feature.slug) has no object \(id).") }
            return .init(text: clip(object.text()))
        }
        if let section = featureSection(try ProjectAgentTools.text(args, "section"), of: feature, store: store) {
            return .init(text: section)
        }
        return .init(text: clip(featureSummary(store, feature, full: args["full"] as? Bool == true)))
    }

    /// One named part of a feature; nil when `section` names none, so the whole feature is shown.
    private static func featureSection(_ section: String, of feature: Feature, store: FeatureStore) -> String? {
        switch section {
        case "plan":
            let empty = feature.planFront.entries.isEmpty && feature.planBody.isEmpty
            return clip(empty ? "No implementation plan yet." : feature.planFront.join(body: feature.planBody))
        case "discussion":
            let log = store.discussion(feature.slug, limit: outputLimit)
            return log.isEmpty ? "No discussion log yet." : clip(log)
        case "lifecycle":
            return clip(CycleTimeBuilder.describe(store, kind: .feature, issue: feature.slug))
        case "readiness":
            return readinessReport(feature)
        default:
            return nil
        }
    }

    private static func featureSummary(_ store: FeatureStore, _ feature: Feature, full: Bool) -> String {
        var out = featureHeader(feature)
        out += previewLine(store, feature) + "\n"
        out += readinessReport(feature) + "\n"
        let understanding = feature.understanding.map { "\($0.dimension): \($0.state)" }.joined(separator: ", ")
        if !understanding.isEmpty { out += "Understanding: \(understanding)\n" }
        out += "\n" + feature.overviewBody.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
        return out + featureObjects(feature, full: full)
    }

    private static func featureHeader(_ feature: Feature) -> String {
        func shown(_ value: String) -> String { value.isEmpty ? "-" : value }
        let front = feature.front
        var out = "\(feature.slug) — \(feature.title) [\(feature.status)] readiness \(feature.readiness)%\n"
        out += "Owner: \(shown(front.string("owner"))) · priority \(shown(front.string(FeatureVocabulary.priorityKey)))"
        out += " · created \(shown(front.string("created"))) · updated \(shown(front.string("updated")))\n"
        if !feature.issueNumbers.isEmpty {
            let epic = feature.epic.map { " (epic #\($0))" } ?? ""
            out += "GitHub issues: " + feature.issueNumbers.map { "#\($0)" }.joined(separator: " ") + epic + "\n"
        }
        if !feature.planIssues.isEmpty { out += "Plan: \(feature.planIssues.count) issues (section plan)\n" }
        if let left = feature.questionsLeft { out += "Questions the AI still expects: \(left)\n" }
        return out
    }

    /// Every requirement, decision, question and finding as a line; with `full`, its text below it.
    private static func featureObjects(_ feature: Feature, full: Bool) -> String {
        var out = ""
        for kind in FeatureObjectKind.allCases where !feature.list(kind).isEmpty {
            out += "\n## \(kind.title)\n"
            out += feature.list(kind).map { objectLines($0, full: full) }.joined()
        }
        return out
    }

    private static func objectLines(_ object: FeatureObject, full: Bool) -> String {
        let links = object.links.map { "\($0.relation) \($0.target)" }.joined(separator: "; ")
        let line = "- \(object.id) [\(object.status)] \(object.title)" + (links.isEmpty ? "" : " (\(links))") + "\n"
        guard full else { return line }
        let body = object.body.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n", omittingEmptySubsequences: false)
        return line + body.map { "    " + $0 }.joined(separator: "\n") + "\n"
    }

    static func listBugs(_ store: FeatureStore, status: String) -> String {
        let bugs = store.bugs.filter { status.isEmpty || $0.status == status }
        guard !bugs.isEmpty else { return "No bug reports" + (status.isEmpty ? "." : " with status \(status).") }
        return clip(bugs.map { bug in
            var line = "\(bug.key) — \(bug.title) [\(bug.status), \(bug.severity)]"
            if !bug.feature.isEmpty { line += " · feature \(bug.feature)" }
            if !bug.issueNumbers.isEmpty { line += " · issues " + bug.issueNumbers.map { "#\($0)" }.joined(separator: " ") }
            if !bug.duplicateOf.isEmpty { line += " · duplicate of \(bug.duplicateOf)" }
            if bug.readyToFix { line += " · ready to fix" }
            if !bug.openQuestions.isEmpty { line += " · \(bug.openQuestions.count) open question(s)" }
            return line
        }.joined(separator: "\n"))
    }

    static func getBug(_ store: FeatureStore, _ args: [String: Any]) throws -> BrowserAgentTools.Reply {
        let id = try ProjectAgentTools.text(args, "id", required: true).uppercased()
        guard let bug = store.bugs.first(where: { $0.key.uppercased() == id }),
              let text = try? String(contentsOf: bug.url, encoding: .utf8) else {
            throw ProjectAgentTools.Invalid(message: "No bug report \(id).")
        }
        return .init(text: clip(text))
    }
}
