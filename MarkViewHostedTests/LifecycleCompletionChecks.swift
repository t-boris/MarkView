import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The shared actors, evidence and issue rigs of the completion scenarios.
struct CompletionChecks: NamedChecks {
    let boris = LifecycleActor.human("Boris")
    let claude = LifecycleActor.ai("claude-code")
    let app = LifecycleActor.system("MarkView")
    let hand = StartEvidence.handoff(tool: "Claude Code", at: Date())
    let done = DeliveryVerdict.complete(summary: ["PR #7 merged", "checks passed"])
    let notDone = DeliveryVerdict.incomplete(missing: ["required check Build failed"])
    let cannotTell = DeliveryVerdict.unknown(reasons: ["GitHub unreachable"])
    var start: LifecycleEvidence { LifecycleEvidence(start: hand) }
    var delivered: LifecycleEvidence { LifecycleEvidence(delivery: done) }
    let baseTime = 1_800_000_000.0

    struct Rig {
        let storage = MemoryTransitionStorage()
        let statuses = MemoryStatusStore()
        let service: IssueTransitionService
        let kind: IssueKind
        let issue: String

        init(_ status: String, kind: IssueKind = .feature) {
            let issue = kind == .feature ? "f" : "BUG-001"
            self.kind = kind
            self.issue = issue
            let storage = self.storage, statuses = self.statuses
            statuses.statuses[MemoryStatusStore.key(kind, issue)] = status
            var ticks = 0
            service = IssueTransitionService(storage: storage, statuses: statuses,
                                             now: { ticks += 1; return Date(timeIntervalSince1970: 1_800_000_000.0 + Double(ticks)) })
        }

        var status: String { statuses.status(kind: kind, issue: issue) ?? "" }
        var history: IssueHistory { service.history(kind, issue) }

        /// What a move says besides the target status and the actor.
        struct MoveDetails {
            var reason: String?
            var force = false
            var evidence: LifecycleEvidence = .none
            var command = UUID().uuidString
        }

        @discardableResult
        func move(_ to: String, _ actor: LifecycleActor, _ details: MoveDetails = MoveDetails()) -> ApplyResult {
            service.apply(TransitionRequest(command: details.command, kind: kind, issue: issue, from: status, to: to, actor: actor,
                                            reason: details.reason, force: details.force, evidence: details.evidence))
        }

        /// A person edits the file by hand: the status changes, nothing is recorded.
        func edit(_ to: String) { statuses.statuses[MemoryStatusStore.key(kind, issue)] = to }

        func state(_ delivery: DeliveryVerdict? = nil) -> IssueCompletionState {
            IssueCompletion.state(kind: kind, status: status, history: history, deliveryNow: delivery)
        }

        func input(_ delivery: DeliveryVerdict? = nil, regression: String? = nil) -> ReconcileInput {
            ReconcileInput(kind: kind, issue: issue, storedStatus: status, history: history, delivery: delivery, regressionBug: regression)
        }

        func actions(_ delivery: DeliveryVerdict? = nil, regression: String? = nil) -> [ReconcileAction] {
            IssueReconciler.actions(input(delivery, regression: regression))
        }

        func discrepancies(_ delivery: DeliveryVerdict? = nil, regression: String? = nil) -> [Discrepancy] {
            IssueReconciler.discrepancies(input(delivery, regression: regression))
        }

        /// Carries the actions out the way the app's runner does.
        func run(_ actions: [ReconcileAction]) {
            for action in actions {
                switch action {
                case .baseline(let status): service.recordBaseline(kind, issue, status: status)
                case .externalEdit(let from, let to): service.recordExternalEdit(kind, issue, from: from, to: to)
                case .confirm(let status, let evidence): service.recordConfirmation(kind, issue, status: status, evidence: evidence)
                case .reopen(let bug, _):
                    move(kind == .feature ? "implementing" : "open", .ai("claude-code"), .init(evidence: LifecycleEvidence(regression: .bug(id: bug))))
                case .recoverPending: service.recoverPending()
                }
            }
        }
    }

    func basis(_ state: IssueCompletionState) -> [String]? { if case .verified(let lines) = state { return lines } else { return nil } }
    func cancelled(_ state: IssueCompletionState) -> String? { if case .cancelled(let text) = state { return text } else { return nil } }
    func unknownReason(_ state: IssueCompletionState) -> String? { if case .unknown(let text) = state { return text } else { return nil } }
    func isApplied(_ result: ApplyResult) -> Bool { result.isApplied }
    func kinds(_ list: [Discrepancy]) -> [Discrepancy.Kind] { list.map(\.kind) }

    func completedFeature() -> Rig {
        let rig = Rig("ready")
        rig.move("implementing", app, .init(evidence: start))
        rig.move("implemented", app, .init(evidence: delivered))
        return rig
    }

    func fixedBug() -> Rig {
        let rig = Rig("open", kind: .bug)
        rig.move("fixing", app, .init(evidence: start))
        rig.move("fixed", app, .init(evidence: delivered))
        return rig
    }

    /// A feature completed by a person's override: delivery evidence missing.
    func overriddenFeature() -> Rig {
        let rig = Rig("implementing")
        rig.move("implemented", boris, .init(reason: "Released by hand", force: true, evidence: LifecycleEvidence(delivery: cannotTell)))
        return rig
    }

    /// A feature whose file was edited to `implemented` outside MarkView, the edit recorded.
    func editedFeature() -> Rig {
        let rig = Rig("ready")
        rig.service.recordBaseline(.feature, "f", status: "ready")
        rig.edit("implemented")
        rig.service.recordExternalEdit(.feature, "f", from: "ready", to: "implemented")
        return rig
    }
}
