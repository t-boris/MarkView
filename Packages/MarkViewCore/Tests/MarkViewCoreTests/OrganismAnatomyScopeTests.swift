import Foundation
import XCTest
@testable import MarkViewCore

extension OrganismAnatomyTests {
    // MARK: - Test 5: Folder Scope, Carry-Forward Layout & Codable Backward Compatibility

    func testFolderScopeCarryForwardAndCodableCompatibility() throws {
        let first = try arrangeAnatomy(files: Self.orderFiles)
        try assertFolderScope(model1: first.model, layout1: first.layout)
        try assertCarryForward(model1: first.model, layout1: first.layout)
        try assertCodableCompatibility(model1: first.model)
    }

    private func assertFolderScope(model1: OrganismProgramModel, layout1: OrganismLayoutSnapshot) throws {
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
    }

    private func assertCarryForward(model1: OrganismProgramModel, layout1: OrganismLayoutSnapshot) throws {
        // 2. Carry-forward preserves existing organ coordinates & places new organ into its anatomical zone.
        var v2Files = Self.orderFiles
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
        let orderPos = try XCTUnwrap(carried.layout.modulePositions["mod:Services/Order"]?.position)
        let storagePos = try XCTUnwrap(carried.layout.modulePositions["mod:Services/Storage"]?.position)
        let viewsPos = try XCTUnwrap(carried.layout.modulePositions["mod:Views/Main"]?.position)
        XCTAssertLessThan(
            min(newCachePos.distance(to: orderPos), newCachePos.distance(to: storagePos)),
            newCachePos.distance(to: viewsPos),
            "A new Services module should land nearer to its organ than to another organ"
        )
        assertNoOrganOverlaps(carried.layout)
    }

    private func assertCodableCompatibility(model1: OrganismProgramModel) throws {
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
}

extension OrganismAnatomyTests {
    /// A view, a service and a repository: two folders, so one can be scoped to.
    private static let orderFiles: [String: String] = [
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
}
