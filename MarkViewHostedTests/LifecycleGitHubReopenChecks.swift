import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// Reopening, links that follow manual Sync, write outcomes and closing times (REQ-004, REQ-006, DEC-006, DEC-030).
extension GitHubSyncChecks {
    func reopenAfterClosureReopensTheIssue() {
        let reopened = history(.feature, "f", [reopenRecord(.feature, "f", at: 1_800_000_200)])
        let actions = plan([feature("f", "implementing", .notComplete, history: reopened)], [t(10): .issue(open: false)], closedAt: [t(10): closedTime])
        check("work reopened after the closure reopens the issue", actions.count == 1 && reopenReason(actions[0])?.contains("f (implementing)") == true)
        check("the reason says when", reopenReason(actions[0])?.contains("after the GitHub issue was closed") == true)
        if case .reopen(let target, _) = actions[0] { check("for the right issue", target == t(10)) } else { check("for the right issue", false) }
    }

    func reopenBeforeClosureIsOnlyADiscrepancy() {
        let earlier = history(.feature, "f", [reopenRecord(.feature, "f", at: 1_800_000_050)])
        let actions = plan([feature("f", "implementing", .notComplete, history: earlier)], [t(10): .issue(open: false)], closedAt: [t(10): closedTime])
        check("a reopen before the closure does not reopen the issue", !actions.contains(where: isWrite))
        check("the closure is only a discrepancy", actions.compactMap(discrepancy).map(\.kind) == [.githubClosedEarly])
    }

    func nothingReopensWithoutTimeOrHistory() {
        let reopened = history(.feature, "f", [reopenRecord(.feature, "f", at: 1_800_000_200)])
        let unknownTime = plan([feature("f", "implementing", .notComplete, history: reopened)], [t(10): .issue(open: false)])
        check("without the closing time nothing is reopened", !unknownTime.contains(where: isWrite))
        check("and the difference is shown", unknownTime.compactMap(discrepancy).map(\.kind) == [.githubClosedEarly])
        let noHistory = plan([feature("f", "implementing", .notComplete)], [t(10): .issue(open: false)], closedAt: [t(10): closedTime])
        check("an item with no history cannot be confirmed reopened", !noHistory.contains(where: isWrite))
    }

    func completedAgainAfterReopenStaysClosed() {
        let reopened = history(.feature, "f", [reopenRecord(.feature, "f", at: 1_800_000_200)])
        let again = plan([feature("f", "implemented", verified, history: reopened)], [t(10): .issue(open: false)], closedAt: [t(10): closedTime])
        check("work reopened and completed again on evidence does not reopen the issue", again == [.leave(t(10), .alreadyClosed)])
        let withdrawn = plan([feature("f", "implemented", verified, history: reopened)], [t(10): .issue(open: true)])
        check("verified completion after the reopen closes an open issue", withdrawn == [.close(t(10), because: ["f"])])
    }

    func oneReopenedItemReopensASharedIssue() {
        let reopened = history(.bug, "BUG-001", [reopenRecord(.bug, "BUG-001", at: 1_800_000_200)])
        let actions = plan([feature("f", "implemented", verified), bug("BUG-001", "open", .notComplete, history: reopened)],
                           [t(10): .issue(open: false)], closedAt: [t(10): closedTime])
        check("one reopened item among verified ones reopens the shared issue", actions.count == 1 && reopenReason(actions[0])?.contains("BUG-001 (open)") == true
              && reopenReason(actions[0])?.contains("f (") != true)
    }

    func refusedReopenDoesNotReopen() {
        let notReopened = history(.feature, "f", [TransitionRecord(phase: .rejected, kind: .feature, issue: "f", from: "implemented", to: "implementing",
                                                                  actor: claude, at: Date(timeIntervalSince1970: 1_800_000_200))])
        let actions = plan([feature("f", "implemented", verified, history: notReopened)], [t(10): .issue(open: false)], closedAt: [t(10): closedTime])
        check("a refused reopen does not reopen the issue", actions == [.leave(t(10), .alreadyClosed)])
    }

    func otherKindsOfLinksFollowManualSync() {
        let items = [
            feature("f", "implemented", verified, issues: ["upstream/MarkView#5"]),
            feature("g", "implemented", verified, issues: ["https://github.com/t-boris/MarkView/pull/20"]),
            feature("h", "implemented", verified, issues: ["#11"]),
            feature("i", "implemented", verified, issues: ["#12"]),
            feature("j", "implemented", verified, issues: ["#13"]),
            feature("k", "implemented", verified, issues: ["#14"]),
            feature("lonely", "implemented", verified, issues: []),
        ]
        let remotes: [IssueSyncTarget: IssueSyncRemote] = [t(11): .pullRequest, t(12): .notFound, t(13): .failed("HTTP 403: Forbidden")]
        let actions = plan(items, remotes)
        check("another repository is skipped", actions.contains(.leave(t(5, "upstream/MarkView"), .otherRepository)))
        check("a pull request link is skipped", actions.contains(.leave(t(20), .pullRequest)))
        check("a number that is a pull request is skipped", actions.contains(.leave(t(11), .pullRequest)))
        check("a missing issue is skipped", actions.contains(.leave(t(12), .notFound)))
        check("a failed lookup is a failure with its message", actions.contains(.leave(t(13), IssueSyncOutcome(kind: .failed, detail: "HTTP 403: Forbidden"))))
        check("no answer is a failure, never a pass", actions.compactMap { action -> IssueSyncOutcome? in
            if case .leave(let target, let outcome) = action, target == t(14) { return outcome } else { return nil }
        }.first?.kind == .failed)
        check("none of them writes", !actions.contains(where: isWrite))
        check("each is the outcome its answer settles", [t(11), t(12), t(13)].allSatisfy { target in
            remotes[target]?.settledOutcome.map { actions.contains(.leave(target, $0)) } ?? false
        })
        check("an unlinked item has no action", actions.count == 6)
        check("lookups come first, then the links known without asking", actions.last == .leave(t(20), .pullRequest) || actions.last == .leave(t(5, "upstream/MarkView"), .otherRepository))
    }

