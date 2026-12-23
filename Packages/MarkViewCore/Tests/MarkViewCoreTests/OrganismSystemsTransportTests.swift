import CryptoKit
import XCTest
@testable import MarkViewCore

/// Which transport evidence connects two places: brokers, NATS, IPC, tables and clients.
extension OrganismSystemsTests {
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
        let graph = ProcessGraph(summary: .init(title: "Check", question: "What waits?", takeaway: "Both"),
            nodes: [.init(id: "a", kind: .fork, details: .init(title: "Start", explanation: "Start", input: "", output: ""), sources: [source]),
                    .init(id: "b", kind: .join, details: .init(title: "Wait", explanation: "Wait", input: "", output: ""), sources: [source])],
            edges: [.init(id: "one", ends: .init(from: "a", to: "b"), kind: .parallel, label: "First", sources: [other])])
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
}
