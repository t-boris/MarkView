import Foundation
import XCTest
@testable import MarkView

extension EditorHostTests {
    func testIssueLifecycleDisplay() {
        LifecycleDisplayChecks().run()
    }
}

/// One record of an issue's history, `minute` minutes after the start of the checks.
private struct Entry {
    let phase: TransitionRecord.Phase
    let from: String
    let to: String
    let actor: LifecycleActor
    let minute: Int
    var kind: IssueKind = .feature
    var issue = "export-pdf"
    var command = ""
    var reason: String?
    var transition: TransitionKind?
    var override = false
    var bypassed: [LifecycleCondition] = []
    var missing: [LifecycleCondition] = []
    var evidence: [String] = []
    var message: String?
    var verified: Bool?
    var target: String?
    var outcome: GitHubWriteOutcome?
    var id = UUID()

    static let start = Date(timeIntervalSince1970: 1_800_000_000)   // 2027-01-15 08:00 UTC
    static func time(_ minutes: Int) -> Date { start.addingTimeInterval(Double(minutes) * 60) }

    var record: TransitionRecord {
            TransitionRecord(id: id, phase: phase, command: command.isEmpty ? UUID().uuidString : command, kind: kind, issue: issue, from: from, to: to,
                             actor: actor, at: Self.time(minute), reason: reason, transitionKind: transition, override: override, bypassed: bypassed,
                             missing: missing, evidence: evidence, message: message, verified: verified, target: target, githubOutcome: outcome)
    }
}

/// What the history section is asked to show.
private struct ShownHistory {
    let records: [TransitionRecord]
    let status: String
    var kind: IssueKind = .feature
    var issue = "export-pdf"
    var completion = "not complete"
    var notes: [String] = []

    var display: IssueLifecycleDisplay {
            IssueLifecycleDisplay.make(.init(kind: kind, issue: issue, status: status, history: IssueHistory(kind: kind, issue: issue, all: records),
                                             completion: completion, discrepancies: notes))
    }
}

/// The history, blocked requests, GitHub outcomes and offered actions of an issue's lifecycle section.
private struct LifecycleDisplayChecks: NamedChecks {
    let person = LifecycleActor.human("Boris")
    let agent = LifecycleActor.ai("Claude Code", session: "s1")
    let robot = LifecycleActor.system("MarkView")

    private func at(_ minutes: Int) -> Date { Entry.time(minutes) }

    func run() {
        checkAppliedTransitions()
        checkOverrides()
        checkBlockedRequests()
        checkDiscrepancies()
        checkGitHubOutcomes()
        checkOfferedActions()
        checkBounds()
        checkVariants()
        checkProcessWithOwnTransitions()
    }

    private func checkAppliedTransitions() {
        let applied = Entry(phase: .applied, from: "implementing", to: "implemented", actor: robot, minute: 30, reason: "All work merged.", transition: .completion,
                             evidence: ["PR #12 merged", "checks passed on 4f3a9c1"]).record
        let d = ShownHistory(records: [Entry(phase: .baseline, from: "", to: "implementing", actor: robot, minute: 0).record, applied], status: "implemented", completion: "verified completion").display
        let row = d.history.first
        check("an applied transition names the previous and the resulting status", row?.headline == "implementing → implemented")
        check("an applied transition names the actor", row?.actor == "MarkView")
        check("an applied transition carries its time", row?.time == at(30))
        check("an applied transition shows the reason", row?.notes.contains("Reason: All work merged.") == true)
        check("an applied transition lists each piece of evidence",
              row?.notes.contains("Evidence: PR #12 merged") == true && row?.notes.contains("Evidence: checks passed on 4f3a9c1") == true)
        check("an applied transition names the kind of step", row?.notes.contains("Step: completion") == true)
        check("history reads newest first", d.history.map(\.headline) == ["implementing → implemented", "first seen: implementing"])
        check("the first sight is a baseline row", d.history.last?.notes.first == "First seen by MarkView; the history starts here.")
        check("the completion label is kept", d.completion == "verified completion" && d.status == "implemented")
        check("an AI actor reads with its tool and session",
              ShownHistory(records: [Entry(phase: .applied, from: "ready", to: "implementing", actor: agent, minute: 1, transition: .start).record], status: "implementing").display.history.first?.actor == "AI Claude Code (s1)")
        check("a person actor reads with the name",
              ShownHistory(records: [Entry(phase: .applied, from: "draft", to: "review", actor: person, minute: 1, transition: .spec).record], status: "review").display.history.first?.actor == "person Boris")
    }

