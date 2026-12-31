import Foundation
#if canImport(MarkViewCore)
#endif

/// The standard ways into the project (user request): dump everything you know and the AI
/// turns it into a feature or a bug report (each with its GitHub issue), kept as Markdown;
/// "I need to understand …" is answered by the X-Ray's ⚡ search instead of a document; "New Research"
/// answers an open analytical question with a saved report in docs/research/ (ResearchJobs).
enum IntakeKind: String, Identifiable, CaseIterable {
    case feature, quickFeature, bug, understand, research
    var id: String { rawValue }

    var title: String {
        switch self {
        case .feature: return "New Feature"
        case .quickFeature: return "Quick Feature"
        case .bug: return "New Bug"
        case .understand: return "I Need to Understand"
        case .research: return "New Research"
        }
    }

    var prompt: String {
        switch self {
        case .feature: return "Describe the feature as you know it — what, why, for whom, ideas, constraints, links, anything. Drop files and screenshots too."
        case .quickFeature: return "Describe the small feature. The AI will make a one-page specification you can discuss and refine."
        case .bug: return "What goes wrong? Where, when, what you expected, what happened instead, error messages, logs, screenshots."
        case .understand: return "Ask what a project part is, why it exists, how it works, or where it came from. X-Ray opens with an explained answer and clickable evidence from code, documents and history."
        case .research: return "Ask an open analytical question: how to replace one app with another, what would make the product more widely used, which features are missing, a review of a document. The AI studies the repository (and the web when useful) and saves a research report with findings, recommendations and sources that you can deepen later."
        }
    }

    /// The assistant call that makes it, as the usage ledger and the progress card know it; nil for the kinds no such call makes.
    var call: AssistantOperation? {
        switch self {
        case .feature: return .intakeFeature
        case .quickFeature: return .intakeQuickFeature
        case .bug: return .intakeBug
        case .understand, .research: return nil
        }
    }
}

/// A step of making a feature or a bug, in the order the steps come. A making has only the steps its kind and the project call
/// for (`FeatureAssistant.intakeSteps`).
enum IntakeStep: Equatable {
    /// The assistant reads the project and writes the specification, or the analysis of a bug: the long step.
    case writing
    /// The person's text and files are kept as the feature's sources and their facts are extracted.
    case sources
    /// The GitHub issue is filed, or the issue the item came from is told about it.
    case issue
}

extension IntakeKind {
    /// What the window says the assistant is doing at `step` of making this kind.
    func title(of step: IntakeStep) -> String {
        switch step {
        case .writing: return self == .bug ? "Analysing the problem" : "Writing the specification"
        case .sources: return "Keeping your request as sources"
        case .issue: return "Updating GitHub"
        }
    }
}

/// A "New …" to start: its kind and, when it comes from somewhere, the material already filled in.
struct IntakeRequest: Identifiable {
    let id = UUID()
    var kind: IntakeKind
    var text = ""
    var linkedIssue: Int?
    var attachments: [URL] = []
    /// New Research: documents to analyse first (DEC-009); nil = the open document.
    var targets: [URL]?
    /// The sheet loads this issue's (or pull request's) text itself, with a spinner.
    var loadIssue: Int?
    var loadPullRequest: Int?
    /// A bug from a linked issue: whether the issue is told about it.
    var commentOnIssue = false
    /// The sheet returns with what was not made: why it was not.
    var failure: String?
}

extension FeatureAssistant {
    struct IntakeOutcome {
        /// The file to open (overview, bug report, research answer).
        var file: URL?
        var feature: String?
        var issue: String?
        /// Something the person must know about what was made: the feature stayed a draft because its HTML preview is missing
        /// or does not open.
        var note: String?
    }

    /// The steps of making `kind` in this project, in order. A quick feature is shown as soon as its specification is written,
    /// so that is its only step here; what follows it is told on the feature's own panel.
    func intakeSteps(_ kind: IntakeKind, linkedIssue: Int?, commentOnIssue: Bool) -> [IntakeStep] {
        switch kind {
        case .feature: return [.writing, .sources] + (filesIssue(linkedIssue) ? [.issue] : [])
        case .quickFeature: return [.writing]
        case .bug: return [.writing] + (tellsGitHub(linkedIssue: linkedIssue, commentOnIssue: commentOnIssue) ? [.issue] : [])
        case .understand, .research: return []
        }
    }

