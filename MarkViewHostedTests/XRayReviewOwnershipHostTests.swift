import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension EditorHostTests {
    @MainActor func testRealXRayChangeReviewCancellationAndPersistence() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("xray-review-" + UUID().uuidString, isDirectory: true)
        let sources = root.appendingPathComponent("Sources/App", isDirectory: true)
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        let weakDB = WeakXRayDatabase()
        defer { if weakDB.value == nil { try? FileManager.default.removeItem(at: root) } }
        let file = sources.appendingPathComponent("Model.swift")
        try await XRayReviewRun.makeRepository(root, file: file)
        let restoreSettings = xrayQuietSettings()
        defer { restoreSettings() }
        let fixture = XRayCancellationFixture()
        AIAssistantRunner.setTestRunner { request, delta, _ in try await fixture.run(request, onDelta: delta) }
        defer { AIAssistantRunner.setTestRunner(nil) }
        do {
            let database = try await SemanticDatabase.open(workspacePath: root)
            weakDB.value = database
            let store = ArchitectureStore()
            defer { store.reset() }
            store.open(root: root, db: database)
            store.open(root: root, db: database)
            try await xrayWait(1000) { store.snapshot != nil && !store.isBusy && store.review.prSources.contains(where: { $0.id == "local" }) }
            XCTAssertTrue(store.review.prSources.contains { $0.id == "local" })
            let run = XRayReviewRun(root: root, database: database, store: store, fixture: fixture)
            try await run.comparisonAndHistory()
            try await run.cancelledReview()
            try await run.savedReview()
            try await run.cancelledExplanation()
            try await run.cancelledAnalysis()
        }
        try await xrayWait(500) { weakDB.value == nil }
        XCTAssertNil(weakDB.value, "SQLite must close before its fixture is removed")
    }
}

/// A repository with an uncommitted change, reviewed through one store and its database.
@MainActor private struct XRayReviewRun {
    let root: URL
    let database: SemanticDatabase
    let store: ArchitectureStore
    let fixture: XRayCancellationFixture
    private var review: ChangeReviewStore { store.review }

    static func makeRepository(_ root: URL, file: URL) async throws {
        try "struct Model { var id = 1 }\n".write(to: file, atomically: true, encoding: .utf8)
        func git(_ arguments: [String]) async throws { try await self.git(arguments, in: root) }
        try await git(["init", "-q", "-b", "main"])
        try await git(["add", "-A"])
        try await git(["commit", "-q", "-m", "first"])
        try "struct Model { var id = 2 }\n".write(to: file, atomically: true, encoding: .utf8)
        try await git(["commit", "-q", "-am", "second"])
        try "struct Model { var id = 3 }\n".write(to: file, atomically: true, encoding: .utf8)
    }

