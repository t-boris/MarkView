import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// Discrepancies, automatic completion and workflows with other status names (feature-3).
extension CompletionChecks {
    func discrepanciesStayUntilResolved() {
        do {
            let rig = completedFeature()
            check("a verified issue with its evidence shows nothing", rig.discrepancies(done).isEmpty && rig.discrepancies().isEmpty)
            check("an issue with no history shows nothing yet", Rig("implemented").discrepancies(done).isEmpty)
        }

        do {
            let rig = completedFeature()
            let incomplete = rig.discrepancies(notDone)
            check("a failing check on a verified issue is a regression candidate", kinds(incomplete) == [.regressionCandidate])
            check("it names the missing evidence", incomplete.first?.message.contains("required check Build failed") == true)
            check("and says nothing was reopened", incomplete.first?.message.contains("does not reopen") == true)
            check("it reopens nothing", rig.actions(notDone).isEmpty && rig.state(notDone) != .notComplete)
            let unavailable = rig.discrepancies(cannotTell)
            check("unavailable evidence is told apart from a failure", kinds(unavailable) == [.regressionCandidate]
                  && unavailable.first?.message.contains("cannot be checked now") == true)
            check("complete evidence shows nothing", rig.discrepancies(done).isEmpty)
        }
    }

    func unprovenCompletionsAreListed() {
        do {
            let rig = completedFeature()
            rig.edit("verified")
            let found = rig.discrepancies()
            check("an unrecorded edit is a discrepancy", kinds(found) == [.unverifiedEdit])
            check("it names both statuses", found.first?.message.contains("implemented to verified") == true)
            check("complete evidence confirms it, so nothing is listed", rig.discrepancies(done).isEmpty)
            rig.run(rig.actions())
            check("the recorded edit stays listed until resolved", kinds(rig.discrepancies(notDone)) == [.unverifiedEdit])
            rig.run(rig.actions(done))
            check("a confirmation resolves it", rig.discrepancies(done).isEmpty && rig.discrepancies().isEmpty)
        }

        do {
            let rig = overriddenFeature()
            let found = rig.discrepancies(notDone)
            check("an override is completed without evidence", kinds(found) == [.completedWithoutEvidence])
            check("it says why", found.first?.message.contains("override") == true && found.first?.message.contains("required check Build failed") == true)
            check("with no evidence collected it says so", rig.discrepancies().first?.message.contains("not collected") == true)
            check("complete evidence resolves it", rig.discrepancies(done).isEmpty)
        }

        do {
            let rig = Rig("implemented")
            rig.service.recordBaseline(.feature, "f", status: "implemented")
            check("a completed issue found at first sight is completed without evidence", kinds(rig.discrepancies()) == [.completedWithoutEvidence])
            check("complete evidence resolves it", rig.discrepancies(done).isEmpty)
        }

        do {
            let rig = Rig("done")
            rig.service.recordBaseline(.feature, "f", status: "done")
            check("a status outside the vocabulary is listed", kinds(rig.discrepancies()) == [.unverifiedEdit] && rig.discrepancies().first?.message.contains("\"done\"") == true)
            let cancelledBug = Rig("open", kind: .bug)
            cancelledBug.move("closed", claude, .init(evidence: LifecycleEvidence(cancellation: .duplicate(of: "BUG-002"))))
            check("a cancellation is not a discrepancy", cancelledBug.discrepancies(notDone).isEmpty)
            let working = Rig("ready")
            working.service.recordBaseline(.feature, "f", status: "ready")
            check("unfinished work with failing evidence is not a regression", working.discrepancies(notDone).isEmpty)
        }
    }

    func repeatedPassesSettle() {
        let rig = Rig("implemented")
        for _ in 0..<3 { rig.run(rig.actions(done)) }
        check("repeated passes settle: baseline, then confirmation", IssueCompletion.isVerified(rig.state()) && rig.history.changes.count == 1)
        check("one confirmation only", rig.history.records.filter { $0.phase == .confirmed }.count == 1)
        check("nothing left", rig.actions(done).isEmpty && rig.discrepancies(done).isEmpty)
    }

    func onlyActiveStatusesCompleteByThemselves() {
        check("a feature being implemented completes to implemented", IssueReconciler.completionTarget(kind: .feature, status: "implementing") == "implemented")
        check("a bug being fixed completes to fixed", IssueReconciler.completionTarget(kind: .bug, status: "fixing") == "fixed")
        check("the status is normalised", IssueReconciler.completionTarget(kind: .bug, status: " Fixing ") == "fixed")
        for status in ["idea", "exploring", "draft", "review", "resolving", "ready", "implemented", "verified", "archived", "done", "in-progress", ""] {
            check("a feature in \(status.isEmpty ? "(none)" : status) completes by itself to nothing", IssueReconciler.completionTarget(kind: .feature, status: status) == nil)
        }
        for status in ["open", "fixed", "closed", "done", ""] {
            check("a bug in \(status.isEmpty ? "(none)" : status) completes by itself to nothing", IssueReconciler.completionTarget(kind: .bug, status: status) == nil)
        }
        check("a feature status is not read as a bug status", IssueReconciler.completionTarget(kind: .bug, status: "implementing") == nil
              && IssueReconciler.completionTarget(kind: .feature, status: "fixing") == nil)
    }

