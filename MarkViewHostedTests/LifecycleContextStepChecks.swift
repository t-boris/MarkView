import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// Guidance, next steps and bugs (REQ-003).
extension LifecycleContextChecks {
    func guidanceIsShortAndComplete() {
        let guidance = IssueLifecycleContext.guidance
        check("the guidance fits 45 lines", lineCount(guidance) <= 45)
        check("the guidance is plain text", guidance.unicodeScalars.allSatisfy { $0.isASCII })
        for tool in ["markview_issue_context", "markview_attach_issue", "markview_set_status", "markview_set_bug_status",
                     "markview_get_feature", "markview_get_bug"] {
            check("the guidance names \(tool)", has(guidance, tool))
        }
        for status in FeatureVocabulary.featureStatuses + FeatureVocabulary.bugStatuses {
            check("the guidance names the status \(status)", has(guidance, status))
        }
        guidanceStatesWhoMayDoWhat(guidance)
    }

    private func guidanceStatesWhoMayDoWhat(_ guidance: String) {
        check("only a person forces a status, with a reason", has(guidance, "Only a person in the MarkView window can force a status, and only with a reason"))
        check("an AI never can, and by_user changes nothing", has(guidance, "You never can") && has(guidance, "by_user: true") && has(guidance, "does not make a request the person's"))
        check("it forbids claiming to be the person", has(guidance, "Never claim to be the person") && has(guidance, "approval"))
        check("start needs a handoff or markview_attach_issue", has(guidance, "start evidence") && has(guidance, "MarkView handed the issue to you") && has(guidance, "you called markview_attach_issue"))
        check("feature completion follows landing and bug completion follows required delivery", has(guidance, "implemented is recorded") && has(guidance, "default branch") && has(guidance, "required checks") && has(guidance, "release"))
        check("an AI request succeeds only on complete evidence", has(guidance, "succeeds only when that evidence is complete"))
        guidanceStatesWhatCompletesAndReopens(guidance)
    }

    private func guidanceStatesWhatCompletesAndReopens(_ guidance: String) {
        check("unknown evidence is never completion", has(guidance, "never completion") && has(guidance, "unknown is not done"))
        check("acceptance needs evidence text and ticked criteria", has(guidance, "needs your evidence text") && has(guidance, "every acceptance criterion") && has(guidance, "criteria_done"))
        check("reopening needs a human reason or regression_of", has(guidance, "reopens an issue with a reason") && has(guidance, "regression_of"))
        check("a failing check alone reopens nothing", has(guidance, "A failing check alone reopens nothing"))
        check("a duplicate or invalid bug closes with its evidence", has(guidance, "duplicate_of") && has(guidance, "validity check"))
        check("status fields are never edited by hand", has(guidance, "Never edit a status in the Markdown files") && has(guidance, "unverified"))
        check("a refused request is not retried by another route", has(guidance, "A refused request says what is missing") && has(guidance, "another route"))
    }

    func featureBeingImplementedListsWhatIsOutstanding() {
        let records = [
            record(.baseline, "", "ready", robot, .init(minute: 0, verified: true)),
            record(.applied, "ready", "implementing", robot, .init(minute: 5, transition: .start)),
        ]
        let incomplete = DeliveryVerdict.incomplete(missing: ["PR #7 is not merged", "2 checks pending"])
        let text = IssueLifecycleContext.text(featureInput(status: "implementing", delivery: incomplete, .init(records: records, criteria: false,
                                                           sessions: [attachment("s1", .init(via: .handoff, seen: 20))], links: ["#294", "#301"])))
        check("the context names the issue, title and status", has(text, "Feature export-pdf: Export to PDF") && has(text, "Status: implementing"))
        check("it states the completion label", has(text, "Completion: not complete"))
        check("it says delivery is incomplete", has(text, "Outstanding work: delivery evidence is incomplete."))
        check("it lists every missing item", has(text, "- PR #7 is not merged") && has(text, "- 2 checks pending"))
        check("it says whether the criteria are ticked", has(text, "Acceptance criteria: not all ticked."))
        check("it points at the status tool for a feature", has(text, "request one with markview_set_status"))
        check("completion lists what is still unmet", has(text, "- implementing → implemented (completion): needs delivery evidence (incomplete; see Outstanding work)."))
        check("archiving is offered with nothing missing", has(text, "- implementing → archived (cancellation, not a completion): nothing missing."))
        check("an AI is not offered the human-only step back", !has(text, "implementing → ready"))
        check("an AI is never shown the override", !text.lowercased().contains("override") && !text.lowercased().contains("force"))
        check("it says anything else is the person's", has(text, "Anything else is the person's to change in the MarkView window."))
        check("it lists the GitHub links", has(text, "GitHub: #294, #301"))
        check("the output is deterministic", text == IssueLifecycleContext.text(featureInput(status: "implementing", delivery: incomplete, .init(records: records, criteria: false,
                                                                                             sessions: [attachment("s1", .init(via: .handoff, seen: 20))], links: ["#294", "#301"]))))
    }

