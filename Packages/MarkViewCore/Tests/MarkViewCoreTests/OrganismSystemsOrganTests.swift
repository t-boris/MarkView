import CryptoKit
import XCTest
@testable import MarkViewCore

/// How modules are grouped into organs and how organs are named.
extension OrganismSystemsTests {
    func testChannelElementCitesTheFileThatContainsItsOperation() throws {
        files["services/risk/ledger/book.go", default: ""] += """

        func save() {
            db.Exec("UPDATE ledger SET total = 1")
        }
        """
        let channels = try build().anatomy.channels
        let operations = channels.flatMap { $0.flowingElements ?? [] }.filter { $0.snippet.contains("UPDATE ledger") }
        XCTAssertFalse(operations.isEmpty)
        for operation in operations {
            let source = try XCTUnwrap(files[operation.sourceFilePath])
            let lines = RevisionFileContent.normalizedLines(source)
            XCTAssertTrue(lines.indices.contains(operation.line - 1) && lines[operation.line - 1].contains("UPDATE ledger"))
        }
    }

    func testEachRegistrationKeepsItsOwnMatchInOneFunction() throws {
        let path = "services/risk/main.go"
        files[path] = files[path]?.replacingOccurrences(of: "nc.Subscribe", with: "nc.Subscribe(\"orders.*\", other)\n    nc.Subscribe")
        let bus = try XCTUnwrap(build().anatomy.messageBuses?.first)
        let matches = bus.deliveries.filter { $0.subject == "orders.created" }
        XCTAssertEqual(Set(matches.map(\.targetLine)), [11, 12])
        XCTAssertEqual(Set(matches.compactMap(\.subscriptionId)), ["subject:nats:orders.created", "subject:nats:orders.*"])
    }

    func testTransportIsWhatCarriesMessagesNotWhatUsesThem() throws {
        let anatomy = try build().anatomy
        // Made to carry messages: the subject table and the connection helper.
        XCTAssertEqual(anatomy.organs["mod:packages/subjects"]?.system, .circulatory)
        XCTAssertEqual(anatomy.organs["mod:packages/natsutil"]?.system, .circulatory)
        // Services that live on the bus are logic, however much of their code publishes or subscribes.
        XCTAssertEqual(anatomy.organs["mod:services/orders"]?.system, .nervous)
        XCTAssertEqual(anatomy.organs["mod:services/risk"]?.system, .nervous)
        // The other systems Boris asked for: types, security, adapters.
        XCTAssertEqual(anatomy.organs["mod:packages/types"]?.system, .connective)
        XCTAssertEqual(anatomy.organs["mod:packages/auth"]?.system, .immune)
        XCTAssertEqual(anatomy.organs["mod:packages/broker"]?.system, .respiratory)
        // A dependency list that names a crypto library is not security code.
        XCTAssertNotEqual(anatomy.organs["mod:."]?.system, .immune)
    }

    func testAnOrganHoldsTheModulesOfOneComponentWhateverTheirSystems() throws {
        let built = try build()
        let anatomy = built.anatomy
        let riskGroupId = try XCTUnwrap(anatomy.organs["mod:services/risk"]?.groupId)
        XCTAssertEqual(anatomy.organs["mod:services/risk/ledger"]?.groupId, riskGroupId, "The ledger belongs to the risk organ")
        XCTAssertNotEqual(anatomy.organs["mod:services/orders"]?.groupId, riskGroupId, "Another service is another organ")

        let groups = try XCTUnwrap(anatomy.organGroups)
        let group = try XCTUnwrap(groups.first { $0.id == riskGroupId })
        XCTAssertEqual(Set(group.moduleIds), ["mod:packages/natsutil", "mod:services/risk", "mod:services/risk/ledger"])
        XCTAssertGreaterThan(group.radius, 0)
        // Every module belongs to exactly one organ.
        XCTAssertEqual(groups.flatMap(\.moduleIds).sorted(), built.model.modules.map(\.id).sorted())

        // The modules of an organ stay together: the ledger is nearer to risk than to any module of another organ.
        func distance(_ a: String, _ b: String) throws -> Double {
            let p = try XCTUnwrap(built.layout.modulePositions[a]?.position)
            let q = try XCTUnwrap(built.layout.modulePositions[b]?.position)
            return ((p.x - q.x) * (p.x - q.x) + (p.y - q.y) * (p.y - q.y) + (p.z - q.z) * (p.z - q.z)).squareRoot()
        }
        let inside = try distance("mod:services/risk/ledger", "mod:services/risk")
        for other in built.model.modules.map(\.id) where anatomy.organs[other]?.groupId != riskGroupId {
            XCTAssertLessThan(inside, try distance("mod:services/risk/ledger", other), "\(other) is nearer to the ledger than its own organ")
        }
    }

