import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// History, blocked requests, discrepancies and sessions (REQ-003 criteria 2 and 4, REQ-004).
extension LifecycleContextChecks {
    func historyShowsTheLastEntries() {
        var records: [TransitionRecord] = [record(.baseline, "", "idea", robot, .init(minute: 0, verified: true))]
        let sequence = ["exploring", "draft", "review", "ready"]
        var previous = "idea"
        for (index, status) in sequence.enumerated() {
            records.append(record(.applied, previous, status, person, .init(minute: 1 + index, transition: .spec)))
            previous = status
        }
        records.append(record(.applied, "ready", "implementing", robot, .init(minute: 10, transition: .start)))
        records.append(record(.applied, "implementing", "implemented", person, .init(minute: 20, reason: "Released by hand, CI was down", override: true,
                              bypassed: [.deliveryEvidence], transition: .unlisted)))
        let text = IssueLifecycleContext.text(featureInput(status: "implemented", delivery: .unknown(reasons: ["GitHub unreachable"]), .init(records: records)))
        check("only the last five entries are shown", has(text, "History (newest first; 5 of 7):"))
        check("the oldest entries are left out", !has(text, "(none) → idea") && !has(text, "idea → exploring"))
        check("the newest entry comes first", text.range(of: "implementing → implemented")!.lowerBound < text.range(of: "ready → implementing")!.lowerBound)
        check("an override is flagged with what it bypassed", has(text, "OVERRIDE, bypassed: delivery-evidence"))
        check("the actor and the time are shown", has(text, "2027-01-15 08:20 UTC implementing → implemented by person Boris"))
        check("the reason is shown", has(text, "— reason: Released by hand, CI was down"))
        check("a machine actor is named plainly", has(text, "ready → implementing by MarkView"))
    }

    func historyMarksHowAChangeWasMade() {
        var records = [record(.baseline, "", "implemented", robot, .init(minute: 0, verified: true))]
        records.append(record(.external, "implemented", "verified", LifecycleActor(kind: .system, name: "external edit"), .init(minute: 30, verified: false)))
        records.append(record(.confirmed, "implemented", "implemented", robot, .init(minute: 40, transition: .completion)))
        records.append(record(.recovered, "implemented", "implementing", robot, .init(minute: 50, transition: .reopen)))
        let text = IssueLifecycleContext.text(featureInput(status: "implementing", delivery: .incomplete(missing: ["PR #9 not merged"]), .init(records: records)))
        check("a first sight is marked", has(text, "(none) → implemented by MarkView [first seen]"))
        check("an outside edit is marked unverified", has(text, "changed outside MarkView, unverified"))
        check("a confirmation by evidence is marked", has(text, "confirmed by evidence"))
        check("a recovered operation is marked", has(text, "finished after an interruption"))
    }

    func discrepanciesAreListed() {
        let unresolved = [record(.baseline, "", "implemented", robot, .init(minute: 0, verified: true)),
                          record(.external, "implemented", "verified", LifecycleActor(kind: .system, name: "external edit"), .init(minute: 30, verified: false))]
        let text = IssueLifecycleContext.text(featureInput(status: "verified", delivery: .complete(summary: ["ok"]), .init(records: unresolved,
                                                           discrepancies: ["GitHub issue #294 is closed but the feature is not verified"])))
        check("the caller's discrepancies are listed", has(text, "Discrepancies (not resolved):") && has(text, "- GitHub issue #294 is closed but the feature is not verified"))
        check("an unresolved outside edit is listed", has(text, "The status was changed outside MarkView (implemented → verified, 2027-01-15 08:30 UTC) and is unverified."))
        let clean = IssueLifecycleContext.text(featureInput(status: "implemented", delivery: .complete(summary: ["ok"])))
        check("no discrepancies reads as none", has(clean, "Discrepancies: none."))
        check("an empty history reads as none", has(clean, "History: none recorded."))
    }

    func unfinishedOperationIsListed() {
        let begin = record(.begin, "ready", "implementing", robot, .init(minute: 3))
        let text = IssueLifecycleContext.text(featureInput(status: "ready", delivery: .notCollected, .init(records: [begin])))
        check("an unfinished operation is listed", has(text, "An operation ready → implementing began 2027-01-15 08:03 UTC and is not closed"))
    }

