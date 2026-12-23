import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension EditorHostTests {
    @MainActor func testRealXRayEdgeAndNodeCancellation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("xray-edge-" + UUID().uuidString, isDirectory: true)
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
        let nodes = try XCTUnwrap(store.snapshot?.view("modules")?.nodes.filter { $0.kind == "file" })
        guard nodes.count >= 2 else { XCTFail("The scan must find both source files"); return }
        let source = nodes[0].id, target = nodes[1].id
        let key = "modules|\(source)|\(target)"
        let link = ArchitectureStore.EdgeLink(view: "modules", source: source, target: target, kind: "imports", label: nil)
        let run = XRayEdgeRun(root: root, store: store, fixture: fixture, link: link, key: key)
        try await run.replacedExplanation()
        try await run.cancelledStream()
        try await run.answeredExplanation()
        try await run.cancelledDescription()
    }
}

/// One edge of a scanned project, explained and cancelled.
@MainActor private struct XRayEdgeRun {
    let root: URL
    let store: ArchitectureStore
    let fixture: XRayCancellationFixture
    let link: ArchitectureStore.EdgeLink
    let key: String

    private func reopen() async throws {
        store.open(root: root, db: nil)
        try await xrayWaitForScan(store)
    }

    func replacedExplanation() async throws {
        store.explainEdge(link, root: root, db: nil)
        try await xrayWait(500) { await fixture.requests("xray-link") == 1 }
        let first = await fixture.requests("xray-link")
        XCTAssertEqual(first, 1)
        store.explainEdge(link, root: root, db: nil, fresh: true)
        try await xrayWait(500) {
            let requests = await fixture.requests("xray-link")
            let cancellations = await fixture.cancellations("xray-link")
            return requests == 2 && cancellations == 1
        }
        let replacements = await fixture.requests("xray-link")
        let firstCancelled = await fixture.cancellations("xray-link")
        XCTAssertEqual(replacements, 2)
        XCTAssertEqual(firstCancelled, 1)
        XCTAssertEqual(store.edgeNotes[key]?.pending, true)
        store.reset()
        try await xrayWait(500) { await fixture.cancellations("xray-link") == 2 }
        let allCancelled = await fixture.cancellations("xray-link")
        XCTAssertEqual(allCancelled, 2)
        XCTAssertTrue(store.edgeNotes.isEmpty)
        XCTAssertNil(store.snapshot)
    }

    func cancelledStream() async throws {
        try await reopen()
        await fixture.stream(["a", "b", "c"], for: "xray-link")
        let revision = store.revision
        store.explainEdge(link, root: root, db: nil, fresh: true)
        try await xrayWait(500) { store.edgeNotes[key]?.text == "abc" }
        XCTAssertEqual(store.edgeNotes[key]?.text, "abc")
        XCTAssertGreaterThan(store.revision, revision)
        store.reset()
        try await xrayWait(500) { await fixture.cancellations("xray-link") == 3 }
        let streamCancelled = await fixture.cancellations("xray-link")
        XCTAssertEqual(streamCancelled, 3)
        let afterReset = store.revision
        try await Task.sleep(nanoseconds: 800_000_000)
        XCTAssertEqual(store.revision, afterReset, "A delayed streaming refresh must not update a closed project")
        XCTAssertTrue(store.edgeNotes.isEmpty)
    }

    func answeredExplanation() async throws {
        try await reopen()
        await fixture.stream([], for: "xray-link")
        await fixture.answerNextCalls()
        store.explainEdge(link, root: root, db: nil, fresh: true)
        try await xrayWait(500) { store.edgeNotes[key]?.pending == false }
        XCTAssertEqual(store.edgeNotes[key]?.pending, false)
        XCTAssertEqual(store.edgeNotes[key]?.text, "A fixture answer.")
    }

    func cancelledDescription() async throws {
        await fixture.waitForCalls()
        let node = try XCTUnwrap(store.snapshot?.view("modules")?.nodes.first { $0.kind == "file" })
        store.describe(viewId: "modules", nodeId: node.id, root: root, db: nil)
        try await xrayWait(500) { await fixture.requests("xray-describe") == 1 }
        let describe = await fixture.requests("xray-describe")
        XCTAssertEqual(describe, 1)
        store.reset()
        try await xrayWait(500) { await fixture.cancellations("xray-describe") == 1 }
        let describeCancelled = await fixture.cancellations("xray-describe")
        XCTAssertEqual(describeCancelled, 1)
        XCTAssertNil(store.snapshot)
        try await reopen()
        store.describe(viewId: "modules", nodeId: node.id, root: root, db: nil)
        try await xrayWait(500) { await fixture.requests("xray-describe") == 2 }
        let retried = await fixture.requests("xray-describe")
        XCTAssertEqual(retried, 2)
        store.reset()
        try await xrayWait(500) { await fixture.cancellations("xray-describe") == 2 }
        let retriedCancelled = await fixture.cancellations("xray-describe")
        XCTAssertEqual(retriedCancelled, 2)
    }
}
