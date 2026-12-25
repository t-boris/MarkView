import Foundation
import XCTest
@testable import MarkViewCore

final class OrganismAnatomyTests: XCTestCase {

    // MARK: - Helpers

    func makeTempDir(name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mv-anatomy-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    func writeFile(_ relPath: String, content: String, in root: URL) throws {
        try AtomicFile.write(content, to: root.appendingPathComponent(relPath))
    }

    func assertNoOrganOverlaps(_ layout: OrganismLayoutSnapshot, file: StaticString = #filePath, line: UInt = #line) {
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

    func ellipsoidNorm(_ point: OrganismVec3, envelope: OrganismBodyEnvelope) -> Double {
        let dx = (point.x - envelope.center.x) / max(1.0, envelope.radii.x)
        let dy = (point.y - envelope.center.y) / max(1.0, envelope.radii.y)
        let dz = (point.z - envelope.center.z) / max(1.0, envelope.radii.z)
        return sqrt(dx * dx + dy * dy + dz * dz)
    }

    /// A live-workspace model of `files`, enriched with its anatomy and laid out in the body.
    func arrangeAnatomy(files: [String: String]) throws -> (
        model: OrganismProgramModel, anatomy: OrganismAnatomy, layout: OrganismLayoutSnapshot
    ) {
        let base = OrganismModelBuilder.buildFromFiles(
            snapshotId: OrganismSnapshotIdentity.liveWorkspaceId(),
            sourceKind: .liveWorkspace,
            gitRevision: String(repeating: "0", count: 40),
            files: files
        )
        var model = OrganismAnatomyAnalyzer.enrich(model: base, files: files)
        let initialAnatomy = try XCTUnwrap(model.anatomy, "Expected anatomy to be populated")
        let arranged = OrganismAnatomyLayout.layoutAnatomy(model: model, anatomy: initialAnatomy)
        model.anatomy = arranged.anatomy
        return (model, arranged.anatomy, arranged.layout)
    }

    // MARK: - Test 1: Production Noise Filter & Docs-Only Fallback

    func testProductionNoiseFilterAndDocsFallback() {
        let noisePaths = Self.noisePaths
        let productionPaths = Self.productionPaths
        for path in noisePaths {
            XCTAssertTrue(OrganismAnatomyAnalyzer.isNoisePath(path), "Expected noise path to be excluded: \(path)")
        }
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

        XCTAssertTrue(FileManager.default.fileExists(atPath: ProjectPaths.sourceIndexFile(dir).path))
        // Live indexing must not persist a Code Organism snapshot.
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: ProjectPaths.organismSnapshotsFolder(dir).path),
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
}

extension OrganismAnatomyTests {
    private static let noisePaths = [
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

    private static let productionPaths = [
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
}
