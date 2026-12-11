import Foundation
import XCTest
@testable import MarkViewCore

final class OrganismAnatomyTests: XCTestCase {

    // MARK: - Helpers

    private func makeTempDir(name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mv-anatomy-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func writeFile(_ relPath: String, content: String, in root: URL) throws {
        try AtomicFile.write(content, to: root.appendingPathComponent(relPath))
    }

    private func assertNoOrganOverlaps(_ layout: OrganismLayoutSnapshot, file: StaticString = #filePath, line: UInt = #line) {
        let keys = layout.modulePositions.keys.sorted()
        for i in 0..<keys.count {
            for j in (i + 1)..<keys.count {
                guard let a = layout.modulePositions[keys[i]],
                      let b = layout.modulePositions[keys[j]] else { continue }
                let dist = a.position.distance(to: b.position)
                let minDist = a.radius + b.radius
                XCTAssertGreaterThanOrEqual(
                    dist,
                    minDist - 1e-3,
                    "Organs \(keys[i]) and \(keys[j]) overlap: dist=\(dist) < \(minDist)",
                    file: file,
                    line: line
                )
            }
        }
    }

    private func ellipsoidNorm(_ point: OrganismVec3, envelope: OrganismBodyEnvelope) -> Double {
        let dx = (point.x - envelope.center.x) / max(1.0, envelope.radii.x)
        let dy = (point.y - envelope.center.y) / max(1.0, envelope.radii.y)
        let dz = (point.z - envelope.center.z) / max(1.0, envelope.radii.z)
        return sqrt(dx * dx + dy * dy + dz * dz)
    }

    // MARK: - Test 1: Production Noise Filter & Docs-Only Fallback

    func testProductionNoiseFilterAndDocsFallback() {
        let noisePaths = [
            "Packages/MarkViewCore/Tests/MarkViewCoreTests/OrganismAnatomyTests.swift",
            "MarkViewHostedTests/WorkspaceStateHostTests.swift",
            "pkg/billing/engine_test.go",
            "app/tests/test_checkout.py",
            "src/components/Button.test.tsx",
            "src/utils/format.spec.js",
            "docs/features/code-organism/decisions/DEC-013.md",
            "Tests/Fixtures/sample.json",
            "tools/tests/run.sh",
            "tools/lint/architecture-lint.sh",
            "tools/ci/check.sh",
            "tools/web-vendor/build.sh",
            ".github/workflows/ci.yml",
            "MarkView/Resources/Editor/vendor/js/dompurify.min.js",
            "MarkView/Resources/Editor/js/editor.bundle.js",
            "MarkView.xcodeproj/project.pbxproj",
            "README.md",
            "LICENSE",
            "CHANGELOG.md",
            "go.sum",
            "package-lock.json",
            "config/settings.yaml",
            "assets/logo.png",
        ]
        for path in noisePaths {
            XCTAssertTrue(OrganismAnatomyAnalyzer.isNoisePath(path), "Expected noise path to be excluded: \(path)")
        }

        let productionPaths = [
            "MarkView/Views/Workspace/EditorView.swift",
            "MarkView/Bridge/WebViewBridge.swift",
            "MarkView/Resources/Editor/index.html",
            "MarkView/Resources/Editor/css/editor.css",
            "MarkView/Resources/Editor/js/markview-bridge.js",
            "Packages/MarkViewCore/Sources/MarkViewCore/OrganismModels.swift",
            "go.mod",
            "cmd/server/main.go",
            "pkg/billing/engine.go",
            "proto/fraud/fraud.proto",
            "db/migrations/001_init.sql",
            "src/api/routes.py",
            "src/ui/App.tsx",
        ]
        for path in productionPaths {
            XCTAssertFalse(OrganismAnatomyAnalyzer.isNoisePath(path), "Expected production path to be kept: \(path)")
        }

        var mixedFiles: [String: String] = [:]
        for p in noisePaths { mixedFiles[p] = "noise" }
        for p in productionPaths { mixedFiles[p] = "code" }

        let filtered = OrganismAnatomyAnalyzer.filterProductionFiles(mixedFiles, includeTestsAndDocs: false)
        XCTAssertEqual(filtered.kept.count, productionPaths.count)
        XCTAssertEqual(filtered.excludedCount, noisePaths.count)
        XCTAssertTrue(filtered.excludedSummary.contains("Excluded \(noisePaths.count)"))

        let includeAll = OrganismAnatomyAnalyzer.filterProductionFiles(mixedFiles, includeTestsAndDocs: true)
        XCTAssertEqual(includeAll.kept.count, mixedFiles.count)
        XCTAssertEqual(includeAll.excludedCount, 0)

        // Graceful fallback on a docs-only repository (never empty).
        let docsOnly = [
            "README.md": "# Guide\n",
            "docs/overview.md": "# Overview\n",
        ]
        let fallback = OrganismAnatomyAnalyzer.filterProductionFiles(docsOnly, includeTestsAndDocs: false)
        XCTAssertEqual(fallback.kept.count, 2)
        XCTAssertEqual(fallback.excludedCount, 0)
    }

    // MARK: - Test 2: Backend Go Microservice Anatomy, Protocols, Layout & External Exchanges

    func testBackendGoMicroserviceAnatomyProtocolsLayoutAndExchanges() {
        let files: [String: String] = [
            "go.mod": """
            module example.com/payments

            go 1.22
            """,
            "cmd/server/main.go": """
            package main

            import (
                "net/http"
                "example.com/payments/pkg/httpapi"
            )

            func main() {
                mux := http.NewServeMux()
                mux.HandleFunc("/charge", httpapi.HandleCharge)
                _ = http.ListenAndServe(":8080", mux)
            }
            """,
            "pkg/httpapi/handler.go": """
            package httpapi

            import (
                "net/http"
                "example.com/payments/pkg/billing"
                "example.com/payments/pkg/types"
            )

            func HandleCharge(w http.ResponseWriter, r *http.Request) {
                req := types.Money{Cents: 2500, Currency: "USD"}
                _ = billing.Charge(req)
                w.WriteHeader(http.StatusOK)
            }
            """,
            "pkg/billing/engine.go": """
            package billing

            import (
                "example.com/payments/pkg/fraudgrpc"
                "example.com/payments/pkg/store"
                "example.com/payments/pkg/stripeadapter"
                "example.com/payments/pkg/types"
            )

            func Charge(amount types.Money) error {
                if err := fraudgrpc.CheckFraud(amount); err != nil {
                    return err
                }
                if err := stripeadapter.SendPayment(amount); err != nil {
                    return err
                }
                return store.SaveLedger(amount)
            }
            """,
            "pkg/fraudgrpc/client.go": """
            package fraudgrpc

            import (
                "google.golang.org/grpc"
                "example.com/payments/pkg/types"
            )

            func CheckFraud(amount types.Money) error {
                conn, err := grpc.Dial("fraud.internal:50051")
                if err != nil {
                    return err
                }
                _ = conn
                return nil
            }
            """,
            "pkg/store/postgres.go": """
            package store

            import (
                "database/sql"
                "example.com/payments/pkg/types"
            )

            func SaveLedger(amount types.Money) error {
                var db *sql.DB
                _, err := db.Exec("INSERT INTO payments (cents) VALUES ($1)", amount.Cents)
                return err
            }
            """,
            "pkg/stripeadapter/adapter.go": """
            package stripeadapter

            import (
                "net/http"
                "example.com/payments/pkg/types"
            )

            func SendPayment(amount types.Money) error {
                resp, err := http.Post("https://api.stripe.com/v1/charges", "application/json", nil)
                if err != nil {
                    return err
                }
                _ = resp
                return nil
            }
            """,
            "pkg/types/money.go": """
            package types

            type Money struct {
                Cents int64
                Currency string
            }
            """,
        ]

        let base = OrganismModelBuilder.buildFromFiles(
            snapshotId: OrganismSnapshotIdentity.liveWorkspaceId(),
            sourceKind: .liveWorkspace,
            gitRevision: String(repeating: "0", count: 40),
            files: files
        )
        let enriched = OrganismAnatomyAnalyzer.enrich(model: base, files: files)
        guard let initialAnatomy = enriched.anatomy else {
            return XCTFail("Expected anatomy to be populated")
        }

        let arranged = OrganismAnatomyLayout.layoutAnatomy(model: enriched, anatomy: initialAnatomy)
        let anatomy = arranged.anatomy
        let layout = arranged.layout

        // Archetype & Body Profile.
        XCTAssertEqual(anatomy.profile.archetype, .backendService)
        XCTAssertGreaterThan(anatomy.profile.complexityScore, 0)
        XCTAssertLessThanOrEqual(anatomy.profile.complexityScore, 100)
        XCTAssertFalse(anatomy.profile.summary.isEmpty)

        // Organ classifications.
        XCTAssertEqual(anatomy.organs["mod:pkg/httpapi"]?.system, .sensory)
        XCTAssertEqual(anatomy.organs["mod:pkg/billing"]?.system, .nervous)
        XCTAssertEqual(anatomy.organs["mod:pkg/fraudgrpc"]?.system, .circulatory)
        XCTAssertEqual(anatomy.organs["mod:pkg/store"]?.system, .digestive)
        // Shared types are contracts, and a client of an outside API is an adapter: neither is foundation or runtime.
        XCTAssertEqual(anatomy.organs["mod:pkg/types"]?.system, .connective)
        XCTAssertEqual(anatomy.organs["mod:pkg/stripeadapter"]?.system, .respiratory)

        // Protocols detected across inter-organ channels.
        let primaryProtocols = Set(anatomy.channels.map(\.primaryProtocol))
        XCTAssertTrue(primaryProtocols.contains(.httpRpc), "Expected .httpRpc in \(primaryProtocols)")
        XCTAssertTrue(primaryProtocols.contains(.grpc), "Expected .grpc in \(primaryProtocols)")
        XCTAssertTrue(primaryProtocols.contains(.storage), "Expected .storage in \(primaryProtocols)")
        XCTAssertTrue(primaryProtocols.contains(.inProcess), "Expected .inProcess in \(primaryProtocols)")

        // DEC-018: Distinguish static imports vs runtime calls vs runtime protocol channels and extract flowing elements.
        let chApiToBilling = anatomy.channels.first { $0.sourceModuleId == "mod:pkg/httpapi" && $0.targetModuleId == "mod:pkg/billing" }
        XCTAssertEqual(chApiToBilling?.channelKind, .runtimeCall, "httpapi -> billing calls billing.Charge and must be runtimeCall")
        XCTAssertTrue(chApiToBilling?.flowingElements?.contains(where: { $0.name.contains("billing.Charge") && $0.kind == "call" }) == true)

        let chApiToTypes = anatomy.channels.first { $0.sourceModuleId == "mod:pkg/httpapi" && $0.targetModuleId == "mod:pkg/types" }
        XCTAssertEqual(chApiToTypes?.channelKind, .staticImport, "httpapi -> types only imports a data struct and must be staticImport")
        XCTAssertTrue(chApiToTypes?.payloadLabel.contains("Static Import") == true)

        let chBillingToStripe = anatomy.channels.first { $0.sourceModuleId == "mod:pkg/billing" && $0.targetModuleId == "mod:pkg/stripeadapter" }
        XCTAssertEqual(chBillingToStripe?.channelKind, .runtimeProtocol)
        XCTAssertTrue(chBillingToStripe?.flowingElements?.contains(where: { $0.kind == "http" || $0.name.contains("SendPayment") }) == true)

        let chBillingToStore = anatomy.channels.first { $0.sourceModuleId == "mod:pkg/billing" && $0.targetModuleId == "mod:pkg/store" }
        XCTAssertEqual(chBillingToStore?.channelKind, .runtimeProtocol)
        XCTAssertTrue(chBillingToStore?.flowingElements?.contains(where: { $0.kind == "sql" || $0.name.contains("SaveLedger") }) == true)

        // Anatomical 3D layout invariants.
        assertNoOrganOverlaps(layout)
        let sensoryPos = try? XCTUnwrap(layout.modulePositions["mod:pkg/httpapi"]?.position)
        let digestivePos = try? XCTUnwrap(layout.modulePositions["mod:pkg/store"]?.position)
        let skeletalPos = try? XCTUnwrap(layout.modulePositions["mod:pkg/types"]?.position)
        XCTAssertNotNil(sensoryPos)
        XCTAssertNotNil(digestivePos)
        XCTAssertNotNil(skeletalPos)
        if let sensoryPos, let digestivePos, let skeletalPos {
            XCTAssertGreaterThan(sensoryPos.y, digestivePos.y, "Sensory crown must sit above visceral digestive chamber")
            XCTAssertLessThan(skeletalPos.z, 0.0, "Skeletal spine organ must sit dorsally at z < 0")
        }
        XCTAssertGreaterThanOrEqual(anatomy.spineAxis.count, 3)
        XCTAssertTrue(anatomy.spineAxis.allSatisfy { $0.z < 0 })

        // Vital flows from HTTP handler/server through billing to store & external adapters.
        XCTAssertFalse(anatomy.vitalFlows.isEmpty)
        let allFlowModules = Set(anatomy.vitalFlows.flatMap(\.involvedModuleIds))
        XCTAssertTrue(allFlowModules.contains("mod:pkg/billing"))
        XCTAssertTrue(
            allFlowModules.contains("mod:pkg/store") || allFlowModules.contains("mod:pkg/fraudgrpc") || allFlowModules.contains("mod:pkg/stripeadapter"),
            "Vital flows should traverse downstream organs"
        )
        for flow in anatomy.vitalFlows {
            XCTAssertFalse(flow.steps.isEmpty)
            XCTAssertEqual(flow.steps.first?.startPhase ?? -1, 0.0, accuracy: 1e-3)
            XCTAssertEqual(flow.steps.last?.endPhase ?? -1, 1.0, accuracy: 1e-3)
        }

        // External boundary exchanges (HTTP JSON in -> gRPC Protobuf, SQL Rows, HTTPS JSON out).
        let exchanges = anatomy.externalExchanges
        XCTAssertTrue(exchanges.contains(where: { $0.peerKind == .networkClient && $0.transport == .httpRpc && $0.dataFormat.contains("JSON") }))
        XCTAssertTrue(exchanges.contains(where: { $0.transport == .grpc && $0.dataFormat.contains("Protobuf") }))
        XCTAssertTrue(exchanges.contains(where: { $0.peerKind == .database && $0.transport == .storage && $0.dataFormat.contains("SQL") }))
        XCTAssertTrue(exchanges.contains(where: { $0.peerKind == .externalApi && $0.transport == .httpRpc }))

        for ex in exchanges {
            XCTAssertFalse(ex.evidence.isEmpty, "Exchange \(ex.id) must cite source evidence lines")
            let norm = ellipsoidNorm(ex.position, envelope: anatomy.bodyBounds)
            XCTAssertGreaterThan(norm, 1.05, "External exchange \(ex.id) must sit strictly outside bodyBounds (norm=\(norm))")
        }

        // Vital flow should link to inbound HTTP trigger and outbound sinks.
        XCTAssertTrue(anatomy.vitalFlows.contains(where: { $0.inboundExchangeId == "ext:http-clients" }))
        XCTAssertTrue(anatomy.vitalFlows.contains(where: { !$0.outboundExchangeIds.isEmpty }))
    }

    // MARK: - Test 3: Native Desktop App + Cross-Language Bridge + External Exchanges

    func testNativeDesktopAppAnatomyCrossBoundaryBridgeAndExchanges() {
        let files: [String: String] = [
            "App/DesktopApp.swift": """
            import SwiftUI

            @main
            struct DesktopApp: App {
                var body: some Scene {
                    WindowGroup {
                        EditorView()
                    }
                }
            }
            """,
            "Views/Editor/EditorView.swift": """
            import SwiftUI

            struct EditorView: View {
                let coordinator = WorkspaceCoordinator()
                let bridge = WebViewBridge()

                var body: some View {
                    Text(coordinator.title)
                }
            }
            """,
            "Bridge/WebViewBridge.swift": """
            import WebKit

            final class WebViewBridge {
                var webView: WKWebView?
                let coordinator = WorkspaceCoordinator()

                func pushDocument(_ markdown: String) {
                    let script = JS.call("mvBridge.render", args: [markdown])
                    _ = script
                }
            }
            """,
            "Resources/Editor/js/markview-bridge.js": """
            window.mvBridge = {
                send(type, payload) {
                    window.webkit.messageHandlers.markview.postMessage({ type, payload });
                },
                render(markdown) {
                    document.getElementById("root").textContent = markdown;
                }
            };
            """,
            "Models/Workspace/WorkspaceCoordinator.swift": """
            import Foundation

            final class WorkspaceCoordinator {
                let title = "Workspace"
                let database = SemanticDatabase()
                let runner = GitRunner()
                let github = GitHubClient()
                let record = CoreDocument(id: "1")

                func syncAll() {
                    database.save(record)
                    runner.runStatus(record)
                    github.fetchPR(record)
                }
            }
            """,
            "Models/Database/SemanticDatabase.swift": """
            import Foundation

            final class SemanticDatabase {
                func save(_ doc: CoreDocument) {
                    let sql = "INSERT INTO documents (id) VALUES (?)"
                    _ = ("sqlite3_exec", sql, doc.id)
                }
            }
            """,
            "Models/Runner/GitRunner.swift": """
            import Foundation

            final class GitRunner {
                func runStatus(_ doc: CoreDocument) {
                    let spec = SubprocessSpec(executable: "git", arguments: ["status", doc.id])
                    _ = Subprocess.runBlocking(spec)
                }
            }
            """,
            "Models/Remote/GitHubClient.swift": """
            import Foundation

            final class GitHubClient {
                func fetchPR(_ doc: CoreDocument) {
                    let url = URL(string: "https://api.github.com/repos/org/repo/pulls/" + doc.id)!
                    _ = URLSession.shared.dataTask(with: url)
                }
            }
            """,
            "Core/CoreDocument.swift": """
            import Foundation

            struct CoreDocument: Sendable {
                let id: String
            }
            """,
        ]

        let base = OrganismModelBuilder.buildFromFiles(
            snapshotId: OrganismSnapshotIdentity.liveWorkspaceId(),
            sourceKind: .liveWorkspace,
            gitRevision: String(repeating: "0", count: 40),
            files: files
        )
        let enriched = OrganismAnatomyAnalyzer.enrich(model: base, files: files)
        guard let initialAnatomy = enriched.anatomy else {
            return XCTFail("Expected anatomy to be populated")
        }

        let arranged = OrganismAnatomyLayout.layoutAnatomy(model: enriched, anatomy: initialAnatomy)
        let anatomy = arranged.anatomy
        let layout = arranged.layout

        // Archetype & physiological organs.
        XCTAssertEqual(anatomy.profile.archetype, .desktopApp)
        XCTAssertEqual(anatomy.organs["mod:Views/Editor"]?.system, .sensory)
        XCTAssertEqual(anatomy.organs["mod:Resources/Editor/js"]?.system, .sensory)
        XCTAssertEqual(anatomy.organs["mod:Bridge"]?.system, .circulatory)
        XCTAssertEqual(anatomy.organs["mod:Models/Workspace"]?.system, .nervous)
        XCTAssertEqual(anatomy.organs["mod:Models/Database"]?.system, .digestive)
        XCTAssertEqual(anatomy.organs["mod:Models/Runner"]?.system, .muscular)
        XCTAssertEqual(anatomy.organs["mod:Core"]?.system, .skeletal)

        // Synthetic Swift Bridge <-> JS Editor bridge channel must exist!
        let bridgeChannel = anatomy.channels.first {
            $0.sourceModuleId == "mod:Bridge" && $0.targetModuleId == "mod:Resources/Editor/js"
        }
        XCTAssertNotNil(bridgeChannel, "Expected synthetic cross-language bridge channel from Bridge to JS Editor")
        XCTAssertEqual(bridgeChannel?.primaryProtocol, .bridge)
        XCTAssertEqual(bridgeChannel?.isBidirectional, true)

        // Protocols across channels.
        let primaryProtocols = Set(anatomy.channels.map(\.primaryProtocol))
        XCTAssertTrue(primaryProtocols.contains(.bridge))
        XCTAssertTrue(primaryProtocols.contains(.storage))
        XCTAssertTrue(primaryProtocols.contains(.ipcQueue))
        XCTAssertTrue(primaryProtocols.contains(.inProcess))

        // External boundary exchanges.
        let exchanges = anatomy.externalExchanges
        XCTAssertTrue(exchanges.contains(where: { $0.peerKind == .user && $0.dataFormat.contains("SwiftUI") }))
        XCTAssertTrue(exchanges.contains(where: { $0.peerKind == .database && $0.dataFormat.contains("SQL") }))
        XCTAssertTrue(exchanges.contains(where: { $0.peerKind == .subprocess && $0.dataFormat.contains("PTY") }))
        XCTAssertTrue(exchanges.contains(where: { $0.peerKind == .externalApi && $0.dataFormat.contains("HTTPS") }))

        for ex in exchanges {
            XCTAssertFalse(ex.evidence.isEmpty)
            XCTAssertGreaterThan(ellipsoidNorm(ex.position, envelope: anatomy.bodyBounds), 1.05)
        }

        // Anatomical layout checks.
        assertNoOrganOverlaps(layout)
        XCTAssertGreaterThan(
            layout.modulePositions["mod:Views/Editor"]?.position.y ?? -100,
            layout.modulePositions["mod:Models/Database"]?.position.y ?? 100
        )
        XCTAssertLessThan(layout.modulePositions["mod:Core"]?.position.z ?? 100, 0)
    }

    // MARK: - Test 4: Direct Live Local Workspace Without Git or Snapshots

    func testBuildLiveWorkspaceWithoutGitOrSnapshots() throws {
        let dir = try makeTempDir(name: "live-nogit")
        try writeFile("api/routes.py", content: """
        from fastapi import FastAPI
        from service.orders import create_order

        app = FastAPI()

        @app.post("/orders")
        def post_order(item: str):
            return create_order(item)
        """, in: dir)
        try writeFile("service/orders.py", content: """
        from db.repo import insert_order

        def create_order(item: str):
            return insert_order(item)
        """, in: dir)
        try writeFile("db/repo.py", content: """
        import sqlite3

        def insert_order(item: str):
            sql = "INSERT INTO orders (item) VALUES (?)"
            return (sqlite3, sql, item)
        """, in: dir)
        try writeFile("tests/test_orders.py", content: "def test_ok(): assert True\n", in: dir)
        try writeFile("docs/guide.md", content: "# Docs\n", in: dir)
        try writeFile("README.md", content: "# Readme\n", in: dir)

        let built = try OrganismAnatomyAnalyzer.buildLiveWorkspace(repoRoot: dir)
        XCTAssertEqual(built.model.sourceKind, .liveWorkspace)
        XCTAssertEqual(built.model.snapshotId, "live:workspace")
        XCTAssertEqual(built.model.files.count, 3)

        // Must NOT create local `.dde` storage folder on disk.
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: ProjectPaths.localFolder(dir).path),
            "Live workspace build must not create snapshot directories on disk"
        )

