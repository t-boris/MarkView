import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The semantic pass of the Audit (Project Audit, REQ-005): what the assistant is asked, and the two calls for one slice. The
/// first call reads the slice by the rubric; the second checks what the first one claimed against the cited lines. The assistant
/// may read the project folder and nothing else, and every call is an `AIOperation`.
enum AuditSemanticPass {
    /// What became of one slice.
    struct Outcome: Sendable {
        var state: AuditSliceState
        var problem = ""
        var findings: [AuditFinding] = []
        var dropped = 0
        var assumptions: [String] = []
    }

    struct ReviewAnswer: Decodable, Sendable {
        let findings: [AuditFindingDraft]
    }

    struct VerifyAnswer: Decodable, Sendable {
        let verdicts: [AuditVerdictDraft]
    }

    /// The change a pass reads instead of the project's hotspots (REQ-010).
    struct Change: Sendable {
        /// What is audited and what it is compared with, as the tab names them.
        let title: String
        let baseName: String
        /// Path -> text of each changed file as it is after the change.
        let texts: [String: String]
        /// Path -> the lines the change added or rewrote.
        let ranges: [String: [ClosedRange<Int>]]
        /// The project folder holds the files as they are after the change.
        let folderIsHead: Bool

        /// The changed parts of the slice's files with numbered lines, within what one request should carry.
        func listing(of slice: AuditSlice) -> String {
            let budget = max(4_000, 60_000 / max(1, slice.files.count))
            return slice.files.compactMap { path -> String? in
                guard let text = texts[path] else { return nil }
                let listing = AuditChange.listing(path: path, text: text, ranges: ranges[path] ?? [])
                guard listing.count > budget else { return listing }
                return listing.prefix(budget) + "\n     ... (the listing of this file is cut here)"
            }
            .joined(separator: "\n\n")
        }
    }

    /// Who answers the calls of one pass and about which folder.
    struct Session: Sendable {
        let root: URL
        let assistant: CLICompletion.Assistant
        let database: SemanticDatabase?
    }

    /// Reads one slice and checks its findings. A failure is the slice's own and is returned, never thrown; a cancelled read
    /// leaves the slice not read, and a cancelled or failed check leaves its findings not checked.
    /// With `change` the slice is a part of that change and `run` is the changed files as they are after it.
    static func read(_ slice: AuditSlice, run: AuditRun, session: Session, change: Change? = nil) async -> Outcome {
        let accepted: (findings: [AuditFinding], dropped: Int)
        var assumptions: [String] = []
        let listing = change?.listing(of: slice)
        do {
            let prompt = change.map { changePrompt(slice, run: run, change: $0, listing: listing ?? "") } ?? reviewPrompt(slice, run: run)
            let (answer, assumed): (ReviewAnswer, [String]) = try await ask(prompt, schema: reviewSchema(ofChange: change != nil), name: "Audit: read a slice",
                                                     session: session)
            assumptions = assumed
            accepted = AuditFindings.accept(answer.findings, run: run, changed: change?.ranges)
        } catch {
            if error is CancellationError || Task.isCancelled { return Outcome(state: .notRead) }
            return Outcome(state: .failed, problem: error.localizedDescription)
        }
        guard !accepted.findings.isEmpty else { return Outcome(state: .read, dropped: accepted.dropped, assumptions: assumptions) }
        do {
            let (answer, assumed): (VerifyAnswer, [String]) = try await ask(verifyPrompt(accepted.findings, listing: change?.folderIsHead == false ? listing : nil), schema: verifySchema, name: "Audit: check findings",
                                                     session: session)
            return Outcome(state: .read, findings: AuditFindings.verified(accepted.findings, by: answer.verdicts), dropped: accepted.dropped,
                           assumptions: assumptions + assumed)
        } catch {
            let reason = error is CancellationError || Task.isCancelled ? "The pass was cancelled before the check."
                : "The check did not finish: \(error.localizedDescription)"
            return Outcome(state: .read, findings: accepted.findings.map { finding in
                var finding = finding
                finding.verdictReason = reason
                return finding
            }, dropped: accepted.dropped, assumptions: assumptions)
        }
    }

