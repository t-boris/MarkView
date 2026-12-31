import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// "New Bug": the report written from the user's description, and the parts the investigation writes with too.
extension FeatureAssistant {
    // MARK: New Bug

    /// A bug report from the user's description: reproduction, expected and actual behaviour,
    /// severity and the code it likely lives in; written to docs/bugs/ and filed on GitHub.
    /// `linkedIssue`: the bug is already on GitHub — the report links it (and, with
    /// `commentOnIssue`, adds the analysis there as a comment) instead of filing a new issue. `key` names the call: one of its own
    /// when several are made side by side.
    func newBug(from dump: String, attachments: [URL], linkedIssue: Int? = nil, commentOnIssue: Bool = false,
                key: String = "intake:bug", onStep: (IntakeStep) -> Void = { _ in }) async -> IntakeOutcome? {
        guard let root = store.root else { return nil }
        let folder = root.appendingPathComponent("docs/bugs", isDirectory: true)
        // The report is written minutes from now: the number is held so that no other report takes it meanwhile.
        let id = store.takeBugID(in: folder)
        defer { store.releaseBugID(id) }
        // Attachments next to the report, referenced from it.
        let assets = Self.copyAssets(attachments, of: id, into: folder)
        var attachmentText = ""
        for url in attachments { attachmentText += "\n--- \(url.lastPathComponent) ---\n" + (await Self.readableText(of: url)).prefix(20_000) }
        let prompt = Self.bugIntakePrompt(dump, attachmentText: attachmentText, assets: assets)
        // The number is this report's only once the report is written: the call is filed under it then.
        guard let made = await run(key, as: .intakeBug, for: nil, prompt: prompt, schema: Self.bugSchema(title: true)),
              let object = Self.answer(made) else {
            Self.removeAssets(assets, from: folder)
            return nil
        }
        let title = object["title"] as? String ?? "Bug"
        var sections = Self.bugReportSections(object)
        if !assets.isEmpty { sections.append(("Attachments", assets.map { "![\($0)](\($0))" }.joined(separator: "\n"))) }
        sections.append(("Original description", dump))
        // The report is written first; GitHub comes after, so a failed write leaves no orphan issue.
        var report = NewBugReport(file: folder.appendingPathComponent("\(id)-\(featureSlug(title).prefix(50)).md"), title: title,
                                  text: Self.joinBugSections(sections),
                                  front: newBugFrontMatter(object, id: id, title: title, linkedIssue: linkedIssue))
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try report.write()
        } catch {
            self.error = "Could not write the bug report: \(error.localizedDescription)"
            Self.removeAssets(assets, from: folder)
            return nil
        }
        file(made, under: .bug(id))
        if tellsGitHub(linkedIssue: linkedIssue, commentOnIssue: commentOnIssue) { onStep(.issue) }
        let issueRef = await publish(&report, linkedIssue: linkedIssue, commentOnIssue: commentOnIssue)
        store.reloadSync()
        return IntakeOutcome(file: report.file, feature: nil, issue: issueRef)
    }

    /// A report being written by the intake.
    private struct NewBugReport {
        let file: URL
        let title: String
        /// The sections under the title.
        let text: String
        var front: FrontMatter

        func write() throws {
            try front.writeFile(body: "# \(title)\n\n" + text, to: file)
        }
    }

    /// Copies the attachments into the reports' assets folder and returns their paths relative to the report. One that cannot
    /// be copied is not referenced by the report.
    private static func copyAssets(_ attachments: [URL], of id: String, into folder: URL) -> [String] {
        var assets: [String] = []
        for url in attachments {
            let target = folder.appendingPathComponent("assets/\(id)-\(url.lastPathComponent)")
            do {
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: url, to: target)
                assets.append("assets/\(target.lastPathComponent)")
            } catch {
                AppLog.store.error("A bug attachment could not be copied beside the report: error \((error as NSError).code)")
            }
        }
        return assets
    }

    /// The copies of a report that was not written: left there, they would take the place of the next report's own.
    private static func removeAssets(_ assets: [String], from folder: URL) {
        for asset in assets { try? FileManager.default.removeItem(at: folder.appendingPathComponent(asset)) }
    }

    private static func bugIntakePrompt(_ dump: String, attachmentText: String, assets: [String]) -> String {
        """
        ## Bug description from the user

        \(dump.prefix(30_000))
        \(attachmentText.isEmpty ? "" : "\n## Attachments\n\(attachmentText)")
        \(assets.isEmpty ? "" : "\nAttached files (look at images): " + assets.map { "docs/bugs/" + $0 }.joined(separator: ", "))

        Task: write a precise bug report. Search the project's code and documentation (read-only) for where \
        this behaviour most likely comes from and name the files with the reason. Give a short title, a summary, \
        steps to reproduce, expected and actual behaviour, severity (critical = data loss / security / outage; \
        high = main flow broken; medium; low), environment details if known, likely causes, and what information \
        is still missing to reproduce it or to locate the cause. \(bugQuestionRule(limit: 3))
        """
    }

    private func newBugFrontMatter(_ object: [String: Any], id: String, title: String, linkedIssue: Int?) -> FrontMatter {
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
        return front
    }

    /// Puts a written report on GitHub when the integration is on: a comment on the issue it came from, or a new issue whose
    /// number is saved back into the report. Returns the issue's reference.
    private func publish(_ report: inout NewBugReport, linkedIssue: Int?, commentOnIssue: Bool) async -> String? {
        let linked = linkedIssue.map { "#\($0)" }
        guard let client = gitHubClient() else { return linked }
        let issueBody = report.text.replacingOccurrences(of: "](assets/", with: "](docs/bugs/assets/")
            + "\n\n_Report: `docs/bugs/\(report.file.lastPathComponent)`_"
        if let linkedIssue {
            if commentOnIssue { await comment(on: linkedIssue, client: client, analysis: issueBody) }
            return linked
        }
        guard let url = await Self.createIssue(client, title: report.title, body: issueBody, label: "bug"),
              let number = url.split(separator: "/").last else { return nil }
        report.front.set("issue", "#\(number)")
        do {
            try report.write()
        } catch {
            self.error = "GitHub issue #\(number) was created, but saving the link into the bug report failed: \(error.localizedDescription)"
        }
        return "#\(number)"
    }

    private func comment(on issue: Int, client: GitHubClient, analysis: String) async {
        do {
            try await client.commentIssue(issue, body: "### Analysis\n\n" + analysis)
        } catch {
            self.error = "The report is written, but commenting on #\(issue) failed: \(error.localizedDescription)"
        }
    }

    static func bugQuestionRule(limit: Int) -> String {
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
    static let bugQuestionsSchema: [String: Any] = ["type": "array", "items": ["type": "object",
        "properties": ["text": ["type": "string"], "why": ["type": "string"],
                       "options": ["type": "array", "items": ["type": "object",
                           "properties": ["label": ["type": "string"], "text": ["type": "string"]],
                           "required": ["label", "text"]]]],
        "required": ["text", "why", "options"]]]

    static func bugSchema(title: Bool) -> [String: Any] {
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
    static func bugReportSections(_ object: [String: Any]) -> [(heading: String, text: String)] {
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
    static func newBugQuestions(_ object: [String: Any], after existing: [BugQuestion], limit: Int) -> [BugQuestion] {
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
    static func nextNumbered(_ prefix: String, in folder: URL, held: Set<String> = []) -> String {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []) + held
        let numbers = names.compactMap { name -> Int? in
            guard name.hasPrefix(prefix + "-") else { return nil }
            return Int(name.dropFirst(prefix.count + 1).prefix { $0.isNumber })
        }
        return String(format: "%@-%03d", prefix, (numbers.max() ?? 0) + 1)
    }
}