    private func checkOverrides() {
        let forced = Entry(phase: .applied, from: "implementing", to: "implemented", actor: person, minute: 40, reason: "Shipped by hand, CI is down.", transition: .completion,
                            override: true, bypassed: [.deliveryEvidence, .reason]).record
        let d = ShownHistory(records: [forced], status: "implemented", completion: "completed by an override, not verified").display
        let row = d.history.first
        check("an override is marked", row?.tone == .override)
        check("an override shows its reason", row?.notes.contains("Reason: Shipped by hand, CI is down.") == true)
        check("an override names the conditions it bypassed",
              row?.notes.first == "Override by a person, bypassed: delivery evidence; a reason.")
        check("an override without bypassed conditions is still marked",
              ShownHistory(records: [Entry(phase: .applied, from: "draft", to: "ready", actor: person, minute: 1, reason: "x", override: true).record], status: "ready").display.history.first?.notes.first == "Override by a person.")
        check("a normal step is not marked as an override",
              ShownHistory(records: [Entry(phase: .applied, from: "draft", to: "review", actor: person, minute: 1, transition: .spec).record], status: "review").display.history.first?.tone == .normal)
    }

    private func checkBlockedRequests() {
        let blocked = Entry(phase: .rejected, from: "implementing", to: "implemented", actor: agent, minute: 50, missing: [.deliveryEvidence],
                             message: "implemented needs delivery evidence: PR #12 is not merged.").record
        let d = ShownHistory(records: [Entry(phase: .applied, from: "ready", to: "implementing", actor: agent, minute: 10, transition: .start).record, blocked], status: "implementing").display
        check("a blocked request is listed apart from the history", d.blocked.count == 1 && d.history.count == 1)
        check("a blocked request says nothing changed", d.blocked.first?.headline == "asked implementing → implemented, nothing changed")
        check("a blocked request explains why", d.blocked.first?.notes.first == "implemented needs delivery evidence: PR #12 is not merged.")
        check("a blocked request names the missing evidence", d.blocked.first?.notes.contains("Missing: delivery evidence") == true)
        check("a blocked request is tagged blocked", d.blocked.first?.tone == .blocked)
        check("blocked requests are capped and newest first",
              ShownHistory(records: (0..<9).map { Entry(phase: .rejected, from: "open", to: "fixed", actor: agent, minute: $0, kind: .bug, issue: "BUG-1", command: "c\($0)").record }, status: "open", kind: .bug, issue: "BUG-1").display.blocked.map(\.time)
                == [8, 7, 6, 5, 4].map(at))
    }

    private func checkDiscrepancies() {
        let outside = Entry(phase: .external, from: "implementing", to: "implemented", actor: LifecycleActor.system("Markdown edit"), minute: 60, verified: false).record
        let d = ShownHistory(records: [Entry(phase: .applied, from: "ready", to: "implementing", actor: agent, minute: 10, transition: .start).record, outside], status: "implemented",
                        completion: "status edited outside MarkView, not verified").display
        check("an outside edit is a discrepancy until confirmed",
              d.discrepancies.contains { $0.contains("changed outside MarkView") && $0.contains("implementing → implemented") && $0.contains("unverified") })
        check("an outside edit is shown in the history as unverified",
              d.history.first?.tone == .external && d.history.first?.notes.first == "Changed outside MarkView. Unverified until delivery evidence confirms it.")

        let confirmed = Entry(phase: .confirmed, from: "implemented", to: "implemented", actor: robot, minute: 70, evidence: ["PR #12 merged"], message: "Evidence confirms the status.").record
        let after = ShownHistory(records: [outside, confirmed], status: "implemented", completion: "verified completion").display
        check("a confirmation closes the discrepancy", after.discrepancies.isEmpty)
        check("a confirmation is shown as evidence-backed", after.history.first?.tone == .success && after.history.first?.notes.contains("Confirmed by evidence.") == true)

        let pending = Entry(phase: .begin, from: "implementing", to: "implemented", actor: robot, minute: 80).record
        check("an operation that never closed is a discrepancy",
              ShownHistory(records: [pending], status: "implementing").display.discrepancies.contains { $0.contains("began") && $0.contains("not closed") })
        check("caller discrepancies are kept", ShownHistory(records: [], status: "implemented", notes: ["GitHub #294 is closed, but export-pdf is not verified complete."]).display.discrepancies
              == ["GitHub #294 is closed, but export-pdf is not verified complete."])
        check("a clean history has no discrepancies", ShownHistory(records: [Entry(phase: .applied, from: "draft", to: "review", actor: person, minute: 1, transition: .spec).record], status: "review").display.discrepancies.isEmpty)
        check("a begin record alone is not a history row", ShownHistory(records: [pending], status: "implementing").display.history.isEmpty)
    }

