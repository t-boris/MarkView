import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The shared actors and requests of the transition log scenarios.
struct TransitionLogChecks: NamedChecks {
    let boris = LifecycleActor.human("Boris")
    let claude = LifecycleActor.ai("claude-code")
    let markview = LifecycleActor.system("MarkView")
    let hand = StartEvidence.handoff(tool: "Claude Code", at: Date())
    let done = DeliveryVerdict.complete(summary: ["PR #7 merged", "checks passed", "release v5.36.0"])

    struct Rig {
        let storage = MemoryTransitionStorage()
        let statuses = MemoryStatusStore()
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        let service: IssueTransitionService
        init(_ status: String = "ready", kind: IssueKind = .feature, issue: String = "f") {
            let storage = self.storage, statuses = self.statuses
            statuses.statuses[MemoryStatusStore.key(kind, issue)] = status
            var ticks = 0
            service = IssueTransitionService(storage: storage, statuses: statuses,
                                             now: { ticks += 1; return Date(timeIntervalSince1970: 1_800_000_000 + Double(ticks)) })
        }
        func status(_ kind: IssueKind = .feature, _ issue: String = "f") -> String? { statuses.status(kind: kind, issue: issue) }
    }

    /// What a request says besides the step itself; the default is a first request about feature `f` without evidence.
    struct RequestDetails {
        var command = UUID().uuidString
        var kind: IssueKind = .feature
        var issue = "f"
        var reason: String?
        var force = false
        var evidence: LifecycleEvidence = .none
        var observedAt: Date?
    }

    func request(_ from: String, _ to: String, _ actor: LifecycleActor, _ details: RequestDetails = RequestDetails()) -> TransitionRequest {
        TransitionRequest(command: details.command, kind: details.kind, issue: details.issue, from: from, to: to, actor: actor,
                          reason: details.reason, force: details.force, evidence: details.evidence, observedAt: details.observedAt)
    }
}

extension TransitionLogChecks {
    func appliedTransitionIsRecorded() {
        let rig = Rig("ready")
        let result = rig.service.apply(request("ready", "implementing", markview, .init(evidence: LifecycleEvidence(start: hand))))
        check("a decided transition is applied", result.isApplied)
        check("the stored status changed", rig.status() == "implementing")
        let history = rig.service.history(.feature, "f")
        check("begin and applied are on record", history.records.map(\.phase) == [.begin, .applied])
        check("the applied record names previous and resulting status", history.lastChange?.from == "ready" && history.lastChange?.to == "implementing")
        check("it names the actor and the time", history.lastChange?.actor == markview && history.lastChange?.at != nil)
        check("it keeps the supporting evidence", history.lastChange?.evidence.contains("start: handed to Claude Code") == true)
        check("it is a start", history.lastChange?.transitionKind == .start)
        check("first start does not exclude an earlier fix", history.deliveryRoundStart == nil)
        check("it is not an override", history.lastChange?.override == false)
        check("the history ends in the new status", history.expectedStatus == "implementing")
        check("no operation is pending", history.pending.isEmpty)
    }

    func laterStartKeepsTheReopeningBoundary() {
        let reopenedAt = Date(timeIntervalSince1970: 100)
        let records = [TransitionRecord(phase: .applied, kind: .bug, issue: "BUG-012", actor: boris, at: reopenedAt, transitionKind: .reopen),
                       TransitionRecord(phase: .applied, kind: .bug, issue: "BUG-012", actor: markview, at: reopenedAt.addingTimeInterval(10), transitionKind: .start)]
        check("a later start preserves the reopening boundary", IssueHistory(kind: .bug, issue: "BUG-012", all: records).deliveryRoundStart == reopenedAt)
    }

    func rejectionChangesNothing() {
        let rig = Rig("implementing")
        let result = rig.service.apply(request("implementing", "implemented", claude, .init(reason: "done", evidence: LifecycleEvidence(delivery: .incomplete(missing: ["PR #2 not merged"])))))
        if case .rejected(let rejection) = result { check("the AI is refused with the missing condition", rejection.missing == [.deliveryEvidence]) } else { check("the AI is refused", false) }
        check("a refused request leaves the status", rig.status() == "implementing")
        let history = rig.service.history(.feature, "f")
        check("the refusal is on record for the person", history.rejections.count == 1 && history.rejections[0].missing == [.deliveryEvidence])
        check("the refusal wrote no journal entry", history.records.allSatisfy { $0.phase == .rejected })
        check("the explanation mentions what to do", result.explanation.contains("delivery"))
    }