    private static func ask<Answer: Decodable & Sendable>(_ prompt: String, schema: [String: Any], name: String,
                                                          session: Session) async throws -> (Answer, [String]) {
        let request = CLICompletion.Request(project: session.root, prompt: prompt, systemPrompt: system, jsonSchema: schema,
                                            readableFolder: session.root).with {
            $0.timeout = 900
            $0.assistantOverride = session.assistant
            $0.label = name
        }
        let operation = AIOperation<CLICompletion.Request, Answer>(name: name, buildRequest: { $0 },
                                                                   onResult: { $0.record(in: session.database) })
        let run = try await operation.execute(request)
        return (run.output, run.result.assumptions)
    }

    // MARK: What the assistant is asked

    static let system = """
        You audit a software project for Clean Architecture and Clean Code problems. You only read: you never change, create or \
        delete a file and you run no command that changes the project. Report only what you can point to in the code, with line \
        numbers taken from the files as they are now. A few well-founded findings are worth more than many guesses. Be pragmatic: \
        a deviation from a principle that costs the project nothing is not a finding.
        """

    static func reviewPrompt(_ slice: AuditSlice, run: AuditRun) -> String {
        let files = slice.files.map { path -> String in
            let file = run.files.first { $0.path == path }
            let over = run.functions.filter { $0.path == path && $0.worstLevel != .ok }
                .sorted { $0.complexity > $1.complexity }.prefix(6)
                .map { "\($0.name) at line \($0.line) (complexity \($0.complexity), \($0.length) lines)" }
            return "- \(path) (\(file?.lines ?? 0) lines, summed complexity \(file?.complexity ?? 0)"
                + (over.isEmpty ? ")" : "; measured over a threshold: " + over.joined(separator: ", ") + ")")
        }
        return """
            Read these files of the project in full. Paths are relative to the project folder. They are the files that are both \
            complex and changed most often.

            \(files.joined(separator: "\n"))

            You may open other files of the project to check a caller or a dependency.

            \(findingInstructions)

            The length and complexity of functions are measured already: report "complexity" or "size" only when you can say what \
            to split and along which line. Return at most 8 findings, the most important first, and an empty list when nothing in \
            these files deserves one.
            """
    }

    /// The request for one slice of a change: the changed parts are in the request itself, with their line numbers.
    static func changePrompt(_ slice: AuditSlice, run: AuditRun, change: Change, listing: String) -> String {
        let folder = change.folderIsHead
            ? "The project folder holds these files as they are after the change: open them, and any other file, to see the whole function or a caller."
            : "The project folder is at another revision: for these files trust the listing below, not the folder. You may open other "
                + "files of the project to check a caller or a dependency."
        return """
            Review a change to the project: \(change.title), compared with \(change.baseName). Below are the changed parts of \
            \(slice.files.count == 1 ? "its file" : "\(slice.files.count) of its files") as they are after the change. Every line \
            has its number in the file; a + in front marks a line the change added or rewrote. Lines the change removed are not shown.

            \(listing)

            \(folder)

            Report problems of the changed code and of the functions it sits in. Do not review the rest of the project.

            \(findingInstructions)
            - introduced: true when this change brought the problem or made it worse; false when the problem was already there \
            before the change and the change only passed by it

            Evidence lines are the numbers shown in the listing. Return at most 8 findings, the most important first, and an \
            empty list when the change deserves none.
            """
    }

    /// What to look for and what a finding holds: the same for the project and for a change.
    private static var findingInstructions: String {
        let rubric = AuditPrinciple.allCases.map { "- \($0.rawValue): \($0.question)" }
        return """
            Look for:

            \(rubric.joined(separator: "\n"))

            For each finding give:
            - title: one sentence that names the problem and where it is
            - severity: critical (data loss, a security hole or wrong results), high (a defect, or a structure that makes every \
            change here risky), medium, or low
            - effort: S (under an hour), M (about a day), L (more)
            - principle: one of the ids above
            - evidence: one to four line ranges that show the problem, each a path with start_line and end_line (1-based, inclusive)
            - recommendation: what to change, concretely, in two to four sentences
            - acceptance: a count that tells when it is done: what must reach which number, and the number now, for example \
            "SQL statements in SyncEngine.swift = 0 (now 4)"
            """
    }