    func personAndMarkViewSeeTheirOwnSteps() {
        let human = IssueLifecycleContext.text(featureInput(status: "implementing", delivery: .incomplete(missing: ["PR #7 is not merged"]), .init(actor: .human)))
        check("a person is told about the override and its reason", has(human, "override") && has(human, "writing a reason"))
        check("a person sees the step back with its reason", has(human, "- implementing → ready (step back): needs a reason (written by the person)."))
        check("a person is not told that the person decides", !has(human, "Anything else is the person's"))
        let agent = IssueLifecycleContext.text(featureInput(status: "implementing", delivery: .incomplete(missing: []), .init(actor: .system)))
        check("MarkView's own workflow gets its own header", has(agent, "Next steps open to MarkView:") && !has(agent, "override"))
    }

    func deliveryVerdictsAreNamed() {
        let unknown = IssueLifecycleContext.text(featureInput(status: "implementing", delivery: .unknown(reasons: ["GitHub could not be read", "no workflow run found"])))
        check("unknown delivery is named as such", has(unknown, "delivery evidence is unknown (unknown is never completion)"))
        check("the reasons are listed", has(unknown, "- GitHub could not be read") && has(unknown, "- no workflow run found"))
        check("completion is shown as unmet with the unknown verdict", has(unknown, "needs delivery evidence (unknown; see Outstanding work)"))

        let complete = IssueLifecycleContext.text(featureInput(status: "implementing", delivery: .complete(summary: ["PR #7 merged", "release v5.36.0"])))
        check("complete delivery says nothing is missing", has(complete, "Outstanding work: no delivery evidence is missing.") && has(complete, "- PR #7 merged"))
        check("completion is then open with nothing missing", has(complete, "- implementing → implemented (completion): nothing missing."))
    }

    func acceptanceAsksForEvidenceAndCriteria() {
        // Acceptance: implemented → verified needs the AI's evidence text and every criterion ticked (DEC-008).
        let done = DeliveryVerdict.complete(summary: ["PR #7 merged"])
        let ticked = IssueLifecycleContext.text(featureInput(status: "implemented", delivery: done, .init(criteria: true, label: "verified completion")))
        let notTicked = IssueLifecycleContext.text(featureInput(status: "implemented", delivery: done, .init(criteria: false)))
        let unchecked = IssueLifecycleContext.text(featureInput(status: "implemented", delivery: done, .init(criteria: nil)))
        check("acceptance asks for the verification text", has(ticked, "implemented → verified (acceptance): needs acceptance evidence (your verification text, and every acceptance criterion ticked: all ticked)"))
        check("it reports unticked criteria", has(notTicked, "every acceptance criterion ticked: not all ticked") && has(notTicked, "Acceptance criteria: not all ticked."))
        check("it reports criteria it did not check", has(unchecked, "every acceptance criterion ticked: not checked"))
        check("it shows the completion label", has(ticked, "Completion: verified completion"))
        check("reopening needs a regression report for an AI", has(ticked, "implemented → implementing (reopen): needs regression evidence (a bug report whose regression_of names export-pdf)."))
        check("archiving after completion keeps the completion", has(ticked, "implemented → archived (archive, keeps the completion): nothing missing."))
    }

