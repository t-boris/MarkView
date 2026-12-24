import Foundation
import XCTest
@testable import MarkView

/// "Sync from code" (REQ-006, DEC-005) over the reconstructed prototype.
extension PrototypeDeadlineChecks {
    /// What a sync of one prototype works on.
    private struct SyncTarget {
        let root: URL
        let folder: URL
        let scope: PrototypeAI.CodeScope
        var site: URL { PrototypeFiles.site(of: folder) }

        func sync(_ manifest: PrototypeFiles.Manifest, stage: @escaping PrototypeAI.Stage = { _ in }) async throws -> PrototypeAI.Built {
            try await PrototypeAI.sync(folder: folder, manifest: manifest, codeScope: scope, in: prototypeRunContext(root, stage: stage))
        }
    }

    /// "Sync from code" (REQ-006, DEC-005): the same build runs again against the current code and replaces the
    /// live site, the previous version stays restorable, a failed sync restores it, and no source file changes.
    static func syncFromCode(root: URL, folder: URL, scope: PrototypeAI.CodeScope, before: [String: String]) async throws {
        let target = SyncTarget(root: root, folder: folder, scope: scope)
        // The studio snapshots every accepted version; v1 is the creation.
        try PrototypeFiles.snapshot(folder: folder, version: 1)
        var manifest = PrototypeFiles.Manifest(title: "Fixture Orders", slug: "orders", brief: "", sources: ["src"], mode: .code)
        manifest.version = 1

        try await assertRequirementsModeRefused(target, manifest: manifest)
        try await assertSyncRebuilds(target, manifest: manifest)
        try PrototypeFiles.snapshot(folder: folder, version: 2)
        manifest.version = 2
        XCTAssertTrue(FileManager.default.fileExists(atPath: PrototypeFiles.versionFolder(of: folder, 1).appendingPathComponent("index.html").path)
                     && FileManager.default.fileExists(atPath: PrototypeFiles.versionFolder(of: folder, 2).appendingPathComponent("components/src-index-html.html").path),
                     "both versions are kept")
        try await assertFailedSyncRestores(target, manifest: manifest)

        let after = try checksums(root: root)
        XCTAssertTrue(after == before, "a sync changed source files: \(after.filter { before[$0.key] != $0.value }.keys.sorted())")
        print("Prototype sync from code: the reconstruction runs again into a new version, v1 stays, a failed sync restores the live site; no source file changed.")
    }

    // A requirements-mode prototype cannot be synced.
    private static func assertRequirementsModeRefused(_ target: SyncTarget, manifest: PrototypeFiles.Manifest) async throws {
        var refused = false
        do {
            var plain = manifest
            plain.mode = .requirements
            _ = try await target.sync(plain)
        } catch { refused = true }
        XCTAssertTrue(refused, "sync refuses a requirements-mode prototype")
        let untouched = try String(contentsOf: target.site.appendingPathComponent("screens/orders.js"), encoding: .utf8)
        XCTAssertTrue(untouched.contains("<h1>Orders</h1>"), "a refused sync changes nothing")
    }

    // The code changed: the sync reconstructs it again into site/, v1 keeps the earlier files.
    private static func assertSyncRebuilds(_ target: SyncTarget, manifest: PrototypeFiles.Manifest) async throws {
        let (folder, site) = (target.folder, target.site)
        await PrototypeAssistantFixture.audit.reset()
        await PrototypeAssistantFixture.audit.set(variant: "synced")
        let steps = Phases()
        let synced = try await target.sync(manifest, stage: { event in
            if case .step(let text) = event { steps.add(text) }
            if case .phase(let text) = event { steps.add(text) }
        })
        XCTAssertTrue(synced.title == "Fixture Orders (synced)" && synced.screens == ["Orders"], "\(synced.title) \(synced.screens)")
        XCTAssertTrue(synced.components.map(\.path) == ["src/index.html", "src/toolbar.html"] && synced.components[0].page != nil, "the sync records the components again")
        XCTAssertTrue(steps.first == "Clearing the previous files (kept as v1)", "\(steps.first ?? "")")
        let live = try String(contentsOf: site.appendingPathComponent("screens/orders.js"), encoding: .utf8)
        let kept = try String(contentsOf: PrototypeFiles.versionFolder(of: folder, 1).appendingPathComponent("screens/orders.js"), encoding: .utf8)
        XCTAssertTrue(live.contains("Orders (synced)") && kept.contains("<h1>Orders</h1>") && !kept.contains("synced"), "the live site is the new reconstruction, v1 the old one")
        let labels = await PrototypeAssistantFixture.audit.labels
        XCTAssertTrue(labels.contains("prototype:plan") && labels.contains("prototype:screen:orders") && labels.contains("prototype:component:src-index-html"),
                     "a sync runs the same stages as creation: \(labels.sorted())")
        let plan = await PrototypeAssistantFixture.audit.prompts["prototype:plan"] ?? ""
        XCTAssertTrue(plan.contains("- src\n") && plan.contains("Electron renderer"), "the sync plans with the same sources and scope hints")
    }

    // A sync whose planner fails leaves the prototype as it was: the live site is v2 again.
    private static func assertFailedSyncRestores(_ target: SyncTarget, manifest: PrototypeFiles.Manifest) async throws {
        let (fm, site) = (FileManager.default, target.site)
        await PrototypeAssistantFixture.audit.set(variant: "failing")
        var failed = false
        do {
            _ = try await target.sync(manifest)
        } catch {
            failed = error.localizedDescription.contains("the planner could not read the code")
        }
        XCTAssertTrue(failed, "the failed sync reports the planner's error")
        let restored = try String(contentsOf: site.appendingPathComponent("screens/orders.js"), encoding: .utf8)
        XCTAssertTrue(restored.contains("Orders (synced)") && fm.fileExists(atPath: site.appendingPathComponent("components/src-index-html.html").path),
                     "a failed sync restores the previous version's files")
        await PrototypeAssistantFixture.audit.set(variant: "")
    }
}
