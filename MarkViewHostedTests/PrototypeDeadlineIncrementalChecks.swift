import Foundation
import XCTest
@testable import MarkView

extension PrototypeDeadlineChecks {
    /// A freshly built prototype with the baseline an incremental sync starts from.
    private struct IncrementalSync {
        let root: URL
        let folder: URL
        let manifest: PrototypeFiles.Manifest
        let record: PrototypeBaseline.Record
        var site: URL { PrototypeFiles.site(of: folder) }

        func status(_ record: PrototypeBaseline.Record) -> PrototypeBaseline.Status {
            let inventory = PrototypeFiles.inventory(root: root, sources: ["src"])
            let paths = Array(Set(record.scope.keys).union(inventory.entries.map(\.path)))
            return PrototypeBaseline.status(record: record, scope: PrototypeBaseline.fingerprints(root: root, paths: paths),
                                            site: PrototypeBaseline.siteFingerprints(site: site))
        }

        func state(_ id: String, _ status: PrototypeBaseline.Status) -> PrototypeBaseline.State? { status.units.first { $0.unit.id == id }?.state }

        func foundationFiles() -> [String: String] {
            Dictionary(uniqueKeysWithValues: PrototypeFiles.read(site: site)
                .filter { ["index.html", "app.js", "data.js", "styles.css"].contains($0.path) }.map { ($0.path, $0.content) })
        }
    }

    /// The two source files the sync cases change, as they were.
    private struct ChangedSources {
        let appJS: URL
        let toolbar: URL
        let appOriginal: String
        let toolbarOriginal: String

        init(root: URL) throws {
            appJS = root.appendingPathComponent("src/app.js")
            toolbar = root.appendingPathComponent("src/toolbar.html")
            appOriginal = try String(contentsOf: appJS, encoding: .utf8)
            toolbarOriginal = try String(contentsOf: toolbar, encoding: .utf8)
        }

        func restore() throws {
            try appOriginal.write(to: appJS, atomically: true, encoding: .utf8)
            try toolbarOriginal.write(to: toolbar, atomically: true, encoding: .utf8)
        }

        /// The last resort on an early exit; the run's own `restore()` reports a failure.
        func restoreBestEffort() {
            try? appOriginal.write(to: appJS, atomically: true, encoding: .utf8)
            try? toolbarOriginal.write(to: toolbar, atomically: true, encoding: .utf8)
        }
    }

    private static func builtPrototype(root: URL, scope: PrototypeAI.CodeScope) async throws -> IncrementalSync? {
        let fm = FileManager.default
        let folder = PrototypeFiles.folder(root: root, slug: "orders-inc")
        let site = PrototypeFiles.site(of: folder)
        try fm.createDirectory(at: site, withIntermediateDirectories: true)
        await PrototypeAssistantFixture.audit.reset()
        await PrototypeAssistantFixture.audit.set(variant: "")
        let order = PrototypeAI.BuildOrder(folder: folder, brief: "", sources: ["src"], mode: .code, codeScope: scope)
        let built = try await PrototypeAI.build(order, in: prototypeRunContext(root))
        try PrototypeFiles.snapshot(folder: folder, version: 1)
        var manifest = PrototypeFiles.Manifest(title: built.title, slug: "orders-inc", brief: "", sources: ["src"], mode: .code, gaps: built.gaps)
        manifest.version = 1
        manifest.components = built.components
        guard let input = built.baseline else { XCTFail("a code build carries the baseline input"); return nil }
        let record = baselineRecord(input, components: built.components, root: root, site: site)
        return IncrementalSync(root: root, folder: folder, manifest: manifest, record: record)
    }

    private static func baselineRecord(_ input: PrototypeAI.Built.BaselineInput, components: [PrototypeFiles.Component],
                                       root: URL, site: URL) -> PrototypeBaseline.Record {
        let named = input.scope + input.styles + input.screens.flatMap(\.sources) + components.map(\.path)
        return PrototypeBaseline.make(version: 1, build: .init(plan: input.plan, styles: input.styles, screens: input.screens),
                                      components: components,
                                      now: .init(scope: PrototypeBaseline.fingerprints(root: root, paths: named),
                                                 site: PrototypeBaseline.siteFingerprints(site: site)),
                                      sourceExists: { PrototypeFiles.isSourceFile(root: root, path: $0) })
    }