    private static func git(_ arguments: [String], in root: URL) async throws {
        let common = ["-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null"]
        let environment = ["GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_SYSTEM": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1", "GIT_TERMINAL_PROMPT": "0"]
        let removed: Set<String> = ["GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_CONFIG_COUNT", "GIT_CONFIG_PARAMETERS", "GIT_OBJECT_DIRECTORY", "GIT_ALTERNATE_OBJECT_DIRECTORIES"]
        let result = await Subprocess.run(SubprocessSpec(executable: "/usr/bin/git", arguments: common + arguments, cwd: root).with {
            $0.environment = environment
            $0.removedEnvironment = removed
        })
        guard result.succeeded else { throw NSError(domain: "XRayGitFixture", code: Int(result.exitCode)) }
    }

    private func openWithLocalSource() async throws {
        store.open(root: root, db: database)
        try await xrayWait(1000) { store.snapshot != nil && !store.isBusy && review.prSources.contains(where: { $0.id == "local" }) }
    }

    private func showLocalChange() async throws {
        review.showPR("local", root: root, db: database)
        try await xrayWait(1000) { review.prOverlay?.source.id == "local" && !store.isBusy }
    }

    func comparisonAndHistory() async throws {
        review.showPR("local", root: root, db: database)
        review.showComparison(id: "cmp:HEAD~1", title: "Prior commit", root: root, db: database)
        try await xrayWait(1000) { review.prOverlay?.source.id == "cmp:HEAD~1" }
        XCTAssertEqual(review.prOverlay?.source.id, "cmp:HEAD~1")
        let today = String(ISO8601DateFormatter().string(from: Date()).prefix(10))
        review.listHistory(day: today, root: root)
        review.listHistory(day: "1999-12-31", root: root)
        try await xrayWait(1000) { review.historyPicker?.state == "ready" && review.historyPicker?.day == "1999-12-31" }
        XCTAssertEqual(review.historyPicker?.day, "1999-12-31")
        XCTAssertEqual(review.historyPicker?.state, "ready")
        XCTAssertTrue(review.historyPicker?.commits.isEmpty == true)
    }

    func cancelledReview() async throws {
        review.showPR("local", root: root, db: database)
        try await xrayWait(1000) { review.prOverlay?.source.id == "local" && !store.isBusy }
        XCTAssertEqual(review.prOverlay?.source.id, "local")
        review.reviewPR(root: root, db: database)
        try await xrayWait(500) { await fixture.requests("xray-pr-review") == 1 }
        let first = await fixture.requests("xray-pr-review")
        XCTAssertEqual(first, 1)
        XCTAssertTrue(store.isBusy)
        store.reset()
        try await xrayWait(500) { await fixture.cancellations("xray-pr-review") == 1 }
        let cancelled = await fixture.cancellations("xray-pr-review")
        let cancelledReviews = await database.fixtureReviewCount()
        XCTAssertEqual(cancelled, 1)
        XCTAssertEqual(cancelledReviews, 0)
        XCTAssertNil(review.prOverlay)
        XCTAssertFalse(store.isBusy)
    }

    func savedReview() async throws {
        try await openWithLocalSource()
        try await showLocalChange()
        await fixture.reviewNextCalls()
        review.reviewPR(root: root, db: database)
        try await xrayWait(1000) { review.prOverlay?.reviewed == true && !store.isBusy }
        XCTAssertEqual(review.prOverlay?.reviewed, true)
        try await xrayWait(500) { await database.fixtureReviewCount() == 1 }
        let savedReviews = await database.fixtureReviewCount()
        XCTAssertEqual(savedReviews, 1)
    }

    func cancelledExplanation() async throws {
        await fixture.waitForCalls()
        await fixture.stream(["Because ", "of this."], for: "xray-finding")
        review.explainFinding(path: "Sources/App/Model.swift", index: 0, db: database)
        try await xrayWait(500) { await fixture.requests("xray-finding") == 1 }
        let explanation = await fixture.requests("xray-finding")
        XCTAssertEqual(explanation, 1)
        try await xrayWait(500) { review.prOverlay?.files.first(where: { $0.path == "Sources/App/Model.swift" })?.findings?.first?.explanation == "Because of this." }
        XCTAssertEqual(review.prOverlay?.files.first(where: { $0.path == "Sources/App/Model.swift" })?.findings?.first?.explanation, "Because of this.")
        store.reset()
        try await xrayWait(500) { await fixture.cancellations("xray-finding") == 1 }
        let explanationCancelled = await fixture.cancellations("xray-finding")
        XCTAssertEqual(explanationCancelled, 1)
        try await Task.sleep(nanoseconds: 200_000_000)
        let afterReset = await database.fixtureReviewCount()
        XCTAssertEqual(afterReset, 1)
    }

    func cancelledAnalysis() async throws {
        try await openWithLocalSource()
        try await showLocalChange()
        let previousRequests = await fixture.requestCount()
        let previousCancellations = await fixture.cancellationCount()
        review.analyzePR(root: root, db: database)
        try await xrayWait(500) { await fixture.requestCount() > previousRequests }
        let analysisRequests = await fixture.requestCount()
        XCTAssertGreaterThan(analysisRequests, previousRequests)
        store.reset()
        try await xrayWait(500) { await fixture.cancellationCount() > previousCancellations }
        let analysisCancellations = await fixture.cancellationCount()
        XCTAssertGreaterThan(analysisCancellations, previousCancellations)
        XCTAssertNil(review.prOverlay)
        XCTAssertNil(store.status)
    }
}
