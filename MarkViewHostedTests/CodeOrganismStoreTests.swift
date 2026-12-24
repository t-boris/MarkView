import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The untracked file the local-edits snapshot captures before it is deleted.
private enum UntrackedRetryHelper {
    static let path = "internal/adapter/retry_helper.go"
    static let original = "package adapter\n\nfunc BackoffRetry() error {\n\treturn nil // captured untracked v1\n}\n"
}

/// The store, its repository and the first commit of the multi-language fixture.
private struct OrganismStoreRun {
    let store: CodeOrganismStore
    let repo: URL
    let commit1: String
}

/// The snapshot with two payment recordings, and the bundles they are imported from.
private struct OrganismLocalRecordings {
    let localSnapshotId: String
    let commit2: String
    let bundleParent: URL
}

extension EditorHostTests {
    @MainActor
    func testCodeOrganismStoreSnapshotsFolderScopeAndCapturedSourceAfterEdits() async throws {
        let (repo, commit1) = try OrganismHostFixture.makeMultiLanguageRepo()
        defer { try? FileManager.default.removeItem(at: repo) }

        // 0. Default build runs in Live Local Mode: excludes tests/docs, populates living anatomy + external boundaries, no .dde snapshots created
        try AtomicFile.write("package payment\n\nfunc TestCharge() {}\n", to: repo.appendingPathComponent("internal/payment/handler_test.go"))
        try AtomicFile.write("# Architecture Notes\n", to: repo.appendingPathComponent("docs/readme.md"))
        let projectHost = OrganismTestHost(project: repo)
        let store = CodeOrganismStore(host: projectHost)
        await store.build(root: repo)?.value
        let run = OrganismStoreRun(store: store, repo: repo, commit1: commit1)
        try await checkLiveBuild(run)
        try await checkCommitBuilds(run)
        let (model1, layout1) = try await checkFullCommitBuild(run)
        try await checkCameraRestored(run, snapshotId: model1.snapshotId, layout: layout1)
        try await checkFolderScope(run, model: model1, layout: layout1)
        try await checkHistoricalSource(run, model: model1)
        try await checkRevisionDiff(run)

        let bundleParent = FileManager.default.temporaryDirectory
            .appendingPathComponent("mv-organism-bundles-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: bundleParent) }
        let recordings = try await captureUntrackedSnapshot(run, bundleParent: bundleParent)
        let runA = try writeSuccessfulPayment(recordings)
        let runB = try writeRetriedPayment(recordings)
        try await checkComparisonAndCapturedSource(run, runA: runA, runB: runB, snapshotId: recordings.localSnapshotId)
    }

    @MainActor private func checkLiveBuild(_ run: OrganismStoreRun) async throws {
        let store = run.store, repo = run.repo
        XCTAssertNil(store.state.error)
        XCTAssertTrue(store.state.liveMode)
        let liveModel = try XCTUnwrap(store.state.model)
        XCTAssertEqual(liveModel.sourceKind, .liveWorkspace)
        XCTAssertFalse(liveModel.files.contains { $0.filePath == "internal/payment/handler_test.go" }, "Tests excluded by default")
        XCTAssertFalse(liveModel.files.contains { $0.filePath == "docs/readme.md" }, "Docs excluded by default")
        let liveAnatomy = try XCTUnwrap(liveModel.anatomy)
        XCTAssertGreaterThan(liveAnatomy.profile.excludedFilesCount, 0)
        XCTAssertFalse(liveAnatomy.organs.isEmpty)
        XCTAssertFalse(liveAnatomy.vitalFlows.isEmpty)
        let resolvedLiveFile = await store.resolveSourceURL(
            snapshotId: liveModel.snapshotId,
            path: "internal/payment/handler.go",
            root: repo
        )
        XCTAssertEqual(
            resolvedLiveFile.map { ProjectPaths.canonical($0).path },
            ProjectPaths.canonical(repo.appendingPathComponent("internal/payment/handler.go")).path
        )
    }

    @MainActor private func checkCommitBuilds(_ run: OrganismStoreRun) async throws {
        let store = run.store, repo = run.repo, commit1 = run.commit1
        await store.build(mode: "commit", gitRevision: commit1, includeTestsAndDocs: false, root: repo)?.value
        XCTAssertNil(store.state.error)
        XCTAssertFalse(store.state.liveMode)
        let prodCommit1 = try XCTUnwrap(store.state.model)
        XCTAssertFalse(prodCommit1.files.contains { $0.filePath == "notes/spec.custom" }, "Commit mode must exclude doc/notes files when includeTestsAndDocs is false")
        XCTAssertNotNil(prodCommit1.anatomy?.security, "Commit mode must enrich full anatomy & security from real commit blobs")
        XCTAssertFalse(store.state.branches.isEmpty, "Store must populate Git branches for revision & diff selectors")
    }

    @MainActor private func checkFullCommitBuild(_ run: OrganismStoreRun) async throws
        -> (OrganismProgramModel, OrganismLayoutSnapshot) {
        let store = run.store, repo = run.repo, commit1 = run.commit1
        await store.build(mode: "commit", gitRevision: commit1, includeTestsAndDocs: true, root: repo)?.value

        XCTAssertNil(store.state.error)
        XCTAssertFalse(store.state.liveMode)
        let model1 = try XCTUnwrap(store.state.model)
        let layout1 = try XCTUnwrap(store.state.layout)
        XCTAssertEqual(model1.snapshotId, OrganismSnapshotIdentity.committedId(gitRevision: commit1))
        XCTAssertTrue(model1.files.contains { $0.filePath == "notes/spec.custom" && !$0.isParsed && $0.loc == 3 })
        XCTAssertTrue(model1.languageReports.contains { $0.language == "go" && $0.precision == .filesAndFunctions })
        XCTAssertTrue(model1.languageReports.contains { $0.language == "python" && $0.precision == .filesAndFunctions })
        return (model1, layout1)
    }

    @MainActor private func checkCameraRestored(_ run: OrganismStoreRun, snapshotId: String, layout layout1: OrganismLayoutSnapshot) async throws {
        let store = run.store, repo = run.repo
        let customCamera = OrganismCameraState(
            position: OrganismVec3(x: 11, y: 22, z: 33),
            target: OrganismVec3(x: 1, y: 2, z: 3),
            fov: 48
        )
        await store.saveCamera(customCamera, snapshotId: snapshotId, root: repo)?.value

        let reopenedStore = CodeOrganismStore(host: OrganismTestHost(project: repo))
        await reopenedStore.selectSnapshot(snapshotId: snapshotId, root: repo)?.value
        XCTAssertEqual(reopenedStore.state.layout?.camera, customCamera)
        XCTAssertEqual(reopenedStore.state.layout?.modulePositions, layout1.modulePositions)
    }

    @MainActor private func checkFolderScope(_ run: OrganismStoreRun, model model1: OrganismProgramModel, layout layout1: OrganismLayoutSnapshot) async throws {
        let repo = run.repo, commit1 = run.commit1
        let folderURL = repo.appendingPathComponent("internal", isDirectory: true)
        let folderHost = OrganismTestHost(project: folderURL, projectRoot: repo)
        let folderStore = CodeOrganismStore(host: folderHost)
        await folderStore.build(mode: "commit", gitRevision: commit1, includeTestsAndDocs: true, root: folderURL)?.value
        let scopedModel = try XCTUnwrap(folderStore.state.model)
        let scopedLayout = try XCTUnwrap(folderStore.state.layout)
        XCTAssertEqual(folderStore.state.folderScope, "internal")
        let editor = folderStore.editorState
        XCTAssertEqual(editor.model?.files.map(\.id), model1.files.map(\.id))
        XCTAssertEqual(editor.model?.snapshotId, scopedModel.snapshotId)
        XCTAssertEqual(editor.folderScope, "internal")
        XCTAssertEqual(editor.layout, scopedLayout)
        checkScopedModules(scopedModel, layout: scopedLayout, full: layout1)
    }

    private func checkScopedModules(_ scopedModel: OrganismProgramModel, layout scopedLayout: OrganismLayoutSnapshot, full layout1: OrganismLayoutSnapshot) {
        XCTAssertFalse(scopedModel.modules.contains { $0.modulePath == "cmd/server" })
        XCTAssertFalse(scopedModel.modules.contains { $0.modulePath == "scripts" })
        XCTAssertTrue(scopedModel.modules.contains { $0.modulePath == "internal/payment" })
        XCTAssertTrue(scopedModel.modules.contains { $0.modulePath == "internal/adapter" })
        XCTAssertEqual(
            scopedLayout.modulePositions["mod:internal/payment"],
            layout1.modulePositions["mod:internal/payment"],
            "Folder scope must retain exact repository map coordinates"
        )
        XCTAssertTrue(scopedModel.moduleVessels.allSatisfy { vessel in
            let ids = Set(scopedModel.modules.map(\.id))
            return ids.contains(vessel.sourceModuleId) && ids.contains(vessel.targetModuleId)
        })
    }

    @MainActor private func checkHistoricalSource(_ run: OrganismStoreRun, model model1: OrganismProgramModel) async throws {
        let store = run.store, repo = run.repo
        let gwURL = repo.appendingPathComponent("internal/adapter/gateway.go")
        try AtomicFile.write("package adapter\n\ntype Gateway struct{}\n\nfunc (g Gateway) Submit() error {\n\t// commit 2 version\n\treturn nil\n}\n", to: gwURL)
        try OrganismHostFixture.git(["add", "internal/adapter/gateway.go"], in: repo)
        try OrganismHostFixture.git(["commit", "-q", "-m", "Commit 2"], in: repo)

        let resolvedHistorical = await store.resolveSourceURL(
            snapshotId: model1.snapshotId,
            path: "internal/adapter/gateway.go",
            root: repo
        )
        let historicalURL = try XCTUnwrap(resolvedHistorical)
        let historicalText = try String(contentsOf: historicalURL, encoding: .utf8)
        XCTAssertFalse(historicalText.contains("commit 2 version"), "Must open exact commit1 blob even after HEAD advanced")
        XCTAssertEqual(store.relativePath(for: historicalURL), "internal/adapter/gateway.go")
    }

    @MainActor private func checkRevisionDiff(_ run: OrganismStoreRun) async throws {
        let store = run.store, repo = run.repo, commit1 = run.commit1
        await store.compareRevisions(baseRevision: commit1, targetRevision: "live", includeTestsAndDocs: false, root: repo)?.value
        XCTAssertNil(store.state.error)
        let revDiff = try XCTUnwrap(store.state.revisionDiff)
        XCTAssertEqual(revDiff.baseRevision, commit1)
        XCTAssertEqual(revDiff.targetLabel, "Live Local")
        XCTAssertEqual(revDiff.modifiedModuleCount, 1)
        XCTAssertTrue(revDiff.modules.contains { $0.moduleId == "mod:internal/adapter" && $0.status == .modified })
        // Clear revision comparison cleanly
        await store.compareRevisions(baseRevision: nil, targetRevision: nil, includeTestsAndDocs: false, root: repo)?.value
        XCTAssertNil(store.state.revisionDiff)
    }

    @MainActor private func captureUntrackedSnapshot(_ run: OrganismStoreRun, bundleParent: URL) async throws -> OrganismLocalRecordings {
        let store = run.store, repo = run.repo
        let untrackedPath = UntrackedRetryHelper.path, untrackedOriginal = UntrackedRetryHelper.original
        try AtomicFile.write(untrackedOriginal, to: repo.appendingPathComponent(untrackedPath))
        await store.captureLocalSnapshot(root: repo)?.value
        let localSnapshotId = try XCTUnwrap(store.state.currentSnapshotId)
        XCTAssertTrue(localSnapshotId.hasPrefix("local:"))
        let commit2 = try OrganismHostFixture.git(["rev-parse", "HEAD"], in: repo)
        XCTAssertNotEqual(localSnapshotId, OrganismSnapshotIdentity.committedId(gitRevision: commit2))
        return OrganismLocalRecordings(localSnapshotId: localSnapshotId, commit2: commit2, bundleParent: bundleParent)
    }

    private func manifest(_ recordings: OrganismLocalRecordings, id: String, name: String, startNs: Int64) -> [String: Any] {
        [
            "schemaVersion": 1,
            "gitCommit": recordings.commit2,
            "recordingId": id,
            "name": name,
            "recordingStartUnixNano": String(startNs),
            "sourceMode": "local-edits",
            "sourceSnapshotId": recordings.localSnapshotId
        ]
    }

    private func paymentSpans(_ spans: [[String: Any]]) -> [String: Any] {
        ["resourceSpans": [[
            "resource": ["attributes": [OrganismHostFixture.strAttr("service.name", "payment-svc")]],
            "scopeSpans": [["spans": spans]]
        ]]]
    }

    /// The source location and step attributes every payment span carries.
    private func stepAttributes(_ site: (path: String, function: String, line: Int), step: String, attempt: Int) -> [[String: Any]] {
        [
            OrganismHostFixture.strAttr("code.file.path", site.path),
            OrganismHostFixture.strAttr("code.function.name", site.function),
            OrganismHostFixture.intAttr("code.line.number", site.line),
            OrganismHostFixture.strAttr("markview.step.key", step),
            OrganismHostFixture.intAttr("markview.attempt", attempt)
        ]
    }

    private func writeSuccessfulPayment(_ recordings: OrganismLocalRecordings) throws -> URL {
        let baseNs: Int64 = 1_733_800_000_000_000_000
        let spans = [
            OrganismHostFixture.makeSpan(
                SpanIdentity(traceId: "11111111111111111111111111111111", spanId: "aaaa000000000001"),
                name: "Handler.Charge",
                SpanTiming(startNs: baseNs + 5_000_000, endNs: baseNs + 60_000_000),
                SpanDetail(attributes: stepAttributes(("internal/payment/handler.go", "Charge", 7), step: "payment.handler", attempt: 1))
            ),
            OrganismHostFixture.makeSpan(
                SpanIdentity(traceId: "11111111111111111111111111111111", spanId: "aaaa000000000002", parentSpanId: "aaaa000000000001"),
                name: "Gateway.Submit",
                SpanTiming(startNs: baseNs + 15_000_000, endNs: baseNs + 50_000_000),
                SpanDetail(attributes: stepAttributes(("internal/adapter/gateway.go", "Submit", 5), step: "payment.adapter", attempt: 1))
            )
        ]
        return try OrganismHostFixture.writeBundle(
            in: recordings.bundleParent, name: "pay-ok",
            manifest: manifest(recordings, id: "pay-ok", name: "Payment Success", startNs: baseNs),
            spans: paymentSpans(spans)
        )
    }

    private func writeRetriedPayment(_ recordings: OrganismLocalRecordings) throws -> URL {
        let baseNs: Int64 = 1_733_800_000_000_000_000
        let untrackedPath = UntrackedRetryHelper.path
        let retryLink: [String: Any] = [
            "traceId": "22222222222222222222222222222222",
            "spanId": "bbbb000000000002",
            "attributes": [OrganismHostFixture.boolAttr("markview.retry", true)]
        ]
        let spans = [
            OrganismHostFixture.makeSpan(
                SpanIdentity(traceId: "22222222222222222222222222222222", spanId: "bbbb000000000001"),
                name: "Handler.Charge",
                SpanTiming(startNs: baseNs + 10_005_000_000, endNs: baseNs + 10_180_000_000),
                SpanDetail(attributes: stepAttributes(("internal/payment/handler.go", "Charge", 7), step: "payment.handler", attempt: 1))
            ),
            OrganismHostFixture.makeSpan(
                SpanIdentity(traceId: "22222222222222222222222222222222", spanId: "bbbb000000000002", parentSpanId: "bbbb000000000001"),
                name: "Gateway.Submit",
                SpanTiming(startNs: baseNs + 10_015_000_000, endNs: baseNs + 10_045_000_000, statusCode: 2),
                SpanDetail(attributes: stepAttributes(("internal/adapter/gateway.go", "Submit", 5), step: "payment.adapter", attempt: 1))
            ),
            OrganismHostFixture.makeSpan(
                SpanIdentity(traceId: "22222222222222222222222222222222", spanId: "bbbb000000000003", parentSpanId: "bbbb000000000001"),
                name: "BackoffRetry",
                SpanTiming(startNs: baseNs + 10_080_000_000, endNs: baseNs + 10_150_000_000),
                SpanDetail(attributes: stepAttributes((untrackedPath, "BackoffRetry", 3), step: "payment.adapter", attempt: 2),
                    links: [retryLink])
            )
        ]
        return try OrganismHostFixture.writeBundle(
            in: recordings.bundleParent, name: "pay-retry",
            manifest: manifest(recordings, id: "pay-retry", name: "Payment Retry", startNs: baseNs + 10_000_000_000),
            spans: paymentSpans(spans)
        )
    }

    @MainActor private func checkComparisonAndCapturedSource(_ run: OrganismStoreRun, runA: URL, runB: URL, snapshotId localSnapshotId: String) async throws {
        let store = run.store, repo = run.repo
        let untrackedPath = UntrackedRetryHelper.path, untrackedOriginal = UntrackedRetryHelper.original
        await store.importTrace(bundleURL: runA, root: repo)?.value
        XCTAssertNil(store.state.error)
        await store.importTrace(bundleURL: runB, root: repo)?.value
        XCTAssertNil(store.state.error)
        await store.compareRecordings(recordingIdA: "pay-ok", recordingIdB: "pay-retry", root: repo)?.value
        XCTAssertNil(store.state.error)

        let comparison = try XCTUnwrap(store.state.comparison)
        XCTAssertEqual(comparison.snapshotId, localSnapshotId)
        XCTAssertEqual(comparison.pairs.count, 2)
        XCTAssertEqual(comparison.onlyInB.count, 1)
        XCTAssertTrue(comparison.divergences.contains { $0.kind == .retryAdded && $0.resolution.filePath == untrackedPath })

        // Delete the untracked file from the working tree — divergence navigation must STILL open exact captured v1 source!
        try FileManager.default.removeItem(at: repo.appendingPathComponent(untrackedPath))
        XCTAssertFalse(FileManager.default.fileExists(atPath: repo.appendingPathComponent(untrackedPath).path))

        let retryDiv = try XCTUnwrap(comparison.divergences.first { $0.kind == .retryAdded })
        let retryFilePath = try XCTUnwrap(retryDiv.resolution.filePath)
        let resolvedCaptured = await store.resolveSourceURL(
            snapshotId: comparison.snapshotId,
            path: retryFilePath,
            root: repo
        )
        let capturedURL = try XCTUnwrap(resolvedCaptured)
        let capturedText = try String(contentsOf: capturedURL, encoding: .utf8)
        XCTAssertEqual(capturedText, untrackedOriginal)
        XCTAssertEqual(store.relativePath(for: capturedURL), untrackedPath)
    }

}