    /// Incremental sync (REQ-010, REQ-015): only the units whose source files changed are written again, with the stored plan; the
    /// plan, the shell and the other screens are not touched; a unit that cannot be rebuilt keeps its file and is reported; when
    /// nothing can be rebuilt the live version is restored.
    static func syncChangedUnits(root: URL, scope: PrototypeAI.CodeScope, before: [String: String]) async throws {
        guard let sync = try await builtPrototype(root: root, scope: scope) else { return }
        XCTAssertTrue(sync.state("orders", sync.status(sync.record)) == .inSync, "right after the build the screen is in sync")
        XCTAssertTrue(PrototypeBaseline.syncPlan(status: sync.status(sync.record), record: sync.record).mode == .nothing, "nothing changed: nothing to sync")

        // The code changes: the screen's script, and the toolbar component's file.
        let sources = try ChangedSources(root: root)
        defer { sources.restoreBestEffort() }
        try (sources.appOriginal + "\n// a new feature\n").write(to: sources.appJS, atomically: true, encoding: .utf8)
        try (sources.toolbarOriginal + "<!-- changed -->").write(to: sources.toolbar, atomically: true, encoding: .utf8)
        let synced = try await assertOnlyChangedUnitsRebuilt(sync)
        let next = assertBaselineAdvanced(sync, synced: synced)
        try await assertNothingRebuiltRestores(sync, next: next, sources: sources)
        try await assertUnreadablePlanRefused(sync, next: next)

        try sources.restore()
        let final = try checksums(root: root)
        XCTAssertTrue(final == before, "an incremental sync changed source files: \(final.filter { before[$0.key] != $0.value }.keys.sorted())")
        print("Prototype incremental sync: only the changed units are written again with the stored plan, a failed component is reported, nothing rebuilt restores the version; no source file changed.")
    }

    private static func assertOnlyChangedUnitsRebuilt(_ sync: IncrementalSync) async throws -> PrototypeAI.Synced {
        let drift = sync.status(sync.record)
        let plan = PrototypeBaseline.syncPlan(status: drift, record: sync.record)
        XCTAssertTrue(plan.mode == .incremental && Set(plan.units.map(\.unit.id)) == ["orders", "src/toolbar.html"],
                     "the plan names the units whose sources changed: \(plan.units.map(\.unit.id))")

        let foundationBefore = sync.foundationFiles()
        await PrototypeAssistantFixture.audit.reset()
        await PrototypeAssistantFixture.audit.set(variant: "synced")
        let synced = try await PrototypeAI.syncChanged(folder: sync.folder, manifest: sync.manifest,
                                                       outdated: .init(baseline: sync.record, units: plan.units), in: prototypeRunContext(sync.root))
        XCTAssertTrue(synced.screens == ["Orders"] && synced.rewritten == ["orders"] && synced.restyled, "\(synced.screens) \(synced.rewritten)")
        XCTAssertTrue(synced.failed.count == 1 && synced.failed[0].reason.contains("the toolbar has no source file to read"),
                     "the component that cannot be isolated is reported and does not stop the sync: \(synced.failed)")
        let labels = await PrototypeAssistantFixture.audit.labels
        XCTAssertTrue(labels == ["prototype:screen:orders", "prototype:component:src-toolbar-html"],
                     "no planner, no foundation, no unchanged unit is run: \(labels.sorted())")
        await assertUpdatePrompt()
        let live = try String(contentsOf: sync.site.appendingPathComponent("screens/orders.js"), encoding: .utf8)
        XCTAssertTrue(live.contains("Orders (synced)"), "the changed screen was written again")
        XCTAssertTrue(sync.foundationFiles() == foundationBefore, "the foundation files are not touched by an incremental sync")
        XCTAssertTrue(synced.components.map(\.path).contains("src/index.html"), "the components are linked again")
        return synced
    }

