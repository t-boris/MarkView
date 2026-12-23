import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension EditorHostTests {
    @MainActor func testRealXRayProjectSwitchDoesNotWriteOldDatabase() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("xray-databases-" + UUID().uuidString, isDirectory: true)
        let alpha = base.appendingPathComponent("alpha", isDirectory: true)
        let beta = base.appendingPathComponent("beta", isDirectory: true)
        for root in [alpha, beta] {
            let sources = root.appendingPathComponent("Sources/App", isDirectory: true)
            try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
            try xrayWriteSources(sources)
        }
        let weakAlpha = WeakXRayDatabase(), weakBeta = WeakXRayDatabase()
        defer {
            if weakAlpha.value == nil && weakBeta.value == nil { try? FileManager.default.removeItem(at: base) }
        }
        let restoreSettings = xrayQuietSettings()
        defer { restoreSettings() }
        let fixture = XRayCancellationFixture()
        AIAssistantRunner.setTestRunner { request, delta, _ in try await fixture.run(request, onDelta: delta) }
        defer { AIAssistantRunner.setTestRunner(nil) }
        do {
            let alphaDB = try await SemanticDatabase.open(workspacePath: alpha)
            let betaDB = try await SemanticDatabase.open(workspacePath: beta)
            weakAlpha.value = alphaDB
            weakBeta.value = betaDB
            let store = ArchitectureStore()
            defer { store.reset() }
            try await XRayProjectSwitch.scan(store, root: alpha, database: alphaDB)
            let initial = await alphaDB.loadArchitecture()
            XCTAssertNotNil(initial)
            try await XRayProjectSwitch.cancelAnalysis(of: store, root: alpha, database: alphaDB, fixture: fixture)
            try await Task.sleep(nanoseconds: 200_000_000)
            let oldChanges = await alphaDB.fixtureTotalChanges()
            try await XRayProjectSwitch.scan(store, root: beta, database: betaDB)
            let newSnapshot = await betaDB.loadArchitecture()
            XCTAssertNotNil(newSnapshot)
            XCTAssertEqual(store.snapshot?.view("modules")?.nodes.first { $0.kind == "root" }?.name, "beta")
            try await Task.sleep(nanoseconds: 500_000_000)
            let afterSwitch = await alphaDB.fixtureTotalChanges()
            XCTAssertEqual(afterSwitch, oldChanges, "A cancelled analysis must not write to the previous project's database")
        }
        try await xrayWait(500) { weakAlpha.value == nil && weakBeta.value == nil }
        XCTAssertNil(weakAlpha.value, "The first SQLite database must close before its fixture is removed")
        XCTAssertNil(weakBeta.value, "The second SQLite database must close before its fixture is removed")
    }

    @MainActor func testRealXRayAnalysisStopsAcrossProjectChange() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("xray-switch-" + UUID().uuidString, isDirectory: true)
        let alpha = base.appendingPathComponent("alpha", isDirectory: true)
        let beta = base.appendingPathComponent("beta", isDirectory: true)
        for root in [alpha, beta] {
            let sources = root.appendingPathComponent("Sources/App", isDirectory: true)
            try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
            try xrayWriteSources(sources)
        }
        defer { try? FileManager.default.removeItem(at: base) }
        let restoreSettings = xrayQuietSettings()
        defer { restoreSettings() }
        let fixture = XRayCancellationFixture()
        AIAssistantRunner.setTestRunner { request, delta, _ in try await fixture.run(request, onDelta: delta) }
        defer { AIAssistantRunner.setTestRunner(nil) }
        let store = ArchitectureStore()
        defer { store.reset() }
        store.open(root: alpha, db: nil)
        try await xrayWaitForScan(store)
        XCTAssertNotNil(store.snapshot)
        let failedRequests = try await XRayProjectSwitch.failedAnalysis(of: store, root: alpha, fixture: fixture)
        try await XRayProjectSwitch.cancelledAnalysisKeepsNewLease(of: store, root: alpha, fixture: fixture, after: failedRequests)
        XCTAssertNil(store.snapshot)
        store.open(root: beta, db: nil)
        try await xrayWaitForScan(store)
        XCTAssertEqual(store.rootPath, beta.standardizedFileURL.path)
        XCTAssertEqual(store.snapshot?.view("modules")?.nodes.first { $0.kind == "root" }?.name, "beta")
    }
}

/// The steps of an analysis that is left behind by another project.
@MainActor private enum XRayProjectSwitch {
    static func scan(_ store: ArchitectureStore, root: URL, database: SemanticDatabase) async throws {
        store.open(root: root, db: database)
        try await xrayWait(1000) {
            let persisted = await database.loadArchitecture()
            return store.snapshot != nil && !store.isBusy && persisted != nil
        }
    }

    static func cancelAnalysis(of store: ArchitectureStore, root alpha: URL, database alphaDB: SemanticDatabase, fixture: XRayCancellationFixture) async throws {
        store.analyze(root: alpha, db: alphaDB)
        try await xrayWait(1000) { await fixture.requestCount() > 0 }
        let requests = await fixture.requestCount()
        XCTAssertGreaterThan(requests, 0)
        store.reset()
        try await xrayWait(500) { await fixture.cancellationCount() > 0 }
        let cancellations = await fixture.cancellationCount()
        XCTAssertGreaterThan(cancellations, 0)
    }

    static func failedAnalysis(of store: ArchitectureStore, root alpha: URL, fixture: XRayCancellationFixture) async throws -> Int {
        await fixture.failNextCalls()
        store.analyze(root: alpha, db: nil)
        try await xrayWait(1000) { await fixture.requestCount() > 0 && !store.isBusy }
        let failedRequests = await fixture.requestCount()
        XCTAssertGreaterThan(failedRequests, 0)
        XCTAssertFalse(store.isBusy)
        XCTAssertTrue(store.error?.hasPrefix("Analysis failed") == true)
        return failedRequests
    }

    static func cancelledAnalysisKeepsNewLease(of store: ArchitectureStore, root alpha: URL, fixture: XRayCancellationFixture, after failedRequests: Int) async throws {
        await fixture.waitForCalls()
        store.analyze(root: alpha, db: nil)
        try await xrayWait(1000) { await fixture.requestCount() > failedRequests }
        let requests = await fixture.requestCount()
        XCTAssertGreaterThan(requests, failedRequests)
        XCTAssertTrue(store.isBusy)
        store.reset()
        let newLease = store.beginRun()
        try await xrayWait(500) { await fixture.cancellationCount() > 0 }
        let cancellations = await fixture.cancellationCount()
        XCTAssertGreaterThan(cancellations, 0)
        XCTAssertTrue(store.isBusy, "The old task must not release the new run's lease")
        store.endRun(newLease)
        XCTAssertFalse(store.isBusy)
    }
}
