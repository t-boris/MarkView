import CryptoKit
import XCTest
@testable import MarkViewCore

/// The site index of the shop fixture and the routes read through it.
extension OrganismSystemsTests {
    private func shop() throws -> OrganismProgramModel {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../Tests/Fixtures/OrganismSystems").standardizedFileURL
        files.removeAll()
        for path in try FileManager.default.subpathsOfDirectory(atPath: root.path)
        where ["ts", "go", "proto", "mod", "swift"].contains((path as NSString).pathExtension) {
            files[path] = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        }
        return try build().model
    }

    func testSiteIndexSeparatesMechanismsAndKeepsReturnSites() throws {
        let model = try shop()
        let sites = try XCTUnwrap(model.anatomy?.sites)
        let ports = sites.ports
        for (kind, destination) in [("HTTP", "/inventory"), ("Bridge", "addOrder"), ("IPC", "receipt"), ("Queue", "jobs")] {
            let ends = ports.filter { $0.destination == destination && $0.mechanism == kind }
            XCTAssertEqual(Set(ends.map(\.direction)), ["outbound", "inbound"], kind)
        }
        let http = try XCTUnwrap(ports.first { $0.mechanism == "HTTP" && $0.direction == "outbound" })
        XCTAssertEqual(http.operation, "POST")
        XCTAssertEqual(http.inputType, "OrderRequest")
        XCTAssertEqual(http.request, "JSON.stringify(order)")
        XCTAssertTrue(ports.contains { $0.handler == "accept" })
        XCTAssertTrue(ports.contains { $0.mechanism == "IPC" && $0.handler == "show" })
        XCTAssertTrue(ports.contains { $0.mechanism == "Queue" && $0.handler == "work" })
        let registration = try XCTUnwrap(ports.first { $0.mechanism == "Bridge" && $0.direction == "inbound" })
        XCTAssertEqual(registration.inlineHandler, true)
        XCTAssertEqual(registration.request, "AddOrder")
        XCTAssertEqual(registration.contractSource?.line, 2)
        XCTAssertTrue(ports.contains { $0.direction == "response" && $0.source.line == 4 })
        XCTAssertTrue(ports.contains { $0.destination == "unix /tmp/shop.sock" })
        let rpc = ports.filter { $0.destination == "shop.Stock/Reserve" }
        XCTAssertEqual(rpc.count, 2)
        XCTAssertTrue(rpc.contains { $0.request == "SKU" && $0.response == "Result" && $0.pattern == "Unary" })
        XCTAssertTrue(ports.contains { $0.pattern == "Server stream" })
        let normalize = try XCTUnwrap(model.functions.first { $0.name == "Normalize" })
        XCTAssertEqual(sites.returns[normalize.id]?.first?.line, 4)
        XCTAssertEqual(model.functions.flatMap { $0.directCalls ?? [] }.filter { $0.functionId == normalize.id }.count, 2)
        XCTAssertEqual(try JSONDecoder().decode(OrganismSystemSites.self, from: JSONEncoder().encode(sites)), sites)
    }

    func testDeclarationUsesExcludeImportsAndRetainPrivateDetails() throws {
        let types = try XCTUnwrap(shop().anatomy?.sites?.declarations)
        let order = try XCTUnwrap(types.first { $0.name == "OrderRequest" })
        XCTAssertEqual(order.members.map(\.source.line), [2, 3])
        XCTAssertEqual(order.uses.map(\.role), Array(repeating: "Signature", count: 4))
        XCTAssertEqual(types.first { $0.name == "Preview" }?.uses.first?.source.line, 6)
        XCTAssertEqual(types.first { $0.name == "Footnote" }?.uses.map(\.role), ["References"])
        XCTAssertFalse(types.contains { $0.name == "string" })
    }

    func testCandidateBranchesDoNotConfuseGroupsPayloadsAndDynamicExpressionsWithTopics() throws {
        let bus = try XCTUnwrap(shop().anatomy?.messageBuses?.first)
        let stock = try XCTUnwrap(bus.subjects.first { $0.subject == "stock.new" })
        XCTAssertEqual(stock.subscribers.compactMap { $0.code?.queueGroup }, ["jobs.fast", "jobs.fast"])
        XCTAssertEqual(Set(stock.subscribers.compactMap { $0.code?.callback }), ["reserve", "backfill"])
        XCTAssertTrue(stock.subscribers.allSatisfy { $0.code?.handlerId != nil })
        let wildcard = try XCTUnwrap(bus.subjects.first { $0.subject == "stock.*" })
        XCTAssertEqual(wildcard.subscribers.first?.code?.independentSubscription, true)
        XCTAssertEqual(bus.deliveries.filter { $0.subscriptionId == wildcard.id }.map(\.subject), ["stock.new", "stock.old"])
        XCTAssertEqual(bus.deliveries.count, 4)
        XCTAssertFalse(bus.subjects.contains { $0.subject == "jobs.fast" })
        let unknown = try XCTUnwrap(bus.subjects.first { $0.unresolved == true })
        XCTAssertEqual(unknown.publishers.first?.code?.subjectExpression, "topic")
        XCTAssertEqual(unknown.subscribers.count, 1)
        XCTAssertFalse(bus.deliveries.contains { $0.subjectId == unknown.id })
        XCTAssertTrue(bus.subjects.contains { $0.subject == "other.incoming" && $0.publishers.isEmpty })
    }