    func startEvidenceIsAHandoffOrASession() {
        // Start evidence comes from a handoff or an attached session (DEC-011).
        let none = IssueLifecycleContext.text(featureInput(status: "ready", delivery: .notCollected))
        check("start without a session needs attaching", has(none, "- ready → implementing (start): needs start evidence (no handoff and no attached session yet: call markview_attach_issue)."))
        check("the specification stages an AI may set are grouped", has(none, "- Within the specification: idea, exploring, draft, review (no evidence needed)."))
        check("resolving is not offered to an AI", !has(none, "resolving"))
        let attached = IssueLifecycleContext.text(featureInput(status: "ready", delivery: .notCollected, .init(sessions: [attachment("s2", .init(since: 9))])))
        check("an attached session is start evidence", has(attached, "- ready → implementing (start): nothing missing."))
        let elsewhere = IssueLifecycleContext.text(featureInput(status: "ready", delivery: .notCollected, .init(sessions: [attachment("s2", .init(issue: "other-feature"))])))
        check("a session attached to another issue is not start evidence", has(elsewhere, "ready → implementing (start): needs start evidence"))
        check("and it is not listed here", has(elsewhere, "Sessions: none attached"))
        let personText = IssueLifecycleContext.text(featureInput(status: "ready", delivery: .notCollected, .init(actor: .human)))
        check("a person sees every specification stage in vocabulary order", has(personText, "- Within the specification: idea, exploring, draft, review, resolving (no evidence needed)."))
    }

    func statusesWithoutDeliveryTracking() {
        let before = IssueLifecycleContext.text(featureInput(status: "idea", delivery: .notCollected))
        check("delivery is not tracked before work starts", has(before, "Outstanding work: delivery is not tracked at status idea"))
        let archived = IssueLifecycleContext.text(featureInput(status: "archived", delivery: .notCollected))
        check("nothing is open to an AI on an archived feature", has(archived, "- none from archived; ask the person."))
        let odd = IssueLifecycleContext.text(featureInput(status: "done", delivery: .complete(summary: ["x"])))
        check("a status outside the vocabulary is unknown state", has(odd, "Status \"done\" is not a feature status (unknown state)") && has(odd, "only a person can move"))
        check("no next steps are invented for it", !has(odd, "Next steps"))
    }

    func bugsNameTheirOwnSteps() {
        let open = IssueLifecycleContext.text(bugInput(status: "open"))
        check("a bug names itself and its tool", has(open, "Bug BUG-012: Crash on export") && has(open, "request one with markview_set_bug_status"))
        check("fixing needs start evidence", has(open, "- open → fixing (start): needs start evidence"))
        check("closing without a fix needs duplicate_of or validity", has(open, "- open → closed (closed without a fix, not a completion): needs cancellation evidence (duplicate_of, or the validity check's finding)."))
        check("a bug has no criteria line", !has(open, "Acceptance criteria"))
        let fixed = IssueLifecycleContext.text(bugInput(status: "fixed", delivery: .complete(summary: ["fix merged"])))
        check("closing after a fix asks only for the verification text", has(fixed, "- fixed → closed (acceptance): needs acceptance evidence (your verification text)."))
        check("a fixed bug reopens only with a regression report", has(fixed, "fixed → open (reopen): needs regression evidence (a bug report whose regression_of names BUG-012)."))
        let fixing = IssueLifecycleContext.text(bugInput(status: "fixing", delivery: .incomplete(missing: ["fix not merged"]), sessions: [attachment("b1", .init(issue: "BUG-012", kind: .bug))]))
        check("an AI may put a bug back to open", has(fixing, "- fixing → open (step back): nothing missing."))
        check("fixing → fixed waits for delivery", has(fixing, "- fixing → fixed (completion): needs delivery evidence (incomplete; see Outstanding work)."))
        check("a bug has the lowercase kind in the next-step order", fixing.range(of: "fixing → open")!.lowerBound < fixing.range(of: "fixing → fixed")!.lowerBound)
    }
}
