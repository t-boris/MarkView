import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The shared actors, linked items and planner calls of the GitHub synchronization scenarios.
struct GitHubSyncChecks: NamedChecks {
    let origin = "t-boris/MarkView"
    let boris = LifecycleActor.human("Boris")
    let claude = LifecycleActor.ai("claude-code")
    let app = LifecycleActor.system("MarkView")
    let hand = StartEvidence.handoff(tool: "Claude Code", at: Date())
    let done = DeliveryVerdict.complete(summary: ["PR #7 merged", "checks passed"])

    func t(_ number: Int, _ repo: String = "t-boris/MarkView") -> IssueSyncTarget { IssueSyncTarget(repo: repo, number: number) }

    func item(_ kind: IssueSyncItem.Kind, _ id: String, _ status: String, fields: [String] = []) -> IssueSyncItem {
        IssueSyncItem(kind: kind, id: id, title: id, status: status, fieldValues: fields, texts: [])
    }

    func linked(_ item: IssueSyncItem, _ completion: IssueCompletionState, history: IssueHistory? = nil) -> LinkedItem {
        LinkedItem(item: item, completion: completion, history: history)
    }

    func feature(_ id: String, _ status: String, _ completion: IssueCompletionState, issues: [String] = ["#10"], history: IssueHistory? = nil) -> LinkedItem {
        linked(item(.feature, id, status, fields: issues), completion, history: history)
    }

    func bug(_ id: String, _ status: String, _ completion: IssueCompletionState, issues: [String] = ["#10"], history: IssueHistory? = nil) -> LinkedItem {
        linked(item(.bug, id, status, fields: issues), completion, history: history)
    }

    let verified = IssueCompletionState.verified(basis: ["delivery: PR #7 merged"])

    func plan(_ items: [LinkedItem], _ remotes: [IssueSyncTarget: IssueSyncRemote], closedAt: [IssueSyncTarget: Date] = [:]) -> [GitHubAction] {
        IssueGitHubPlanner.plan(items: items, origin: origin, remotes: remotes, closedAt: closedAt)
    }

    func isWrite(_ action: GitHubAction) -> Bool {
        switch action {
        case .close, .reopen: return true
        default: return false
        }
    }

    func leaveDetail(_ action: GitHubAction) -> String? { if case .leave(_, let outcome) = action { return outcome.detail } else { return nil } }
    func discrepancy(_ action: GitHubAction) -> Discrepancy? { if case .discrepancy(_, let found) = action { return found } else { return nil } }
    func reopenReason(_ action: GitHubAction) -> String? { if case .reopen(_, let because) = action { return because } else { return nil } }

    let closedTime = Date(timeIntervalSince1970: 1_800_000_100)

    func reopenRecord(_ kind: IssueKind, _ issue: String, at seconds: Double) -> TransitionRecord {
        TransitionRecord(phase: .applied, command: UUID().uuidString, kind: kind, issue: issue, from: kind == .feature ? "implemented" : "fixed",
                         to: kind == .feature ? "implementing" : "open", actor: boris, at: Date(timeIntervalSince1970: seconds),
                         reason: "It broke again", transitionKind: .reopen)
    }

    func history(_ kind: IssueKind, _ issue: String, _ records: [TransitionRecord]) -> IssueHistory {
        IssueHistory(kind: kind, issue: issue, all: records)
    }
}

/// Closing and closed issues (REQ-005, REQ-006, DEC-010, Q-004).
extension GitHubSyncChecks {
    func verifiedFeatureClosesItsIssue() {
        let actions = plan([feature("f", "implemented", verified)], [t(10): .issue(open: true)])
        check("a verified feature closes its open issue", actions == [.close(t(10), because: ["f"])])
    }

    func sharedIssueClosesWhenEveryItemIsVerified() {
        let actions = plan([feature("f1", "implemented", verified), bug("BUG-001", "fixed", verified)], [t(10): .issue(open: true)])
        check("a shared issue closes when every linked item is verified", actions == [.close(t(10), because: ["f1", "BUG-001"])])
    }

    func unfinishedWorkKeepsASharedIssueOpen() {
        let actions = plan([feature("f1", "implemented", verified), feature("f2", "implementing", .notComplete)], [t(10): .issue(open: true)])
        check("a shared issue with unfinished work stays open", !actions.contains(where: isWrite))
        check("it says what is not verified", actions.compactMap(leaveDetail) == ["not verified yet: f2 (implementing)"])
        check("a skipped issue is a skip", { if case .leave(_, let outcome) = actions[0] { return outcome.kind == .skipped } else { return false } }())
    }

