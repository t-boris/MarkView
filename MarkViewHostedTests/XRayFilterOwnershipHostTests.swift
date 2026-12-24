import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension EditorHostTests {
    @MainActor func testRealXRayFilterReplacementAndFailure() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("xray-filter-" + UUID().uuidString, isDirectory: true)
        let sources = root.appendingPathComponent("Sources/App", isDirectory: true)
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try xrayWriteSources(sources)
        let restoreSettings = xrayQuietSettings()
        defer { restoreSettings() }
        let fixture = XRayCancellationFixture()
        AIAssistantRunner.setTestRunner { request, delta, _ in try await fixture.run(request, onDelta: delta) }
        defer { AIAssistantRunner.setTestRunner(nil) }
        let store = ArchitectureStore()
        defer { store.reset() }
        store.open(root: root, db: nil)
        try await xrayWaitForScan(store)
        XCTAssertNotNil(store.snapshot)
        let run = XRayFilterRun(root: root, store: store, fixture: fixture)
        try await run.replacedQuestion()
        try await run.failedQuestion()
        try await run.resetQuestion()
        try await run.cancelledSearch()
    }
}

/// One filter question asked, replaced, failed and cancelled.
@MainActor private struct XRayFilterRun {
    let root: URL
    let store: ArchitectureStore
    let fixture: XRayCancellationFixture
    private var filters: XRayFilterStore { store.filters }

    private let first = ImportanceRater.Filter(id: "question", name: "Question", criterion: "where is the model", levels: ["strong", "none"])
    private let second = ImportanceRater.Filter(id: "question", name: "Question", criterion: "how are views drawn", levels: ["strong", "none"])

    func replacedQuestion() async throws {
        filters.understand(filter: first, root: root, db: nil)
        try await xrayWait(500) { await fixture.requests("understand-scope") == 1 }
        let firstRequests = await fixture.requests("understand-scope")
        XCTAssertEqual(firstRequests, 1)
        XCTAssertEqual(filters.understandingAnswers["question"]?.state, "loading")
        filters.understand(filter: second, root: root, db: nil)
        try await xrayWait(500) {
            let requests = await fixture.requests("understand-scope")
            let cancellations = await fixture.cancellations("understand-scope")
            return requests == 2 && cancellations == 1
        }
        let requests = await fixture.requests("understand-scope")
        let cancelled = await fixture.cancellations("understand-scope")
        XCTAssertEqual(requests, 2)
        XCTAssertEqual(cancelled, 1)
        XCTAssertEqual(filters.understandingAnswers["question"]?.question, "how are views drawn")
        XCTAssertEqual(filters.understandingAnswers["question"]?.state, "loading")
        filters.forgetRatings(filterId: "question", db: nil)
        try await xrayWait(500) { await fixture.cancellations("understand-scope") == 2 }
        let forgotten = await fixture.cancellations("understand-scope")
        XCTAssertEqual(forgotten, 2)
        XCTAssertNil(filters.understandingAnswers["question"])
    }

    func failedQuestion() async throws {
        await fixture.failNextCalls()
        filters.understand(filter: first, root: root, db: nil)
        try await xrayWait(1000) { filters.understandingAnswers["question"]?.state == "failed" }
        XCTAssertEqual(filters.understandingAnswers["question"]?.state, "failed")
        let failedAnswers = await fixture.requests("understand")
        XCTAssertGreaterThan(failedAnswers, 0, "Scope failure falls back to the answer call")
    }

    func resetQuestion() async throws {
        await fixture.waitForCalls()
        filters.understand(filter: second, root: root, db: nil)
        try await xrayWait(500) { await fixture.requests("understand-scope") >= 4 }
        let beforeReset = await fixture.requests("understand-scope")
        XCTAssertGreaterThanOrEqual(beforeReset, 4)
        store.reset()
        try await xrayWait(500) { await fixture.cancellations("understand-scope") == 3 }
        let afterReset = await fixture.cancellations("understand-scope")
        XCTAssertEqual(afterReset, 3)
        XCTAssertTrue(filters.understandingAnswers.isEmpty)
    }

    func cancelledSearch() async throws {
        store.open(root: root, db: nil)
        try await xrayWaitForScan(store)
        let search = try XCTUnwrap(ImportanceRater.temporaryFilter(for: "model flow"))
        filters.temporaryFilter = search
        let previousRequests = await fixture.requestCount()
        let previousCancellations = await fixture.cancellationCount()
        filters.searchFilter(filterId: search.id, root: root, db: nil)
        try await xrayWait(500) { await fixture.requestCount() > previousRequests }
        let searchRequests = await fixture.requestCount()
        XCTAssertGreaterThan(searchRequests, previousRequests)
        store.reset()
        try await xrayWait(500) { await fixture.cancellationCount() > previousCancellations }
        let searchCancellations = await fixture.cancellationCount()
        XCTAssertGreaterThan(searchCancellations, previousCancellations)
        store.open(root: root, db: nil)
        try await xrayWaitForScan(store)
        filters.searchFilter(filterId: search.id, root: root, db: nil)
        try await xrayWait(500) { await fixture.requestCount() > searchRequests }
        let retryRequests = await fixture.requestCount()
        XCTAssertGreaterThan(retryRequests, searchRequests)
        store.reset()
    }
}
