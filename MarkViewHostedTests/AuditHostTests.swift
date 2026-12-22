import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The Audit tool's host over a real folder (Project Audit REQ-001, REQ-003, REQ-007, REQ-009, REQ-010).
final class AuditHostTests: XCTestCase {
    @MainActor func testRunIsOnDemandSavedAndReadAgain() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("audit-host-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        for folder in ["App/Cart", "App/Sync", "App/UI", "AppTests"] {
            try fm.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        let branches = (0..<12).map { "        if value == \($0) { return \($0) }" }.joined(separator: "\n")
        try "struct Engine {\n    func reconcile(_ value: Int) -> Int {\n\(branches)\n        return -1\n    }\n}\n"
            .write(to: root.appendingPathComponent("App/Sync/Engine.swift"), atomically: true, encoding: .utf8)
        try "struct Store {\n    func apply() {}\n}\n".write(to: root.appendingPathComponent("App/Cart/Store.swift"), atomically: true, encoding: .utf8)
        try "struct Screen {\n    func draw() {}\n}\n".write(to: root.appendingPathComponent("App/UI/Screen.swift"), atomically: true, encoding: .utf8)
        try "func testAll() {}\n".write(to: root.appendingPathComponent("AppTests/EngineTests.swift"), atomically: true, encoding: .utf8)
        try "{}".write(to: root.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)

        func settle(_ host: AuditHost) async {
            for _ in 0..<600 where host.stage != nil { try? await Task.sleep(nanoseconds: 20_000_000) }
        }

        let host = AuditHost()
        host.prepare(root)
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertNil(host.stage, "REQ-001: opening the tab starts nothing")
        XCTAssertNil(host.run, "REQ-001: a project that was never audited has no run")
        XCTAssertFalse(fm.fileExists(atPath: ProjectPaths.auditFolder(root).path), "REQ-009: opening the tab writes nothing")

        host.start()
        XCTAssertNotNil(host.stage, "REQ-001: the run shows its stage")
        await settle(host)
        let run = try XCTUnwrap(host.run)
        XCTAssertEqual(run.files.map(\.path), ["App/Cart/Store.swift", "App/Sync/Engine.swift", "App/UI/Screen.swift", "AppTests/EngineTests.swift"])
        XCTAssertEqual(run.history, .notARepository, "REQ-003: a folder that is not a repository is measured without history")
        XCTAssertEqual(run.skippedCount(.notSource), 1)
        let reconcile = try XCTUnwrap(run.functionsOverThreshold(of: host.scopePaths, tests: false).first)
        XCTAssertEqual([reconcile.name, "\(reconcile.complexity)", "\(reconcile.line)"], ["Engine.reconcile", "13", "2"])
        XCTAssertNil(host.problem)
        let written = try fm.subpathsOfDirectory(atPath: root.path).filter { $0.hasPrefix(".dde") }.sorted()
        XCTAssertEqual(written, [".dde", ".dde/audit", ".dde/audit/last-run.json"], "REQ-009: the only writes are under .dde/audit")

        // REQ-010: a module is a view over the run.
        XCTAssertEqual(run.modules, ["App/Cart", "App/Sync", "App/UI"])
        host.show(module: "App/Cart")
        XCTAssertEqual(host.scopePaths, ["App/Cart/Store.swift"])
        XCTAssertTrue(run.functionsOverThreshold(of: host.scopePaths, tests: false).isEmpty)

        // REQ-007: the saved run is shown again by a new window.
        let reopened = AuditHost()
        reopened.prepare(root)
        XCTAssertEqual(reopened.run, run)
        XCTAssertNil(reopened.stage)

        // REQ-001: a cancelled run leaves the previous result in place.
        reopened.start()
        reopened.cancel()
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertNil(reopened.stage)
        XCTAssertEqual(reopened.run, run)

        // REQ-007: an unreadable run file is reported, not shown as "never audited" without a word.
        try "{ not json".write(to: AuditHost.runFile(root), atomically: true, encoding: .utf8)
        let damaged = AuditHost()
        damaged.prepare(root)
        XCTAssertNil(damaged.run)
        XCTAssertNotNil(damaged.problem)

        // The folder changes: the other project's run is not shown.
        host.projectClosed()
        XCTAssertNil(host.run)
        XCTAssertTrue(host.scope.isEmpty)
    }
}
