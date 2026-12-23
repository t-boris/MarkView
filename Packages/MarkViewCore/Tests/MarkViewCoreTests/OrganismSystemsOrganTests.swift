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
        XCTAssertEqual(Set(group.moduleIds), ["mod:services/risk", "mod:services/risk/ledger"])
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
        let orders = try XCTUnwrap(groups.first { $0.name == "orders" })
        XCTAssertEqual(orders.moduleIds, ["mod:services/orders"])
        XCTAssertEqual(orders.evidence?.fileIds.count, 2)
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

    func testOneMirroredFeatureHasStableIdentityAndBothPaths() throws {
        let base = OrganismModelBuilder.buildFromFiles(
            snapshotId: "fixture", sourceKind: .liveWorkspace, gitRevision: "test",
            files: ["App/Models/X/One.swift": "struct One {}", "App/Views/X/Two.swift": "struct Two {}"]
        )
        let groups = OrganismOrganGrouping.group(modules: base.modules, files: base.files)
        let group = try XCTUnwrap(groups.first)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(group.paths, ["App/Models/X", "App/Views/X"])
        XCTAssertEqual(group.moduleIds.count, 2)
        XCTAssertEqual(group.evidence?.fileIds.count, 2)
        XCTAssertTrue(try XCTUnwrap(group.evidence).responsibility.contains("unresolved"))
        XCTAssertEqual(groups, OrganismOrganGrouping.group(modules: base.modules.reversed(), files: base.files.reversed()))
    }

    func testOrganNamesSkipBareContainersAndStayUnique() throws {
        func names(_ paths: [String]) -> [String: String] {
            var files: [String: String] = [:]
            for (index, path) in paths.enumerated() { files[path] = "export function f\(index)() { return \(index) }\n" }
            let base = OrganismModelBuilder.buildFromFiles(
                snapshotId: "fixture", sourceKind: .liveWorkspace, gitRevision: "test", files: files
            )
            let groups = OrganismOrganGrouping.group(modules: base.modules, files: base.files)
            XCTAssertEqual(Set(groups.map { $0.name.lowercased() }).count, groups.count, "names are unique: \(groups.map(\.name))")
            return Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0.name) })
        }
        // A bare container takes the folder above it; the organ of the top folder is the app root; ids keep the paths.
        let web = names([
            "main.js", "renderer/src/components/a.js", "renderer/src/state/b.js",
            "pages/home/a.js", "pages/orders/b.js",
        ])
        XCTAssertEqual(web["organ:renderer/src"], "renderer")
        XCTAssertEqual(web["organ:."], "app root")
        XCTAssertEqual(web["organ:pages"], "pages")
        // Two containers that would both read as their parent's name take one more folder each.
        let twin = names(["web", "desktop"].flatMap { side in
            ["a", "b", "c", "d"].map { "site/\(side)/renderer/src/\($0)/\($0).js" }
        })
        XCTAssertEqual(twin, [
            "organ:site/web/renderer/src": "web/renderer", "organ:site/desktop/renderer/src": "desktop/renderer",
        ])
        // A top-level container has no folder above it and keeps its own name.
        XCTAssertEqual(names(["src/a/a.js", "src/b/b.js", "tools/x/a.js", "tools/y/b.js"])["organ:src"], "src")
    }
}