    private static func assertUpdatePrompt() async {
        let prompt = await PrototypeAssistantFixture.audit.prompts["prototype:screen:orders"] ?? ""
        XCTAssertTrue(prompt.contains("This is an UPDATE of a screen that already exists")
                     && prompt.contains("read them first:\n- src/app.js\n")
                     && prompt.contains("docs/prototypes/orders-inc/site/screens/orders.js"),
                     "the writer is told which files changed and where the current screen is")
        XCTAssertTrue(!prompt.contains("- src/index.html\n\nThe current"), "unchanged files are not listed as changed")
    }

    /// The baseline after the sync: the rebuilt screen is current, the component that failed still shows as changed.
    private static func assertBaselineAdvanced(_ sync: IncrementalSync, synced: PrototypeAI.Synced) -> PrototypeBaseline.Record {
        let (root, site, record) = (sync.root, sync.site, sync.record)
        let inventory = PrototypeFiles.inventory(root: root, sources: ["src"])
        let next = PrototypeBaseline.advanced(record, version: 2, rewritten: Set(synced.rewritten), refreshed: Set(synced.rewritten).union(["shell"]),
                                              now: .init(scope: PrototypeBaseline.fingerprints(root: root, paths: Array(Set(record.scope.keys).union(inventory.entries.map(\.path)))),
                                                         site: PrototypeBaseline.siteFingerprints(site: site)))
        let after = sync.status(next)
        XCTAssertTrue(sync.state("orders", after) == .inSync && sync.state("src/toolbar.html", after) == .codeChanged,
                     "orders: \(String(describing: sync.state("orders", after))), toolbar: \(String(describing: sync.state("src/toolbar.html", after)))")
        return next
    }

    // Nothing could be rebuilt: the live version is restored, not left half written.
    private static func assertNothingRebuiltRestores(_ sync: IncrementalSync, next: PrototypeBaseline.Record, sources: ChangedSources) async throws {
        let (folder, site, root) = (sync.folder, sync.site, sync.root)
        var manifest = sync.manifest
        try PrototypeFiles.snapshot(folder: folder, version: 2)
        manifest.version = 2
        try "DIRTY".write(to: site.appendingPathComponent("screens/orders.js"), atomically: true, encoding: .utf8)
        try (sources.appOriginal + "\n// another change\n").write(to: sources.appJS, atomically: true, encoding: .utf8)
        let again = PrototypeBaseline.syncPlan(status: sync.status(next), record: next)
        await PrototypeAssistantFixture.audit.set(variant: "orders-stub")
        var message = ""
        do {
            let outdated = PrototypeAI.Outdated(baseline: next, units: again.units.filter { $0.unit.id == "orders" })
            _ = try await PrototypeAI.syncChanged(folder: folder, manifest: manifest, outdated: outdated, in: prototypeRunContext(root))
        } catch {
            message = error.localizedDescription
        }
        XCTAssertTrue(message.contains("None of the 1 changed unit could be rebuilt"), "a sync that rebuilt nothing is a failure: \(message)")
        let restored = try String(contentsOf: site.appendingPathComponent("screens/orders.js"), encoding: .utf8)
        XCTAssertTrue(restored.contains("Orders (synced)"), "the previous version's files are back: \(restored.prefix(40))")
    }

    // A baseline whose plan cannot be read is refused with the way out.
    private static func assertUnreadablePlanRefused(_ sync: IncrementalSync, next: PrototypeBaseline.Record) async throws {
        var manifest = sync.manifest
        manifest.version = 2
        var broken = next
        broken.plan = "not json"
        var refused = ""
        do { _ = try await PrototypeAI.syncChanged(folder: sync.folder, manifest: manifest, outdated: .init(baseline: broken, units: []), in: prototypeRunContext(sync.root)) }
        catch { refused = error.localizedDescription }
        XCTAssertTrue(refused.contains("Rebuild everything"), "an unreadable stored plan points at Rebuild everything: \(refused)")
        await PrototypeAssistantFixture.audit.set(variant: "")
    }
}