    func itemLinkedToTwoIssuesClosesOnlyTheFinishedOne() {
        let actions = plan([feature("f", "implemented", verified, issues: ["#10", "#11"]), feature("g", "implementing", .notComplete, issues: ["#11"])],
                           [t(10): .issue(open: true), t(11): .issue(open: true)])
        check("an item linked to two issues closes only those without unfinished work", actions.filter(isWrite) == [.close(t(10), because: ["f"])])
        check("the other stays open", actions.contains(.leave(t(11), IssueSyncOutcome(kind: .skipped, detail: "not verified yet: g (implementing)"))))
    }

    func writeOutcomesAreClassified() {
        check("a write that succeeded is confirmed", GitHubWriteClassifier.classify(writeSucceeded: true, remoteAfter: .issue(open: false), expectedOpen: false) == .confirmed)
        check("a success is confirmed even when the re-read is missing", GitHubWriteClassifier.classify(writeSucceeded: true, remoteAfter: nil, expectedOpen: false) == .confirmed)
        check("a lost response that closed the issue is confirmed", GitHubWriteClassifier.classify(writeSucceeded: false, remoteAfter: .issue(open: false), expectedOpen: false) == .confirmed)
        check("a lost response that reopened the issue is confirmed", GitHubWriteClassifier.classify(writeSucceeded: false, remoteAfter: .issue(open: true), expectedOpen: true) == .confirmed)
        check("a failed close with the issue still open is a failure", GitHubWriteClassifier.classify(writeSucceeded: false, remoteAfter: .issue(open: true), expectedOpen: false) == .failed)
        check("a failed reopen with the issue still closed is a failure", GitHubWriteClassifier.classify(writeSucceeded: false, remoteAfter: .issue(open: false), expectedOpen: true) == .failed)
        check("a failed call and no re-read is unconfirmed", GitHubWriteClassifier.classify(writeSucceeded: false, remoteAfter: nil, expectedOpen: false) == .unconfirmed)
        check("a failed call and a failed re-read is unconfirmed", GitHubWriteClassifier.classify(writeSucceeded: false, remoteAfter: .failed("HTTP 502"), expectedOpen: true) == .unconfirmed)
        check("a failed call and a pull request is a failure", GitHubWriteClassifier.classify(writeSucceeded: false, remoteAfter: .pullRequest, expectedOpen: false) == .failed)
        check("a failed call and a vanished issue is a failure", GitHubWriteClassifier.classify(writeSucceeded: false, remoteAfter: .notFound, expectedOpen: false) == .failed)
    }

    func closingTimeIsRead() {
        func utc(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int, _ s: Int) -> Date {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "UTC")!
            return calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s))!
        }
        let expected = utc(2026, 11, 5, 10, 20, 30)
        check("closed_at is read", IssueSyncRemote.closedAt(json: #"{"state":"closed","closed_at":"2026-11-05T10:20:30Z"}"#) == expected)
        let fractional = IssueSyncRemote.closedAt(json: #"{"state":"closed","closed_at":"2026-11-05T10:20:30.250Z"}"#)
        check("closed_at with fractional seconds is read", fractional.map { abs($0.timeIntervalSince(expected) - 0.25) < 0.001 } == true)
        check("an offset is honoured", IssueSyncRemote.closedAt(json: #"{"closed_at":"2026-11-05T12:20:30+02:00"}"#) == expected)
        check("an open issue has none", IssueSyncRemote.closedAt(json: #"{"state":"open","closed_at":null}"#) == nil)
        check("a missing key has none", IssueSyncRemote.closedAt(json: #"{"state":"open"}"#) == nil)
        check("garbage has none", IssueSyncRemote.closedAt(json: "<html>") == nil && IssueSyncRemote.closedAt(json: #"{"closed_at":"yesterday"}"#) == nil)
        check("a number is not a time", IssueSyncRemote.closedAt(json: #"{"closed_at":12}"#) == nil)
        check("parsing the state is unchanged", IssueSyncRemote.parse(json: #"{"state":"closed","closed_at":"2026-11-05T10:20:30Z"}"#) == .issue(open: false))
    }

    func onlyWritesNeedConfirmation() {
        let actions: [GitHubAction] = [.close(t(1), because: ["BUG-001"]), .reopen(t(2), because: "BUG-002 was reopened"),
                                       .leave(t(3), IssueSyncOutcome(kind: .skipped, detail: "x")), .discrepancy(t(4), Discrepancy(kind: .githubClosedEarly, message: "x"))]
        check("the synchronization that existed before workflows runs on its own", actions.prefix(2).allSatisfy { !$0.needsConfirmation })
        check("actions that write nothing need no confirmation", actions.suffix(2).allSatisfy { !$0.needsConfirmation })
    }
}
