import Foundation

// End-to-End QA (feature end-to-end-qa, REQ-008, DEC-021): the step-by-step review. After each step of a run the assistant is shown the
// screen and says what could be better. This file holds what needs no AI call: the schema of the answer, the prompt, the reading of what
// the AI wrote, and the one-line summary of what a branch cost. The call itself belongs to the runner. Foundation only; checked on its own
// by tools/tests/qa-review-tests.sh.

/// Everything the review of one screen is given, apart from the screenshot (the caller attaches the image to the request).
struct QAReviewInput {
    /// The application the screen belongs to, with the requirements it is judged by (REQ-007).
    var app: QAApp
    /// The step of the scenario just performed; nil for a screen that belongs to no step.
    var node: QANode?
    var actorName: String
    var screenAddress: String
    var screenTitle: String
    /// The text of the page as the runner read it. It can be long; the prompt cuts it.
    var snapshot: String
    /// What this step cost, as the runner counted it.
    var effort: QAEffort
    /// What the branch has cost up to and including this step.
    var branchEffort: QAEffort
    /// What was measured in the page itself; nil for a native application or when the measuring failed.
    var evidence: QAPageEvidence? = nil
    /// The titles of what the review already reported on earlier screens of this run, newest last, so it does not say the same again.
    var alreadyReported: [String] = []
    /// True when this is the screen the step ended on; false when it was shown while the step was still being carried out, before its
    /// last action, so what the step does is not on it yet.
    var endOfStep = true
    /// The name of the language the scenario is written in (`QALanguage`); the findings are asked for in it. Nil keeps the general wording.
    var language: String? = nil
}

enum QAReview {
    static let maxFindings = 6
    /// How many earlier titles the prompt lists.
    static let maxReported = 20
    static let maxSnapshotCharacters = 6000
    static let titleLimit = 120
    static let detailLimit = 600
    static let proposalLimit = 400

    // MARK: Schema