    /// Whether making a feature files a GitHub issue: the integration is on and the feature does not come from an issue.
    private func filesIssue(_ linkedIssue: Int?) -> Bool { linkedIssue == nil && gitHubClient() != nil }

    /// Whether making a bug reaches GitHub: a new issue, or a comment on the one it came from.
    func tellsGitHub(linkedIssue: Int?, commentOnIssue: Bool) -> Bool {
        gitHubClient() != nil && (linkedIssue == nil || commentOnIssue)
    }

    // MARK: New Feature

    /// A single overview with no generated requirements or question rounds. It remains a normal
    /// feature folder so discussion and the implementation handoff use the existing lifecycle.
    /// `onCreated` is told once the specification is written; the preview, the sources and the issue are still to come, and take
    /// minutes.
    /// `key` names the call: one of its own when several are made side by side.
    func newQuickFeature(from dump: String, attachments: [URL], linkedIssue: Int? = nil, key: String = "intake:quick-feature",
                         onCreated: (IntakeOutcome) -> Void = { _ in }) async -> IntakeOutcome? {
        guard store.root != nil else { return nil }
        let prompt = Self.quickFeaturePrompt(dump, attachments: attachments)
        guard let made = await run(key, as: .intakeQuickFeature, for: nil, prompt: prompt, schema: Self.quickFeatureSchema,
                                   options: AskOptions(effort: "medium")),
              let object = Self.answer(made),
              let slug = store.createFeature(title: object["title"] as? String ?? "Quick feature",
                                             idea: object["idea"] as? String ?? dump) else { return nil }
        file(made, under: .feature(slug))
        // An answer without the field is taken as a UI change: the feature then stays a draft until its preview opens.
        let changesUI = object["changes_ui"] as? Bool ?? true
        writeQuickOverview(object, dump: dump, changesUI: changesUI, to: slug)
        store.lifecycle.assignQuickFeatureProcess(slug)
        onCreated(IntakeOutcome(file: store.feature(slug)?.overviewURL, feature: slug))
        let previewNote = changesUI ? await firstPreview(slug, attachments: attachments) : nil
        let note = readyQuickFeature(slug, note: previewNote)
        _ = await ingest(.text(title: "Original request", text: dump, kind: "intake"), into: slug)
        await ingestFiles(attachments, into: slug)
        let issueRef = await linkFeatureIssue(slug, linkedIssue: linkedIssue) { feature in
            "\(dump)\n\n_Specification: `\(self.store.relativePath(feature.overviewURL))`_"
        }
        // Shown in the feature panel once the window opens the feature.
        if let note { store.lastError = note }
        return IntakeOutcome(file: store.feature(slug)?.overviewURL, feature: slug, issue: issueRef, note: note)
    }

    private static func quickFeaturePrompt(_ dump: String, attachments: [URL]) -> String {
        """
        ## Quick feature request

        \(dump.prefix(40_000))

        Attachments: \(attachments.map(\.lastPathComponent).joined(separator: ", "))

        Task: read the relevant project documentation and code (read-only), then draft a concise, \
        single-page feature specification. Give a short title, the idea, the problem, the scope, an \
        analysis of the existing behaviour (what the project already does here, with file paths), and \
        acceptance criteria. Where the request leaves a choice open, make the assumption an experienced \
        product owner would and list it in `assumptions` (one line each) instead of asking; the user \
        corrects what is wrong in the discussion. Do not start a question workflow. \
        Write the specification in English. \(Self.changesUIRule)
        """
    }

    private static let quickFeatureSchema: [String: Any] = ["type": "object", "properties": [
        "title": ["type": "string"], "idea": ["type": "string"], "problem": ["type": "string"],
        "scope": ["type": "string"], "analysis": ["type": "string"],
        "assumptions": ["type": "array", "items": ["type": "string"]],
        "acceptance_criteria": ["type": "array", "items": ["type": "string"]],
        "changes_ui": ["type": "boolean"]
    ], "required": ["title", "idea", "problem", "scope", "analysis", "assumptions", "acceptance_criteria", "changes_ui"]]

