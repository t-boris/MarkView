import XCTest
@testable import MarkViewCore

/// Systems, organs and the message bus of the Code Organism, on a small service repository that talks over NATS.
final class OrganismSystemsTests: XCTestCase {
    private let files: [String: String] = [
        "go.mod": """
        module example.com/desk

        require (
            github.com/nats-io/nats.go v1.31.0
            golang.org/x/crypto v0.17.0
        )
        """,
        "packages/subjects/subjects.go": """
        package subjects

        const (
            SubjectOrderCreated = "orders.created"
            SubjectOrderRejected = "orders.rejected"
            SubjectRiskApproved = "risk.approved"
        )
        """,
        "packages/natsutil/conn.go": """
        package natsutil

        import "github.com/nats-io/nats.go"

        func Connect(url string) (*nats.Conn, error) {
            return nats.Connect(url)
        }
        """,
        "packages/types/order.go": """
        package types

        type Order struct {
            ID string
            Cents int64
        }
        """,
        "packages/auth/token.go": """
        package auth

        import "github.com/golang-jwt/jwt/v5"

        func Verify(raw string) (*jwt.Token, error) {
            return jwt.Parse(raw, nil)
        }
        """,
        "packages/broker/client.go": """
        package broker

        import "net/http"

        func Quote(symbol string) (*http.Response, error) {
            return http.Get("https://api.broker.example/v1/quotes/" + symbol)
        }
        """,
        "services/orders/main.go": """
        package main

        import (
            "example.com/desk/packages/natsutil"
            "example.com/desk/packages/subjects"
            "example.com/desk/packages/types"
        )

        func main() {
            nc, _ := natsutil.Connect("nats://localhost:4222")
            submit(nc, types.Order{ID: "1"})
        }

        func submit(nc Publisher, order types.Order) {
            nc.Publish(subjects.SubjectOrderCreated, []byte(order.ID))
        }
        """,
        "services/orders/reject.go": """
        package main

        import "example.com/desk/packages/subjects"

        func reject(nc Publisher, id string) {
            nc.Publish(subjects.SubjectOrderRejected, []byte(id))
        }
        """,
        "services/risk/main.go": """
        package main

        import (
            "example.com/desk/packages/natsutil"
            "example.com/desk/packages/subjects"
            "example.com/desk/services/risk/ledger"
        )

        func main() {
            nc, _ := natsutil.Connect("nats://localhost:4222")
            nc.Subscribe(subjects.SubjectOrderCreated, onOrderCreated)
        }

        func onOrderCreated(msg *Msg) {
            ledger.Record(string(msg.Data))
            approve(msg)
        }

        func approve(msg *Msg) {
            msg.Conn.Publish(subjects.SubjectRiskApproved, msg.Data)
        }
        """,
        "services/risk/ledger/book.go": """
        package ledger

        var exposure = map[string]int64{}

        func Record(id string) {
            exposure[id]++
        }
        """,
    ]

    private func build() throws -> (model: OrganismProgramModel, anatomy: OrganismAnatomy, layout: OrganismLayoutSnapshot) {
        let base = OrganismModelBuilder.buildFromFiles(
            snapshotId: OrganismSnapshotIdentity.liveWorkspaceId(),
            sourceKind: .liveWorkspace,
            gitRevision: String(repeating: "0", count: 40),
            files: files
        )
        let enriched = OrganismAnatomyAnalyzer.enrich(model: base, files: files)
        let arranged = OrganismAnatomyLayout.layoutAnatomy(model: enriched, anatomy: try XCTUnwrap(enriched.anatomy))
        return (enriched, arranged.anatomy, arranged.layout)
    }