    func blockedRequestsAreListed() {
        let rejected = record(.rejected, "implementing", "implemented", sessionAI, .init(minute: 12, missing: [.deliveryEvidence],
                              message: "implementing → implemented needs delivery evidence (all work merged)."))
        let stale = record(.rejected, "ready", "implementing", sessionAI, .init(minute: 13, message: "stale: the stored status is \"implementing\""))
        let text = IssueLifecycleContext.text(featureInput(status: "implementing", delivery: .incomplete(missing: ["PR #7 is not merged"]), .init(records: [rejected, stale])))
        check("blocked requests are listed", has(text, "Blocked requests (nothing was changed):"))
        check("a refusal names who asked and what was missing", has(text, "2027-01-15 08:12 UTC AI claude-code (s1) asked implementing → implemented: implementing → implemented needs delivery evidence") && has(text, "(missing: delivery-evidence)"))
        check("a stale request is listed too", has(text, "asked ready → implementing: stale: the stored status is \"implementing\""))
        check("the newest refusal comes first", text.range(of: "asked ready → implementing")!.lowerBound < text.range(of: "asked implementing → implemented")!.lowerBound)

        var many: [TransitionRecord] = []
        for index in 0..<5 { many.append(record(.rejected, "implementing", "implemented", sessionAI, .init(minute: index, message: "no \(index)"))) }
        let capped = IssueLifecycleContext.text(featureInput(status: "implementing", delivery: .notCollected, .init(records: many)))
        check("at most three refusals are shown", capped.components(separatedBy: "asked implementing → implemented").count - 1 == 3 && has(capped, "no 4") && !has(capped, "no 1"))

        let applied = record(.applied, "implementing", "implemented", robot, .init(minute: 300, transition: .completion))
        var old = [rejected]
        for index in 0..<13 { old.append(record(.applied, "a\(index)", "b\(index)", robot, .init(minute: 20 + index, transition: .spec))) }
        old.append(applied)
        let aged = IssueLifecycleContext.text(featureInput(status: "implemented", delivery: .complete(summary: ["ok"]), .init(records: old)))
        check("a refusal long before the latest records is not shown", has(aged, "Blocked requests: none recently."))
    }

    func registeredIsNotParticipating() {
        let sessions = [attachment("s-late", .init(tool: "codex", since: 9, via: .attached)),
                        attachment("s-early", .init(tool: "Claude Code", since: 5, via: .handoff, seen: 20))]
        let text = IssueLifecycleContext.text(featureInput(status: "implementing", delivery: .notCollected, .init(sessions: sessions)))
        check("the section says registration is not participation", has(text, "registered is not participating"))
        check("a session seen calling lifecycle tools shows when", has(text, "- s-early [Claude Code], handed off 2027-01-15 08:05 UTC: seen 2027-01-15 08:20 UTC"))
        check("a session never seen is registered but not seen", has(text, "- s-late [codex], attached 2027-01-15 08:09 UTC: registered but not seen"))
        check("sessions are listed earliest first", text.range(of: "s-early")!.lowerBound < text.range(of: "s-late")!.lowerBound)
        let none = IssueLifecycleContext.text(featureInput(status: "implementing", delivery: .notCollected))
        check("without a session it says how one joins", has(none, "Sessions: none attached.") && has(none, "markview_attach_issue(issue: \"export-pdf\")"))
        check("no linked GitHub issue is said so", has(none, "GitHub: no linked issue."))
    }

    func everyItemIsOneLine() {
        let messy = IssueContextInput(kind: .feature, issue: "export-pdf", title: "Export\n  to\tPDF " + String(repeating: "x", count: 300),
                                      status: " Implementing ", history: history([]), delivery: .incomplete(missing: ["line one\nline two"]))
        let text = IssueLifecycleContext.text(messy)
        check("a title is cut to one short line", text.components(separatedBy: "\n")[0].count < 130 && has(text, "Export to PDF xxx") && has(text, "…"))
        check("the status is normalised", has(text, "Status: implementing"))
        check("a delivery line is one line", has(text, "- line one line two"))
    }
}