    private func checkGitHubOutcomes() {
        let rows = ShownHistory(records: [
            Entry(phase: .github, from: "implemented", to: "implemented", actor: robot, minute: 90, command: "g1", message: "closed and confirmed", target: "#294", outcome: .confirmed).record,
            Entry(phase: .github, from: "implemented", to: "implemented", actor: robot, minute: 91, command: "g2", message: "GitHub refused", target: "#295", outcome: .failed).record,
            Entry(phase: .github, from: "implemented", to: "implemented", actor: robot, minute: 92, command: "g3", message: "no answer", target: "#296", outcome: .unconfirmed).record,
        ], status: "implemented").display.github
        check("GitHub outcomes are listed newest first", rows.map(\.time) == [92, 91, 90].map(at))
        check("a confirmed write reads as confirmed", rows.last?.headline == "GitHub #294: confirmed" && rows.last?.tone == .success)
        check("a failed write reads as failed", rows[1].headline == "GitHub #295: failed" && rows[1].tone == .failure)
        check("an unconfirmed write is neither success nor failure", rows.first?.headline == "GitHub #296: not confirmed (the outcome is unknown)" && rows.first?.tone == .unconfirmed)
        check("a GitHub row keeps the message", rows[1].notes == ["GitHub refused"])
        check("GitHub records are not part of the status history",
              ShownHistory(records: [Entry(phase: .github, from: "implemented", to: "implemented", actor: robot, minute: 90, target: "#294", outcome: .confirmed).record], status: "implemented").display.history.isEmpty)
    }

    private func checkOfferedActions() {
        check("an implemented feature can be accepted", IssueLifecycleDisplay.acceptStatus(kind: .feature, status: "implemented") == "verified")
        check("a fixed bug can be accepted", IssueLifecycleDisplay.acceptStatus(kind: .bug, status: "fixed") == "closed")
        check("nothing else is accepted", ["idea", "exploring", "draft", "review", "resolving", "ready", "implementing", "verified", "archived"]
                .allSatisfy { IssueLifecycleDisplay.acceptStatus(kind: .feature, status: $0) == nil }
              && ["open", "fixing", "closed"].allSatisfy { IssueLifecycleDisplay.acceptStatus(kind: .bug, status: $0) == nil })
        check("a completed feature reopens into implementing",
              IssueLifecycleDisplay.reopenStatus(kind: .feature, status: "implemented") == "implementing" && IssueLifecycleDisplay.reopenStatus(kind: .feature, status: "verified") == "implementing")
        check("a completed bug reopens into open",
              IssueLifecycleDisplay.reopenStatus(kind: .bug, status: "fixed") == "open" && IssueLifecycleDisplay.reopenStatus(kind: .bug, status: "closed") == "open")
        check("unfinished work is not reopened", IssueLifecycleDisplay.reopenStatus(kind: .feature, status: "implementing") == nil && IssueLifecycleDisplay.reopenStatus(kind: .bug, status: "open") == nil)
        check("only completed statuses are checked against the evidence",
              ShownHistory(records: [], status: "implemented").display.canCheckEvidence && ShownHistory(records: [], status: "fixed", kind: .bug, issue: "BUG-1").display.canCheckEvidence
                && !ShownHistory(records: [], status: "implementing").display.canCheckEvidence && !ShownHistory(records: [], status: "open", kind: .bug, issue: "BUG-1").display.canCheckEvidence)
        check("the display carries the actions with the status", ShownHistory(records: [], status: "Implemented").display.acceptTarget == "verified" && ShownHistory(records: [], status: "Implemented").display.status == "implemented")
    }

    private func checkBounds() {
        let many = (0..<45).map { Entry(phase: .applied, from: "draft", to: "review", actor: person, minute: $0, command: "c\($0)", transition: .spec).record }
        let d = ShownHistory(records: many, status: "review").display
        check("the history shows the latest rows only", d.history.count == IssueLifecycleDisplay.historyLimit && d.history.first?.time == at(44))
        check("row ids are unique", Set(d.history.map(\.id)).count == d.history.count)
    }
}