    func testMessageBusLinksPublishersToSubscribersThatShareOnlyASubject() throws {
        let anatomy = try build().anatomy
        let buses = try XCTUnwrap(anatomy.messageBuses)
        let bus = try XCTUnwrap(buses.first { $0.technology == "nats" }, "The NATS bus is found")
        XCTAssertEqual(bus.displayName, "NATS")

        let created = try XCTUnwrap(bus.subjects.first { $0.subject == "orders.created" })
        XCTAssertEqual(created.symbol, "SubjectOrderCreated")
        XCTAssertEqual(created.publishers.map(\.moduleId), ["mod:services/orders"])
        XCTAssertEqual(created.subscribers.map(\.moduleId), ["mod:services/risk"])
        XCTAssertEqual(created.publishers.first?.filePath, "services/orders/main.go")
        XCTAssertEqual(created.subscribers.first?.filePath, "services/risk/main.go")

        // No import joins the two services: the delivery is the only link between them.
        let ordersToRisk = bus.deliveries.filter { $0.sourceModuleId == "mod:services/orders" && $0.targetModuleId == "mod:services/risk" }
        XCTAssertEqual(ordersToRisk.map(\.subject), ["orders.created"])
        let riskToOrders = bus.deliveries.filter { $0.sourceModuleId == "mod:services/risk" && $0.targetModuleId == "mod:services/orders" }
        XCTAssertTrue(riskToOrders.isEmpty)
        XCTAssertTrue(Set(bus.moduleIds).isSuperset(of: ["mod:services/orders", "mod:services/risk"]))

        // A subject somebody publishes and nobody in the repository hears still shows its publisher.
        let rejected = try XCTUnwrap(bus.subjects.first { $0.subject == "orders.rejected" })
        XCTAssertEqual(rejected.publishers.map(\.moduleId), ["mod:services/orders"])
        XCTAssertTrue(rejected.subscribers.isEmpty)
        XCTAssertTrue(anatomy.profile.summary.contains("NATS"), anatomy.profile.summary)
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

    func testModulesKeepClearSpaceBetweenThem() throws {
        let built = try build()
        let placed = built.model.modules.compactMap { module in built.layout.modulePositions[module.id].map { (module.id, $0) } }
        XCTAssertEqual(placed.count, built.model.modules.count)
        for i in placed.indices {
            for j in placed.indices where j > i {
                let a = placed[i].1, b = placed[j].1
                let dx = a.position.x - b.position.x, dy = a.position.y - b.position.y, dz = a.position.z - b.position.z
                let gap = (dx * dx + dy * dy + dz * dz).squareRoot() - a.radius - b.radius
                XCTAssertGreaterThanOrEqual(gap, 4.0, "\(placed[i].0) and \(placed[j].0) are \(gap) apart")
            }
        }
        // A bus hub stands clear of every module.
        for bus in built.anatomy.messageBuses ?? [] {
            for (id, place) in placed {
                let dx = place.position.x - bus.position.x, dy = place.position.y - bus.position.y, dz = place.position.z - bus.position.z
                let gap = (dx * dx + dy * dy + dz * dz).squareRoot() - place.radius
                    - OrganismAnatomyLayout.busRadius(subjectCount: bus.subjects.count)
                XCTAssertGreaterThan(gap, 0, "The \(bus.displayName) hub overlaps \(id)")
            }
        }
    }

    func testContentSearchFindsFilesByTheirTextWhateverTheLetterCase() {
        let paths = Array(files.keys)
        let result = OrganismContentSearch.search(query: "  EXPOSURE ", files: files, paths: paths)
        XCTAssertEqual(result.query, "EXPOSURE")
        XCTAssertEqual(result.hits.map(\.filePath), ["services/risk/ledger/book.go"])
        XCTAssertEqual(result.hits.first?.line, 3)
        XCTAssertEqual(result.hits.first?.count, 2)
        XCTAssertEqual(result.hits.first?.snippet, "var exposure = map[string]int64{}")
        XCTAssertFalse(result.truncated)

        // Hits come in path order, and only for the paths asked about.
        let subjects = OrganismContentSearch.search(query: "subjects.Subject", files: files, paths: paths)
        XCTAssertEqual(subjects.hits.map(\.filePath), ["services/orders/main.go", "services/orders/reject.go", "services/risk/main.go"])
        let scoped = OrganismContentSearch.search(query: "subjects.Subject", files: files, paths: ["services/risk/main.go"])
        XCTAssertEqual(scoped.hits.map(\.filePath), ["services/risk/main.go"])
        XCTAssertEqual(scoped.hits.first?.count, 2)

        let capped = OrganismContentSearch.search(query: "package", files: files, paths: paths, maxFiles: 2)
        XCTAssertEqual(capped.hits.count, 2)
        XCTAssertTrue(capped.truncated)

        XCTAssertTrue(OrganismContentSearch.search(query: "x", files: files, paths: paths).hits.isEmpty, "One letter is not a search")
        XCTAssertTrue(OrganismContentSearch.search(query: "no such text anywhere", files: files, paths: paths).hits.isEmpty)
    }

    func testTextScanComparesBytes() {
        let text = "import \"github.com/nats-io/nats.go\"\r\nnc.Publish(subject, data)\n"
        XCTAssertTrue(OrganismTextScan.contains(text, "nats.go"))
        XCTAssertTrue(OrganismTextScan.contains(text, "nc.Publish("))
        XCTAssertFalse(OrganismTextScan.contains(text, "nc.Subscribe("))
        XCTAssertFalse(OrganismTextScan.contains("ab", "abc"))
        XCTAssertTrue(OrganismTextScan.containsAny(text, ["kafka", "nats."]))
        XCTAssertFalse(OrganismTextScan.containsAny(text, []))
        XCTAssertEqual(OrganismTextScan.count(in: text, of: ["nats.", "Publish", "kafka"]), 2)
        XCTAssertTrue(OrganismMessagingAnalyzer.namesSubjectHint("const SUBJECT_Orders = 1"))
        XCTAssertTrue(OrganismMessagingAnalyzer.namesSubjectHint("x.RoutingKey"))
        XCTAssertFalse(OrganismMessagingAnalyzer.namesSubjectHint("nothing to see"))
    }
}