    private func writeQuickOverview(_ object: [String: Any], dump: String, changesUI: Bool, to slug: String) {
        let problem = object["problem"] as? String ?? ""
        let scope = object["scope"] as? String ?? ""
        let analysis = object["analysis"] as? String ?? ""
        let criteria = (object["acceptance_criteria"] as? [String] ?? []).map { "- [ ] \($0)" }.joined(separator: "\n")
        let assumptions = (object["assumptions"] as? [String] ?? []).map { "- \($0)" }.joined(separator: "\n")
        store.updateFeature(slug) { front, body in
            front.set("provenance", "Created from the quick feature intake")
            front.set("intake", "quick")
            front.set("questions_left", "0")
            FeaturePreview.record(changesUI, in: &front)
            body = "# \(object["title"] as? String ?? "Quick feature")\n\n## Idea\n\n\(object["idea"] as? String ?? dump)\n\n## Problem\n\n\(problem)\n\n## Scope\n\n\(scope)\n\n## Analysis\n\n\(analysis)\n"
            if !assumptions.isEmpty { body += "\n## Assumptions\n\nMade by the AI where the request left a choice open; correct them in the discussion.\n\n\(assumptions)\n" }
            body += "\n## Acceptance Criteria\n\n\(criteria)\n"
        }
    }

    /// A UI change comes with its first preview (DEC-001): an attached HTML file, else one generated from the specification.
    /// Returns what went wrong, if anything.
    private func firstPreview(_ slug: String, attachments: [URL]) async -> String? {
        let supplied = attachments.contains { FeaturePreview.isPage($0) }
        return supplied ? await importPreview(slug, from: attachments) : await generatePreview(slug)
    }

    /// A board has no Ready of its own in every flow; where it has none the quick feature stays at the entry of the flow.
    /// A UI feature whose preview is missing or does not open is refused here and stays an editable draft; the note says so.
    private func readyQuickFeature(_ slug: String, note: String?) -> String? {
        guard store.lifecycle.workflow.feature.isKnown("ready") else { return note }
        let moved = store.moveFeature(slug, to: "ready", by: .system("Quick feature"), surface: false)
        guard case .rejected = moved else { return note }
        return "The feature stays a draft. " + (note ?? moved.explanation)
    }

    /// Links the feature to its GitHub issue: the one it came from, or a new one with `body` when the integration is on.
    /// Returns the issue's reference.
    private func linkFeatureIssue(_ slug: String, linkedIssue: Int?, body: (Feature) -> String) async -> String? {
        var number = linkedIssue.map(String.init)
        if number == nil, let client = gitHubClient(), let feature = store.feature(slug) {
            let url = await Self.createIssue(client, title: "Feature: \(feature.title)", body: body(feature), label: "enhancement")
            number = url?.split(separator: "/").last.map(String.init)
        }
        guard let number else { return nil }
        store.updateFeature(slug) { front, _ in front.set("issue", "#\(number)") }
        return "#\(number)"
    }

    /// Build a feature from everything the user wrote: overview, understanding, first
    /// requirements and questions, the material as a source; then its GitHub issue.
    /// `linkedIssue`: the feature starts from an existing GitHub issue (no new issue is filed). `key` names the call: one of its
    /// own when several are made side by side. `onStep` is told each step after the first as it begins.
    func newFeature(from dump: String, attachments: [URL], linkedIssue: Int? = nil, key: String = "intake:feature",
                    onStep: (IntakeStep) -> Void = { _ in }) async -> IntakeOutcome? {
        guard store.root != nil else { return nil }
        let prompt = newFeaturePrompt(dump, attachments: attachments)
        guard let made = await run(key, as: .intakeFeature, for: nil, prompt: prompt, schema: Self.newFeatureSchema,
                                   options: AskOptions(effort: "medium")),
              let object = Self.answer(made),
              let slug = store.createFeature(title: object["title"] as? String ?? "New feature", idea: object["idea"] as? String ?? dump)
        else { return nil }
        file(made, under: .feature(slug))
        writeIntakeSections(object, to: slug)
        applyUnderstanding(object, to: slug, replacingNotes: true)
        // The raw material stays as the feature's first source.
        onStep(.sources)
        let intake = await ingest(.text(title: "Original request", text: dump, kind: "intake"), into: slug)
        createIntakeRequirements(object, source: intake, in: slug)
        askIntakeQuestions(object, in: slug)
        await ingestFiles(attachments, into: slug)
        if filesIssue(linkedIssue) { onStep(.issue) }
        let issueRef = await linkFeatureIssue(slug, linkedIssue: linkedIssue) { self.intakeIssueBody(object, of: $0) }
        return IntakeOutcome(file: store.feature(slug)?.overviewURL, feature: slug, issue: issueRef)
    }