        private func renamed(_ definition: IssueLifecycleDefinition, _ names: [String: String]) -> IssueLifecycleDefinition {
            IssueLifecycleDefinition(
                statuses: definition.statuses.map { WorkflowStatus(id: names[$0.id] ?? $0.id, role: $0.role) },
                rules: definition.rules.map { LifecycleRule(from: Set($0.from.map { names[$0] ?? $0 }), to: names[$0.to] ?? $0.to, kind: $0.kind, needs: $0.needs) })
        }

    func renamedStatusesBehaveByRole() {
        var custom = ProjectWorkflow.standard
        custom.bug = renamed(custom.bug, ["open": "todo", "fixing": "doing", "fixed": "done", "closed": "accepted"])
        func request(_ from: String, _ to: String, _ actor: LifecycleActor, evidence: LifecycleEvidence = .none, reason: String? = nil) -> TransitionRequest {
            TransitionRequest(kind: .bug, issue: "BUG-001", from: from, to: to, actor: actor, reason: reason, evidence: evidence, workflow: custom)
        }
        let rig = Rig("todo", kind: .bug)
        check("work starts under the renamed statuses", rig.service.apply(request("todo", "doing", claude, evidence: start)).isApplied)
        check("and completes on evidence", rig.service.apply(request("doing", "done", app, evidence: delivered)).isApplied)
        let state = IssueCompletion.state(kind: .bug, status: "done", history: rig.history, deliveryNow: nil, workflow: custom)
        check("a completion under renamed statuses is verified", IssueCompletion.isVerified(state))
        check("a renamed completed status is a completed-or-archived one by role", IssueCompletion.isCompletedOrArchived(.bug, "accepted", in: custom)
              && !IssueCompletion.isCompletedOrArchived(.bug, "doing", in: custom))
        check("the old names are not statuses of that workflow", unknownReason(IssueCompletion.state(kind: .bug, status: "fixed", history: rig.history, deliveryNow: nil, workflow: custom)) != nil)
        check("the reconciler finds the completion target of the renamed active status", IssueReconciler.completionTarget(kind: .bug, status: "doing", workflow: custom) == "done"
              && IssueReconciler.completionTarget(kind: .bug, status: "fixing", workflow: custom) == nil)
        let reopened = rig.service.apply(request("done", "todo", boris, reason: "It came back"))
        check("a person reopens a completed status into an unstarted one", reopened.isApplied && rig.history.lastChange?.transitionKind == .reopen)
    }

    func completionTargetFollowsTheProcess() {
        // The completion target of an item follows the process it follows (BUG-108).
        var processes = ProjectWorkflow.standard
        var own = ProcessTemplate.quickFeature.variant(kind: .feature, id: "quick-feature", in: processes)
        own.rules = own.rules!.filter { $0.kind != .completion || $0.needs[.system] == nil }
        own.rules!.append(LifecycleRule(from: ["implementing"], to: "implemented", kind: .completion, needs: [.human: [.deliveryEvidence]]))
        processes.variants.append(own)
        check("a process that does not let MarkView complete an item has no completion target of its own",
              IssueReconciler.completionTarget(kind: .feature, status: "implementing", workflow: processes) == "implemented"
              && IssueReconciler.completionTarget(kind: .feature, status: "implementing", workflow: processes, variantID: "quick-feature") == nil)
    }

    func replacedStatusKeepsOrLosesCompletion() {
        do {
            // The workflow loses "implemented": a person moves the item to "verified" (DEC-021, DEC-029).
            let rig = Rig("implementing")
            rig.move("implemented", app, .init(evidence: delivered))
            check("the item is verified complete before the change", IssueCompletion.isVerified(IssueCompletion.state(kind: .feature, status: "implemented", history: rig.history, deliveryNow: nil)))
            let moved = rig.service.applyReplacement(.feature, "f", .init(from: "implemented", to: "verified", reason: "implemented was removed", workflowRevision: 2), actor: boris)
            check("a replacement into another completed status moves the item", moved.isApplied && rig.status == "verified")
            check("it keeps its verified completion", IssueCompletion.isVerified(IssueCompletion.state(kind: .feature, status: "verified", history: rig.history, deliveryNow: nil)))
        }

        do {
            // A replacement into a completed status of an item that was not completed has no evidence behind it.
            let rig = Rig("draft")
            let moved = rig.service.applyReplacement(.feature, "f", .init(from: "draft", to: "implemented", reason: "draft was removed", workflowRevision: 2), actor: boris)
            check("a replacement can move an unfinished item", moved.isApplied && rig.status == "implemented")
            check("a replacement is never delivery evidence", !IssueCompletion.isVerified(IssueCompletion.state(kind: .feature, status: "implemented", history: rig.history, deliveryNow: nil)))
            let toDraft = Rig("implemented")
            toDraft.move("implementing", boris, .init(reason: "back"))
            let replaced = toDraft.service.applyReplacement(.feature, "f", .init(from: "implementing", to: "ready", reason: "implementing was removed", workflowRevision: 2), actor: boris)
            check("a replacement into an unfinished status leaves no completion", replaced.isApplied && IssueCompletion.state(kind: .feature, status: "ready", history: toDraft.history, deliveryNow: nil) == .notComplete)
        }
    }
}
