import Foundation

/// Rendering a run into the document, and its sections, follow-ups and status (DEC-013, DEC-014).
extension ResearchDocument {
    // MARK: - Rendering

    /// What one run produced, ready to be written as a document or a follow-up section.
    struct Run {
        var question: String
        var answer: Answer
        /// Why the run is incomplete (cancelled, failed, timed out, no web search); nil when it finished.
        var incomplete: String?
        var targets: [String] = []
        /// Workspace-relative files the agent read.
        var filesRead: [String] = []
        var urlsFetched: [String] = []
        var webQueries: [String] = []
        var attachments: [String] = []
        /// "Web search: disabled for this repository." and similar notes for Sources.
        var notes: [String] = []
        /// No eligible project files: the Summary says so (DEC-016).
        var noProjectFiles = false
    }

    /// A new research document (front matter + body).
    static func newDocument(id: String, title: String, created: String, run: Run, pathExists: (String) -> Bool) -> String {
        var front = FrontMatter()
        front.set("type", "research")
        front.set("id", id)
        front.set("title", title)
        front.set("question", run.question)
        front.set("created", created)
        front.set("status", run.incomplete == nil ? "complete" : "incomplete")
        front.set("web_queries", list: run.webQueries)
        if !run.targets.isEmpty { front.set("targets", list: run.targets) }
        var body = "# \(title)\n\n"
        if let why = run.incomplete { body += "\(incompletePrefix) \(why)\n\n" }
        body += "## Question\n\n\(run.question)\n\n"
        if !run.targets.isEmpty {
            body += "Target documents: " + run.targets.map { "`\($0)`" }.joined(separator: ", ") + "\n\n"
        }
        body += content(run, level: 2, withSummaryHeading: true, pathExists: pathExists)
        return front.join(body: body)
    }

    /// `## Follow-up N: <question> (<date>)` with its answer, Findings, Recommendations and Sources.
    /// `retryOf` names the incomplete section it retries ("original research" or "Follow-up 2").
    static func followUpSection(number: Int, date: String, retryOf: String?, run: Run, pathExists: (String) -> Bool) -> String {
        let question = run.question.replacingOccurrences(of: "\n", with: " ")
        var section = "## Follow-up \(number): \(question) (\(date))\n\n"
        if let why = run.incomplete { section += "\(incompletePrefix) \(why)\n\n" }
        if let retryOf { section += "*Retry of the incomplete \(retryOf).*\n\n" }
        if run.question.contains("\n") { section += "> " + run.question.replacingOccurrences(of: "\n", with: "\n> ") + "\n\n" }
        section += content(run, level: 3, withSummaryHeading: false, pathExists: pathExists)
        return section
    }

    private static func content(_ run: Run, level: Int, withSummaryHeading: Bool, pathExists: (String) -> Bool) -> String {
        let h = String(repeating: "#", count: level)
        var out = ""
        var summary = run.answer.summary
        if run.noProjectFiles {
            summary = "No project facts were available: the repository has no files in the analysis scope."
                + (summary.isEmpty ? "" : "\n\n" + summary)
        }
        if withSummaryHeading { out += "\(h) Summary\n\n" }
        out += (summary.isEmpty ? "*No summary was produced.*" : summary) + "\n\n"
        out += "\(h) Findings\n\n"
        let findings = run.answer.findings.map { checkedFinding($0, pathExists: pathExists).text }
        out += findings.isEmpty ? "*No findings were produced.*\n\n" : findings.map { "- " + $0 }.joined(separator: "\n") + "\n\n"
        out += "\(h) Recommendations\n\n"
        out += (run.answer.recommendations.isEmpty ? "*No recommendations were produced.*" : run.answer.recommendations) + "\n\n"
        out += "\(h) Sources\n\n" + sources(run, pathExists: pathExists)
        return out
    }

    /// Files and URLs cited anywhere in the answer, plus what the agent read, fetched and searched.
    private static func sources(_ run: Run, pathExists: (String) -> Bool) -> String {
        let answerText = ([run.answer.summary] + run.answer.findings + [run.answer.recommendations]).joined(separator: "\n")
        var files: [String] = []
        for path in run.targets + citedPaths(answerText, pathExists: pathExists) + run.filesRead where !files.contains(path) {
            files.append(path)
        }
        var urls: [String] = []
        for url in citedURLs(answerText) + run.urlsFetched where !urls.contains(url) { urls.append(url) }
        var out = ""
        if !files.isEmpty { out += "Project files:\n\n" + files.map { "- `\($0)`" }.joined(separator: "\n") + "\n\n" }
        if !run.attachments.isEmpty { out += "Attachments:\n\n" + run.attachments.map { "- `\($0)`" }.joined(separator: "\n") + "\n\n" }
        if !urls.isEmpty { out += "Web pages:\n\n" + urls.map { "- <\($0)>" }.joined(separator: "\n") + "\n\n" }
        if !run.webQueries.isEmpty { out += "Web searches:\n\n" + run.webQueries.map { "- \"\($0)\"" }.joined(separator: "\n") + "\n\n" }
        for note in run.notes { out += note + "\n\n" }
        return out.isEmpty ? "*No sources were used.*\n" : out
    }

    // MARK: - Sections, follow-ups, status (DEC-013, DEC-014)

    struct Section: Equatable {
        /// "original research" or "Follow-up N".
        var name: String
        var number: Int
        var question: String
        var incomplete: Bool
        /// The section this one retries ("original research" / "Follow-up N").
        var retryOf: String?
        /// The section's text, for a retry's context.
        var text: String
    }