    func testAtlasEvidenceSurvivesSerializationAndScopeWithoutChangingHome() throws {
        let built = try build()
        var model = built.model
        model.anatomy = built.anatomy
        let groups = try XCTUnwrap(built.anatomy.organGroups)
        let orders = try XCTUnwrap(groups.first { $0.id == "organ:services/orders" })
        XCTAssertEqual(orders.moduleIds, ["mod:packages/subjects", "mod:packages/types", "mod:services/orders"])
        XCTAssertEqual(orders.evidence?.fileIds.count, 4)
        XCTAssertTrue(try XCTUnwrap(orders.evidence).responsibility.contains("main"))
        XCTAssertEqual(groups.flatMap { $0.evidence?.manifestPaths ?? [] }, ["go.mod"])
        XCTAssertEqual(groups.flatMap { $0.evidence?.fileIds ?? [] }.sorted(), model.files.map(\.id).sorted())
        let encoded = try JSONEncoder().encode(orders)
        XCTAssertEqual(try JSONDecoder().decode(OrganismOrganGroup.self, from: encoded), orders)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        legacy["evidence"] = nil
        let old = try JSONDecoder().decode(OrganismOrganGroup.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertNil(old.evidence)
        let scoped = OrganismAnatomyLayout.applyFolderScope(
            model: model, layout: built.layout, folderPath: "services/risk/ledger"
        )
        let group = try XCTUnwrap(scoped.model.anatomy?.organGroups?.first)
        XCTAssertEqual(group.id, built.anatomy.organs["mod:services/risk"]?.groupId)
        XCTAssertEqual(group.moduleIds, ["mod:services/risk/ledger"])
        XCTAssertEqual(group.evidence?.fileIds, scoped.model.files.map(\.id))
        XCTAssertEqual(group.evidence?.entryPointIds, [])
        XCTAssertGreaterThan(group.radius, 0)
    }

    func testMirroredDirectoriesDoNotNameOrOwnAComponent() throws {
        let base = OrganismModelBuilder.buildFromFiles(
            snapshotId: "fixture", sourceKind: .liveWorkspace, gitRevision: "test",
            files: ["App/Models/X/One.swift": "struct One {}", "App/Views/X/Two.swift": "struct Two {}"]
        )
        let groups = OrganismOrganGrouping.group(model: base)
        let group = try XCTUnwrap(groups.first)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(group.id, "organ:unassigned")
        XCTAssertEqual(group.evidence?.fileIds.count, 2)
        XCTAssertTrue(try XCTUnwrap(group.evidence).responsibility.contains("unresolved"))
    }

    func testLinkedDeclarationsFormAnOrganAcrossDirectories() throws {
        let sources = [
            "src/a/One.swift": "struct OrderService { let store: OrderStore }",
            "different/Two.swift": "struct OrderStore { let count: Int }",
            "different/Three.swift": "struct BillingService {}",
        ]
        let base = OrganismModelBuilder.buildFromFiles(
            snapshotId: "fixture", sourceKind: .liveWorkspace, gitRevision: "test",
            files: sources
        )
        let proposal = try XCTUnwrap(base.sourceGroups?.first)
        XCTAssertEqual(proposal.name, "OrderStore")
        XCTAssertEqual(proposal.paths, ["different/Two.swift", "src/a/One.swift"])
        XCTAssertFalse(proposal.evidence.isEmpty)
        // A file with a different responsibility does not inherit its neighbor's assignment.
        XCTAssertFalse(proposal.paths.contains("different/Three.swift"))

        // BUG-172: per-file ownership keeps Order distinct from Unassigned even across a mixed directory,
        // separates their 3D spheres without enclosure, and survives boundary resolution cleanly.
        let enriched = OrganismAnatomyAnalyzer.enrich(model: base, files: sources)
        let laidOut = OrganismAnatomyLayout.layoutAnatomy(model: enriched, anatomy: try XCTUnwrap(enriched.anatomy))
        var model = enriched
        model.anatomy = laidOut.anatomy
        let resolved = try OrganismBoundaries.resolving(.init(snapshotId: OrganismBoundaryRules.key(for: model)),
                                                        on: .init(model: model, layout: laidOut.layout, capturedSourcesRelativePath: nil))
        let groups = try XCTUnwrap(resolved.model.anatomy?.organGroups)
        let order = try XCTUnwrap(groups.first { $0.name == "OrderStore" })
        let unassigned = try XCTUnwrap(groups.first { $0.id == "organ:unassigned" })
        XCTAssertEqual(order.paths, ["different/Two.swift", "src/a/One.swift"])
        XCTAssertEqual(unassigned.paths, ["different/Three.swift"])
        XCTAssertEqual(order.fileIds?.count, 2)
        XCTAssertEqual(unassigned.fileIds?.count, 1)
        XCTAssertGreaterThan(order.radius, 0)
        XCTAssertGreaterThan(unassigned.radius, 0)
        XCTAssertGreaterThan(order.center.distance(to: unassigned.center), order.radius + unassigned.radius,
                             "Distinct organs must not overlap or enclose each other in 3D overview")
    }
}
