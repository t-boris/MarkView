import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// What counts as verified completion (DEC-010, DEC-015).
extension CompletionChecks {
    func evidenceBackedCompletionIsVerified() {
        let rig = completedFeature()
        check("a feature completed on delivery evidence is verified", IssueCompletion.isVerified(rig.state()))
        check("the basis is the delivery evidence", basis(rig.state())?.contains("delivery: PR #7 merged") == true)
        check("delivery evidence collected later changes nothing", IssueCompletion.isVerified(rig.state(notDone)) && IssueCompletion.isVerified(rig.state(cannotTell)))
        rig.move("verified", boris)
        check("a person's acceptance keeps the verified completion", IssueCompletion.isVerified(rig.state()))
        check("and its basis", basis(rig.state())?.contains("delivery: PR #7 merged") == true)
    }

    func aiAcceptanceIsVerified() {
        let rig = completedFeature()
        let result = rig.move("verified", claude, .init(evidence: LifecycleEvidence(acceptance: AcceptanceEvidence(text: "Ran the flow end to end", criteriaAllTicked: true))))
        check("an AI accepts with evidence", result.isApplied)
        check("AI acceptance on evidence-backed delivery is verified", IssueCompletion.isVerified(rig.state()))
        check("the acceptance text joins the basis", basis(rig.state())?.contains("acceptance: Ran the flow end to end") == true)
    }

    func fixedBugIsVerified() {
        let rig = fixedBug()
        check("a bug fixed on delivery evidence is verified", IssueCompletion.isVerified(rig.state()))
        rig.move("closed", boris)
        check("a bug closed after a fix is verified", IssueCompletion.isVerified(rig.state()) && rig.status == "closed")
    }

    func unfinishedWorkIsNotComplete() {
        let rig = Rig("ready")
        check("a specification stage is not complete", rig.state() == .notComplete)
        rig.move("implementing", app, .init(evidence: start))
        check("work under way is not complete", rig.state() == .notComplete)
        check("delivery evidence does not complete work that is not completed", rig.state(done) == .notComplete)
        let bug = Rig("open", kind: .bug)
        check("an open bug is not complete", bug.state() == .notComplete)
        bug.move("fixing", app, .init(evidence: start))
        check("a bug being fixed is not complete", bug.state() == .notComplete)
    }

    func overrideIsNotVerifiedCompletion() {
        let rig = overriddenFeature()
        check("a forced completion is overridden", rig.state() == .overridden)
        check("an override is not verified", !IssueCompletion.isVerified(rig.state()))
        rig.move("verified", boris)
        check("a person's acceptance on top of an override stays overridden", rig.state() == .overridden)
        check("incomplete evidence now does not confirm it", rig.state(notDone) == .overridden)
        check("unavailable evidence now does not confirm it", rig.state(cannotTell) == .overridden)
        check("complete evidence now confirms it (DEC-015)", IssueCompletion.isVerified(rig.state(done)))
        check("the confirming basis is the delivery evidence", basis(rig.state(done)) == ["delivery: PR #7 merged", "delivery: checks passed"])
    }

    func forcedStatusesAreOverridden() {
        do {
            let rig = Rig("ready")
            let result = rig.move("verified", boris, .init(reason: "Accepted without the steps", force: true))
            check("a forced jump outside the table is applied", result.isApplied)
            check("a forced jump to a completed status is overridden", rig.state() == .overridden)
        }

        do {
            let rig = Rig("implementing", kind: .bug)
            check("an unknown bug transition is not applied by the rules", !rig.move("closed", claude, .init(reason: "x")).isApplied)
        }

        do {
            let rig = Rig("open", kind: .bug)
            rig.move("fixed", boris, .init(reason: "Fixed in a branch nobody merged", force: true))
            check("a bug marked fixed by force is overridden", rig.state() == .overridden)
            rig.move("closed", boris)
            check("closing it keeps the override", rig.state() == .overridden)
        }
    }

    func unrecordedEditIsStale() {
        let rig = Rig("ready")
        rig.service.recordBaseline(.feature, "f", status: "ready")
        rig.edit("implemented")
        check("an edit that is not recorded yet is stale, not a pass", unknownReason(rig.state())?.contains("not the one the history ends with") == true)
        check("complete evidence does not rescue a stale status", unknownReason(rig.state(done)) != nil)
    }

    func recordedEditIsUnverifiedUntilConfirmed() {
        let rig = editedFeature()
        check("a recorded outside edit to a completed status is unverified", rig.state() == .unverifiedEdit)
        check("it is not verified completion", !IssueCompletion.isVerified(rig.state()))
        check("incomplete evidence does not confirm it", rig.state(notDone) == .unverifiedEdit)
        check("unavailable evidence does not confirm it", rig.state(cannotTell) == .unverifiedEdit)
        check("complete evidence confirms it now", IssueCompletion.isVerified(rig.state(done)))
        rig.service.recordConfirmation(.feature, "f", status: "implemented", evidence: ["delivery: PR #7 merged"])
        check("a confirmation record makes it verified for good", basis(rig.state()) == ["delivery: PR #7 merged"])
        check("and it stays verified when the evidence cannot be read", IssueCompletion.isVerified(rig.state(cannotTell)))
    }

    func editAfterCompletionIsUnverified() {
        let rig = completedFeature()
        rig.edit("verified")
        rig.service.recordExternalEdit(.feature, "f", from: "implemented", to: "verified")
        check("an outside edit after a verified completion makes it unverified", rig.state() == .unverifiedEdit)
        rig.service.recordConfirmation(.feature, "f", status: "verified", evidence: ["delivery: PR #7 merged"])
        check("a later confirmation restores it", IssueCompletion.isVerified(rig.state()))
        rig.edit("archived")
        rig.service.recordExternalEdit(.feature, "f", from: "verified", to: "archived")
        check("an outside edit to archived is unverified", rig.state() == .unverifiedEdit)
    }

    func editBackToWorkIsNotComplete() {
        let rig = completedFeature()
        rig.edit("ready")
        rig.service.recordExternalEdit(.feature, "f", from: "implemented", to: "ready")
        check("an outside edit back to unfinished work is not complete", rig.state() == .notComplete)
    }

    func acceptanceOfAnUnconfirmedEditStaysUnverified() {
        let rig = editedFeature()
        rig.move("verified", boris)
        check("a person's acceptance on an unconfirmed edit stays unverified", rig.state() == .unverifiedEdit)
    }

    func completedStatusAtFirstSightHasNoEvidence() {
        let rig = Rig("implemented")
        rig.service.recordBaseline(.feature, "f", status: "implemented")
        check("a completed status found at first sight has no evidence", rig.state() == .unverifiedEdit)
        check("complete evidence confirms it", IssueCompletion.isVerified(rig.state(done)))
        let early = Rig("implementing")
        early.service.recordBaseline(.feature, "f", status: "implementing")
        check("an unfinished status at first sight is not complete", early.state() == .notComplete)
        let shelved = Rig("archived")
        shelved.service.recordBaseline(.feature, "f", status: "archived")
        check("an archived feature found at first sight is unknown", unknownReason(shelved.state()) != nil)
    }
}