    /// The original research and each follow-up of a document body (front matter removed).
    static func sections(_ text: String) -> [Section] {
        let (front, body) = FrontMatter.split(text)
        let lines = body.components(separatedBy: "\n")
        var starts: [(line: Int, number: Int, question: String)] = []
        for (i, line) in lines.enumerated() {
            guard line.hasPrefix("## Follow-up "), let colon = line.firstIndex(of: ":") else { continue }
            let number = Int(line.dropFirst("## Follow-up ".count).prefix { $0.isNumber }) ?? 0
            var question = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if question.hasSuffix(")"), let open = question.range(of: " (", options: .backwards) {
                question = String(question[..<open.lowerBound])
            }
            starts.append((i, number, question))
        }
        func make(_ name: String, _ number: Int, _ question: String, _ range: Range<Int>) -> Section {
            let part = Array(lines[range])
            let text = part.joined(separator: "\n").trimmingCharacters(in: .newlines)
            var retry: String?
            for line in part {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("*Retry of the incomplete "), t.hasSuffix(".*") {
                    retry = String(t.dropFirst("*Retry of the incomplete ".count).dropLast(2))
                }
            }
            return Section(name: name, number: number, question: question,
                           incomplete: part.contains { $0.hasPrefix(incompletePrefix) }, retryOf: retry, text: text)
        }
        var result = [make("original research", 0, front.string("question"), 0..<(starts.first?.line ?? lines.count))]
        for (k, start) in starts.enumerated() {
            let end = k + 1 < starts.count ? starts[k + 1].line : lines.count
            result.append(make("Follow-up \(start.number)", start.number, start.question, start.line..<end))
        }
        return result
    }

    /// A section counts as resolved when it finished, or a later retry of it is resolved.
    static func unresolved(_ sections: [Section]) -> [Section] {
        func resolved(_ index: Int) -> Bool {
            let section = sections[index]
            if !section.incomplete { return true }
            return sections.indices.contains { $0 > index && sections[$0].retryOf == section.name && resolved($0) }
        }
        return sections.indices.filter { !resolved($0) }.map { sections[$0] }
    }

    static func status(_ text: String) -> String {
        unresolved(sections(text)).isEmpty ? "complete" : "incomplete"
    }

    static func nextFollowUpNumber(_ text: String) -> Int {
        (sections(text).map(\.number).max() ?? 0) + 1
    }

    /// Appends a follow-up section to the document as it is now (DEC-014): earlier content
    /// stays; only front matter `status` and `web_queries` change. Nil when the front matter
    /// cannot be written back without loss.
    static func appending(_ section: String, to text: String, webQueries: [String]) -> String? {
        let (front, body) = FrontMatter.split(text)
        guard front.isLossless else { return nil }
        let appended = body.trimmingCharacters(in: .newlines) + "\n\n---\n\n" + section
        return updatingFront(front, body: appended, webQueries: webQueries)
    }

    /// Replaces `range` of `text` (a section found by `enclosingSection`) with `revised` (DEC-017),
    /// updating status and web queries the same way. Nil when the front matter is not lossless.
    static func replacing(_ range: Range<String.Index>, in text: String, with revised: String, webQueries: [String]) -> String? {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let (front, _) = FrontMatter.split(normalized)
        guard front.isLossless else { return nil }
        var replaced = normalized
        let tail = normalized[range.upperBound...]
        replaced.replaceSubrange(range, with: revised.trimmingCharacters(in: .newlines) + (tail.isEmpty ? "\n" : "\n\n"))
        let (_, body) = FrontMatter.split(replaced)
        return updatingFront(front, body: body, webQueries: webQueries)
    }

    private static func updatingFront(_ front: FrontMatter, body: String, webQueries: [String]) -> String {
        var front = front
        var queries = front.strings("web_queries")
        for query in webQueries where !queries.contains(query) { queries.append(query) }
        front.set("web_queries", list: queries)
        let draft = front.join(body: body)
        front.set("status", status(draft))
        return front.join(body: body)
    }

    // MARK: - Incomplete Section Context Extraction (I-6, REQ-008)

    /// Structured summary of an incomplete section for evidence-preserving deep retry.
    struct IncompleteContext: Equatable, Sendable {
        var reasons: [String]
        var preservedFindings: [String]
        var missingParts: [String]
    }

    /// Extracts the recorded failure reasons, already-collected valid findings, and missing parts
    /// from an incomplete research section so retry builds on usable evidence and closes gaps.
    static func extractIncompleteContext(from section: Section) -> IncompleteContext {
        let lines = section.text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var reasons: [String] = []
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix(incompletePrefix) {
                let reason = trimmed.dropFirst(incompletePrefix.count).trimmingCharacters(in: .whitespaces)
                if !reason.isEmpty, !reasons.contains(reason) { reasons.append(reason) }
            }
        }
        let parsed = parseAnswer(section.text)
        let preservedFindings = parsed.findings.filter { finding in
            let trimmed = finding.trimmingCharacters(in: .whitespaces)
            return !trimmed.isEmpty && trimmed != "*No findings were produced.*"
        }
        var missingParts: [String] = []
        if parsed.summary.isEmpty || parsed.summary == "*No summary was produced.*" { missingParts.append("Summary") }
        if preservedFindings.isEmpty { missingParts.append("Findings") }
        if parsed.recommendations.isEmpty || parsed.recommendations == "*No recommendations were produced.*" {
            missingParts.append("Recommendations")
        }
        return IncompleteContext(reasons: reasons, preservedFindings: preservedFindings, missingParts: missingParts)
    }
}
