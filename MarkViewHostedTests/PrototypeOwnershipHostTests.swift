import Foundation
import XCTest
@testable import MarkView

@MainActor private final class PrototypeOwnershipFixtureWriter {
    var writes = 0
    var failure: String?
    var gate: CheckedContinuation<Void, Never>?
    var hold = false

    func release() { gate?.resume(); gate = nil; hold = false }
    func write(_ plan: PrototypeHandoff.FeaturePlan, _ store: FeatureStore) async throws -> PrototypeFeatureWriter.Created {
        writes += 1
        if hold { await withCheckedContinuation { gate = $0 } }
        if let failure { throw PrototypeFeatureWriter.Failure(message: failure) }
        return .init(slug: "shop-sync", overview: URL(fileURLWithPath: "/tmp/shop-sync.md"),
                     requirements: plan.requirements.count, pictures: 0, skipped: [])
    }
}

extension EditorHostTests {
    @MainActor func testPrototypeSessionAndHandoffOwnership() async throws {
        let checks = PrototypeOwnershipChecks()
        try await checks.session()
        try await checks.release()
        await checks.handoff()
    }
}

@MainActor private struct PrototypeOwnershipChecks: ConditionFirstChecks {
    private func waitFor(_ seconds: Double = 10, _ condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
        return condition()
    }

    /// A prototype made from code, saved in a new project: a manifest at version 1 and a site with a page.
    func makePrototype() throws -> (root: URL, slug: String) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("proto-owner-\(UUID().uuidString)", isDirectory: true).resolvingSymlinksInPath()
        let folder = PrototypeFiles.folder(root: root, slug: "shop")
        try FileManager.default.createDirectory(at: PrototypeFiles.site(of: folder), withIntermediateDirectories: true)
        try "<html><body>Shop</body></html>".write(to: PrototypeFiles.site(of: folder).appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        var manifest = PrototypeFiles.Manifest(title: "Shop", slug: "shop", brief: "", sources: [], mode: .code)
        manifest.version = 1
        try PrototypeFiles.saveManifest(manifest, in: folder)
        return (root, "shop")
    }

    func session() async throws {
        let (root, slug) = try makePrototype()
        defer { try? FileManager.default.removeItem(at: root) }
        guard let session = PrototypeSession(root: root, slug: slug) else { check(false, "the saved prototype opens"); return }
        check(session.canSyncFromCode, "the saved prototype can be checked against its code")

        await statusCheck(session)
        await syncPreview(session)
        await handoffWithoutChanges(session)
    }

    private func statusCheck(_ session: PrototypeSession) async {
        // The status check: started, replaced by a newer one, ends once.
        session.startSyncStatusCheck()
        session.startSyncStatusCheck()
        check(await waitFor { session.checkingSync || session.syncStatus != nil }, "a started check shows that it works")
        check(await waitFor { !session.checkingSync && session.syncStatus != nil }, "the check ends with a status")
    }

    private func syncPreview(_ session: PrototypeSession) async {
        // The sync preview: started, a second press while it works is refused, the answer comes.
        session.previewSync()
        check(session.preparingSync, "a started preview shows that it works")
        session.previewSync()
        check(await waitFor { !session.preparingSync && session.syncPreview != nil }, "the preview ends with an offer")
        check(session.syncPreview?.version == 1, "and the offer is for the saved version")
    }

    private func handoffWithoutChanges(_ session: PrototypeSession) async {
        // The hand-off: started, a second press refused; with nothing changed the sheet says so and no run is made.
        session.prepareHandoff()
        check(session.preparingHandoff, "a started hand-off shows that it works")
        session.prepareHandoff()
        check(await waitFor { !session.preparingHandoff && session.handoff != nil }, "the hand-off ends with its answer")
        check(session.handoff?.changes.isEmpty == true && session.handoffRun == nil, "with no changes to hand off there is no run")
    }

    /// The session's work does not hold it: it is freed when its owner lets it go, whatever it started.
    func release() async throws {
        let (root, slug) = try makePrototype()
        defer { try? FileManager.default.removeItem(at: root) }
        weak var weakSession: PrototypeSession?
        do {
            let session = PrototypeSession(root: root, slug: slug)
            weakSession = session
            session?.startSyncStatusCheck()
            session?.previewSync()
            session?.prepareHandoff()
        }
        check(await waitFor(15) { weakSession == nil }, "a session whose tab closed is freed once its short work has ended: nothing holds it")
    }

    private func handoffContext() -> PrototypeHandoffRun.Context {
        let trade = PrototypeHandoff.Item(id: "trade", name: "Trade", kind: .screen, files: ["screens/trade.js"], components: [], alsoChangedInCode: [])
        let changes = PrototypeHandoff.Changes(baselineVersion: 3, items: [trade], history: [], codeChanged: [])
        return PrototypeHandoffRun.Context(root: FileManager.default.temporaryDirectory, folder: FileManager.default.temporaryDirectory,
                                           slug: "shop", title: "Shop", version: 4, components: [], theme: nil, changes: changes,
                                           reference: "shop", siteRelative: "site")
    }

    func handoff() async {
        let writer = PrototypeOwnershipFixtureWriter()
        let context = handoffContext()
        let run = await featureWrittenOnce(writer, context: context)
        await failureIsSaid(writer, context: context, first: run)
    }

    private func featureWrittenOnce(_ writer: PrototypeOwnershipFixtureWriter, context: PrototypeHandoffRun.Context) async -> PrototypeHandoffRun {
        let run = PrototypeHandoffRun(context: context, record: { _ in }, writeFeature: writer.write)
        check(run.draft != nil, "the run has a draft to create the feature from")

        // Start: the feature is written once, however often the button is pressed; the window is told once.
        writer.hold = true
        var told: [String] = []
        run.startCreate(into: FeatureStore()) { told.append($0.slug) }
        run.startCreate(into: FeatureStore()) { _ in told.append("second") }
        check(await waitFor { writer.gate != nil && run.creating }, "the writer is under way and the run shows that it works")
        check(writer.writes == 1, "a second press while it works wrote nothing more")
        writer.release()
        check(await waitFor { !run.creating && run.created != nil }, "the creation ends with the feature")
        check(told == ["shop-sync"], "and the window was told once, with the feature (\(told))")
        return run
    }

    private func failureIsSaid(_ writer: PrototypeOwnershipFixtureWriter, context: PrototypeHandoffRun.Context, first run: PrototypeHandoffRun) async {
        // A failure is said and the window is not told.
        let again = PrototypeHandoffRun(context: context, record: { _ in }, writeFeature: writer.write)
        writer.failure = "The feature could not be created."
        var toldAgain = false
        again.startCreate(into: FeatureStore()) { _ in toldAgain = true }
        check(await waitFor { !again.creating && again.createFailure != nil }, "a creation that fails says why")
        check(!toldAgain && again.created == nil, "and nobody is told that a feature exists")
        again.close()
        run.close()
    }
}
