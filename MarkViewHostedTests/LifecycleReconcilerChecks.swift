import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// Reconciler actions (REQ-005, DEC-015, DEC-009, Q-008).
extension CompletionChecks {
    func firstSightIsABaselineThenAConfirmation() {
        let rig = Rig("implemented")
        check("an issue never seen gets a baseline", rig.actions() == [.baseline(status: "implemented")])
        check("evidence does not skip the baseline", rig.actions(done) == [.baseline(status: "implemented")])
        let spaced = Rig(" Implemented ")
        check("the baseline status is normalised", spaced.actions() == [.baseline(status: "implemented")])
        rig.run(rig.actions())
        check("after the baseline the issue is unverified, not unknown", rig.state() == .unverifiedEdit)
        check("a second pass with evidence confirms it", rig.actions(done) == [.confirm(status: "implemented", evidence: ["delivery: PR #7 merged", "delivery: checks passed"])])
        rig.run(rig.actions(done))
        check("the confirmation makes it verified", IssueCompletion.isVerified(rig.state()))
        check("and the next pass has nothing to do", rig.actions(done).isEmpty)
    }

    func healthyAndUnrecordedEditsAreReconciled() {
        do {
            let rig = completedFeature()
            check("a healthy verified issue needs nothing", rig.actions().isEmpty && rig.actions(done).isEmpty && rig.actions(notDone).isEmpty)
            let ready = Rig("ready")
            ready.service.recordBaseline(.feature, "f", status: "ready")
            check("an unfinished issue needs nothing", ready.actions(done).isEmpty)
        }

        do {
            let rig = completedFeature()
            rig.edit("verified")
            check("an unrecorded edit is recorded first", rig.actions() == [.externalEdit(from: "implemented", to: "verified")])
            check("incomplete evidence does not confirm an edit", rig.actions(notDone) == [.externalEdit(from: "implemented", to: "verified")])
            check("unavailable evidence does not confirm an edit", rig.actions(cannotTell) == [.externalEdit(from: "implemented", to: "verified")])
            check("complete evidence confirms the edit after recording it",
                  rig.actions(done) == [.externalEdit(from: "implemented", to: "verified"),
                                        .confirm(status: "verified", evidence: ["delivery: PR #7 merged", "delivery: checks passed"])])
        }
    }

    func editsAndOverridesWaitForEvidence() {
        do {
            let rig = Rig("ready")
            rig.service.recordBaseline(.feature, "f", status: "ready")
            rig.edit("implementing")
            check("an edit to unfinished work is only recorded", rig.actions(done) == [.externalEdit(from: "ready", to: "implementing")])
            rig.run(rig.actions(done))
            check("recording it twice does nothing", rig.actions(done).isEmpty)
        }

        do {
            let rig = editedFeature()
            check("a recorded unresolved edit waits for evidence", rig.actions().isEmpty && rig.actions(notDone).isEmpty)
            check("and is confirmed by complete evidence", rig.actions(done) == [.confirm(status: "implemented", evidence: ["delivery: PR #7 merged", "delivery: checks passed"])])
        }

        do {
            let rig = overriddenFeature()
            check("an override is confirmed by complete evidence", rig.actions(done) == [.confirm(status: "implemented", evidence: ["delivery: PR #7 merged", "delivery: checks passed"])])
            check("not by incomplete or unavailable evidence", rig.actions(notDone).isEmpty && rig.actions(cannotTell).isEmpty && rig.actions().isEmpty)
            rig.run(rig.actions(done))
            check("after confirmation the override is verified", IssueCompletion.isVerified(rig.state()))
        }
    }

    func cancelledAndPendingIssuesAreLeftAlone() {
        do {
            let rig = Rig("open", kind: .bug)
            rig.move("closed", claude, .init(evidence: LifecycleEvidence(cancellation: .duplicate(of: "BUG-002"))))
            check("a cancelled bug is never confirmed", rig.actions(done).isEmpty)
            let archived = Rig("ready")
            archived.move("archived", boris)
            check("a cancelled feature is never confirmed", archived.actions(done).isEmpty)
        }

        do {
            let rig = Rig("implementing")
            rig.service.recordBaseline(.feature, "f", status: "implementing")
            check("a pending operation is the only action", {
                try! rig.storage.append(TransitionRecord(phase: .begin, command: "x", kind: .feature, issue: "f", from: "implementing", to: "implemented", actor: app))
                rig.edit("verified")
                return rig.actions(done) == [.recoverPending]
            }())
        }
    }

    func regressionBugReopensCompletion() {
        let rig = completedFeature()
        check("a regression bug reopens a verified feature", rig.actions(done, regression: "BUG-100") == [.reopen(bug: "BUG-100", from: "implemented")])
        check("without a regression bug nothing reopens", rig.actions(notDone).isEmpty)
        rig.run(rig.actions(done, regression: "BUG-100"))
        check("the reopened feature is unfinished", rig.state() == .notComplete && rig.status == "implementing")
        check("the reopen carries the regression evidence", rig.history.lastChange?.evidence == ["regression: BUG-100"])
        check("nothing more to reopen", rig.actions(done, regression: "BUG-100").isEmpty)
        rig.move("implemented", app, .init(evidence: delivered))
        check("a regression bug that already reopened it does not reopen it again", rig.actions(done, regression: "BUG-100").isEmpty)
        check("another regression bug does", rig.actions(done, regression: "BUG-101") == [.reopen(bug: "BUG-101", from: "implemented")])
    }

    func regressionReopensOnlyCompletedWork() {
        do {
            let rig = fixedBug()
            check("a regression bug reopens a fixed bug", rig.actions(regression: "BUG-200") == [.reopen(bug: "BUG-200", from: "fixed")])
            rig.run(rig.actions(regression: "BUG-200"))
            check("to open", rig.status == "open" && rig.state() == .notComplete)
        }

        do {
            let rig = Rig("implementing")
            rig.service.recordBaseline(.feature, "f", status: "implementing")
            check("work under way is not reopened", rig.actions(regression: "BUG-100").isEmpty)
            let dup = Rig("open", kind: .bug)
            dup.move("closed", claude, .init(evidence: LifecycleEvidence(cancellation: .duplicate(of: "BUG-002"))))
            check("a duplicate was never completed, so it is not reopened", dup.actions(regression: "BUG-100").isEmpty)
        }

        do {
            let rig = overriddenFeature()
            check("an override with a regression bug is reopened, not confirmed", rig.actions(done, regression: "BUG-100") == [.reopen(bug: "BUG-100", from: "implemented")])
            let edited = completedFeature()
            edited.edit("verified")
            check("an unrecorded edit is recorded before the reopen",
                  edited.actions(regression: "BUG-100") == [.externalEdit(from: "implemented", to: "verified"), .reopen(bug: "BUG-100", from: "verified")])
        }
    }
}