    func testResolvedReceiverCallCreatesFlowOnlyAtInvocation() throws {
        files = ["go.mod": "module sample.org/shop",
                 "cmd/start/main.go": """
                 package main
                 import "sample.org/shop/payment"
                 func main() {
                     h := payment.Handler{}
                     h.Charge()
                 }
                 """,
                 "payment/pay.go": "package payment\ntype Handler struct {}\nfunc (h Handler) Charge() error { return nil }"]
        let model = try build().model
        let target = try XCTUnwrap(model.functions.first { $0.name == "Charge" })
        let call = try XCTUnwrap(model.functions.first { $0.name == "main" }?.directCalls?.first)
        XCTAssertEqual(call.functionId, target.id)
        XCTAssertEqual(call.source.line, 5)
        XCTAssertFalse(try XCTUnwrap(model.anatomy).vitalFlows.isEmpty)
        files["cmd/start/main.go"] = files["cmd/start/main.go"]?.replacingOccurrences(of: "h.Charge()", with: "_ = h")
        XCTAssertTrue(try build().anatomy.vitalFlows.isEmpty)
    }

    func testImportingAnAdapterDoesNotSendItsPackets() throws {
        files = ["go.mod": "module sample.org/shop",
                 "services/client/main.go": "package client\nimport \"sample.org/shop/api\"\nvar item api.Item",
                 "api/types.go": "package api\ntype Item struct {}\nfunc fetch() { http.Get(\"https://shop.example/item\") }"]
        let channels = try build().anatomy.channels
        XCTAssertFalse(channels.isEmpty)
        XCTAssertTrue(channels.allSatisfy { $0.channelKind == .staticImport })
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

    func testNATSRoutePreservesEvidenceFromInputToForwardedData() throws {
        let model = try build().model
        let bus = try XCTUnwrap(model.anatomy?.messageBuses?.first)
        let created = try XCTUnwrap(bus.subjects.first { $0.subject == "orders.created" })
        let sender = try XCTUnwrap(created.publishers.first)
        let functions = Dictionary(uniqueKeysWithValues: model.functions.map { ($0.id, $0) })
        XCTAssertEqual(functions[sender.functionId ?? ""]?.name, "submit")
        XCTAssertEqual(sender.line, 15)
        let send = try XCTUnwrap(sender.code)
        XCTAssertEqual(send.subjectExpression, "subjects.SubjectOrderCreated")
        XCTAssertEqual(send.subjectDefinition, .init(filePath: "packages/subjects/subjects.go", line: 4))
        XCTAssertEqual(send.payload, "[]byte(order.ID)")
        let projection = try XCTUnwrap(send.projection)
        XCTAssertEqual(projection.type, "types.Order")
        XCTAssertEqual(projection.declaration, .init(filePath: "packages/types/order.go", line: 3))
        XCTAssertEqual(projection.fields.map(\.name), ["ID", "Cents"])
        XCTAssertEqual(projection.fields.map(\.type), ["string", "int64"])
        XCTAssertEqual(projection.fields.last?.source.line, 5)
        XCTAssertEqual(projection.sentField, "ID")

        let registration = try XCTUnwrap(created.subscribers.first)
        XCTAssertEqual(registration.line, 11)
        XCTAssertEqual(functions[registration.functionId ?? ""]?.name, "main")
        let receive = try XCTUnwrap(registration.code)
        XCTAssertEqual(receive.callback, "onOrderCreated")
        XCTAssertEqual(functions[receive.handlerId ?? ""]?.sourceLocation.line, 14)
        let calls = try XCTUnwrap(receive.calls)
        XCTAssertEqual(calls.map(\.expression), ["ledger.Record(string(msg.Data))", "approve(msg)"])
        XCTAssertEqual(calls.map(\.source.line), [15, 16])
        XCTAssertEqual(calls.map(\.use), [.stringFromData, .forwardMessage])
        XCTAssertEqual(functions[calls.first?.functionId ?? ""]?.filePath, "services/risk/ledger/book.go")
        let approved = try XCTUnwrap(bus.subjects.first { $0.subject == "risk.approved" })
        XCTAssertEqual(approved.publishers.first?.functionId, calls.last?.functionId)
        XCTAssertEqual(approved.publishers.first?.line, 20)
        XCTAssertEqual(approved.publishers.first?.code?.sendsParameterData, true)
        XCTAssertTrue(approved.subscribers.isEmpty)
        XCTAssertEqual(try JSONDecoder().decode(OrganismMessageBus.self, from: JSONEncoder().encode(bus)), bus)
    }

    func testRouteDoesNotGuessAfterMutationOrAmbiguousHandler() throws {
        let order = "services/orders/main.go"
        files[order] = files[order]?.replacingOccurrences(of: "nc.Publish", with: "order.ID = other\n    nc.Publish")
        files["services/risk/duplicate.go"] = "package main\nfunc onOrderCreated(m *Msg) {}\n"
        let subject = try XCTUnwrap(build().anatomy.messageBuses?.first?.subjects.first { $0.subject == "orders.created" })
        XCTAssertEqual(subject.publishers.first?.code?.payload, "[]byte(order.ID)")
        XCTAssertNil(subject.publishers.first?.code?.projection)
        XCTAssertEqual(subject.subscribers.first?.code?.callback, "onOrderCreated")
        XCTAssertNil(subject.subscribers.first?.code?.handlerId)
        XCTAssertEqual(subject.subscribers.first?.code?.handlerCandidateIds?.count, 2)
        XCTAssertNil(subject.subscribers.first?.code?.calls)
    }

    func testSnapshotExplainsRiskMutationAndExportWithoutSourceReload() throws {
        let model = try build().model
        let copy = try JSONDecoder().decode(OrganismProgramModel.self, from: JSONEncoder().encode(model))
        let handler = try XCTUnwrap(copy.functions.first { $0.name == "onOrderCreated" })
        let record = try XCTUnwrap(copy.functions.first { $0.name == "Record" })
        XCTAssertEqual(handler.isPublicInterface, false)
        XCTAssertEqual(record.isPublicInterface, true)
        XCTAssertEqual(handler.directCalls?.first?.functionId, record.id)
        let write = try XCTUnwrap(record.mutations?.first)
        XCTAssertEqual(write.name, "exposure")
        XCTAssertEqual(write.expression, "exposure[id]++")
        XCTAssertEqual(write.source, .init(filePath: "services/risk/ledger/book.go", line: 6))
        XCTAssertEqual(write.declaration, .init(filePath: write.source.filePath, line: 3))
    }

    func testShadowedAndConditionalWritesAreNotAssignedToPackageState() throws {
        files["services/risk/ledger/book.go"] = """
        package ledger
        var exposure = map[string]int64{}
        func Record(id string, exposure map[string]int64) {
            exposure[id]++
        }
        func Other(id string) {
            if valid(id) {
                exposure[id]++
            }
        }
        """
        XCTAssertTrue(try build().model.functions.allSatisfy { $0.mutations == nil })
    }

    func testNestedManifestBoundariesAndProductionScope() throws {
        let input = ["lib/widgets/package.json": #"{"name":"widgets","source":"run.ts"}"#, "lib/widgets/run.ts": "export function run() {}",
                     "lib/cli/package.json": #"{"name":"runner","source":"src/main.ts"}"#, "lib/cli/src/main.ts": "function main() {}",
                     "lib/app.swift": "struct App {}", "tests/package.json": "{}", "docs/index.md": "text"]
        let kept = OrganismAnatomyAnalyzer.filterProductionFiles(input, includeTestsAndDocs: false)
        XCTAssertEqual(kept.excludedCount, 2)
        files = kept.kept
        let built = try build()
        let groups = try XCTUnwrap(built.anatomy.organGroups)
        let widgets = try XCTUnwrap(groups.first { $0.name == "widgets" })
        XCTAssertEqual(widgets.evidence?.manifestPaths, ["lib/widgets/package.json"])
        XCTAssertTrue(built.model.files.allSatisfy { $0.isProduction == true })
        XCTAssertTrue(built.model.functions.contains { $0.name == "run" && $0.isPublicInterface == true })
        let cli = try XCTUnwrap(groups.first { $0.name == "runner" })
        XCTAssertEqual(cli.moduleIds, ["mod:lib/cli/src"])
        XCTAssertEqual(built.model.sourceGroups?.first { $0.name == "runner" }?.evidence.first?.filePath, "lib/cli/package.json")
    }
}
