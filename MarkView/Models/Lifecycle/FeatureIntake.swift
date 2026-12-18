import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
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

    // MARK: New Feature

    /// A single overview with no generated requirements or question rounds. It remains a normal
    /// feature folder so discussion and the implementation handoff use the existing lifecycle.
    func newQuickFeature(from dump: String, attachments: [URL], linkedIssue: Int? = nil) async -> IntakeOutcome? {
        guard store.root != nil else { return nil }
        let prompt = """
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
        let schema: [String: Any] = ["type": "object", "properties": [
            "title": ["type": "string"], "idea": ["type": "string"], "problem": ["type": "string"],
            "scope": ["type": "string"], "analysis": ["type": "string"],
            "assumptions": ["type": "array", "items": ["type": "string"]],
            "acceptance_criteria": ["type": "array", "items": ["type": "string"]],
            "changes_ui": ["type": "boolean"]
        ], "required": ["title", "idea", "problem", "scope", "analysis", "assumptions", "acceptance_criteria", "changes_ui"]]
        guard let object = await structured("intake:quick-feature", prompt: prompt, schema: schema, effort: "medium"),
              let slug = store.createFeature(title: object["title"] as? String ?? "Quick feature",
                                             idea: object["idea"] as? String ?? dump) else { return nil }
        let problem = object["problem"] as? String ?? ""
        let scope = object["scope"] as? String ?? ""
        let analysis = object["analysis"] as? String ?? ""
        let criteria = (object["acceptance_criteria"] as? [String] ?? []).map { "- [ ] \($0)" }.joined(separator: "\n")
        let assumptions = (object["assumptions"] as? [String] ?? []).map { "- \($0)" }.joined(separator: "\n")
        // An answer without the field is taken as a UI change: the feature then stays a draft until its preview opens.
        let changesUI = object["changes_ui"] as? Bool ?? true
        store.updateFeature(slug) { front, body in
            front.set("provenance", "Created from the quick feature intake")
            front.set("intake", "quick")
            front.set("questions_left", "0")
            FeaturePreview.record(changesUI, in: &front)
            body = "# \(object["title"] as? String ?? "Quick feature")\n\n## Idea\n\n\(object["idea"] as? String ?? dump)\n\n## Problem\n\n\(problem)\n\n## Scope\n\n\(scope)\n\n## Analysis\n\n\(analysis)\n"
            if !assumptions.isEmpty { body += "\n## Assumptions\n\nMade by the AI where the request left a choice open; correct them in the discussion.\n\n\(assumptions)\n" }
            body += "\n## Acceptance Criteria\n\n\(criteria)\n"
        }
        store.lifecycle.assignQuickFeatureProcess(slug)
        // A UI change comes with its first preview (DEC-001): an attached HTML file, else one generated from the specification.
        var note: String?
        if changesUI {
            let supplied = attachments.contains { FeaturePreview.isPage($0) }
            note = supplied ? await importPreview(slug, from: attachments) : await generatePreview(slug)
        }
        // A board has no Ready of its own in every flow; where it has none the quick feature stays at the entry of the flow.
        // A UI feature whose preview is missing or does not open is refused here and stays an editable draft.
        if store.lifecycle.workflow.feature.isKnown("ready") {
            let moved = store.moveFeature(slug, to: "ready", by: .system("Quick feature"), surface: false)
            if case .rejected = moved { note = "The feature stays a draft. " + (note ?? moved.explanation) }
        }
        _ = await ingest(.text(title: "Original request", text: dump, kind: "intake"), into: slug)
        await ingestFiles(attachments, into: slug)
        var issueRef = linkedIssue.map { "#\($0)" }
        if let linkedIssue {
            store.updateFeature(slug) { front, _ in front.set("issue", "#\(linkedIssue)") }
        } else if let client = gitHubClient(), let feature = store.feature(slug) {
            let body = "\(dump)\n\n_Specification: `\(store.relativePath(feature.overviewURL))`_"
            if let url = await Self.createIssue(client, title: "Feature: \(feature.title)", body: body, label: "enhancement"),
               let number = url.split(separator: "/").last {
                issueRef = "#\(number)"
                store.updateFeature(slug) { front, _ in front.set("issue", "#\(number)") }
            }
        }
        // Shown in the feature panel once the window opens the feature.
        if let note { store.lastError = note }
        return IntakeOutcome(file: store.feature(slug)?.overviewURL, feature: slug, issue: issueRef, note: note)
    }

    /// Build a feature from everything the user wrote: overview, understanding, first
    /// requirements and questions, the material as a source; then its GitHub issue.
    /// `linkedIssue`: the feature starts from an existing GitHub issue (no new issue is filed).
    func newFeature(from dump: String, attachments: [URL], linkedIssue: Int? = nil) async -> IntakeOutcome? {
        guard store.root != nil else { return nil }
        let attachmentNames = attachments.map(\.lastPathComponent).joined(separator: ", ")
        let prompt = projectDiscovery ? """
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
        let requirement: [String: Any] = ["type": "object",
            "properties": ["title": ["type": "string"], "statement": ["type": "string"],
                           "req_type": ["type": "string", "enum": FeatureVocabulary.requirementTypes],
                           "acceptance_criteria": ["type": "array", "items": ["type": "string"]]],
            "required": ["title", "statement", "req_type", "acceptance_criteria"]]
        let fact: [String: Any] = ["type": "object",
            "properties": ["text": ["type": "string"], "path": ["type": "string"]],
            "required": ["text", "path"]]
        let schema: [String: Any] = ["type": "object",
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
        guard let object = await structured("intake:feature", prompt: prompt, schema: schema, effort: "medium"),
              let slug = store.createFeature(title: object["title"] as? String ?? "New feature", idea: object["idea"] as? String ?? dump)
        else { return nil }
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
        let assessment = object["understanding"] as? [[String: Any]] ?? []
        let states = assessment.reduce(into: [String: String]()) {
            if let d = $1["dimension"] as? String, let s = $1["state"] as? String { $0[d] = s }
        }
        store.setUnderstanding(slug, states)
        let notes = assessment.compactMap { item -> (String, YAMLValue)? in
            guard let d = item["dimension"] as? String, let n = item["note"] as? String, !n.isEmpty else { return nil }
            return (d, .string(n))
        }
        if !notes.isEmpty { store.updateFeature(slug) { front, _ in front["understanding_notes"] = .map(notes) } }
        // The raw material stays as the feature's first source.
        let intake = await ingest(.text(title: "Original request", text: dump, kind: "intake"), into: slug)
        for r in object["requirements"] as? [[String: Any]] ?? [] {
            let criteria = (r["acceptance_criteria"] as? [String] ?? []).map { "- [ ] \($0)" }.joined(separator: "\n")
            store.create(.requirement, in: slug, title: r["title"] as? String ?? "Requirement",
                         fields: [("req_type", .string(r["req_type"] as? String ?? "functional")), ("depends_on", .list([])),
                                  ("decisions", .list([])), ("sources", .list(intake.map { [.string($0)] } ?? [])), ("issues", .list([]))],
                         body: "## Statement\n\n\(r["statement"] as? String ?? "")\n\n## Acceptance Criteria\n\n\(criteria)\n",
                         provenance: "Extracted from the feature intake")
        }
        let asked = (object["questions"] as? [[String: Any]] ?? []).prefix(Self.intakeQuestionLimit)
            .compactMap { makeQuestion($0, in: slug, provenance: "Generated by AI (feature intake)") }
        // The AI's estimate of the questions needed in all; never below the ones just asked.
        let left = max(object["questions_left"] as? Int ?? 0, asked.count)
        store.updateFeature(slug) { front, _ in front.set("questions_left", String(left)) }
        await ingestFiles(attachments, into: slug)
        // Its GitHub issue: the one it came from, or a new one when the integration is on.
        var issueRef: String?
        if let linkedIssue {
            issueRef = "#\(linkedIssue)"
            store.updateFeature(slug) { front, _ in front.set("issue", "#\(linkedIssue)") }
        } else if let client = gitHubClient(), let feature = store.feature(slug) {
            var body = "\(object["idea"] as? String ?? "")\n\n### Problem\n\n\(problem)\n\n### Scope\n\n\(scope)\n"
            let requirements = feature.list(.requirement)
            if !requirements.isEmpty { body += "\n### Initial requirements\n\n" + requirements.map { "- \($0.id) \($0.title)" }.joined(separator: "\n") + "\n" }
            let questions = feature.list(.question)
            if !questions.isEmpty { body += "\n### Open questions\n\n" + questions.map { "- [ ] \($0.id) \($0.title)" }.joined(separator: "\n") + "\n" }
            body += "\n_Specification: `\(store.relativePath(feature.folder))/`_"
            if let url = await Self.createIssue(client, title: "Feature: \(feature.title)", body: body, label: "enhancement"),
               let number = url.split(separator: "/").last {
                issueRef = "#\(number)"
                store.updateFeature(slug) { front, _ in front.set("issue", "#\(number)") }
            }
        }
        return IntakeOutcome(file: store.feature(slug)?.overviewURL, feature: slug, issue: issueRef)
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
    private static func createIssue(_ client: GitHubClient, title: String, body: String, label: String) async -> String? {
        if let url = try? await client.createIssue(title: title, body: body, labels: [label]) { return url }
        return try? await client.createIssue(title: title, body: body)
    }

    // MARK: New Bug

    /// A bug report from the user's description: reproduction, expected and actual behaviour,
    /// severity and the code it likely lives in; written to docs/bugs/ and filed on GitHub.
    /// `linkedIssue`: the bug is already on GitHub — the report links it (and, with
    /// `commentOnIssue`, adds the analysis there as a comment) instead of filing a new issue.
    func newBug(from dump: String, attachments: [URL], linkedIssue: Int? = nil, commentOnIssue: Bool = false) async -> IntakeOutcome? {
        guard let root = store.root else { return nil }
        let folder = root.appendingPathComponent("docs/bugs", isDirectory: true)
        let id = Self.nextNumbered("BUG", in: folder)
        // Attachments next to the report, referenced from it.
        var assets: [String] = []
        for url in attachments {
            let target = folder.appendingPathComponent("assets/\(id)-\(url.lastPathComponent)")
            try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? FileManager.default.copyItem(at: url, to: target)) != nil { assets.append("assets/\(target.lastPathComponent)") }
        }
        var attachmentText = ""
        for url in attachments { attachmentText += "\n--- \(url.lastPathComponent) ---\n" + (await Self.readableText(of: url)).prefix(20_000) }
        let prompt = """
        ## Bug description from the user

        \(dump.prefix(30_000))
        \(attachmentText.isEmpty ? "" : "\n## Attachments\n\(attachmentText)")
        \(assets.isEmpty ? "" : "\nAttached files (look at images): " + assets.map { "docs/bugs/" + $0 }.joined(separator: ", "))

        Task: write a precise bug report. Search the project's code and documentation (read-only) for where \
        this behaviour most likely comes from and name the files with the reason. Give a short title, a summary, \
        steps to reproduce, expected and actual behaviour, severity (critical = data loss / security / outage; \
        high = main flow broken; medium; low), environment details if known, likely causes, and what information \
        is still missing to reproduce it or to locate the cause. \(Self.bugQuestionRule(limit: 3))
        """
        guard let object = await structured("intake:bug", prompt: prompt, schema: Self.bugSchema(title: true)) else { return nil }
        let title = object["title"] as? String ?? "Bug"
        var sections = Self.bugReportSections(object)
        if !assets.isEmpty { sections.append(("Attachments", assets.map { "![\($0)](\($0))" }.joined(separator: "\n"))) }
        sections.append(("Original description", dump))
        let report = Self.joinBugSections(sections)
        // The report is written first; GitHub comes after, so a failed write leaves no orphan issue.
        let fileName = "\(id)-\(featureSlug(title).prefix(50)).md"
        let file = folder.appendingPathComponent(fileName)
        var front = FrontMatter()
        front.set("type", "bug")
        front.set("id", id)
        front.set("title", title)
        front.set("status", store.bugStatus(role: .notStarted) ?? "open")
        front.set("severity", object["severity"] as? String ?? "medium")
        front.set("issue", linkedIssue.map { "#\($0)" })
        front.set("reporter", store.defaultOwner)
        front.set("created", FeatureStore.today)
        front.set("provenance", linkedIssue.map { "Analyzed from GitHub issue #\($0)" } ?? "Created from the bug intake")
        let questions = Self.newBugQuestions(object, after: [], limit: 3)
        if !questions.isEmpty { front["questions"] = .list(questions.map(\.yaml)) }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try front.writeFile(body: "# \(title)\n\n" + report, to: file)
        } catch {
            self.error = "Could not write the bug report: \(error.localizedDescription)"
            return nil
        }
        var issueRef = linkedIssue.map { "#\($0)" }
        if let client = gitHubClient() {
            let issueBody = report.replacingOccurrences(of: "](assets/", with: "](docs/bugs/assets/")
                + "\n\n_Report: `docs/bugs/\(fileName)`_"
            if let linkedIssue {
                if commentOnIssue {
                    do { try await client.commentIssue(linkedIssue, body: "### Analysis\n\n" + issueBody) }
                    catch { self.error = "The report is written, but commenting on #\(linkedIssue) failed: \(error.localizedDescription)" }
                }
            } else if let url = await Self.createIssue(client, title: title, body: issueBody, label: "bug"),
                      let number = url.split(separator: "/").last {
                issueRef = "#\(number)"
                front.set("issue", "#\(number)")
                do {
                    try front.writeFile(body: "# \(title)\n\n" + report, to: file)
                } catch {
                    self.error = "GitHub issue #\(number) was created, but saving the link into the bug report failed: \(error.localizedDescription)"
                }
            }
        }
        store.reloadSync()
        return IntakeOutcome(file: file, feature: nil, issue: issueRef)
    }

    // MARK: Bug investigation

    /// Answered or skipped questions after which a bug asks nothing more.
    static let bugQuestionLimit = 8

    /// Copy follow-up files beside the report before the AI sees them. The report links are
    /// durable; clipboard cache files and the original file locations need not survive.
    private func saveBugAttachments(_ urls: [URL], for report: URL) async -> [String]? {
        guard !urls.isEmpty else { return [] }
        guard let root = store.root, let bug = store.bug(at: report) else { return nil }
        let folder = root.appendingPathComponent("docs/bugs/assets", isDirectory: true)
        do {
            let names = try await Task.detached(priority: .userInitiated) { () -> [String] in
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                return try urls.map { source in
                    guard source.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
                    let name = "\(bug.key)-\(UUID().uuidString.prefix(8))-\(source.lastPathComponent)"
                    try FileManager.default.copyItem(at: source, to: folder.appendingPathComponent(name))
                    return name
                }
            }.value
            let lines = names.map { name -> String in
                let path = "assets/\(name)"
                let escaped = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
                return "- [\(name)](\(escaped))"
            }
            guard store.updateBug(report, { _, body in
                var sections = Self.bugSections(body)
                let entry = lines.joined(separator: "\n")
                if let index = sections.firstIndex(where: { $0.heading == "Attachments" }) {
                    sections[index].text += "\n" + entry
                } else {
                    let at = sections.firstIndex { $0.heading == "Original description" } ?? sections.count
                    sections.insert(("Attachments", entry), at: at)
                }
                body = Self.joinBugSections(sections)
            }) else { return nil }
            return names
        } catch {
            self.error = "Could not attach the file: \(error.localizedDescription)"
            return nil
        }
    }

    /// Persist both sides of the conversation in the report, which survives reopening.
    private func appendBugDiscussion(_ url: URL, speaker: String, message: String, ready: Bool? = nil) {
        store.updateBug(url) { front, body in
            if let ready { front.set("ready_to_fix", ready ? "true" : nil) }
            var sections = Self.bugSections(body)
            BugReportLayout.appendDiscussion(&sections, speaker: speaker, date: FeatureStore.today, message: message)
            body = Self.joinBugSections(sections)
        }
    }

    /// Whether the assistant is answering in the bug's discussion or investigating it: the report is still changing, so the bug is not
    /// handed off until that ends (BUG-141).
    func isWorkingOnBug(_ key: String) -> Bool {
        ["discuss:bug:", "bug:", "validity:bug:"].contains { isRunning($0 + key) }
    }

    /// The name the user's entries in a bug discussion carry.
    private var discussionSpeaker: String { store.defaultOwner.isEmpty ? "User" : store.defaultOwner }

    /// A discussion message: saved in the report, then the assistant takes its turn (BUG-141). The report is neither checked against
    /// main nor rewritten here; that is Investigate's work.
    func discussBug(_ url: URL, message: String, attachments: [URL] = []) async {
        let message = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty || !attachments.isEmpty, let bug = BugReport.load(url) else { return }
        await whilePreparing("discuss:bug:" + bug.key) {
            guard let names = await saveBugAttachments(attachments, for: url) else { return }
            let recorded = message.isEmpty ? "Attached: " + names.joined(separator: ", ") : message
            appendBugDiscussion(url, speaker: discussionSpeaker, message: recorded, ready: false)
            await replyInBugDiscussion(url, latest: recorded)
        }
    }

    /// An answer to one of the bug's questions; an empty answer means the user does not know. The question is marked answered or
    /// skipped, the answer is kept in the report's Clarifications (binding for the fix, HandoffPrompt.bugRecords) and is the user's
    /// entry in the discussion, and then the assistant takes its turn as for a message (BUG-141).
    func answerBug(_ url: URL, question id: String, answer: String, attachments: [URL] = []) async {
        guard let bug = BugReport.load(url) else { return }
        await whilePreparing("discuss:bug:" + bug.key) {
            guard let names = await saveBugAttachments(attachments, for: url) else { return }
            let recorded = answer + (names.isEmpty ? "" : "\nAttachments: " + names.joined(separator: ", "))
            let known = !recorded.isEmpty
            var entry = ""
            store.updateBug(url) { front, body in
                var questions = (front["questions"]?.list ?? []).compactMap(BugQuestion.init)
                guard let index = questions.firstIndex(where: { $0.id == id }) else { return }
                questions[index].status = known ? "answered" : "skipped"
                questions[index].answer = known ? recorded : "The user does not know."
                front["questions"] = .list(questions.map(\.yaml))
                front.set("ready_to_fix", nil)
                entry = "**\(id)** \(questions[index].text)\n→ \(questions[index].answer)"
                var sections = Self.bugSections(body)
                if let clarifications = sections.firstIndex(where: { $0.heading == "Clarifications" }) {
                    sections[clarifications].text += "\n\n" + entry
                } else {
                    let at = sections.firstIndex { $0.heading == "Original description" } ?? sections.count
                    sections.insert(("Clarifications", entry), at: at)
                }
                BugReportLayout.appendDiscussion(&sections, speaker: discussionSpeaker, date: FeatureStore.today, message: entry)
                body = Self.joinBugSections(sections)
            }
            guard !entry.isEmpty else { return }
            await replyInBugDiscussion(url, latest: entry)
        }
    }

    /// The assistant's turn in the conversation that agrees on a bug before it is handed off (BUG-141), once the user's entry `latest`
    /// is saved in the report. One call answers `latest`, restates the report's Agreed section, settles the open questions `latest`
    /// answers, asks the next ones and may propose the hand-off, which the user confirms. The limits on questions and the readiness
    /// rule are applied here, whatever the answer says.
    private func replyInBugDiscussion(_ url: URL, latest: String) async {
        guard let bug = BugReport.load(url), let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let open = bug.openQuestions, answered = bug.answeredQuestions
        let limit = max(0, min(3, Self.bugQuestionLimit - answered.count))
        func listed(_ items: [BugQuestion], answers: Bool) -> String {
            items.map { "- \($0.id): \($0.text)" + (answers ? " → \($0.answer)" : "") }.joined(separator: "\n")
        }
        let ask = limit == 0 ? "ask none ([])." : "what the user still has to tell or decide for the fix, at most \(limit), the most "
            + "important first, none when nothing that matters is open. Give 2–4 short options when the answer is a choice, none for "
            + "a free-text answer. Do not repeat them in `reply`: they are added under it."
        let prompt = """
        ## Bug report `\(store.relativePath(url))` (status: \(bug.status))

        \(FrontMatter.split(text).1.prefix(40_000))

        ## Open questions (asked, not answered yet)

        \(open.isEmpty ? "None." : listed(open, answers: false))
        \(answered.isEmpty ? "" : "\n## Answered questions\n\n" + listed(answered, answers: true) + "\n")
        ## The user's latest entry in the discussion

        \(latest.prefix(8_000))

        Task: you and the user are agreeing on this bug before it is handed to development; the report's Discussion is the \
        conversation so far. Take your turn:
        - Answer the user's latest entry first: each question it asks and each correction or decision it makes. Read the \
        project's code, documentation and attached images (read-only) only where the entry needs it.
        - Move the conversation on: do not repeat what the report or your earlier replies already say, and do not verify the \
        report again.
        - `agreed`: everything agreed so far for the fix (scope, expected behaviour, limits, decisions), one line each, in \
        English. It replaces the report's Agreed section, so keep the earlier points unless the user changed them.
        - `settled`: the ids of open questions the latest entry answers.
        - `questions`: \(ask)
        - `ready_to_fix`: true only when nothing that matters for the fix is open; then say in `reply` that the bug can be \
        handed to development once the user confirms. Never change the bug's status yourself.
        Write `reply` (concise Markdown) and the questions in the language of the user's latest entry.
        """
        let schema: [String: Any] = ["type": "object", "properties": [
            "reply": ["type": "string"],
            "agreed": ["type": "array", "items": ["type": "string"]],
            "settled": ["type": "array", "items": ["type": "string"]],
            "questions": Self.bugQuestionsSchema,
            "ready_to_fix": ["type": "boolean"],
        ], "required": ["reply", "agreed", "settled", "questions", "ready_to_fix"]]
        guard let object = await structured("discuss:bug:" + bug.key, prompt: prompt, schema: schema) else { return }
        store.updateBug(url) { front, body in
            var questions = (front["questions"]?.list ?? []).compactMap(BugQuestion.init)
            let settled = Set(object["settled"] as? [String] ?? [])
            for index in questions.indices where questions[index].status == "open" && settled.contains(questions[index].id) {
                questions[index].status = "answered"
                questions[index].answer = "Settled in the discussion."
            }
            let stillOpen = questions.filter { $0.status == "open" }.count
            let asked = Self.newBugQuestions(object, after: questions,
                                             limit: max(0, min(3 - stillOpen, Self.bugQuestionLimit - questions.count)))
            questions += asked
            front["questions"] = questions.isEmpty ? nil : .list(questions.map(\.yaml))
            // Ready only with nothing left to ask, whatever the answer claims.
            let ready = object["ready_to_fix"] as? Bool == true && !questions.contains { $0.status == "open" }
            front.set("ready_to_fix", ready ? "true" : nil)
            var sections = Self.bugSections(body)
            BugReportLayout.setAgreed(&sections, points: object["agreed"] as? [String] ?? [])
            var reply = (object["reply"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !asked.isEmpty { reply += "\n\n**Questions:**\n" + asked.map { "- \($0.id) \($0.text)" }.joined(separator: "\n") }
            BugReportLayout.appendDiscussion(&sections, speaker: "AI", date: FeatureStore.today, message: BugValidity.flatten(reply))
            body = Self.joinBugSections(sections)
        }
    }

    /// Investigate a bug again with everything answered and agreed so far. Before the assistant reads anything for this, the report
    /// is checked against main: a problem that is already fixed there closes the report and the investigation ends (BugValidity);
    /// otherwise the analysis starts and is told the outcome. The whole run counts as investigating from its first git command.
    func investigateBug(_ url: URL) async {
        guard let bug = BugReport.load(url) else { return }
        await whilePreparing("bug:" + bug.key) {
            await BugValidity.Entry.investigate(gate: validityGate(for: url)) { passed in
                await self.analyzeBug(url, validity: passed)
            }
        }
    }

    /// The analysis itself: the report's own sections are rewritten, questions the clarifications settle are closed, and the next ones
    /// are asked. A hand-written report keeps its text as the original description.
    func analyzeBug(_ url: URL, validity: BugValidity.Passed) async {
        guard let bug = BugReport.load(url), let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let body = FrontMatter.split(text).1
        let open = bug.openQuestions
        let allowed = max(0, min(3 - open.count, Self.bugQuestionLimit - bug.answeredQuestions.count - open.count))
        let prompt = """
        ## Bug report `\(store.relativePath(url))`

        \(body.prefix(40_000))
        \(open.isEmpty ? "" : "\n## Questions already asked and still open (do not ask them again)\n\n" + open.map { "- \($0.id): \($0.text)" }.joined(separator: "\n"))

        ## Validity check

        \(validity.note)

        Task: investigate this bug again, taking the clarifications, the discussion and the agreed points into account. Read the \
        project's code, documentation and attached images (read-only) where it helps. Rewrite the report: summary, steps to reproduce, expected and \
        actual behaviour, severity (critical = data loss / security / outage; high = main flow broken; medium; \
        low), environment, the suspected code (files with the reason), likely causes, and what information is \
        still missing to reproduce it or to locate the cause. In `settled`, list the ids of open questions the \
        report already answers. \(Self.bugQuestionRule(limit: allowed))
        """
        var schema = Self.bugSchema(title: false)
        if var properties = schema["properties"] as? [String: Any], var required = schema["required"] as? [String] {
            properties["settled"] = ["type": "array", "items": ["type": "string"]]
            required.append("settled")
            schema["properties"] = properties
            schema["required"] = required
        }
        guard let object = await structured("bug:" + bug.key, prompt: prompt, schema: schema) else { return }
        store.updateBug(url) { front, body in
            body = BugReportLayout.rewritten(body, generated: Self.bugReportSections(object), fallbackTitle: bug.title)
            // Front matter of a hand-written report.
            if front.string("type").isEmpty { front.set("type", "bug") }
            if front.string("id").isEmpty { front.set("id", bug.key) }
            if front.string("title").isEmpty { front.set("title", bug.title) }
            if front.string("status").isEmpty { front.set("status", "open") }
            if let severity = object["severity"] as? String { front.set("severity", severity) }
            var questions = (front["questions"]?.list ?? []).compactMap(BugQuestion.init)
            let settled = Set(object["settled"] as? [String] ?? [])
            for index in questions.indices where questions[index].status == "open" && settled.contains(questions[index].id) {
                questions[index].status = "answered"
                questions[index].answer = "Settled by the clarifications."
            }
            questions += Self.newBugQuestions(object, after: questions, limit: allowed)
            front["questions"] = questions.isEmpty ? nil : .list(questions.map(\.yaml))
        }
        // The investigation produced its result: the event investigation-finished (REQ-004 of the feature
        // assistants-confirm-delivery-with-evidence-and-propose-workflow). Each run is its own event.
        store.lifecycle.fire(.investigationFinished, .bug, bug.key, cause: ISO8601DateFormatter().string(from: Date()))
    }

    private static func bugQuestionRule(limit: Int) -> String {
        "Write the report itself (every field except `questions`) in English, whatever language the " +
        "description and the answers are in; the questions, their why and their options are in the conversation language. " +
        (limit == 0 ? "Ask no questions (`questions`: [])." : """
        In `questions`, ask the user at most \(limit) question(s) — only for information the user can give (what \
        they saw, did or use) that is still missing and matters for reproducing the bug or locating its cause; \
        none when the report is enough to start fixing. Give 2–4 short options when the answer is a choice, none \
        for a free-text answer.
        """)
    }

    /// The questions a bug answer asks the user: text, why, and options for a choice.
    private static let bugQuestionsSchema: [String: Any] = ["type": "array", "items": ["type": "object",
        "properties": ["text": ["type": "string"], "why": ["type": "string"],
                       "options": ["type": "array", "items": ["type": "object",
                           "properties": ["label": ["type": "string"], "text": ["type": "string"]],
                           "required": ["label", "text"]]]],
        "required": ["text", "why", "options"]]]

    private static func bugSchema(title: Bool) -> [String: Any] {
        var properties: [String: Any] = [
            "summary": ["type": "string"],
            "steps": ["type": "array", "items": ["type": "string"]],
            "expected": ["type": "string"], "actual": ["type": "string"],
            "severity": ["type": "string", "enum": ["critical", "high", "medium", "low"]],
            "environment": ["type": "string"],
            "suspected": ["type": "array", "items": ["type": "object",
                "properties": ["path": ["type": "string"], "reason": ["type": "string"]], "required": ["path", "reason"]]],
            "causes": ["type": "array", "items": ["type": "string"]],
            "missing": ["type": "array", "items": ["type": "string"]],
            "questions": bugQuestionsSchema,
        ]
        var required = ["summary", "steps", "expected", "actual", "severity", "environment", "suspected", "causes", "missing", "questions"]
        if title {
            properties["title"] = ["type": "string"]
            required.insert("title", at: 0)
        }
        return ["type": "object", "properties": properties, "required": required]
    }

    /// The sections the AI writes, from its answer.
    private static func bugReportSections(_ object: [String: Any]) -> [(heading: String, text: String)] {
        func list(_ key: String, numbered: Bool = false) -> String {
            (object[key] as? [String] ?? []).enumerated().map { numbered ? "\($0.offset + 1). \($0.element)" : "- \($0.element)" }.joined(separator: "\n")
        }
        let suspected = (object["suspected"] as? [[String: Any]] ?? []).map { "- `\($0["path"] as? String ?? "")` — \($0["reason"] as? String ?? "")" }
        let environment = object["environment"] as? String ?? ""
        var sections: [(heading: String, text: String)] = [
            ("Summary", object["summary"] as? String ?? ""),
            ("Steps to reproduce", list("steps", numbered: true)),
            ("Expected", object["expected"] as? String ?? ""),
            ("Actual", object["actual"] as? String ?? ""),
            ("Environment", environment.isEmpty ? "Unknown" : environment),
            ("Suspected code", suspected.isEmpty ? "Not located." : suspected.joined(separator: "\n")),
            ("Likely causes", list("causes")),
        ]
        let missing = list("missing")
        if !missing.isEmpty { sections.append(("Missing information", missing)) }
        return sections
    }

    /// New questions from the AI's answer, numbered after the existing ones.
    private static func newBugQuestions(_ object: [String: Any], after existing: [BugQuestion], limit: Int) -> [BugQuestion] {
        var next = (existing.compactMap { Int($0.id.dropFirst(3)) }.max() ?? 0) + 1
        return (object["questions"] as? [[String: Any]] ?? []).prefix(limit).compactMap { q in
            let text = (q["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            defer { next += 1 }
            return BugQuestion(id: "BQ-\(next)", text: text, why: q["why"] as? String ?? "",
                               options: (q["options"] as? [[String: Any]] ?? []).map {
                                   BugQuestion.Option(label: $0["label"] as? String ?? "", text: $0["text"] as? String ?? "")
                               })
        }
    }

    /// A report's "## " sections in order; the text before the first one has the heading "" (BugReportLayout).
    nonisolated static func bugSections(_ body: String) -> [(heading: String, text: String)] {
        BugReportLayout.sections(body)
    }

    static func joinBugSections(_ sections: [(heading: String, text: String)]) -> String {
        BugReportLayout.join(sections)
    }

    /// Next "BUG-003" in a folder of such files.
    static func nextNumbered(_ prefix: String, in folder: URL) -> String {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let numbers = names.compactMap { name -> Int? in
            guard name.hasPrefix(prefix + "-") else { return nil }
            return Int(name.dropFirst(prefix.count + 1).prefix { $0.isNumber })
        }
        return String(format: "%@-%03d", prefix, (numbers.max() ?? 0) + 1)
    }
}
