import Foundation
import XCTest
@testable import MarkView

extension EditorHostTests {
    @MainActor func testCockpitAgentRegistryTickets() async {
        await CockpitTicketChecks().run()
    }
}

/// Every step stops the test at its first failure, as the later tickets depend on the earlier ones.
@MainActor
private final class CockpitTicketChecks {
    private let root = URL(fileURLWithPath: "/tmp/project-a"), other = URL(fileURLWithPath: "/tmp/project-b")
    private let progress = CockpitProgress(passNumber: 2, activity: "Testing", scenarioCoverage: ["checkout"], bugs: ["BUG-1"], fixes: [], latestChange: "Changed", blockers: [], buildLogPath: "build/log.txt")
    private var replies: [CockpitHostReply] = []
    private var progressReports: [CockpitProgress] = []

    func run() async {
        let ticket = CockpitAgentRegistry.register(root: root, handlers: .init(progress: { self.progressReports.append($0) })) { self.replies.append($0) }
        guard await reportsAreScoped(ticket), await completionIsOneUse(ticket), await failuresAndCancellations() else { return }
        await shutdownStopsEveryAssignment()
    }

    private func reportsAreScoped(_ ticket: UUID) async -> Bool {
        guard !(await CockpitAgentRegistry.report(root: other, token: ticket, progress: progress)),
              await CockpitAgentRegistry.report(root: root, token: ticket, progress: progress), progressReports == [progress] else { XCTFail("progress was not project-scoped"); return false }
        var invalid = progress; invalid.passNumber = 0
        guard !(await CockpitAgentRegistry.report(root: root, token: ticket, progress: invalid)) else { XCTFail("invalid pass accepted"); return false }
        invalid = progress; invalid.activity = String(repeating: "x", count: 16_001)
        guard !(await CockpitAgentRegistry.report(root: root, token: ticket, progress: invalid)) else { XCTFail("oversized progress accepted"); return false }
        return true
    }

    private func completionIsOneUse(_ ticket: UUID) async -> Bool {
        let result = CockpitHostResult(passed: true, detail: "Done", build: "b1")
        guard !CockpitAgentRegistry.complete(root: other, token: ticket, result: result), replies.isEmpty else { XCTFail("cross-project report accepted"); return false }
        let long = CockpitHostResult(passed: true, detail: String(repeating: "x", count: 32_001), build: "")
        guard !CockpitAgentRegistry.complete(root: root, token: ticket, result: long), replies.isEmpty else { XCTFail("oversized report accepted"); return false }
        guard CockpitAgentRegistry.complete(root: root, token: ticket, result: result), replies.count == 1,
              !CockpitAgentRegistry.complete(root: root, token: ticket, result: result) else { XCTFail("ticket was not one-use"); return false }
        guard !(await CockpitAgentRegistry.report(root: root, token: ticket, progress: progress)) else { XCTFail("expired ticket accepted progress"); return false }
        return true
    }

    private func failuresAndCancellations() async -> Bool {
        let unsaved = CockpitAgentRegistry.register(root: root, handlers: .init(progress: { _ in throw NSError(domain: "test", code: 1) })) { self.replies.append($0) }
        guard !(await CockpitAgentRegistry.report(root: root, token: unsaved, progress: progress)) else { XCTFail("failed persistence was acknowledged"); return false }
        CockpitAgentRegistry.cancel(unsaved, reason: "Unavailable")
        let interrupted = CockpitAgentRegistry.register(root: root) { self.replies.append($0) }
        CockpitAgentRegistry.cancel(interrupted, reason: "Stopped")
        CockpitAgentRegistry.cancel(interrupted, reason: "Again")
        guard replies.count == 3, replies[2].error == "Stopped" else { XCTFail("cancellation was not one-use"); return false }
        return true
    }

    private func shutdownStopsEveryAssignment() async {
        _ = CockpitAgentRegistry.register(root: root) { self.replies.append($0) }
        _ = CockpitAgentRegistry.register(root: other) { self.replies.append($0) }
        CockpitAgentRegistry.cancelAll(reason: "Closing")
        guard replies.count == 5, replies.suffix(2).allSatisfy({ $0.error == "Closing" }) else { XCTFail("app close did not stop every cockpit assignment"); return }
        var waited = false
        _ = CockpitAgentRegistry.register(root: root, handlers: .init(waitForShutdown: { waited = true })) { self.replies.append($0) }
        await CockpitAgentRegistry.cancelAllAndWait(reason: "Quitting")
        guard waited, replies.last?.error == "Quitting" else { XCTFail("quit did not wait for terminal shutdown"); return }
    }
}