    /// The answer's JSON Schema. Strict, as Claude's `--json-schema` and Codex both take it: every property is required and no object is
    /// open. No findings is an empty list.
    static var schema: [String: Any] { [
        "type": "object",
        "properties": [
            "findings": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": [
                        "kind": ["type": "string", "enum": QAFindingKind.allCases.map(\.rawValue)],
                        "severity": ["type": "string", "enum": QAFindingSeverity.allCases.map(\.rawValue)],
                        "title": ["type": "string", "description": "What is wrong, in a few words."],
                        "detail": ["type": "string", "description": "What you see and where on the screen."],
                        "proposal": ["type": "string", "description": "The concrete change: add, remove or move a control, drop a stage, set a size or a colour."],
                        "isDefect": ["type": "boolean", "description": "True when something does not work, as opposed to something that could be better."],
                    ],
                    "required": ["kind", "severity", "title", "detail", "proposal", "isDefect"],
                    "additionalProperties": false,
                ],
            ],
        ],
        "required": ["findings"],
        "additionalProperties": false,
    ] }

    // MARK: Reading the answer

    /// The findings the AI wrote, kept to what can be used: unknown kinds become `other`, unknown severities `medium`, texts are trimmed and
    /// capped, a finding with no title or with neither detail nor proposal is dropped, and no more than `maxFindings` are kept. Ids count up
    /// from `firstFindingNumber`.
    static func parse(_ structured: Any?, input: QAReviewInput, firstFindingNumber: Int) -> [QAFinding] {
        var findings: [QAFinding] = []
        for case let item as [String: Any] in findingItems(in: structured) {
            if findings.count >= maxFindings { break }
            if let finding = finding(from: item, id: "f\(firstFindingNumber + findings.count)", input: input) {
                findings.append(finding)
            }
        }
        return findings
    }

    /// The list of findings in the answer, which may be JSON text, an object with `findings`, or the list itself.
    private static func findingItems(in structured: Any?) -> [Any] {
        var root = structured
        if let text = root as? String { root = try? JSONSerialization.jsonObject(with: Data(text.utf8)) }
        if let object = root as? [String: Any] {
            return (object["findings"] as? [Any]) ?? []
        }
        return (root as? [Any]) ?? []
    }

    /// Nil for an item with no title or with neither detail nor proposal.
    private static func finding(from item: [String: Any], id: String, input: QAReviewInput) -> QAFinding? {
        func text(_ value: Any?, _ limit: Int) -> String {
            guard let string = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) else { return "" }
            return string.count > limit ? String(string.prefix(limit - 1)) + "…" : string
        }
        func plain(_ string: String) -> String { string.lowercased().filter { $0.isLetter || $0.isNumber } }

        let title = text(item["title"], titleLimit)
        let detail = text(item["detail"], detailLimit)
        let proposal = text(item["proposal"], proposalLimit)
        if title.isEmpty || (detail.isEmpty && proposal.isEmpty) { return nil }
        let kindText = plain((item["kind"] as? String) ?? "")
        let kind = QAFindingKind.allCases.first { plain($0.rawValue) == kindText } ?? .other
        let severityText = plain((item["severity"] as? String) ?? "")
        let severity = QAFindingSeverity.allCases.first { plain($0.rawValue) == severityText } ?? .medium
        return QAFinding(id: id, node: input.node?.id, app: input.app.id, kind: kind, severity: severity,
                         title: title, detail: detail, proposal: proposal, isDefect: kind == .defect || (item["isDefect"] as? Bool) == true)
    }

    // MARK: What a branch cost

    /// One line for the report of a branch: its total effort and the steps that cost the most, for example
    /// `7 clicks, 3 scrolls, 2 fields, 4 page loads in 38 s. Costliest: "Approve the request" (3 clicks, 1 scroll); "Pay" (2 clicks).`
    /// The three steps with the most interactions are named, ties going to the one that took longer; a step with no interactions is not costly.
    static func branchSummary(effort: QAEffort, costliest: [(title: String, effort: QAEffort)]) -> String {
        var text = effortText(effort) + "."
        let top = costliest.enumerated()
            .filter { $0.element.effort.interactions > 0 }
            .sorted { a, b in
                if a.element.effort.interactions != b.element.effort.interactions { return a.element.effort.interactions > b.element.effort.interactions }
                if a.element.effort.milliseconds != b.element.effort.milliseconds { return a.element.effort.milliseconds > b.element.effort.milliseconds }
                return a.offset < b.offset
            }
            .prefix(3)
        if !top.isEmpty {
            text += " Costliest: " + top.map { "\"\(quotable($0.element.title))\" (\(interactionsText($0.element.effort)))" }.joined(separator: "; ") + "."
        }
        return text
    }

    /// `3 clicks, 1 scroll, 2 fields, 4 page loads, 1 key press in 38 s`; counts that are zero are left out.
    static func effortText(_ effort: QAEffort) -> String {
        let interactions = interactionsText(effort)
        let time = durationText(effort.milliseconds)
        if effort.interactions == 0 { return time.isEmpty ? "No interactions" : "No interactions in \(time)" }
        return time.isEmpty ? interactions : "\(interactions) in \(time)"
    }

    private static func interactionsText(_ effort: QAEffort) -> String {
        func count(_ number: Int, _ one: String, _ many: String) -> String? { number > 0 ? "\(number) \(number == 1 ? one : many)" : nil }
        return [count(effort.clicks, "click", "clicks"), count(effort.scrolls, "scroll", "scrolls"), count(effort.fills, "field", "fields"),
                count(effort.loads, "page load", "page loads"), count(effort.keys, "key press", "key presses")]
            .compactMap { $0 }.joined(separator: ", ")
    }

    /// `850 ms`, `1.2 s`, `38 s`, `2 min 5 s`; empty for no time.
    static func durationText(_ milliseconds: Int) -> String {
        guard milliseconds > 0 else { return "" }
        if milliseconds < 1000 { return "\(milliseconds) ms" }
        let seconds = Double(milliseconds) / 1000
        if seconds < 9.95 {
            let tenths = (seconds * 10).rounded() / 10
            return tenths == tenths.rounded() ? "\(Int(tenths)) s" : String(format: "%.1f s", tenths)
        }
        let whole = Int(seconds.rounded())
        if whole < 120 { return "\(whole) s" }
        return whole % 60 == 0 ? "\(whole / 60) min" : "\(whole / 60) min \(whole % 60) s"
    }

    private static func quotable(_ title: String) -> String {
        let flat = title.split(whereSeparator: \.isNewline).joined(separator: " ").replacingOccurrences(of: "\"", with: "'").trimmingCharacters(in: .whitespaces)
        return flat.count > 60 ? String(flat.prefix(59)) + "…" : flat
    }
}