    func unverifiedStatesBlockClosure() {
        let blockers: [(String, String, IssueCompletionState, String)] = [
            ("an unknown state", "implemented", .unknown("the status \"implemented\" is not the one the history ends with"), "unknown: "),
            ("a cancellation", "archived", .cancelled("archived before completion"), "archived before completion"),
            ("an override", "implemented", .overridden, "override"),
            ("an outside edit", "implemented", .unverifiedEdit, "outside MarkView"),
            ("work not complete", "fixing", .notComplete, "fixing"),
        ]
        for (name, status, state, expected) in blockers {
            let actions = plan([feature("f", status, state)], [t(10): .issue(open: true)])
            check("\(name) does not close the issue", !actions.contains(where: isWrite))
            check("\(name) is named in the reason", actions.compactMap(leaveDetail).first?.contains(expected) == true)
            let withVerified = plan([feature("f", status, state), feature("g", "implemented", verified)], [t(10): .issue(open: true)])
            check("\(name) blocks even beside a verified item", !withVerified.contains(where: isWrite))
        }
    }

    func duplicateBugKeepsTheIssueOpen() {
        let duplicate = bug("BUG-002", "closed", .cancelled("closed without a fix: duplicate of BUG-001"))
        let actions = plan([bug("BUG-001", "fixed", verified), duplicate], [t(10): .issue(open: true)])
        check("a bug closed as a duplicate keeps the issue open", !actions.contains(where: isWrite))
        check("with its reason", actions.compactMap(leaveDetail).first?.contains("BUG-002 (closed without a fix: duplicate of BUG-001)") == true)
    }

    func overrideAloneDoesNotClose() {
        let override = plan([feature("f", "implemented", .overridden)], [t(10): .issue(open: true)])
        check("a human override alone does not close an issue (REQ-006 criterion 3)", !override.contains(where: isWrite))
        check("it is shown as open despite local completion", override.compactMap(discrepancy).map(\.kind) == [.githubOpenDespiteCompletion])
        check("the discrepancy names the item", override.compactMap(discrepancy).first?.message.contains("f") == true)
        let edited = plan([feature("f", "implemented", .unverifiedEdit), bug("BUG-001", "fixed", .overridden)], [t(10): .issue(open: true)])
        check("outside edits and overrides together show one discrepancy", edited.compactMap(discrepancy).count == 1)
        let mixed = plan([feature("f", "implemented", .overridden), feature("g", "implementing", .notComplete)], [t(10): .issue(open: true)])
        check("work still under way needs no extra note", mixed.compactMap(discrepancy).isEmpty)
        let cancelled = plan([feature("f", "archived", .cancelled("archived before completion"))], [t(10): .issue(open: true)])
        check("a cancellation needs no extra note", cancelled.compactMap(discrepancy).isEmpty)
    }

    func closedIssueWithVerifiedWorkIsLeft() {
        let actions = plan([feature("f", "implemented", verified)], [t(10): .issue(open: false)])
        check("a closed issue with verified work is left as it is", actions == [.leave(t(10), .alreadyClosed)])
    }

    func manualClosureIsADiscrepancy() {
        let actions = plan([feature("f", "implementing", .notComplete)], [t(10): .issue(open: false)], closedAt: [t(10): closedTime])
        check("a manual closure changes nothing", !actions.contains(where: isWrite))
        check("it shows a discrepancy", actions.compactMap(discrepancy).map(\.kind) == [.githubClosedEarly])
        let message = actions.compactMap(discrepancy).first?.message ?? ""
        check("it names the item and its status", message.contains("f (implementing)"))
        check("it says no status was changed", message.contains("did not change any status"))
        check("it names the issue", message.contains("#10"))
    }

    func closedIssueWithACancelledItemNamesIt() {
        let actions = plan([feature("f", "implemented", verified), bug("BUG-001", "closed", .cancelled("closed without a fix: duplicate of BUG-002"))],
                           [t(10): .issue(open: false)])
        check("a closed issue with a cancelled item shows a discrepancy naming it", actions.compactMap(discrepancy).first?.message.contains("BUG-001") == true
              && actions.compactMap(discrepancy).first?.message.contains("f (") != true)
    }

    func closedIssueWithUnknownStateIsADiscrepancy() {
        let actions = plan([feature("f", "implemented", .unknown("no lifecycle history"))], [t(10): .issue(open: false)])
        check("a closed issue with unknown state shows a discrepancy", actions.compactMap(discrepancy).map(\.kind) == [.githubClosedEarly])
    }
}