        let anatomy = try XCTUnwrap(built.model.anatomy)
        XCTAssertEqual(anatomy.profile.excludedFilesCount, 3)
        XCTAssertEqual(anatomy.profile.archetype, .backendService)
        XCTAssertFalse(anatomy.vitalFlows.isEmpty)
        XCTAssertFalse(anatomy.spineAxis.isEmpty)
        XCTAssertFalse(anatomy.externalExchanges.isEmpty)
        for ex in anatomy.externalExchanges {
            XCTAssertGreaterThan(ellipsoidNorm(ex.position, envelope: anatomy.bodyBounds), 1.05)
        }
        assertNoOrganOverlaps(built.layout)
    }

    // MARK: - Test 5: Folder Scope, Carry-Forward Layout & Codable Backward Compatibility

    func testFolderScopeCarryForwardAndCodableCompatibility() throws {
        let v1Files: [String: String] = [
            "Views/Main/MainView.swift": """
            import SwiftUI
            struct MainView: View {
                let svc = OrderService()
                var body: some View { Text(svc.name) }
            }
            """,
            "Services/Order/OrderService.swift": """
            import Foundation
            final class OrderService {
                let name = "Orders"
                let repo = OrderRepository()
                func place() { repo.store() }
            }
            """,
            "Services/Storage/OrderRepository.swift": """
            import Foundation
            final class OrderRepository {
                func store() { let _ = "INSERT INTO orders VALUES (1)" }
            }
            """,
        ]

        let base1 = OrganismModelBuilder.buildFromFiles(
            snapshotId: OrganismSnapshotIdentity.liveWorkspaceId(),
            sourceKind: .liveWorkspace,
            gitRevision: String(repeating: "0", count: 40),
            files: v1Files
        )
        let enriched1 = OrganismAnatomyAnalyzer.enrich(model: base1, files: v1Files)
        let anatomy1 = try XCTUnwrap(enriched1.anatomy)
        let arranged1 = OrganismAnatomyLayout.layoutAnatomy(model: enriched1, anatomy: anatomy1)
        var model1 = enriched1
        model1.anatomy = arranged1.anatomy
        let layout1 = arranged1.layout

        // 1. Folder scope filtering preserves exact coordinates and filters anatomy cleanly.
        let scoped = OrganismAnatomyLayout.applyFolderScope(model: model1, layout: layout1, folderPath: "Services")
        XCTAssertEqual(scoped.folderPath, "Services")
        XCTAssertEqual(Set(scoped.model.modules.map(\.id)), Set(["mod:Services/Order", "mod:Services/Storage"]))
        XCTAssertEqual(
            scoped.layout.modulePositions["mod:Services/Order"],
            layout1.modulePositions["mod:Services/Order"]
        )
        XCTAssertEqual(
            scoped.layout.modulePositions["mod:Services/Storage"],
            layout1.modulePositions["mod:Services/Storage"]
        )
        let scopedAnatomy = try XCTUnwrap(scoped.model.anatomy)
        XCTAssertEqual(Set(scopedAnatomy.organs.keys), Set(["mod:Services/Order", "mod:Services/Storage"]))
        XCTAssertTrue(scopedAnatomy.channels.allSatisfy {
            ["mod:Services/Order", "mod:Services/Storage"].contains($0.sourceModuleId)
                && ["mod:Services/Order", "mod:Services/Storage"].contains($0.targetModuleId)
        })
        XCTAssertTrue(scopedAnatomy.vitalFlows.allSatisfy { !$0.steps.isEmpty })

        // 2. Carry-forward preserves existing organ coordinates & places new organ into its anatomical zone.
        var v2Files = v1Files
        v2Files["Services/Cache/RedisCache.swift"] = """
        import Foundation
        final class RedisCache {
            func put() { let _ = "CREATE TABLE cache (k TEXT)" }
        }
        """
        let base2 = OrganismModelBuilder.buildFromFiles(
            snapshotId: OrganismSnapshotIdentity.liveWorkspaceId(),
            sourceKind: .liveWorkspace,
            gitRevision: String(repeating: "0", count: 40),
            files: v2Files
        )
        let enriched2 = OrganismAnatomyAnalyzer.enrich(model: base2, files: v2Files)
        let anatomy2 = try XCTUnwrap(enriched2.anatomy)
        let carried = OrganismAnatomyLayout.carryForwardAnatomicalLayout(
            newModel: enriched2,
            newAnatomy: anatomy2,
            previousLayout: layout1,
            previousModel: model1
        )
        XCTAssertEqual(carried.layout.camera, layout1.camera)
        XCTAssertEqual(carried.layout.modulePositions["mod:Views/Main"], layout1.modulePositions["mod:Views/Main"])
        XCTAssertEqual(carried.layout.modulePositions["mod:Services/Order"], layout1.modulePositions["mod:Services/Order"])
        // A new module joins the organ it belongs to: it lands beside the other Services modules, not across the body.
        let newCachePos = try XCTUnwrap(carried.layout.modulePositions["mod:Services/Cache"]?.position)
        func distance(_ a: OrganismVec3, _ b: OrganismVec3) -> Double {
            let dx = a.x - b.x, dy = a.y - b.y, dz = a.z - b.z
            return (dx * dx + dy * dy + dz * dz).squareRoot()
        }
        let orderPos = try XCTUnwrap(carried.layout.modulePositions["mod:Services/Order"]?.position)
        let storagePos = try XCTUnwrap(carried.layout.modulePositions["mod:Services/Storage"]?.position)
        let viewsPos = try XCTUnwrap(carried.layout.modulePositions["mod:Views/Main"]?.position)
        XCTAssertLessThan(
            min(distance(newCachePos, orderPos), distance(newCachePos, storagePos)),
            distance(newCachePos, viewsPos),
            "A new Services module should land nearer to its organ than to another organ"
        )
        assertNoOrganOverlaps(carried.layout)

        // 3. Codable roundtrip with anatomy + backward compatibility without anatomy key.
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let encoded = try encoder.encode(model1)
        let decoded = try decoder.decode(OrganismProgramModel.self, from: encoded)
        XCTAssertEqual(decoded.anatomy, model1.anatomy)

        var legacyModel = model1
        legacyModel.anatomy = nil
        let legacyData = try encoder.encode(legacyModel)
        let decodedLegacy = try decoder.decode(OrganismProgramModel.self, from: legacyData)
        XCTAssertNil(decodedLegacy.anatomy)
    }

    // MARK: - Test 6: Real Repository Sanity Check

    func testMarkViewRepositoryLiveWorkspaceSanity() throws {
        // Locate repository root relative to this test file: Packages/MarkViewCore/Tests/MarkViewCoreTests/
        let testFileURL = URL(fileURLWithPath: #filePath)
        let repoRoot = testFileURL
            .deletingLastPathComponent() // MarkViewCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // MarkViewCore
            .deletingLastPathComponent() // Packages
            .deletingLastPathComponent() // MarkView repo root
        guard FileManager.default.fileExists(atPath: repoRoot.appendingPathComponent("MarkView/App/MarkViewApp.swift").path) else {
            throw XCTSkip("MarkView repository root not available in this test environment")
        }

        // 1. Verify production noise filtering on the real MarkView repository tree.
        let allLiveFiles = try OrganismAnatomyAnalyzer.readLiveWorkingTreeFiles(repoRoot: repoRoot)
        let filtered = OrganismAnatomyAnalyzer.filterProductionFiles(allLiveFiles, includeTestsAndDocs: false)
        XCTAssertGreaterThan(filtered.excludedCount, 500, "Real MarkView docs, tests, fixtures & vendor bundles must be excluded")
        XCTAssertTrue(filtered.kept.keys.contains("MarkView/App/MarkViewApp.swift"))
        XCTAssertTrue(filtered.kept.keys.contains("MarkView/Bridge/WebViewBridge.swift"))
        XCTAssertTrue(filtered.kept.keys.contains("MarkView/Resources/Editor/js/markview-bridge.js"))
        XCTAssertFalse(filtered.kept.keys.contains("MarkView/Resources/Editor/js/editor.bundle.js"))
        XCTAssertFalse(filtered.kept.keys.contains("README.md"))

        // 2. Build a live workspace anatomy over real representative MarkView files (fast in Debug builds).
        let samplePaths = [
            "MarkView/App/MarkViewApp.swift",
            "MarkView/Views/Workspace/ContentView.swift",
            "MarkView/Bridge/WebViewBridge.swift",
            "MarkView/Resources/Editor/js/markview-bridge.js",
            "MarkView/Models/Workspace/WindowComposition.swift",
            "MarkView/Models/Shared/SemanticDatabase.swift",
            "MarkView/Models/Git/GitHubPublisher.swift",
            "Packages/MarkViewCore/Sources/MarkViewCore/Subprocess.swift",
            "Packages/MarkViewCore/Sources/MarkViewCore/CoreFiles.swift",
        ]
        var realSlice: [String: String] = [:]
        for path in samplePaths {
            if let text = filtered.kept[path] { realSlice[path] = text }
        }
        XCTAssertGreaterThanOrEqual(realSlice.count, 7)

        let baseModel = OrganismModelBuilder.buildFromFiles(
            snapshotId: OrganismSnapshotIdentity.liveWorkspaceId(),
            sourceKind: .liveWorkspace,
            gitRevision: String(repeating: "0", count: 40),
            files: realSlice
        )
        let enriched = OrganismAnatomyAnalyzer.enrich(
            model: baseModel,
            files: realSlice,
            excludedCount: filtered.excludedCount,
            excludedSummary: filtered.excludedSummary
        )
        let initialAnatomy = try XCTUnwrap(enriched.anatomy)
        let arranged = OrganismAnatomyLayout.layoutAnatomy(model: enriched, anatomy: initialAnatomy)
        let anatomy = arranged.anatomy

        XCTAssertEqual(anatomy.profile.archetype, .desktopApp)
        XCTAssertEqual(anatomy.profile.excludedFilesCount, filtered.excludedCount)
        XCTAssertGreaterThanOrEqual(anatomy.profile.systemBreakdown.count, 5)
        XCTAssertTrue(anatomy.channels.contains(where: { $0.primaryProtocol == .bridge }))
        XCTAssertFalse(anatomy.externalExchanges.isEmpty)
        for ex in anatomy.externalExchanges {
            XCTAssertGreaterThan(ellipsoidNorm(ex.position, envelope: anatomy.bodyBounds), 1.05)
        }
        // DEC-016: software-architecture display names & roles contain no biological jargon.
        let expectedDisplayNames = [
            "Interface", "Core Logic", "Transport", "Data", "Foundation", "Runtime",
            "Security", "Types & Contracts", "Adapters & External I/O",
        ]
        XCTAssertEqual(OrganismPhysiologicalSystem.allCases.map(\.displayName), expectedDisplayNames)
        let forbiddenRoleFragments = ["Cortex", "Vascular", "Lymphatic", "Visceral", "Metabolic", "Skeletal", "Muscular", "Dermal", "Neural"]
        for organ in anatomy.organs.values {
            for bad in forbiddenRoleFragments {
                XCTAssertFalse(organ.organRole.contains(bad), "Role '\(organ.organRole)' should not use biological jargon '\(bad)'")
            }
        }
        assertNoOrganOverlaps(arranged.layout)
    }

    // MARK: - Test 7: Security Controls, Boundary Shields & Unprotected Exposure Gaps (DEC-019)

    func testSecurityAnalyzerDetectsControlsProtectedBoundariesAndExposureGaps() throws {
        let files: [String: String] = [
            "Resources/Editor/index.html": """
            <!DOCTYPE html>
            <html>
            <head>
              <meta http-equiv="Content-Security-Policy" content="default-src 'self'; script-src 'self'">
            </head>
            <body>
              <iframe sandbox="allow-scripts"></iframe>
            </body>
            </html>
            """,
            "Resources/Editor/js/sanitize.js": """
            function renderMarkdown(raw) {
              const safe = DOMPurify.sanitize(raw);
              window.mvBridge.send("doc", { html: safe });
              return safe;
            }
            """,
            "Bridge/BridgeGuard.swift": """
            import Foundation
            import WebKit
            final class BridgeGuard {
              let bridge = TypedWebBridge()
              func openFile(_ target: URL, root: URL) -> Bool {
                guard ProjectPaths.containsStrictly(target, root: root) else { return .forbidden }
                return true
              }
            }
            """,
            "Models/Secrets/Vault.swift": """
            import Foundation
            final class Vault {
              func loadKey() {
                _ = SecItemCopyMatching([:] as CFDictionary, nil)
                let perms = 0o600
                _ = (perms, "https://api.example.com/v1/sync")
                var req = URLRequest(url: URL(string: "https://api.example.com/v1/sync")!)
                req.setValue("Bearer token", forHTTPHeaderField: "Authorization")
                _ = URLSession.shared.dataTask(with: req)
              }
            }
            """,
            "Server/ExposedHandler.go": """
            package server
            import "net/http"
            func HandlePublic(w http.ResponseWriter, r *http.Request) {
              http.HandleFunc("/public", HandlePublic)
              _ = http.ListenAndServe(":8080", nil)
            }
            """,
        ]

        let base = OrganismModelBuilder.buildFromFiles(
            snapshotId: OrganismSnapshotIdentity.liveWorkspaceId(),
            sourceKind: .liveWorkspace,
            gitRevision: String(repeating: "0", count: 40),
            files: files
        )
        let enriched = OrganismAnatomyAnalyzer.enrich(model: base, files: files)
        let sec = try XCTUnwrap(enriched.anatomy?.security, "Expected security posture to be populated")

        let controlIds = Set(sec.controls.map(\.id))
        XCTAssertTrue(controlIds.contains("sec:csp"), "Expected CSP control: \(controlIds)")
        XCTAssertTrue(controlIds.contains("sec:sandbox-origin"), "Expected Sandbox/Origin control: \(controlIds)")
        XCTAssertTrue(controlIds.contains("sec:xss-sanitize"), "Expected XSS Sanitization control: \(controlIds)")
        XCTAssertTrue(controlIds.contains("sec:contract-validation"), "Expected Contract Validation control: \(controlIds)")
        XCTAssertTrue(controlIds.contains("sec:path-containment"), "Expected Path Containment control: \(controlIds)")
        XCTAssertTrue(controlIds.contains("sec:secrets-crypto"), "Expected Keychain/Secrets control: \(controlIds)")
        XCTAssertTrue(controlIds.contains("sec:auth-access"), "Expected Auth/Bearer control: \(controlIds)")
        XCTAssertTrue(controlIds.contains("sec:tls-https"), "Expected TLS/HTTPS control: \(controlIds)")

        // Every control must cite exact source evidence.
        for ctrl in sec.controls {
            XCTAssertFalse(ctrl.evidence.isEmpty, "Control \(ctrl.id) must cite source evidence")
            XCTAssertFalse(ctrl.moduleIds.isEmpty, "Control \(ctrl.id) must map to owning modules")
        }

        // Exposed unauthenticated HTTP handler must be flagged as exposed with an actionable gap summary.
        let httpBoundary = sec.boundaryAssessments.first { $0.peerKind == .networkClient }
        XCTAssertEqual(httpBoundary?.status, .exposed, "Unauthenticated plaintext HTTP handler must be flagged exposed")
        XCTAssertNotNil(httpBoundary?.gapSummary)
        XCTAssertTrue(sec.exposedModuleIds.contains("mod:Server"))

        // Outbound API with Keychain + Bearer + HTTPS must be protected.
        let apiBoundary = sec.boundaryAssessments.first { $0.peerKind == .externalApi }
        XCTAssertEqual(apiBoundary?.status, .protected, "Vaulted HTTPS Bearer outbound API must be protected")
    }

    // MARK: - Test 8: Git Revision Production Filtering, Full Anatomy Enrichment & Revision Diff (DEC-020)

    func testBuildGitRevisionFilteringAndRevisionDiffAnalyzer() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mv-org-revdiff-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        func git(_ args: [String]) throws -> String {
            let res = Subprocess.runBlocking(SubprocessSpec(
                executable: "/usr/bin/env",
                arguments: ["git", "-C", dir.path] + args,
                timeout: 15,
                maxOutputBytes: 1024 * 1024,
                stderrRouting: .capture
            ))
            XCTAssertTrue(res.succeeded, "git \(args.joined(separator: " ")) failed: \(res.stderr)")
            return res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        _ = try git(["init", "-q"])
        _ = try git(["config", "user.name", "Test User"])
        _ = try git(["config", "user.email", "test@example.com"])

        try writeFile("api/server.go", content: """
        package api
        import "net/http"
        func Start() {
            http.HandleFunc("/orders", handleOrders)
            _ = http.ListenAndServe(":8080", nil)
        }
        func handleOrders(w http.ResponseWriter, r *http.Request) {}
        """, in: dir)
        try writeFile("legacy/old.go", content: """
        package legacy
        func OldTask() int { return 1 }
        """, in: dir)
        try writeFile("api/server_test.go", content: "package api\nfunc TestStart() {}\n", in: dir)
        try writeFile("docs/README.md", content: "# API Docs\n", in: dir)
        _ = try git(["add", "."])
        _ = try git(["commit", "-q", "-m", "Base commit"])
        let baseSha = try git(["rev-parse", "HEAD"])

        // 1. Default buildGitRevision excludes tests & docs and runs full protocol/I/O/security enrichment over commit blobs!
        let baseProd = try OrganismAnatomyAnalyzer.buildGitRevisionWithFiles(
            repoRoot: dir, gitRevision: baseSha, includeTestsAndDocs: false
        )
        XCTAssertEqual(baseProd.resolvedCommit, baseSha)
        XCTAssertFalse(baseProd.model.files.contains { $0.filePath == "api/server_test.go" })
        XCTAssertFalse(baseProd.model.files.contains { $0.filePath == "docs/README.md" })
        let baseAnatomy = try XCTUnwrap(baseProd.model.anatomy)
        XCTAssertEqual(baseAnatomy.profile.includesTestsAndDocs, false)
        XCTAssertGreaterThanOrEqual(baseAnatomy.profile.excludedFilesCount, 2)
        XCTAssertFalse(baseAnatomy.externalExchanges.isEmpty, "Real commit blobs must populate external boundaries")
        XCTAssertNotNil(baseAnatomy.security, "Real commit blobs must populate security posture")

        // With includeTestsAndDocs: true, tests & docs ARE included
        let baseAll = try OrganismAnatomyAnalyzer.buildGitRevision(
            repoRoot: dir, gitRevision: baseSha, includeTestsAndDocs: true
        )
        XCTAssertTrue(baseAll.model.files.contains { $0.filePath == "api/server_test.go" })
        XCTAssertTrue(baseAll.model.files.contains { $0.filePath == "docs/README.md" })
        XCTAssertEqual(baseAll.model.anatomy?.profile.includesTestsAndDocs, true)

        // 2. Mutate working tree: modify api/server.go (add auth guard!), remove legacy/old.go, add billing/charge.go
        try writeFile("api/server.go", content: """
        package api
        import "net/http"
        func Start() {
            http.HandleFunc("/orders", handleOrders)
            _ = http.ListenAndServeTLS(":443", "cert.pem", "key.pem", nil)
        }
        func handleOrders(w http.ResponseWriter, r *http.Request) {
            _ = r.Header.Get("Authorization")
        }
        """, in: dir)
        try FileManager.default.removeItem(at: dir.appendingPathComponent("legacy/old.go"))
        try writeFile("billing/charge.go", content: """
        package billing
        func Charge(amount int) int { return amount * 2 }
        """, in: dir)

        let targetLive = try OrganismAnatomyAnalyzer.buildLiveWorkspaceWithFiles(
            repoRoot: dir, includeTestsAndDocs: false
        )
        let diff = OrganismRevisionDiffAnalyzer.diff(
            baseModel: baseProd.model,
            baseLayout: baseProd.layout,
            baseFiles: baseProd.files,
            baseLabel: "main",
            targetModel: targetLive.model,
            targetFiles: targetLive.files,
            targetLabel: "Live Local",
            includeTestsAndDocs: false
        )

        XCTAssertEqual(diff.addedModuleCount, 1)
        XCTAssertEqual(diff.modifiedModuleCount, 1)
        XCTAssertEqual(diff.removedModuleCount, 1)
        XCTAssertTrue(diff.modules.contains { $0.moduleId == "mod:billing" && $0.status == .added })
        XCTAssertTrue(diff.modules.contains { $0.moduleId == "mod:api" && $0.status == .modified && $0.modifiedFiles == ["api/server.go"] })
        XCTAssertTrue(diff.modules.contains { $0.moduleId == "mod:legacy" && $0.status == .removed && $0.removedFiles == ["legacy/old.go"] })
        XCTAssertEqual(diff.removedModuleModels.map(\.id), ["mod:legacy"])
        XCTAssertNotNil(diff.removedModulePositions["mod:legacy"])
        XCTAssertFalse(diff.security?.addedControlIds.isEmpty ?? true, "Adding Authorization + TLS should register new security controls")

        // File- and function-level diff entries for deep Changes-Only drill-down (DEC-021)
        let apiFileDiff = try XCTUnwrap(diff.files.first { $0.filePath == "api/server.go" })
        XCTAssertEqual(apiFileDiff.status, .modified)
        XCTAssertTrue(apiFileDiff.functions.contains { $0.name == "Start" && $0.status == .modified })
        XCTAssertTrue(apiFileDiff.functions.contains { $0.name == "handleOrders" && $0.status == .modified })
        let billingFileDiff = try XCTUnwrap(diff.files.first { $0.filePath == "billing/charge.go" })
        XCTAssertEqual(billingFileDiff.status, .added)
        XCTAssertTrue(billingFileDiff.functions.contains { $0.name == "Charge" && $0.status == .added })
        let legacyFileDiff = try XCTUnwrap(diff.files.first { $0.filePath == "legacy/old.go" })
        XCTAssertEqual(legacyFileDiff.status, .removed)
        XCTAssertTrue(legacyFileDiff.functions.contains { $0.name == "OldTask" && $0.status == .removed })

        let scoped = OrganismRevisionDiffAnalyzer.applyFolderScope(diff, folderPath: "billing")
        XCTAssertEqual(scoped.addedModuleCount, 1)
        XCTAssertEqual(scoped.modifiedModuleCount, 0)
        XCTAssertEqual(scoped.removedModuleCount, 0)
        XCTAssertEqual(scoped.files.map(\.filePath), ["billing/charge.go"])
    }
}
