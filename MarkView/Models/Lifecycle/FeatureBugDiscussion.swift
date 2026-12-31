import Foundation

/// A bug after its report exists: the discussion that agrees on it and the investigation.
extension FeatureAssistant {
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
            let names = try await Task.detached(priority: .userInitiated) {
                try Self.copyFollowUps(urls, key: bug.key, into: folder)
            }.value
            let entry = names.map { Self.attachmentLine($0) }.joined(separator: "\n")
            guard store.updateBug(report, { _, body in
                var sections = Self.bugSections(body)
                Self.append(entry, separator: "\n", to: "Attachments", in: &sections)
                body = Self.joinBugSections(sections)
            }) else { return nil }
            return names
        } catch {
            self.error = "Could not attach the file: \(error.localizedDescription)"
            return nil
        }
    }

    /// Copies each file into `folder` under a name of its own that starts with the bug's key, and returns those names.
    private nonisolated static func copyFollowUps(_ urls: [URL], key: String, into folder: URL) throws -> [String] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try urls.map { source in
            guard source.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
            let name = "\(key)-\(UUID().uuidString.prefix(8))-\(source.lastPathComponent)"
            try FileManager.default.copyItem(at: source, to: folder.appendingPathComponent(name))
            return name
        }
    }

    private static func attachmentLine(_ name: String) -> String {
        let path = "assets/\(name)"
        let escaped = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        return "- [\(name)](\(escaped))"
    }

    /// Adds `entry` at the end of the report's section `heading`, or makes the section before the original description.
    private static func append(_ entry: String, separator: String, to heading: String,
                               in sections: inout [(heading: String, text: String)]) {
        if let index = sections.firstIndex(where: { $0.heading == heading }) {
            sections[index].text += separator + entry
        } else {
            let at = sections.firstIndex { $0.heading == "Original description" } ?? sections.count
            sections.insert((heading, entry), at: at)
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
            let entry = recordBugAnswer(url, question: id, answer: recorded)
            guard !entry.isEmpty else { return }
            await replyInBugDiscussion(url, latest: entry)
        }
    }

    /// Marks a question answered or skipped and writes it into the report's Clarifications and discussion. Returns the entry,
    /// empty when the report has no such question.
    private func recordBugAnswer(_ url: URL, question id: String, answer recorded: String) -> String {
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
            Self.append(entry, separator: "\n\n", to: "Clarifications", in: &sections)
            BugReportLayout.appendDiscussion(&sections, speaker: discussionSpeaker, date: FeatureStore.today, message: entry)
            body = Self.joinBugSections(sections)
        }
        return entry
    }

    /// The assistant's turn in the conversation that agrees on a bug before it is handed off (BUG-141), once the user's entry `latest`
    /// is saved in the report. One call answers `latest`, restates the report's Agreed section, settles the open questions `latest`
    /// answers, asks the next ones and may propose the hand-off, which the user confirms. The limits on questions and the readiness
    /// rule are applied here, whatever the answer says.
    private func replyInBugDiscussion(_ url: URL, latest: String) async {
        guard let bug = BugReport.load(url), let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        guard let object = await structured("discuss:bug:" + bug.key, as: .discussBug, for: .bug(bug.key), prompt: bugReplyPrompt(bug, at: url, text: text, latest: latest),
                                            schema: Self.bugReplySchema) else { return }
        applyBugReply(object, to: url)
    }

    private func bugReplyPrompt(_ bug: BugReport, at url: URL, text: String, latest: String) -> String {
        let open = bug.openQuestions, answered = bug.answeredQuestions
        let limit = max(0, min(3, Self.bugQuestionLimit - answered.count))
        func listed(_ items: [BugQuestion], answers: Bool) -> String {
            items.map { "- \($0.id): \($0.text)" + (answers ? " → \($0.answer)" : "") }.joined(separator: "\n")
        }
        let ask = limit == 0 ? "ask none ([])." : "what the user still has to tell or decide for the fix, at most \(limit), the most "
            + "important first, none when nothing that matters is open. Give 2–4 short options when the answer is a choice, none for "
            + "a free-text answer. Do not repeat them in `reply`: they are added under it."
        return """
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
    }

    private static let bugReplySchema: [String: Any] = ["type": "object", "properties": [
        "reply": ["type": "string"],
        "agreed": ["type": "array", "items": ["type": "string"]],
        "settled": ["type": "array", "items": ["type": "string"]],
        "questions": FeatureAssistant.bugQuestionsSchema,
        "ready_to_fix": ["type": "boolean"],
    ], "required": ["reply", "agreed", "settled", "questions", "ready_to_fix"]]

    private func applyBugReply(_ object: [String: Any], to url: URL) {
        store.updateBug(url) { front, body in
            var questions = (front["questions"]?.list ?? []).compactMap(BugQuestion.init)
            Self.markSettled(&questions, by: object, answer: "Settled in the discussion.")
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

    /// Marks the open questions the answer lists as `settled` answered with `answer`.
    private static func markSettled(_ questions: inout [BugQuestion], by object: [String: Any], answer: String) {
        let settled = Set(object["settled"] as? [String] ?? [])
        for index in questions.indices where questions[index].status == "open" && settled.contains(questions[index].id) {
            questions[index].status = "answered"
            questions[index].answer = answer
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
        guard let object = await structured("bug:" + bug.key, as: .bugInvestigation, for: .bug(bug.key), prompt: prompt, schema: Self.investigationSchema) else { return }
        store.updateBug(url) { front, body in
            body = BugReportLayout.rewritten(body, generated: Self.bugReportSections(object), fallbackTitle: bug.title)
            Self.completeFrontMatter(&front, of: bug)
            if let severity = object["severity"] as? String { front.set("severity", severity) }
            var questions = (front["questions"]?.list ?? []).compactMap(BugQuestion.init)
            Self.markSettled(&questions, by: object, answer: "Settled by the clarifications.")
            questions += Self.newBugQuestions(object, after: questions, limit: allowed)
            front["questions"] = questions.isEmpty ? nil : .list(questions.map(\.yaml))
        }
        // The investigation produced its result: the event investigation-finished (REQ-004 of the feature
        // assistants-confirm-delivery-with-evidence-and-propose-workflow). Each run is its own event.
        store.lifecycle.fire(.investigationFinished, .bug, bug.key, cause: ISO8601DateFormatter().string(from: Date()))
    }

    /// The report schema of an investigation, which also says which open questions are settled.
    private static var investigationSchema: [String: Any] {
        var schema = bugSchema(title: false)
        if var properties = schema["properties"] as? [String: Any], var required = schema["required"] as? [String] {
            properties["settled"] = ["type": "array", "items": ["type": "string"]]
            required.append("settled")
            schema["properties"] = properties
            schema["required"] = required
        }
        return schema
    }

    /// Front matter of a hand-written report.
    private static func completeFrontMatter(_ front: inout FrontMatter, of bug: BugReport) {
        let defaults = [("type", "bug"), ("id", bug.key), ("title", bug.title), ("status", "open")]
        for (key, value) in defaults where front.string(key).isEmpty { front.set(key, value) }
    }
}