    private func newFeaturePrompt(_ dump: String, attachments: [URL]) -> String {
        let attachmentNames = attachments.map(\.lastPathComponent).joined(separator: ", ")
        return projectDiscovery ? """
        ## Everything the user wrote about a new project they want to start from scratch

        \(dump.prefix(40_000))

        Attachments: \(attachmentNames.isEmpty ? "none" : attachmentNames)

        Task: turn this into the start of the project's specification. Nothing exists yet — no folder, \
        no code. Give: a short project title (its name); the idea restated clearly as the project's goal; \
        the problem it solves; the scope of a first version (in / out); the requirements it already states \
        or clearly implies (0–6, each with acceptance criteria); and the decisions the user must still make \
        before the brief is clear (its goal, who it is for, the core workflow, what the first version must \
        do), each as a question; `existing` stays empty (nothing exists yet). \(Self.intakeQuestionRule) \(Self.changesUIRule)
        """ : """
        ## Everything the user wrote about a new feature

        \(dump.prefix(40_000))

        Attachments: \(attachmentNames.isEmpty ? "none" : attachmentNames)

        Task: turn this into the start of a feature specification. Read the project's documentation and code \
        (read-only) to learn what exists around this feature: current behaviour, conventions, similar features. \
        Give: a short feature title; the idea restated clearly; the problem; the scope (in / out); `existing`: \
        the project facts that matter for this feature (what it already does, where — with file paths), so \
        nobody asks about them; the requirements the request already states or clearly implies (0–6, each with \
        acceptance criteria); and the decisions the product owner must still make for THIS feature, each as \
        a question. \(Self.intakeQuestionRule) \(Self.changesUIRule)
        """
    }

    private static var newFeatureSchema: [String: Any] {
        let requirement: [String: Any] = ["type": "object",
            "properties": ["title": ["type": "string"], "statement": ["type": "string"],
                           "req_type": ["type": "string", "enum": FeatureVocabulary.requirementTypes],
                           "acceptance_criteria": ["type": "array", "items": ["type": "string"]]],
            "required": ["title", "statement", "req_type", "acceptance_criteria"]]
        let fact: [String: Any] = ["type": "object",
            "properties": ["text": ["type": "string"], "path": ["type": "string"]],
            "required": ["text", "path"]]
        return ["type": "object",
            "properties": ["title": ["type": "string"], "idea": ["type": "string"], "problem": ["type": "string"],
                           "scope": ["type": "string"],
                           "existing": ["type": "array", "items": fact],
                           "understanding": ["type": "array", "items": ["type": "object",
                               "properties": ["dimension": ["type": "string", "enum": FeatureVocabulary.understanding],
                                              "state": ["type": "string", "enum": FeatureVocabulary.understandingStates],
                                              "note": ["type": "string"]],
                               "required": ["dimension", "state", "note"]]],
                           "requirements": ["type": "array", "items": requirement],
                           "questions": ["type": "array", "items": Self.questionSchema],
                           "questions_left": ["type": "integer"], "changes_ui": ["type": "boolean"]],
            "required": ["title", "idea", "problem", "scope", "existing", "understanding", "requirements", "questions", "questions_left",
                         "changes_ui"]]
    }

    private func writeIntakeSections(_ object: [String: Any], to slug: String) {
        let problem = object["problem"] as? String ?? ""
        let scope = object["scope"] as? String ?? ""
        let existing = (object["existing"] as? [[String: Any]] ?? []).compactMap { fact -> String? in
            guard let text = fact["text"] as? String, !text.isEmpty else { return nil }
            let path = fact["path"] as? String ?? ""
            return "- \(text)" + (path.isEmpty ? "" : " (`\(path)`)")
        }.joined(separator: "\n")
        store.updateFeature(slug) { front, body in
            front.set("provenance", self.projectDiscovery ? "Created from the new-project intake" : "Created from the feature intake")
            // The preview itself comes later, with the specification: an early draft may have none.
            if let changesUI = object["changes_ui"] as? Bool { FeaturePreview.record(changesUI, in: &front) }
            var sections = "## Problem\n\n\(problem)\n\n## Scope\n\n\(scope)\n"
            if !existing.isEmpty { sections += "\n## Existing behaviour\n\n\(existing)\n" }
            body = body.replacingOccurrences(of: "## Problem\n\n## Scope\n", with: sections)
        }
    }