    /// `listing` is given when the folder does not hold the audited revision: the check then reads the cited lines from it.
    static func verifyPrompt(_ findings: [AuditFinding], listing: String? = nil) -> String {
        let source = listing.map {
            """


            The findings are about a change that is not checked out: the project folder is at another revision. These are the \
            cited files as the findings saw them, every line with its number. Check the cited lines here, not in the folder:

            \($0)
            """
        } ?? ""
        let list = findings.enumerated().map { index, finding in
            """
            \(index + 1). [\(finding.principle.rawValue)] \(finding.title)
               evidence: \(finding.evidence.map(\.text).joined(separator: ", "))
               recommendation: \(finding.recommendation)
            """
        }
        return """
            Another reviewer reported the findings below about this project. Check each one against the code: open the cited \
            files and read the cited lines and what surrounds them.

            A finding is "confirmed" only when the cited lines show what its title says. It is "not_confirmed" when the lines do \
            not show it, when the claim is wrong about what the code does, or when the reviewer missed code that already handles \
            it. Give the reason in one or two sentences that name what you saw. Do not be persuaded by the wording: judge the code.

            \(list.joined(separator: "\n"))

            Answer for every number.\(source)
            """
    }

    /// The request to fix findings, sent to an assistant terminal (REQ-006).
    /// `revision` names the change the findings are about when the project folder does not hold it.
    static func fixPrompt(_ findings: [AuditFinding], revision: String? = nil) -> String {
        var intro = findings.count == 1 ? "Fix this finding of the project audit."
            : "Fix these \(findings.count) findings of the project audit, one at a time."
        if let revision {
            intro += " \(findings.count == 1 ? "It is" : "They are") about \(revision), which may not be what is checked out here: "
                + "the line numbers are those of that revision. Check which branch you are on, and ask me before you switch it."
        }
        let list = findings.map { "# \($0.label): \($0.title)\n\n\($0.reportText)" }
        return """
            \(intro)

            \(list.joined(separator: "\n\n"))

            # Rules

            - Read the cited code first. If a finding is wrong, say why and change nothing for it.
            - Keep the behaviour the same unless the finding is a defect; run the project's tests.
            - Ask me before you change the architecture: moving code between layers or modules, adding or replacing a library, \
            changing a public interface or stored data.
            - A finding is done when its acceptance count is reached. Report the count for each one.
            """
    }

    private static func reviewSchema(ofChange: Bool) -> [String: Any] {
        let lines: [String: Any] = [
            "type": "object", "additionalProperties": false, "required": ["path", "start_line", "end_line"],
            "properties": ["path": ["type": "string"], "start_line": ["type": "integer"], "end_line": ["type": "integer"]],
        ]
        var properties: [String: Any] = [
                "title": ["type": "string"],
                "severity": ["type": "string", "enum": AuditSeverity.allCases.map(\.rawValue)],
                "effort": ["type": "string", "enum": AuditEffort.allCases.map(\.rawValue)],
                "principle": ["type": "string", "enum": AuditPrinciple.allCases.map(\.rawValue)],
                "evidence": ["type": "array", "items": lines],
                "recommendation": ["type": "string"],
                "acceptance": ["type": "string"],
        ]
        if ofChange { properties["introduced"] = ["type": "boolean"] }
        let finding: [String: Any] = ["type": "object", "additionalProperties": false, "required": properties.keys.sorted(), "properties": properties]
        return ["type": "object", "additionalProperties": false, "required": ["findings"],
                "properties": ["findings": ["type": "array", "items": finding]]]
    }

    private static var verifySchema: [String: Any] {
        let verdict: [String: Any] = [
            "type": "object", "additionalProperties": false, "required": ["index", "verdict", "reason"],
            "properties": ["index": ["type": "integer"], "verdict": ["type": "string", "enum": ["confirmed", "not_confirmed"]],
                           "reason": ["type": "string"]],
        ]
        return ["type": "object", "additionalProperties": false, "required": ["verdicts"],
                "properties": ["verdicts": ["type": "array", "items": verdict]]]
    }
}
