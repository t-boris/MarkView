import CryptoKit
import XCTest
@testable import MarkViewCore

/// Systems, organs and the message bus of the Code Organism, on a small service repository that talks over NATS.
final class OrganismSystemsTests: XCTestCase {
    private var files: [String: String] = [:]

    override func setUpWithError() throws {
        // SRC-003 is shared with the shipping editor test and can be opened as a project.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../Tests/Fixtures/OrganismOrders").standardizedFileURL
        for path in try FileManager.default.subpathsOfDirectory(atPath: root.path)
        where path.hasSuffix(".go") || path == "go.mod" {
            files[path] = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        }
    }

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

    private func execution() throws -> OrganismProgramModel {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../Tests/Fixtures/OrganismExecution").standardizedFileURL
        files.removeAll()
        for path in try FileManager.default.subpathsOfDirectory(atPath: root.path) where path.hasSuffix(".ts") || path.hasSuffix(".go") {
            files[path] = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        }
        return try build().model
    }

    func testSimulationBindingsRetainParameterOrderAndResponseDestinations() throws {
        let orders = try build().model
        let submit = try XCTUnwrap(orders.functions.first { $0.name == "submit" })
        let params = try XCTUnwrap(orders.anatomy?.sites?.scenario?.arguments?[submit.id])
        XCTAssertEqual(params.map(\.name), ["nc", "order"])
        XCTAssertEqual(params.map(\.type), ["Publisher", "types.Order"])
        let model = try execution()
        let source = try XCTUnwrap(model.anatomy?.sites?.scenario)
        let price = try XCTUnwrap(model.functions.first { $0.name == "price" })
        XCTAssertEqual(source.arguments?[price.id]?.first?.type, "QuoteRequest")
        let steps = try XCTUnwrap(source.bodies[price.id])
        XCTAssertEqual(steps.compactMap(\.binding), ["response", "quote"])
        XCTAssertFalse(steps.contains { $0.expression?.contains("quotes.example") == true })
        XCTAssertEqual(try JSONDecoder().decode(OrganismScenarioSource.self, from: JSONEncoder().encode(source)), source)
    }