    private func createIntakeRequirements(_ object: [String: Any], source intake: String?, in slug: String) {
        for r in object["requirements"] as? [[String: Any]] ?? [] {
            let criteria = (r["acceptance_criteria"] as? [String] ?? []).map { "- [ ] \($0)" }.joined(separator: "\n")
            store.create(.requirement, in: slug, FeatureObjectDraft(
                title: r["title"] as? String ?? "Requirement",
                fields: [("req_type", .string(r["req_type"] as? String ?? "functional")), ("depends_on", .list([])),
                         ("decisions", .list([])), ("sources", .list(intake.map { [.string($0)] } ?? [])), ("issues", .list([]))],
                body: "## Statement\n\n\(r["statement"] as? String ?? "")\n\n## Acceptance Criteria\n\n\(criteria)\n",
                provenance: "Extracted from the feature intake"))
        }
    }

    private func askIntakeQuestions(_ object: [String: Any], in slug: String) {
        let asked = (object["questions"] as? [[String: Any]] ?? []).prefix(Self.intakeQuestionLimit)
            .compactMap { makeQuestion($0, in: slug, provenance: "Generated by AI (feature intake)") }
        // The AI's estimate of the questions needed in all; never below the ones just asked.
        let left = max(object["questions_left"] as? Int ?? 0, asked.count)
        store.updateFeature(slug) { front, _ in front.set("questions_left", String(left)) }
    }

    private func intakeIssueBody(_ object: [String: Any], of feature: Feature) -> String {
        let problem = object["problem"] as? String ?? ""
        let scope = object["scope"] as? String ?? ""
        var body = "\(object["idea"] as? String ?? "")\n\n### Problem\n\n\(problem)\n\n### Scope\n\n\(scope)\n"
        let requirements = feature.list(.requirement)
        if !requirements.isEmpty { body += "\n### Initial requirements\n\n" + requirements.map { "- \($0.id) \($0.title)" }.joined(separator: "\n") + "\n" }
        let questions = feature.list(.question)
        if !questions.isEmpty { body += "\n### Open questions\n\n" + questions.map { "- [ ] \($0.id) \($0.title)" }.joined(separator: "\n") + "\n" }
        body += "\n_Specification: `\(store.relativePath(feature.folder))/`_"
        return body
    }

    /// How many questions the intake may ask at once.
    static let intakeQuestionLimit = 6

    /// The intake's questions: what discovery asks, in one round of up to `intakeQuestionLimit`.
    private static let intakeQuestionRule = """
    Questions: only what the request does not settle and the project cannot answer — never what the user \
    already wrote, never implementation details (formats, schemas, file layouts, naming, internal APIs), \
    never edge cases the review covers; the fewest needed, at most \(intakeQuestionLimit), independent of \
    each other, the most important first. Each question: 2–4 concrete options (labelled A, B, C…) with short \
    pros and cons unless it is open-ended (then no options); `recommended`: the option you would choose for \
    this feature and project (its label, or the answer itself when open-ended) and `recommended_why` in one \
    line; `blocking` true when requirements cannot be written without the answer; `dimension`: the \
    understanding dimension it clarifies most. `questions_left`: your honest estimate of how many questions \
    are needed in all before a first implementation-ready specification, including these. `understanding`: \
    rate every dimension (known / partial / unknown / n/a) with a short note as a summary for the user; a \
    dimension that does not apply to this feature is n/a, and a partial or unknown one is not by itself a \
    reason to ask.
    """

    /// Create an issue with a label, or without it when the repository has no such label.
    static func createIssue(_ client: GitHubClient, title: String, body: String, label: String) async -> String? {
        if let url = try? await client.createIssue(title: title, body: body, labels: [label]) { return url }
        return try? await client.createIssue(title: title, body: body)
    }
}
