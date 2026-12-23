import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// Unknown state, reopening and cancellation (DEC-009, DEC-013, REQ-005).
extension CompletionChecks {
    func statusesWithoutHistoryAreUnknown() {
        check("a completed status with no history is unknown", unknownReason(Rig("implemented").state()) != nil)
        check("evidence does not rescue a status with no history", unknownReason(Rig("implemented").state(done)) != nil)
        let refused = Rig("implemented")
        let refusal = refused.move("verified", claude)
        check("an AI acceptance without evidence is refused", !refusal.isApplied && refused.history.rejections.count == 1)
        check("refusals alone are no history", refused.history.changes.isEmpty && unknownReason(refused.state()) != nil)
        let history = IssueHistory(kind: .feature, issue: "f", all: [])
        check("a status outside the vocabulary is unknown", unknownReason(IssueCompletion.state(kind: .feature, status: "done", history: history, deliveryNow: done)) != nil)
        check("a bug status is not a feature status", unknownReason(IssueCompletion.state(kind: .feature, status: "fixed", history: history, deliveryNow: nil)) != nil)
        check("no status at all is unknown", unknownReason(IssueCompletion.state(kind: .bug, status: "", history: history, deliveryNow: nil)) != nil)
        check("a status is read without case or spaces", Rig("ready").state() == .notComplete
              && IssueCompletion.state(kind: .feature, status: " Implementing ", history: history, deliveryNow: nil) == .notComplete)
    }

    func statusTheHistoryDoesNotEndWithIsUnknown() {
        let rig = completedFeature()
        rig.edit("verified")
        check("a status the history does not end with is unknown", unknownReason(rig.state()) != nil)
        rig.edit("implemented")
        check("and known again when the file matches the history", IssueCompletion.isVerified(rig.state()))
    }

    /// False when the unrecorded write did not happen, which ends the scenarios.
    func interruptedCompletionIsRecovered() -> Bool {
        let rig = Rig("implementing")
        rig.storage.failing = [.applied]
        let result = rig.move("implemented", app, .init(evidence: delivered))
        guard case .unrecorded = result else { XCTFail("expected unrecorded, got \(result)"); return false }
        check("a status written without its record is unknown", unknownReason(rig.state())?.contains("interrupted") == true)
        check("the reconciler asks to recover first", rig.actions(done) == [.recoverPending])
        check("and shows the pending operation", kinds(rig.discrepancies()) == [.pendingOperation])
        rig.storage.failing = []
        rig.run(rig.actions(done))
        check("after recovery the completion counts as it was decided", IssueCompletion.isVerified(rig.state()))
        check("and nothing is left to do", rig.actions(done).isEmpty && rig.discrepancies(done).isEmpty)
        return true
    }

    func reopeningEndsTheChain() {
        let rig = completedFeature()
        let before = Date(timeIntervalSince1970: baseTime)
        rig.move("implementing", boris, .init(reason: "The export broke again"))
        check("a reopened feature is not complete", rig.state() == .notComplete)
        check("the reopen is on record after an earlier time", IssueCompletion.reopened(after: before, in: rig.history))
        let reopenedAt = rig.history.lastChange?.at ?? before
        check("not after its own time", !IssueCompletion.reopened(after: reopenedAt, in: rig.history))
        rig.move("implemented", app, .init(evidence: delivered))
        check("completing again on evidence verifies it again", IssueCompletion.isVerified(rig.state()))
        check("the earlier reopen still counts as a reopen", IssueCompletion.reopened(after: before, in: rig.history))
    }

    func completionAfterAReopenIsJudgedAnew() {
        do {
            let rig = completedFeature()
            rig.move("implementing", boris, .init(reason: "Regression"))
            rig.move("implemented", boris, .init(reason: "Finished by hand", force: true, evidence: LifecycleEvidence(delivery: notDone)))
            check("a reopened issue completed again by override is not verified", rig.state() == .overridden)
        }

        do {
            let rig = completedFeature()
            rig.move("verified", boris)
            rig.move("implemented", boris, .init(reason: "Accepted too early"))
            check("withdrawing an acceptance leaves the delivery as it was", IssueCompletion.isVerified(rig.state()) && rig.status == "implemented")
        }
    }