    func testScenarioPredicatesRestoreOnlyTheConditionLiterals() throws {
        files = ["decision.go": """
            package service
            func Decide(status string) bool {
                if status == "approved" { // ignore this comment
                    return true
                }
                if "ø{}//" == status /* another comment */ { return false }
                return false
            }
            """, "client.ts": """
            async function client() {
                if (status === "open") { throw new Error("private") }
                await helper()
                return true
            }
            async function helper() {
                return true
            }
            """]
        let model = try build().model
        let sites = try XCTUnwrap(model.anatomy?.sites)
        let bodies = try XCTUnwrap(sites.scenario?.bodies)
        let decide = try XCTUnwrap(model.functions.first { $0.name == "Decide" })
        let conditions = try XCTUnwrap(bodies[decide.id]).filter { $0.kind == "Decision" }
        XCTAssertEqual(conditions.map(\.source.line), [3, 6])
        XCTAssertEqual(conditions.compactMap(\.expression), [#"status == "approved""#, #""ø{}//" == status"#])
        let client = try XCTUnwrap(model.functions.first { $0.name == "client" })
        let body = try XCTUnwrap(bodies[client.id])
        XCTAssertEqual(body.first?.expression, #"(status === "open")"#)
        XCTAssertFalse(body.contains { $0.expression?.contains("private") == true })
        let helper = try XCTUnwrap(model.functions.first { $0.name == "helper" })
        XCTAssertEqual(body.first { $0.source.line == 3 }?.target, helper.id)
        XCTAssertEqual(sites.behavior?.paths[client.id]?.filter { $0.source.line == 3 }.map(\.kind), ["Call", "Wait"])
    }

    func testScenarioRetainsBothGoHTTPBindingsOnInitialCallAndRetry() throws {
        files = ["client.go": """
            package service
            import "net/http"
            func Load(url string) int {
                resp, err := http.Get(url)
                if err != nil {
                    resp, err = http.Get(url)
                    if err != nil { return 0 }
                }
                return resp.StatusCode
            }
            """]
        let model = try build().model
        let sites = try XCTUnwrap(model.anatomy?.sites)
        let load = try XCTUnwrap(model.functions.first { $0.name == "Load" })
        let body = try XCTUnwrap(sites.scenario?.bodies[load.id])
        let calls = body.filter { $0.binding != nil }
        XCTAssertEqual(calls.compactMap(\.binding), ["resp, err", "resp, err"])
        XCTAssertEqual(calls.compactMap(\.expression), ["http.Get(url)", "http.Get(url)"])
        XCTAssertEqual(calls.map(\.source), sites.ports.filter { $0.mechanism == "HTTP" }.map(\.source))
        XCTAssertEqual(body.filter { $0.kind == "Decision" }.compactMap(\.expression), ["err != nil", "err != nil"])
    }

    func testScenarioSourcePreservesBranchRangesAndConservativeDispatchCandidates() throws {
        let model = try execution()
        let source = try XCTUnwrap(model.anatomy?.sites?.scenario)
        let price = try XCTUnwrap(model.functions.first { $0.name == "price" })
        let decisions = try XCTUnwrap(source.bodies[price.id])
        XCTAssertEqual(decisions.filter { $0.kind == "Decision" }.map(\.source.line), [10, 13, 16])
        XCTAssertEqual(decisions.filter { $0.kind == "End" }.map(\.source.line), [12, 15, 18])
        XCTAssertEqual(decisions.filter { $0.kind == "Decision" }.first?.expression, "(!validatePayload(input))")
        let check = try XCTUnwrap(model.functions.first { $0.name == "check" })
        XCTAssertEqual(source.bodies[check.id]?.first { $0.kind == "Else" }?.source.line, 6)

        let dispatch = try XCTUnwrap(model.functions.first { $0.name == "Run" })
        let call = try XCTUnwrap(source.bodies[dispatch.id]?.first { $0.dynamic == true })
        XCTAssertEqual(call.expression, "worker.Apply()")
        XCTAssertNil(call.target)
        let types = model.functions.filter { call.candidates?.contains($0.id) == true }.compactMap(\.enclosingType)
        XCTAssertEqual(Set(types), ["Local", "Remote"])
        XCTAssertEqual(call.source.line, 25)
    }

    func testExchangeGuardsBelongToOneHandlerAndNameBothSuccessors() throws {
        let model = try execution()
        let sites = try XCTUnwrap(model.anatomy?.sites)
        let price = try XCTUnwrap(model.functions.first { $0.name == "price" })
        let checks = try XCTUnwrap(sites.checks)
        XCTAssertEqual(checks.map(\.kind), ["Shape validation", "Authentication", "Authorization"])
        XCTAssertEqual(Set(checks.compactMap(\.functionId)), [price.id])
        XCTAssertEqual(checks.map(\.source.line), [10, 13, 16])
        XCTAssertEqual(checks.map(\.rejection.source.line), [11, 14, 17])
        XCTAssertEqual(checks.map(\.rejection.role), ["HTTP 400", "HTTP 401", "HTTP 403"])
        XCTAssertEqual(checks.compactMap(\.continuation?.source.line), [13, 16, 19])
        let quote = sites.ports.filter { $0.source.filePath.hasSuffix("/quote.ts") }
        XCTAssertEqual(quote.compactMap(\.handler), ["price", "preview"])
        XCTAssertEqual(quote.first?.inputType, "QuoteRequest")
        let send = try XCTUnwrap(quote.first { $0.destination == "https://quotes.example/price" })
        XCTAssertEqual(send.inputType, "QuoteRequest")
        XCTAssertEqual(send.request, "JSON.stringify(input)")
        XCTAssertEqual(send.binding, "response")
        XCTAssertEqual(quote.first { $0.source.line == 20 }?.response, "JSON · quote: Quote")
        XCTAssertEqual(quote.first { $0.source.line == 21 }?.response, "JSON · quote")
        XCTAssertEqual(try JSONDecoder().decode(OrganismSystemSites.self, from: JSONEncoder().encode(sites)), sites)
    }

    func testBoundaryOperationsUseCodeAndOmitPrivateArguments() throws {
        var sites = try XCTUnwrap(execution().anatomy?.sites)
        let input = sites.ports.filter { $0.source.filePath.hasSuffix("/input.ts") }
        XCTAssertEqual(input.map(\.direction), ["inbound", "inbound", "outbound", "outbound"])
        XCTAssertEqual(input.map(\.mechanism), ["UI", "CLI", "Process", "Stream"])
        XCTAssertEqual(input.first?.handler, "refreshQuote")
        XCTAssertEqual(input[2].destination, "quote")
        XCTAssertEqual(sites.ports.first { $0.operation == "fs.watch" }?.handler, "reload")
        files = ["client.ts": """
            function launch() {
                // fetch("https://bad.invalid")
                const pretend = "if (!authenticate(input)) { return false }"
                const response = await fetch("https://quotes.example/get?private=value", {headers: {Authorization: "private"}})
            }
            """]
        sites = try XCTUnwrap(build().anatomy.sites)
        XCTAssertEqual(sites.ports.map(\.destination), ["https://quotes.example/get"])
        XCTAssertEqual(sites.checks, [])
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(sites), as: UTF8.self).contains("private"))
    }

    func testOnlyDirectTerminatingPredicatesProvideGuardEvidence() throws {
        files = ["handlers.go": """
            package service
            func Handle(req Request) {
                if !auth.VerifyToken(req) { return }
                accept(req)
            }
            func Preview(req Request) {
                authenticate(req)
                accept(req)
            }
            func Fallthrough(req Request) {
                if !authorize(req) { logFailure() }
                accept(req)
            }
            func Conditional(req Request) {
                if req.Debug {
                    if !authorize(req) { return }
                }
                accept(req)
            }
            """, "Bridge.swift": """
            func register() {
                messages.on(Message.self) { item in
                    guard validatePayload(item) else { return }
                    accept(item)
                }
            }
            """]
        let checks = try XCTUnwrap(build().anatomy.sites?.checks)
        XCTAssertEqual(Set(checks.map(\.rule)), ["validatePayload", "auth.VerifyToken"])
        XCTAssertEqual(checks.count, 2)
        XCTAssertEqual(checks.first { $0.functionId == nil }?.entry.line, 2)
        XCTAssertEqual(checks.first { $0.functionId != nil }?.continuation?.role, "accept")
    }

    func testInlineHandlerKeepsItsOwnExitAndResponseRange() throws {
        files = ["app.ts": """
            app.post("/quote", async (input, res) => {
                if (!validatePayload(input)) { return res.status(400).json(error) }
                const reply = await fetch("https://quotes.example/quote")
                const value = await reply.json()
                return res.json(value)
            })
            app.get("/preview", (input, res) => {
                return res.json(input)
            })
            """]
        let sites = try XCTUnwrap(build().anatomy.sites)
        XCTAssertEqual(sites.ports.compactMap(\.handlerEndLine), [6, 9])
        XCTAssertEqual(sites.ports.compactMap(\.binding), ["reply", "reply"])
        XCTAssertEqual(sites.ports.compactMap(\.response), ["HTTP 400 · JSON", "JSON · value", "JSON · value", "JSON · input"])
        XCTAssertEqual(sites.checks?.map(\.entry.line), [1])
        XCTAssertEqual(sites.checks?.first?.continuation?.source.line, 3)
    }

    func testBrokerConnectionKeepsOnlyTheEndpoint() throws {
        let sites = try XCTUnwrap(build().anatomy.sites)
        let providers = sites.ports.filter { $0.mechanism == "NATS" && $0.direction == "provider" }
        XCTAssertEqual(providers.compactMap(\.destination), ["localhost:4222", "localhost:4222"])
        XCTAssertEqual(providers.first { $0.source.filePath == "services/risk/main.go" }?.source.line, 10)
        files = ["client.go": """
            package main
            func main() {
                nc, _ := nats.Connect("nats://user:pass@broker:4222")
            }
            """]
        let privateSite = try XCTUnwrap(build().anatomy.sites?.ports.first)
        XCTAssertNil(privateSite.destination)
    }

    func testNATSSubjectUsesTheImportedPackageAndRejectsShadowing() throws {
        files = [
            "go.mod": "module example.org/demo",
            "early/event.go": "package early\nconst OrderSubject = \"wrong.orders\"",
            "topics/event.go": "package topics\nconst OrderSubject = \"right.orders\"",
            "main.go": """
            package main
            import other "example.org/demo/topics"
            import "github.com/nats-io/nats.go"
            const OrderSubject = "local.orders"
            func route(nc *nats.Conn) {
                nc.Publish(other.OrderSubject, data)
                nc.Subscribe("right.orders", handle)
                nc.Publish(OrderSubject, data)
                nc.Publish(missing.OrderSubject, data)
                OrderSubject := dynamic()
                nc.Publish(OrderSubject, data)
                other := dynamic()
                nc.Publish(other.OrderSubject, data)
            }
            func send(nc *nats.Conn, OrderSubject string) {
                nc.Publish(OrderSubject, data)
            }
            """
        ]
        let bus = try XCTUnwrap(build().anatomy.messageBuses?.first)
        let right = try XCTUnwrap(bus.subjects.first { $0.subject == "right.orders" })
        XCTAssertEqual(right.publishers.map(\.line), [6])
        XCTAssertEqual(right.publishers.first?.code?.subjectDefinition, .init(filePath: "topics/event.go", line: 2))
        XCTAssertEqual(bus.subjects.first { $0.subject == "local.orders" }?.publishers.map(\.line), [8])
        XCTAssertFalse(bus.subjects.contains { $0.subject == "wrong.orders" })
        let unresolved = bus.subjects.filter { $0.unresolved == true }.flatMap(\.publishers)
        XCTAssertEqual(unresolved.map(\.line).sorted(), [9, 11, 13, 16])
        XCTAssertTrue(unresolved.allSatisfy { $0.code?.subjectDefinition == nil })
        XCTAssertEqual(bus.deliveries.map(\.sourceLine), [6])
        files["topics/duplicate.go"] = "package topics\nconst OrderSubject = \"another.topic\""
        let ambiguous = try XCTUnwrap(build().anatomy.messageBuses?.first)
        XCTAssertTrue(ambiguous.deliveries.isEmpty)
        XCTAssertTrue(ambiguous.subjects.filter { $0.unresolved == true }.flatMap(\.publishers).contains { $0.line == 6 })
    }

    func testNATSMatchesRequireCompatibleConnectionEvidence() throws {
        files = ["bus.go": """
            package main
            func start() {
                a, _ := nats.Connect("nats://a.local:4222")
                b, _ := nats.Connect("nats://b.local:4222")
                c, _ := nats.Connect("nats://a.local:4222")
                a.Publish("order.created", data)
                b.Subscribe("order.created", receive)
                b.QueueSubscribe("order.*", "jobs", work)
                c.Subscribe("order.created", observe)
                b = next()
                b.Publish("different.topic", data)
            }
            """]
        let anatomy = try build().anatomy
        let bus = try XCTUnwrap(anatomy.messageBuses?.first)
        let created = try XCTUnwrap(bus.subjects.first { $0.subject == "order.created" })
        XCTAssertEqual(created.publishers.first?.code?.broker, "a.local:4222")
        XCTAssertEqual(created.subscribers.compactMap { $0.code?.broker }, ["b.local:4222", "a.local:4222"])
        XCTAssertEqual(created.subscribers.compactMap { $0.code?.connection?.line }, [4, 5])
        XCTAssertEqual(bus.deliveries.map(\.targetLine), [9])
        XCTAssertNil(bus.subjects.first { $0.subject == "different.topic" }?.publishers.first?.code?.connection)
        XCTAssertEqual(try JSONDecoder().decode(OrganismMessageBus.self, from: JSONEncoder().encode(bus)), bus)
    }

    func testNATSOnlyUniqueForwardedConnectionAffectsMatching() throws {
        let orders = "services/orders/main.go"
        files[orders] = files[orders]?.replacingOccurrences(of: "localhost:4222", with: "orders.local:4222")
        let bus = try XCTUnwrap(build().anatomy.messageBuses?.first)
        let created = try XCTUnwrap(bus.subjects.first { $0.subject == "orders.created" })
        XCTAssertEqual(created.publishers.first?.code?.connection, .init(filePath: orders, line: 10))
        XCTAssertEqual(created.subscribers.first?.code?.broker, "localhost:4222")
        XCTAssertFalse(bus.deliveries.contains { $0.subjectId == created.id })
        files[orders] = files[orders]?.replacingOccurrences(of: "submit(nc, types.Order", with: "submit(other, order)\n    submit(nc, types.Order")
        let ambiguous = try XCTUnwrap(build().anatomy.messageBuses?.first)
        let sender = try XCTUnwrap(ambiguous.subjects.first { $0.id == created.id }?.publishers.first)
        XCTAssertNil(sender.code?.connection)
        XCTAssertTrue(ambiguous.deliveries.contains { $0.subjectId == created.id })
    }

    func testIPCInvokeAndHandlerKeepRequestAndReturnSites() throws {
        files = ["ipc.ts": """
            ipcRenderer.invoke("receipt", order)
            ipcMain.handle("receipt", show)
            function show(event, order) {
                return order.id
            }
            """]
        let model = try build().model
        let sites = try XCTUnwrap(model.anatomy?.sites)
        let handler = try XCTUnwrap(model.functions.first { $0.name == "show" })
        XCTAssertEqual(sites.ports.first { $0.operation == "invoke" }?.request, "order")
        XCTAssertEqual(sites.ports.first { $0.operation == "handle" }?.handler, handler.name)
        XCTAssertEqual(sites.returns[handler.id], [.init(filePath: "ipc.ts", line: 4)])
    }

    func testIndependentWorkAndFulfillmentJoin() throws {
        let model = try execution()
        let behavior = try XCTUnwrap(model.anatomy?.sites?.behavior)
        let entry = try XCTUnwrap(model.functions.first { $0.name == "check" })
        let path = try XCTUnwrap(behavior.paths[entry.id])
        XCTAssertEqual(path.map(\.kind), ["Decision", "Fork", "Task", "Task", "Wait", "Join", "Resume",
                                       "Enqueue", "Call", "Call", "Return"])
        let tasks = path.filter { $0.kind == "Task" }
        XCTAssertEqual(Set(tasks.compactMap(\.lane)).count, 2)
        XCTAssertEqual(Set(tasks.compactMap(\.target)).count, 2)
        XCTAssertEqual(path.first { $0.kind == "Join" }?.source.line, 4)
        XCTAssertNotNil(path.first { $0.kind == "Join" }?.basis)
        XCTAssertEqual(path.first { $0.kind == "Resume" }?.source.line, 5)
        XCTAssertEqual(path.first { $0.label == "reject" }?.condition, "Otherwise")
        XCTAssertEqual(path.first { $0.kind == "Enqueue" }?.target, model.functions.first { $0.name == "notify" }?.id)
    }

    func testSimulationRetainsTheBindingOfAnAssignedQuery() throws {
        files = ["lookup.ts": """
            async function lookup() {
                const row = await shop.query("SELECT total FROM sales.orders WHERE order_id = 42")
                if (row === null) {
                    return 0
                }
                return row.total
            }
            """]
        let model = try build().model
        let fn = try XCTUnwrap(model.functions.first { $0.name == "lookup" })
        let sites = try XCTUnwrap(model.anatomy?.sites)
        let query = try XCTUnwrap(sites.behavior?.resources.first?.accesses.first)
        XCTAssertEqual(query.key, "order_id=42")
        let read = try XCTUnwrap(sites.scenario?.bodies[fn.id]?.first)
        XCTAssertEqual(read.source, query.source)
        XCTAssertEqual(read.binding, "row")
    }

    func testSharedTableAndLocalBindings() throws {
        let model = try execution()
        let behavior = try XCTUnwrap(model.anatomy?.sites?.behavior)
        let table = try XCTUnwrap(behavior.resources.first { $0.name == "sales.orders" })
        XCTAssertEqual(table.declarations.map(\.line), [2])
        XCTAssertEqual(table.accesses.map(\.operation), ["INSERT", "UPDATE", "SELECT", "SELECT"])
        XCTAssertEqual(table.accesses.compactMap(\.key), ["order_id=42", "order_id=42", "order_id=17", "order_id=42"])
        XCTAssertEqual(table.accesses.first?.transaction?.map(\.source.line), [5, 7])
        XCTAssertNil(table.accesses.last?.transaction)
        let timer = try XCTUnwrap(behavior.triggers.first { $0.kind == "Timer" })
        XCTAssertEqual(timer.target, table.accesses.last?.functionId)
        XCTAssertEqual(timer.source.line, 3)
        let file = try XCTUnwrap(behavior.resources.first { $0.kind == "File" })
        XCTAssertEqual(file.accesses.map(\.role), ["Subscribe", "Read", "Write"])
        XCTAssertEqual(file.accesses.first?.handler, file.accesses[1].functionId)
        let cache = try XCTUnwrap(behavior.resources.first { $0.kind == "Cache" })
        XCTAssertEqual(cache.accesses.map(\.role), ["Write", "Read"])
        XCTAssertEqual(cache.declarations.first?.line, 1)
    }

    func testMapAndRepeatableCallsWithoutInventingJoin() throws {
        files["services/risk/ledger/read.go"] = """
        package ledger
        func Get(id string) int64 {
            return exposure[id]
        }
        func Retry(id string) {
            for active {
                go Record(id)
                Retry(id)
            }
        }
        """
        let model = try build().model
        let behavior = try XCTUnwrap(model.anatomy?.sites?.behavior)
        let memory = try XCTUnwrap(behavior.resources.first { $0.name == "exposure" })
        XCTAssertEqual(memory.kind, "Memory")
        XCTAssertEqual(memory.accesses.map(\.role), ["Write", "Read"])
        XCTAssertEqual(memory.accesses.first?.source.line, 6)
        let retry = try XCTUnwrap(model.functions.first { $0.name == "Retry" })
        let actions = try XCTUnwrap(behavior.paths[retry.id])
        XCTAssertEqual(actions.map(\.kind), ["Repeat", "Enqueue", "Call"])
        XCTAssertEqual(actions.last?.target, retry.id)
        XCTAssertFalse(behavior.resources.contains { $0.kind == "Database" })
    }

    func testProcessEdgesNeedMatchingSnapshotIncludingEdgeOnlySources() throws {
        let model = try execution()
        var sites = try XCTUnwrap(model.anatomy?.sites)
        let source = ProcessGraph.Source(path: "services/worker/tasks.ts", line: 4, endLine: 4)
        let other = ProcessGraph.Source(path: "services/worker/read.ts", line: 3, endLine: 3)
        let graph = ProcessGraph(title: "Check", question: "What waits?", takeaway: "Both",
            nodes: [.init(id: "a", kind: .fork, title: "Start", explanation: "Start", input: "", output: "", sources: [source]),
                    .init(id: "b", kind: .join, title: "Wait", explanation: "Wait", input: "", output: "", sources: [source])],
            edges: [.init(id: "one", from: "a", to: "b", kind: .parallel, label: "First", sources: [other])])
        var scenario = ProcessScenario(graph: graph, signatures: [:], sourceHashes: files.mapValues {
            SHA256.hash(data: Data($0.utf8)).map { String(format: "%02x", $0) }.joined()
        })
        sites.bindProcesses([scenario])
        XCTAssertEqual(sites.processes, [graph])
        scenario.sourceHashes[other.path] = "stale"
        sites.bindProcesses([scenario])
        XCTAssertEqual(sites.processes, [])
        scenario.sourceHashes[other.path] = nil
        sites.bindProcesses([scenario])
        XCTAssertEqual(sites.processes, [])
    }

    func testStorageDoesNotJoinUnrelatedClientsOrShadowedBindings() throws {
        files = ["client.ts": """
            const recent = new LRUCache()
            const report = "totals.txt"
            function inspect(recent: any) {
                const report = otherPath()
                fs.readFileSync(report)
                recent.get(10)
                // shop.exec("DELETE FROM sales.orders WHERE order_id = 10")
                shop.exec("INSERT INTO sales.orders (order_id, total) VALUES (10, 1), (11, 2)")
                other.query("SELECT total FROM sales.orders WHERE order_id = 10")
                shop.query("SELECT total FROM sales.orders WHERE total = 10")
            }
            """]
        let resources = try XCTUnwrap(build().anatomy.sites?.behavior?.resources)
        XCTAssertEqual(resources.count, 2)
        let shop = try XCTUnwrap(resources.first { $0.client == "shop" })
        XCTAssertEqual(shop.accesses.map(\.operation), ["INSERT", "SELECT"])
        XCTAssertTrue(shop.accesses.compactMap(\.key).isEmpty)
        XCTAssertEqual(resources.first { $0.client == "other" }?.accesses.first?.key, "order_id=10")
    }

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
        let input = ["lib/widgets/package.json": "{}", "lib/widgets/run.ts": "export function run() {}",
                     "lib/cli/Cargo.toml": "[package]", "lib/cli/src/main.rs": "fn main() {}",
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
        let cli = try XCTUnwrap(groups.first { $0.evidence?.manifestPaths == ["lib/cli/Cargo.toml"] })
        XCTAssertEqual(cli.moduleIds, ["mod:lib/cli", "mod:lib/cli/src"])
    }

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

    private func withRules(_ rules: OrganismBoundaryRules? = nil) throws -> OrganismSnapshotArtifact {
        let built = try build()
        var model = built.model
        model.anatomy = built.anatomy
        let snapshot = OrganismSnapshotArtifact(model: model, layout: built.layout, capturedSourcesRelativePath: nil)
        return try OrganismBoundaries.resolving(rules ?? .init(snapshotId: model.snapshotId), on: snapshot)
    }

    private func preview(
        _ edit: OrganismBoundaryRules.Edit, on snapshot: OrganismSnapshotArtifact
    ) throws -> OrganismSnapshotArtifact {
        let base = try XCTUnwrap(snapshot.model.boundaries?.document)
        let updated = try base.editing(edit, in: snapshot.model)
        let saved = try JSONDecoder().decode(OrganismBoundaryRules.self, from: JSONEncoder().encode(updated))
        let next = try OrganismBoundaries.resolving(saved, on: snapshot)
        let groups = try XCTUnwrap(next.model.anatomy?.organGroups)
        XCTAssertEqual(groups.flatMap(\.moduleIds).sorted(), snapshot.model.modules.map(\.id).sorted())
        XCTAssertEqual(groups.flatMap { $0.evidence?.fileIds ?? [] }.sorted(), snapshot.model.files.map(\.id).sorted())
        XCTAssertEqual(next.model.functions, snapshot.model.functions)
        XCTAssertEqual(next.model.moduleVessels, snapshot.model.moduleVessels)
        for group in groups {
            XCTAssertFalse(group.moduleIds.isEmpty)
            let modules = next.model.modules.filter { group.moduleIds.contains($0.id) }
            XCTAssertEqual(group.loc, modules.reduce(0) { $0 + $1.loc })
            for mod in modules {
                XCTAssertEqual(next.model.anatomy?.organs[mod.id]?.groupId, group.id)
                let placement = try XCTUnwrap(next.layout.modulePositions[mod.id])
                XCTAssertGreaterThanOrEqual(group.radius + 0.0001, placement.position.distance(to: group.center) + placement.radius)
            }
        }
        return next
    }

    func testBoundaryRulesRebuildMembershipAndRetainExactSourceIdentity() throws {
        let risk = "organ:services/risk", orders = "organ:services/orders", ledger = "mod:services/risk/ledger"
        let initial = try withRules()
        let renamed = try preview(.init(kind: .rename, source: risk, name: "Exposure"), on: initial)
        XCTAssertEqual(renamed.model.anatomy?.organGroups?.first { $0.id == risk }?.name, "Exposure")
        XCTAssertEqual(renamed.layout, initial.layout)
        XCTAssertThrowsError(try preview(.init(kind: .split, source: risk, name: "All",
                                               members: [ledger, "mod:services/risk"]), on: initial))
        XCTAssertThrowsError(try preview(.init(kind: .move, source: risk, target: orders, members: ["mod:fake"]), on: initial))
        XCTAssertThrowsError(try withRules(.init(snapshotId: "commit:other")))
        let split = try preview(.init(kind: .split, source: risk, name: "Book", members: [ledger]), on: renamed)
        let book = try XCTUnwrap(split.model.anatomy?.organGroups?.first { $0.name == "Book" })
        XCTAssertEqual(book.moduleIds, [ledger])
        XCTAssertEqual(book.projectDefined, true)
        XCTAssertEqual(book.shared, false)
        let merged = try preview(.init(kind: .merge, source: book.id, target: orders), on: split)
        XCTAssertEqual(merged.model.anatomy?.organs[ledger]?.groupId, orders)
        XCTAssertFalse(try XCTUnwrap(merged.model.anatomy?.organGroups).contains { $0.id == book.id })
        let shared = try preview(.init(kind: .share, source: orders, name: "Shared book", members: [ledger]), on: merged)
        XCTAssertEqual(shared.model.anatomy?.organGroups?.first { $0.shared == true }?.moduleIds, [ledger])
        let saved = try XCTUnwrap(shared.model.boundaries?.document)
        XCTAssertEqual(saved.rules.count, 2, "New assignments supersede just the moved members")
        let reopened = try withRules(saved)
        XCTAssertEqual(reopened.model.anatomy?.organGroups, shared.model.anatomy?.organGroups)
        let removed = try preview(.init(kind: .remove, ruleId: saved.rules[1].id), on: reopened)
        XCTAssertEqual(removed.model.anatomy?.organGroups, renamed.model.anatomy?.organGroups)
        let restored = try preview(.init(kind: .remove, ruleId: saved.rules[0].id), on: removed)
        XCTAssertEqual(restored.model.anatomy?.organGroups, initial.model.anatomy?.organGroups)
    }

    func testMoveOneCellWithoutMovingItsModuleOrSibling() throws {
        let orders = "organ:services/orders", risk = "organ:services/risk"
        let original = try withRules()
        let submit = try XCTUnwrap(original.model.functions.first { $0.name == "submit" })
        let sibling = try XCTUnwrap(original.model.functions.first { $0.name == "main" && $0.fileId == submit.fileId })
        let edit = OrganismBoundaryRules.Edit(kind: .move, source: orders, target: risk, members: [submit.id])
        let moved = try preview(edit, on: original)
        let document = try XCTUnwrap(moved.model.boundaries?.document)
        let reopened = try withRules(document)
        let groups = try XCTUnwrap(reopened.model.anatomy?.organGroups)
        XCTAssertEqual(groups.first { $0.id == risk }?.functionIds, [submit.id])
        XCTAssertEqual(groups.flatMap { $0.functionIds ?? [] }, [submit.id])
        XCTAssertEqual(reopened.model.anatomy?.organs[sibling.moduleId]?.groupId, orders)
        XCTAssertThrowsError(try document.editing(edit, in: reopened.model))
        let restored = try preview(.init(kind: .remove, ruleId: document.rules[0].id), on: reopened)
        XCTAssertEqual(restored.model.anatomy?.organGroups, original.model.anatomy?.organGroups)
        files[submit.filePath] = files[submit.filePath]?.replacingOccurrences(of: "func submit(", with: "func submitNew(")
        let missing = try withRules(document)
        XCTAssertEqual(missing.model.boundaries?.reviews.first?.reference, submit.id)
        XCTAssertEqual(missing.model.anatomy?.organGroups?.flatMap { $0.functionIds ?? [] }, [])
    }

    func testMovedCellTakesItsEntryPointWhileModuleEntriesAndTheRecordedSnapshotStay() throws {
        let orders = "organ:services/orders", risk = "organ:services/risk"
        files["services/orders/main.go"]? += "\nfunc HandleOrder(nc Publisher) {\n    submit(nc, types.Order{ID: \"2\"})\n}\n"
        files["services/orders/tool.py"] = "if __name__ == \"__main__\":\n    pass\n"
        let recorded = try withRules()
        let handler = try XCTUnwrap(recorded.model.functions.first { $0.name == "HandleOrder" })
        let sibling = try XCTUnwrap(recorded.model.functions.first { $0.name == "submit" && $0.fileId == handler.fileId })
        let points = try XCTUnwrap(recorded.model.modules.first { $0.id == handler.moduleId }).entryPoints
        let moving = try XCTUnwrap(points.first { $0.functionId == handler.id })
        let script = try XCTUnwrap(points.first { $0.functionId == nil })
        func card(_ id: String, in snapshot: OrganismSnapshotArtifact) throws -> OrganismBoundaryEvidence {
            try XCTUnwrap(snapshot.model.anatomy?.organGroups?.first { $0.id == id }?.evidence)
        }
        func owner(_ fn: OrganismFunction, in snapshot: OrganismSnapshotArtifact) -> String? {
            let groups = snapshot.model.anatomy?.organGroups ?? []
            return groups.first { $0.functionIds?.contains(fn.id) == true }?.id ?? snapshot.model.anatomy?.organs[fn.moduleId]?.groupId
        }

        let applied = try preview(.init(kind: .move, source: orders, target: risk, members: [handler.id]), on: recorded)
        let reopened = try withRules(try XCTUnwrap(applied.model.boundaries?.document))
        XCTAssertEqual(reopened.model.anatomy?.organGroups, applied.model.anatomy?.organGroups)
        for snapshot in [applied, reopened] {
            let to = try card(risk, in: snapshot), from = try card(orders, in: snapshot)
            XCTAssertTrue(to.entryPointIds.contains(moving.id))
            XCTAssertTrue(to.responsibility.contains("HandleOrder"))
            XCTAssertFalse(from.entryPointIds.contains(moving.id))
            XCTAssertFalse(from.responsibility.contains("HandleOrder"))
            XCTAssertTrue(from.entryPointIds.contains(script.id), "A module-precision entry point stays with its module")
            XCTAssertEqual(owner(handler, in: snapshot), risk)
            XCTAssertEqual(owner(sibling, in: snapshot), orders)
            let all = try XCTUnwrap(snapshot.model.anatomy?.organGroups).flatMap { $0.evidence?.entryPointIds ?? [] }
            XCTAssertEqual(all.sorted(), snapshot.model.modules.flatMap(\.entryPoints).map(\.id).sorted())
            let scoped = OrganismAnatomyLayout.applyFolderScope(model: snapshot.model, layout: snapshot.layout, folderPath: "services")
            let shown = try XCTUnwrap(scoped.model.anatomy?.organGroups)
            XCTAssertEqual(shown.first { $0.id == risk }?.evidence?.entryPointIds, to.entryPointIds)
            XCTAssertEqual(shown.first { $0.id == orders }?.evidence?.entryPointIds, from.entryPointIds)
        }

        // DEC-005: the snapshot bound to an earlier recording has no move rule, so both cells are in Orders.
        let before = try card(orders, in: recorded)
        XCTAssertTrue(before.entryPointIds.contains(moving.id))
        XCTAssertTrue(before.responsibility.contains("HandleOrder"))
        XCTAssertFalse(try card(risk, in: recorded).entryPointIds.contains(moving.id))
        XCTAssertEqual(owner(handler, in: recorded), orders)
        XCTAssertEqual(owner(sibling, in: recorded), orders)
    }

    func testMissingAndAmbiguousMemberRequireExplicitReplacement() throws {
        let risk = "organ:services/risk", orders = "organ:services/orders", ledger = "mod:services/risk/ledger"
        let moved = try preview(.init(kind: .move, source: risk, target: orders, members: [ledger]), on: withRules())
        let rules = try XCTUnwrap(moved.model.boundaries?.document)
        let text = files.removeValue(forKey: "services/risk/ledger/book.go")
        let missing = try withRules(rules)
        XCTAssertEqual(missing.model.boundaries?.reviews.first?.candidates, [])
        files["services/alpha/ledger/book.go"] = text
        files["services/beta/ledger/book.go"] = text
        files["services/risk/audit/report.go"] = "package audit\nfunc Report() {}"
        let ambiguous = try withRules(rules)
        let review = try XCTUnwrap(ambiguous.model.boundaries?.reviews.first)
        XCTAssertEqual(review.reference, ledger)
        XCTAssertEqual(review.candidates, ["mod:services/alpha/ledger", "mod:services/beta/ledger"])
        XCTAssertEqual(ambiguous.model.boundaries?.inferredHomes["mod:services/risk/audit"], "risk")
        for candidate in review.candidates {
            XCTAssertNotEqual(ambiguous.model.anatomy?.organs[candidate]?.groupId, orders)
        }
        let repaired = try preview(.init(kind: .repair, source: ledger, target: review.candidates[1],
                                         ruleId: review.ruleId), on: ambiguous)
        XCTAssertEqual(repaired.model.boundaries?.reviews.count, 0)
        XCTAssertEqual(repaired.model.anatomy?.organs[review.candidates[1]]?.groupId, orders)
        XCTAssertNotEqual(repaired.model.anatomy?.organs[review.candidates[0]]?.groupId, orders)
        let removed = try preview(.init(kind: .remove, ruleId: review.ruleId), on: repaired)
        XCTAssertEqual(removed.model.anatomy?.organGroups, try withRules().model.anatomy?.organGroups)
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
