import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

extension EditorHostTests {
    @MainActor
    func checkProjectBoundaries(
        web: WKWebView, bridge: ArchitectureBridgeRecorder, repo: URL, store: CodeOrganismStore
    ) async throws {
        let checks = try OrganismBoundaryChecks(web: web, bridge: bridge, repo: repo, store: store)
        try await checks.checkEveryEditKind()
        let history = try await checks.saveCommitAndLocalAssignments()
        let bundleParent = FileManager.default.temporaryDirectory.appendingPathComponent("mv-orders-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: bundleParent) }
        let secondWindow = try await checks.checkRecordedReplays(history, bundleParent: bundleParent)
        try await checks.checkNewerRulesAndStalePreview(history, second: secondWindow)
        try await checks.checkLostSourceRepair(second: secondWindow)
    }
}

/// The orders fixture whose boundaries are edited through the page, then saved, replayed and repaired.
@MainActor struct OrganismBoundaryChecks {
    let web: WKWebView
    let bridge: ArchitectureBridgeRecorder
    let repo: URL
    let store: CodeOrganismStore
    let host: OrganismTestHost
    private let files: [OrganismFile]
    let before: [Data]
    let risk = "organ:services/risk", orders = "organ:services/orders", ledger = "mod:services/risk/ledger"

    init(web: WKWebView, bridge: ArchitectureBridgeRecorder, repo: URL, store: CodeOrganismStore) throws {
        self.web = web
        self.bridge = bridge
        self.repo = repo
        self.store = store
        files = try XCTUnwrap(store.state.model?.files)
        before = try Self.contents(of: files, in: repo)
        host = OrganismTestHost(project: repo)
    }

    private static func contents(of files: [OrganismFile], in repo: URL) throws -> [Data] {
        try files.map { try Data(contentsOf: repo.appendingPathComponent($0.filePath)) }
    }

    func originals() throws -> [Data] { try Self.contents(of: files, in: repo) }

    func page(_ state: CodeOrganismStore.State, _ code: String, kind: String = "") async throws -> String {
        let json = try organismStateJSON(state)
        let script = boundaryPagePrelude + "\n" + code
        return try await organismScriptResult(web, script, arguments: ["root": repo.path, "json": json, "kind": kind,
            "risk": risk, "orders": orders, "ledger": ledger], missing: "Missing result")
    }

    func receive(_ action: String, since start: Int) async throws {
        for _ in 0..<50 {
            let payloads = bridge.messages.dropFirst(start).compactMap { $0["payload"] as? [String: Any] }
            if let payload = payloads.last(where: { $0["action"] as? String == action }) {
                switch XRayCommand.parse(action, payload: payload) {
                case .organismBoundaryPreview(let snap, let token, let edit):
                    await store.changeBoundary(snapshotId: snap, token: token, edit: edit, root: repo)?.value
                case .organismBoundaryApply(let snap, let token):
                    await store.changeBoundary(snapshotId: snap, token: token, root: repo)?.value
                default: XCTFail("Invalid boundary request")
                }
                XCTAssertNil(store.state.error)
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Missing request for \(action)")
    }

    func apply(_ edit: OrganismBoundaryRules.Edit) async throws {
        let model = try XCTUnwrap(store.state.model)
        let token = try XCTUnwrap(model.boundaries?.token)
        await store.changeBoundary(snapshotId: model.snapshotId, token: token, edit: edit, root: repo)?.value
        let preview = try XCTUnwrap(store.state.boundaryPreview)
        await store.changeBoundary(snapshotId: model.snapshotId, token: preview.token, root: repo)?.value
        XCTAssertNil(store.state.error)
    }
}

/// The names every boundary page script starts with.
private let boundaryPagePrelude = """
    const st = JSON.parse(json);
    window.setOrganismState(root, st);
    const view = document.getElementById('arch-organism');
    const body = view.querySelector('.organism-inspector-body');
    const control = key => body.querySelector('[data-boundary="' + key + '"]');
    const overview = () => view.querySelector('.organism-inspector-head-actions button:last-child').click();
    const open = () => {
        overview();
        body.querySelector('[data-organ-id="' + risk + '"]').click();
    };
    const must = (value, label) => { if (!value) throw new Error(label); };
    """
