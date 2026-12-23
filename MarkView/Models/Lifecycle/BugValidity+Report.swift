import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// What the check writes into the bug report itself.
extension BugValidity {
    // MARK: - The report

    static let sectionName = "Validity check"

    /// The text of the report's "Validity check" section: the latest check, so a reader of the report sees the baseline,
    /// the evidence and the reason without opening anything else (REQ-005).
    static func sectionText(_ verdict: Verdict, today: String) -> String {
        var parts: [String] = []
        switch verdict.outcome {
        case .alreadyFixed: parts.append("**Outcome:** Already fixed — closed automatically on \(today).")
        case .stillPresent: parts.append("**Outcome:** Still present on main (checked \(today)).")
        case .inconclusive: parts.append("**Outcome:** Inconclusive (checked \(today)). The status was not changed.")
        }
        if let baseline = verdict.baseline {
            parts.append("**Verified against:** \(baseline.label)" + (baseline.subject.isEmpty ? "" : " — \(baseline.subject)"))
        } else {
            parts.append("**Verified against:** no revision of main could be identified.")
        }
        if verdict.outcome == .alreadyFixed {
            parts.append("**Basis:** \(verdict.basis.title).")
            parts.append("**Evidence:**\n" + verdict.evidence.map { "- `\($0.path)` — \($0.finding)" }.joined(separator: "\n"))
            if !verdict.reason.isEmpty { parts.append("**Finding:** \(verdict.reason)") }
            parts.append("**Why no further correction is needed:** \(verdict.explanation)")
        } else {
            parts.append("**Reason:** \(verdict.reason)")
        }
        return flatten(parts.joined(separator: "\n\n"))
    }

    /// A line that starts a level-2 heading would split the report's sections: drop its marker.
    static func flatten(_ text: String) -> String {
        text.components(separatedBy: "\n").map { $0.hasPrefix("## ") ? String($0.dropFirst(3)) : $0 }.joined(separator: "\n")
    }

    /// True when saving `verdict` would not change the report: a check that found nothing new is not written again.
    static func isRecorded(_ verdict: Verdict, today: String, in body: String) -> Bool {
        guard verdict.outcome != .alreadyFixed else { return false }
        let existing = BugReportLayout.sections(body).first { $0.heading == sectionName }?.text ?? ""
        let new = sectionText(verdict, today: today)
        func undated(_ text: String) -> String {
            text.replacingOccurrences(of: #"\(checked \d{4}-\d{2}-\d{2}\)"#, with: "(checked)", options: .regularExpression)
        }
        return undated(existing) == undated(new)
    }

    /// Saves the verdict in the report: the "Validity check" section is replaced by this check's record, and an already-fixed verdict
    /// adds the reason to the discussion, where the reader of the conversation sees it. Closing the report (status `closed`) is the
    /// lifecycle service's step, taken by the caller before this record is written.
    static func record(_ verdict: Verdict, today: String, front: inout FrontMatter, body: inout String) {
        var sections = BugReportLayout.sections(body)
        let text = sectionText(verdict, today: today)
        if let index = sections.firstIndex(where: { $0.heading == sectionName }) {
            sections[index].text = text
        } else {
            let at = sections.firstIndex { BugReportLayout.kept.contains($0.heading) } ?? sections.count
            sections.insert((sectionName, text), at: at)
        }
        if verdict.outcome == .alreadyFixed {
            // The status itself is closed by the lifecycle service (FeatureStore+Lifecycle, cancellation evidence "already fixed"),
            // not here: record() only writes the report's own text.
            front.set("ready_to_fix", nil)
            let evidence = verdict.evidence.map { "`\($0.path)`" }.joined(separator: ", ")
            BugReportLayout.appendDiscussion(&sections, speaker: "Validity check", date: today, message: flatten(
                "Closed automatically: the problem is already fixed on \(verdict.baseline?.label ?? "main"). \(verdict.explanation) Evidence: \(evidence). See the Validity check section."))
        }
        body = BugReportLayout.join(sections)
    }
}
