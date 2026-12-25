import Foundation
import XCTest
@testable import MarkViewCore

extension OrganismAnatomyTests {
    // MARK: - Test 6: Real Repository Sanity Check

    func testMarkViewRepositoryLiveWorkspaceSanity() throws {
        let repoRoot = try markViewRepositoryRoot()

        // 1. Verify production noise filtering on the real MarkView repository tree.
        let allLiveFiles = try OrganismAnatomyAnalyzer.readLiveWorkingTreeFiles(repoRoot: repoRoot)
        let filtered = OrganismAnatomyAnalyzer.filterProductionFiles(allLiveFiles, includeTestsAndDocs: false)
        assertRepositoryFiltering(kept: filtered.kept, excludedCount: filtered.excludedCount)

        // 2. Build a live workspace anatomy over real representative MarkView files (fast in Debug builds).
        var realSlice: [String: String] = [:]
        for path in Self.samplePaths {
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
        XCTAssertEqual(anatomy.organs.count, enriched.modules.count)
        XCTAssertEqual(anatomy.organs["mod:MarkView/Views/Workspace"]?.system, .sensory)
        XCTAssertEqual(anatomy.organs["mod:MarkView/Bridge"]?.system, .circulatory)
        XCTAssertTrue(anatomy.channels.contains(where: { $0.primaryProtocol == .bridge }))
        XCTAssertFalse(anatomy.externalExchanges.isEmpty)
        for ex in anatomy.externalExchanges {
            XCTAssertGreaterThan(ellipsoidNorm(ex.position, envelope: anatomy.bodyBounds), 1.05)
        }
        assertSoftwareArchitectureNaming(anatomy)
        assertNoOrganOverlaps(arranged.layout)
    }

    private func markViewRepositoryRoot() throws -> URL {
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
        return repoRoot
    }

    private func assertRepositoryFiltering(kept: [String: String], excludedCount: Int) {
        XCTAssertGreaterThan(excludedCount, 500, "Real MarkView docs, tests, fixtures & vendor bundles must be excluded")
        XCTAssertTrue(kept.keys.contains("MarkView/App/MarkViewApp.swift"))
        XCTAssertTrue(kept.keys.contains("MarkView/Bridge/WebViewBridge.swift"))
        XCTAssertTrue(kept.keys.contains("MarkView/Resources/Editor/js/markview-bridge.js"))
        XCTAssertFalse(kept.keys.contains("MarkView/Resources/Editor/js/editor.bundle.js"))
        XCTAssertFalse(kept.keys.contains("README.md"))
    }

    private func assertSoftwareArchitectureNaming(_ anatomy: OrganismAnatomy) {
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
    }
}

extension OrganismAnatomyTests {
    private static let samplePaths = [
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
}