// MARK: Variant, note start and delivery event (feature-3)

extension LifecycleDisplayChecks {

    private func variantWorkflow() -> ProjectWorkflow {
        var workflow = ProjectWorkflow.standard
        workflow.variants.append(VariantTemplate.manualWork.variant(kind: .feature, id: "by-hand"))
        var confirmed = VariantTemplate.directToMain.variant(kind: .feature, id: "installed")
        confirmed.delivery = .humanConfirmed(name: "installed")
        workflow.variants.append(confirmed)
        return workflow
    }

    private func checkVariants() {
        let workflow = variantWorkflow()
        func make(_ status: String, variant: String?, _ records: [TransitionRecord] = []) -> IssueLifecycleDisplay {
            IssueLifecycleDisplay.make(.init(kind: .feature, issue: "export-pdf", status: status, history: IssueHistory(kind: .feature, issue: "export-pdf", all: records),
                                       completion: "not complete", workflow: workflow, variantID: variant))
        }
        let standard = make("ready", variant: nil)
        check("the standard variant is shown by default", standard.variantID == StandardWorkflow.featureVariantID && standard.variantName == "Standard feature")
        check("the standard variant offers no start by note", !standard.canStartWithNote)
        check("a variant that accepts a note offers one before the start", make("ready", variant: "by-hand").canStartWithNote)
        check("but not once the work is under way", !make("implementing", variant: "by-hand").canStartWithNote)
        check("a person-only variant still offers accepting an implemented item", make("implemented", variant: "by-hand").acceptTarget == "verified")
        let installed = make("implementing", variant: "installed")
        check("a variant with a delivery event a person confirms offers the confirmation", installed.eventToConfirm == "installed" && !installed.eventConfirmed)
        let confirmation = Entry(phase: .evidence, from: "", to: "", actor: person, minute: 5, target: "installed").record
        var recorded = confirmation
        recorded.humanEvidence = .delivery
        check("a recorded confirmation is shown as confirmed", make("implementing", variant: "installed", [recorded]).eventConfirmed)
        check("a variant without a delivery event offers no confirmation", make("implementing", variant: nil).eventToConfirm == nil)
        check("reopening goes to the active status by role", IssueLifecycleDisplay.reopenStatus(kind: .feature, status: "verified", workflow: workflow) == "implementing"
              && IssueLifecycleDisplay.reopenStatus(kind: .bug, status: "closed", workflow: workflow) == "open")
        check("only a completed status can be reopened", IssueLifecycleDisplay.reopenStatus(kind: .feature, status: "ready", workflow: workflow) == nil
              && IssueLifecycleDisplay.reopenStatus(kind: .feature, status: "archived", workflow: workflow) == nil)
    }

    private func checkProcessWithOwnTransitions() {
        // A process with transitions of its own (BUG-108): accepting, reopening and starting by a note follow the item's process.
        var withProcess = ProjectWorkflow.standard
        var own = ProcessTemplate.quickFeature.variant(kind: .feature, id: "quick-feature", in: withProcess)
        own.rules = own.rules!.filter { $0.kind != .acceptance }
        withProcess.variants.append(own)
        check("a process without an acceptance step offers none, while the standard feature does",
              IssueLifecycleDisplay.acceptStatus(kind: .feature, status: "implemented", workflow: withProcess, variantID: "quick-feature") == nil
              && IssueLifecycleDisplay.acceptStatus(kind: .feature, status: "implemented", workflow: withProcess, variantID: StandardWorkflow.featureVariantID) == "verified"
              && IssueLifecycleDisplay.acceptStatus(kind: .feature, status: "implemented", workflow: withProcess) == "verified")
        check("a process reopens a completed item through its own transitions",
              IssueLifecycleDisplay.reopenStatus(kind: .feature, status: "implemented", workflow: withProcess, variantID: "quick-feature") == "implementing")
        let noted = IssueLifecycleDisplay.make(.init(kind: .feature, issue: "small", status: "ready", history: IssueHistory(kind: .feature, issue: "small", all: []),
                                               completion: "", workflow: withProcess, variantID: "quick-feature"))
        check("the display of an item shows the process it follows and its note start", noted.variantID == "quick-feature" && noted.variantName == "Quick feature"
              && noted.canStartWithNote)
    }
}
