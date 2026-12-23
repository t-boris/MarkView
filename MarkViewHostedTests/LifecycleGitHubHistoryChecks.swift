import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// A transition service over in-memory stores: one verified feature, one duplicate bug and one fixed bug, as `completeWork` leaves them.
struct SyncHistoryRig {
    let checks: GitHubSyncChecks
    let statuses = MemoryStatusStore()
    let service: IssueTransitionService

    init(checks: GitHubSyncChecks) {
        self.checks = checks
        let storage = MemoryTransitionStorage()
        var ticks = 0
        service = IssueTransitionService(storage: storage, statuses: statuses, now: { ticks += 1; return Date(timeIntervalSince1970: 1_800_000_000 + Double(ticks)) })
        statuses.statuses["feature:f"] = "ready"
        statuses.statuses["bug:BUG-001"] = "open"
        statuses.statuses["bug:BUG-002"] = "open"
    }

    /// What a move says besides the issue, the target status and the actor.
    struct MoveDetails {
        var reason: String?
        var force = false
        var evidence: LifecycleEvidence = .none
    }

    func move(_ kind: IssueKind, _ issue: String, _ to: String, _ actor: LifecycleActor, _ details: MoveDetails = MoveDetails()) {
        let from = statuses.status(kind: kind, issue: issue) ?? ""
        _ = service.apply(TransitionRequest(kind: kind, issue: issue, from: from, to: to, actor: actor, reason: details.reason, force: details.force, evidence: details.evidence))
    }
    func entry(_ kind: IssueKind, _ issue: String) -> LinkedItem {
        let status = statuses.status(kind: kind, issue: issue) ?? ""
        let h = service.history(kind, issue)
        return LinkedItem(item: checks.item(kind == .feature ? .feature : .bug, issue, status, fields: ["#10"]),
                          completion: IssueCompletion.state(kind: kind, status: status, history: h, deliveryNow: nil), history: h)
    }

    func completeWork() {
        move(.feature, "f", "implementing", checks.app, .init(evidence: LifecycleEvidence(start: checks.hand)))
        move(.feature, "f", "implemented", checks.app, .init(evidence: LifecycleEvidence(delivery: checks.done)))
        move(.bug, "BUG-001", "closed", checks.claude, .init(evidence: LifecycleEvidence(cancellation: .duplicate(of: "BUG-002"))))
        move(.bug, "BUG-002", "fixing", checks.app, .init(evidence: LifecycleEvidence(start: checks.hand)))
        move(.bug, "BUG-002", "fixed", checks.app, .init(evidence: LifecycleEvidence(delivery: checks.done)))
    }
}

extension SyncHistoryRig {
    func realHistoriesCloseOnlyOnVerifiedWork() {
        let both = [entry(.feature, "f"), entry(.bug, "BUG-002")]
        checks.check("real histories: verified feature and fixed bug close the issue", checks.plan(both, [checks.t(10): .issue(open: true)]) == [.close(checks.t(10), because: ["f", "BUG-002"])])
        let withDuplicate = both + [entry(.bug, "BUG-001")]
        let blocked = checks.plan(withDuplicate, [checks.t(10): .issue(open: true)])
        checks.check("real histories: a duplicate bug blocks closure", !blocked.contains(where: checks.isWrite) && blocked.compactMap(checks.leaveDetail).first?.contains("BUG-001 (closed without a fix: duplicate of BUG-002)") == true)
    }

    func realHistoriesDoNotCloseOnOverrideOrOutsideEdit() {
        let both = [entry(.feature, "f"), entry(.bug, "BUG-002")]
        // A person overrides a feature to implemented.
        statuses.statuses["feature:g"] = "implementing"
        move(.feature, "g", "implemented", checks.boris, .init(reason: "Released by hand", force: true, evidence: LifecycleEvidence(delivery: .unknown(reasons: ["offline"]))))
        let overridden = checks.plan(both + [entry(.feature, "g")], [checks.t(10): .issue(open: true)])
        checks.check("real histories: a human override alone does not close", !overridden.contains(where: checks.isWrite))

        // The file is edited by hand without MarkView.
        statuses.statuses["feature:f"] = "verified"
        let edited = checks.plan([entry(.feature, "f"), entry(.bug, "BUG-002")], [checks.t(10): .issue(open: true)])
        checks.check("real histories: a status edited outside MarkView does not close", !edited.contains(where: checks.isWrite)
              && edited.compactMap(checks.leaveDetail).first?.contains("f (unknown:") == true)
    }

    func realHistoriesReopenOnlyAfterALaterReopen() {
        // MarkView reopens the bug after GitHub was closed; the closure is by hand.
        statuses.statuses["feature:f"] = "implemented"
        move(.bug, "BUG-002", "open", checks.claude, .init(evidence: LifecycleEvidence(regression: .bug(id: "BUG-077"))))
        let afterReopen = [entry(.feature, "f"), entry(.bug, "BUG-002")]
        let closedBefore = Date(timeIntervalSince1970: 1_800_000_000 + 2)
        let reopenPlan = checks.plan(afterReopen, [checks.t(10): .issue(open: false)], closedAt: [checks.t(10): closedBefore])
        checks.check("real histories: a bug reopened after the closure reopens the issue", reopenPlan.count == 1 && checks.reopenReason(reopenPlan[0])?.contains("BUG-002 (open)") == true)
        let closedAfter = Date(timeIntervalSince1970: 1_800_000_000 + 1_000)
        let late = checks.plan(afterReopen, [checks.t(10): .issue(open: false)], closedAt: [checks.t(10): closedAfter])
        checks.check("real histories: a closure after the reopen is a discrepancy only", !late.contains(where: checks.isWrite) && late.compactMap(checks.discrepancy).count == 1)
    }
}

/// The planner on real histories.
extension GitHubSyncChecks {
    func plannerOnRealHistories() {
        let rig = SyncHistoryRig(checks: self)
        rig.completeWork()
        rig.realHistoriesCloseOnlyOnVerifiedWork()
        rig.realHistoriesDoNotCloseOnOverrideOrOutsideEdit()
        rig.realHistoriesReopenOnlyAfterALaterReopen()
    }
}