    func overrideIsVisible() {
        let rig = Rig("implementing")
        let result = rig.service.apply(request("implementing", "implemented", boris, .init(reason: "Released by hand", force: true,
                                               evidence: LifecycleEvidence(delivery: .unknown(reasons: ["GitHub unreachable"])))))
        check("a person forces a completion", result.isApplied && rig.status() == "implemented")
        let change = rig.service.history(.feature, "f").lastChange
        check("the override is marked", change?.override == true)
        check("the reason is kept", change?.reason == "Released by hand")
        check("the bypassed conditions are named", change?.bypassed == [.deliveryEvidence])
        let refused = rig.service.apply(request("implemented", "implementing", claude, .init(reason: "x", force: true)))
        check("an AI cannot force", { if case .rejected = refused { return true } else { return false } }() && rig.status() == "implemented")
    }

    func staleAndRepeatedStatusChangeNothing() {
        let rig = Rig("ready")
        _ = rig.service.apply(request("ready", "implementing", markview, .init(evidence: LifecycleEvidence(start: hand))))
        let late = rig.service.apply(request("ready", "implementing", markview, .init(evidence: LifecycleEvidence(start: hand))))
        check("a request that saw an older status is stale", late == .stale(current: "implementing"))
        check("a stale request changes nothing", rig.status() == "implementing" && rig.service.history(.feature, "f").changes.count == 1)
        let same = rig.service.apply(request("implementing", "implementing", markview))
        check("asking for the status it has is no change", same == .unchanged)
    }

    func repeatedCommandReturnsItsFirstOutcome() {
        let rig = Rig("ready")
        let key = "handoff:f:1"
        let first = rig.service.apply(request("ready", "implementing", markview, .init(command: key, evidence: LifecycleEvidence(start: hand))))
        let second = rig.service.apply(request("ready", "implementing", markview, .init(command: key, evidence: LifecycleEvidence(start: hand))))
        check("the first request applies", first.isApplied)
        if case .duplicate(let original) = second { check("a repeated command returns its first outcome", original.to == "implementing") } else { check("a repeated command returns its first outcome", false) }
        check("a repeated command is not applied twice", rig.service.history(.feature, "f").changes.count == 1)
        // Rewound: the repeated command must not move a status that was changed since.
        rig.statuses.statuses["feature:f"] = "ready"
        let third = rig.service.apply(request("ready", "implementing", markview, .init(command: key, evidence: LifecycleEvidence(start: hand))))
        check("a repeated command is answered even after the status moved on", { if case .duplicate = third { return true } else { return false } }())
    }

    func delayedObservationDoesNotOverwrite() {
        let rig = Rig("implementing")
        let old = Date(timeIntervalSince1970: 1_700_000_000)
        let result = rig.service.apply(request("implementing", "implemented", markview, .init(evidence: LifecycleEvidence(delivery: done), observedAt: old)))
        check("an observation older than the last change is not trusted: no history yet, so it applies", result.isApplied)
        _ = rig.service.apply(request("implemented", "implementing", boris, .init(reason: "Regression")))
        let delayed = rig.service.apply(request("implementing", "implemented", markview, .init(evidence: LifecycleEvidence(delivery: done), observedAt: old)))
        check("a delayed observation does not overwrite a newer state", delayed == .stale(current: "implementing") && rig.status() == "implementing")
    }

    func concurrentRequestsApplyOnce() {
        let rig = Rig("ready")
        let group = DispatchGroup()
        var results: [ApplyResult] = []
        let resultLock = NSLock()
        for i in 0..<8 {
            group.enter()
            DispatchQueue.global().async {
                let r = rig.service.apply(request("ready", "implementing", markview, .init(command: "c\(i)", evidence: LifecycleEvidence(start: hand))))
                resultLock.lock(); results.append(r); resultLock.unlock()
                group.leave()
            }
        }
        group.wait()
        check("exactly one of eight concurrent requests applies", results.filter(\.isApplied).count == 1)
        check("the others are stale", results.filter { $0 == .stale(current: "implementing") }.count == 7)
        check("one change on record", rig.service.history(.feature, "f").changes.count == 1)
    }

    func lostWriteIsAborted() {
        // Another window writes between the check and the write: the compare-and-set refuses.
        let rig = Rig("ready")
        rig.statuses.beforeSet = { rig.statuses.statuses["feature:f"] = "archived" }
        let result = rig.service.apply(request("ready", "implementing", markview, .init(evidence: LifecycleEvidence(start: hand))))
        check("a write that lost the race is stale", result == .stale(current: "archived"))
        check("and the other writer's status stands", rig.status() == "archived")
        let history = rig.service.history(.feature, "f")
        check("the lost operation is closed as aborted", history.pending.isEmpty && history.records.map(\.phase) == [.begin, .aborted])
    }
}
