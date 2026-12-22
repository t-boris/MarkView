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
    }

    struct ReviewAnswer: Decodable, Sendable {
        let findings: [AuditFindingDraft]
    }

    struct VerifyAnswer: Decodable, Sendable {
        let verdicts: [AuditVerdictDraft]
    }

    /// Reads one slice and checks its findings. A failure is the slice's own and is returned, never thrown; a cancelled read
    /// leaves the slice not read, and a cancelled or failed check leaves its findings not checked.
    static func read(_ slice: AuditSlice, run: AuditRun, root: URL, assistant: CLICompletion.Assistant, database: SemanticDatabase?) async -> Outcome {
        let accepted: (findings: [AuditFinding], dropped: Int)
        do {
            let answer: ReviewAnswer = try await ask(reviewPrompt(slice, run: run), schema: reviewSchema, name: "Audit: read a slice",
                                                     root: root, assistant: assistant, database: database)
            accepted = AuditFindings.accept(answer.findings, run: run)
        } catch {
            if error is CancellationError || Task.isCancelled { return Outcome(state: .notRead) }
            return Outcome(state: .failed, problem: error.localizedDescription)
        }
        guard !accepted.findings.isEmpty else { return Outcome(state: .read, dropped: accepted.dropped) }
        do {
            let answer: VerifyAnswer = try await ask(verifyPrompt(accepted.findings), schema: verifySchema, name: "Audit: check findings",
                                                     root: root, assistant: assistant, database: database)
            return Outcome(state: .read, findings: AuditFindings.verified(accepted.findings, by: answer.verdicts), dropped: accepted.dropped)
        } catch {
            let reason = error is CancellationError || Task.isCancelled ? "The pass was cancelled before the check."
                : "The check did not finish: \(error.localizedDescription)"
            return Outcome(state: .read, findings: accepted.findings.map { finding in
                var finding = finding
                finding.verdictReason = reason
                return finding
            }, dropped: accepted.dropped)
        }
    }

    private static func ask<Answer: Decodable & Sendable>(_ prompt: String, schema: [String: Any], name: String, root: URL,
                                                          assistant: CLICompletion.Assistant, database: SemanticDatabase?) async throws -> Answer {
        let request = CLICompletion.Request(project: root, prompt: prompt, systemPrompt: system, jsonSchema: schema, readableFolder: root,
                                            timeout: 900, assistantOverride: assistant, label: name)
        let operation = AIOperation<CLICompletion.Request, Answer>(name: name, buildRequest: { $0 }, onResult: { $0.record(in: database) })
        return try await operation.execute(request).output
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
        let rubric = AuditPrinciple.allCases.map { "- \($0.rawValue): \($0.question)" }
        return """
            Read these files of the project in full. Paths are relative to the project folder. They are the files that are both \
            complex and changed most often.

            \(files.joined(separator: "\n"))

            You may open other files of the project to check a caller or a dependency.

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

            The length and complexity of functions are measured already: report "complexity" or "size" only when you can say what \
            to split and along which line. Return at most 8 findings, the most important first, and an empty list when nothing in \
            these files deserves one.
            """
    }

    static func verifyPrompt(_ findings: [AuditFinding]) -> String {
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

            Answer for every number.
            """
    }

    /// The request to fix findings, sent to an assistant terminal (REQ-006).
    static func fixPrompt(_ findings: [AuditFinding]) -> String {
        let intro = findings.count == 1 ? "Fix this finding of the project audit."
            : "Fix these \(findings.count) findings of the project audit, one at a time."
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

    private static var reviewSchema: [String: Any] {
        let lines: [String: Any] = [
            "type": "object", "additionalProperties": false, "required": ["path", "start_line", "end_line"],
            "properties": ["path": ["type": "string"], "start_line": ["type": "integer"], "end_line": ["type": "integer"]],
        ]
        let finding: [String: Any] = [
            "type": "object", "additionalProperties": false,
            "required": ["title", "severity", "effort", "principle", "evidence", "recommendation", "acceptance"],
            "properties": [
                "title": ["type": "string"],
                "severity": ["type": "string", "enum": AuditSeverity.allCases.map(\.rawValue)],
                "effort": ["type": "string", "enum": AuditEffort.allCases.map(\.rawValue)],
                "principle": ["type": "string", "enum": AuditPrinciple.allCases.map(\.rawValue)],
                "evidence": ["type": "array", "items": lines],
                "recommendation": ["type": "string"],
                "acceptance": ["type": "string"],
            ],
        ]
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