    func reopensAndRollbacksAreRecorded() {
        do {
            let rig = fixedBug()
            rig.move("open", claude, .init(evidence: LifecycleEvidence(regression: .bug(id: "BUG-050"))))
            check("a bug reopened by an AI on a regression bug is not complete", rig.state() == .notComplete)
            check("the reopen is recorded", IssueCompletion.reopened(after: Date(timeIntervalSince1970: baseTime), in: rig.history))
        }

        do {
            let rig = completedFeature()
            check("a refused reopen is not a reopen", !rig.move("implementing", claude, .init(evidence: .none)).isApplied
                  && !IssueCompletion.reopened(after: Date(timeIntervalSince1970: baseTime), in: rig.history))
            let other = Rig("ready")
            check("an issue with no reopen reports none", !IssueCompletion.reopened(after: .distantPast, in: other.history))
        }

        do {
            let rig = completedFeature()
            rig.move("implementing", boris, .init(reason: "Regression"))
            rig.move("ready", boris, .init(reason: "Back to the plan"))
            check("a rollback is not complete", rig.state() == .notComplete)
        }
    }

    func archivedCompletionsKeepTheirState() {
        do {
            let rig = completedFeature()
            rig.move("archived", boris)
            check("archived after a verified completion keeps it", IssueCompletion.isVerified(rig.state()) && rig.status == "archived")
        }

        do {
            let rig = completedFeature()
            rig.move("verified", boris)
            rig.move("archived", boris)
            check("archived after acceptance keeps the completion", IssueCompletion.isVerified(rig.state()))
        }
    }

    func archivedUnfinishedFeaturesAreCancellations() {
        do {
            let rig = Rig("ready")
            rig.move("archived", boris)
            check("archived before implementation is a cancellation", cancelled(rig.state()) == "archived before completion")
            check("a cancellation is not verified", !IssueCompletion.isVerified(rig.state()))
            check("evidence now does not make a cancellation a completion", cancelled(rig.state(done)) != nil)
            rig.move("ready", boris, .init(reason: "Not dropped after all"))
            check("restoring an archived feature makes it unfinished again", rig.state() == .notComplete)
        }

        do {
            let rig = Rig("ready")
            rig.move("implementing", app, .init(evidence: start))
            rig.move("archived", claude)
            check("archived while under way is a cancellation", cancelled(rig.state()) != nil)
        }

        do {
            let rig = completedFeature()
            rig.move("implementing", boris, .init(reason: "Regression"))
            rig.move("archived", boris)
            check("archived after a reopen is a cancellation, not the old completion", cancelled(rig.state()) != nil)
        }

        do {
            let rig = overriddenFeature()
            rig.move("archived", boris)
            check("archived after an override is still not verified", rig.state() == .overridden)
        }
    }

    func duplicateBugIsACancellation() {
        let rig = Rig("open", kind: .bug)
        let result = rig.move("closed", claude, .init(evidence: LifecycleEvidence(cancellation: .duplicate(of: "BUG-002"))))
        check("an AI closes a duplicate with evidence", result.isApplied)
        check("a duplicate is a cancellation", cancelled(rig.state()) == "closed without a fix: duplicate of BUG-002")
        check("a cancellation is not verified", !IssueCompletion.isVerified(rig.state()))
        check("delivery evidence does not turn a duplicate into a fix", cancelled(rig.state(done)) != nil)
    }

    func bugsClosedWithoutAFixAreCancellations() {
        do {
            let rig = Rig("open", kind: .bug)
            rig.move("closed", boris, .init(reason: "Cannot reproduce, withdrawn"))
            check("a person's close without a fix is a cancellation with their reason", cancelled(rig.state())?.contains("Cannot reproduce") == true)
        }

        do {
            let rig = Rig("fixing", kind: .bug)
            rig.move("closed", claude, .init(evidence: LifecycleEvidence(cancellation: .invalid("expected behaviour"))))
            check("an invalid report is a cancellation", cancelled(rig.state())?.contains("invalid: expected behaviour") == true)
            rig.move("open", boris, .init(reason: "It is a bug after all"))
            check("reopening a cancelled bug makes it unfinished", rig.state() == .notComplete)
        }

        do {
            let rig = Rig("open", kind: .bug)
            rig.move("closed", claude, .init(evidence: LifecycleEvidence(cancellation: .alreadyFixed("fixed on main by PR #7"))))
            check("a bug already fixed on main is a cancellation: a model's finding is not delivery evidence", cancelled(rig.state())?.contains("already fixed: fixed on main by PR #7") == true)
            check("so it is not verified completion", !IssueCompletion.isVerified(rig.state()))
        }
    }
}
