import XCTest
@testable import MarkViewCore

final class LivingMapTests: XCTestCase {
    func testBricksBelongToClassesModulesSystemsAndPrograms() throws {
        let texts = [
            "x/App.swift": "@main\nstruct Desk {\n    let store: Store\n    var body: some View {\n        draw()\n    }\n    func draw() {}\n}",
            "y/Store.swift": "final class Store {\n    var path = \"\"\n    func save() {\n        AtomicFile.write()\n    }\n}",
            "z/tool.py": "def helper():\n    pass",
            "t/StoreTests.swift": "func testIt() {}",
        ]
        let index = SourceCodeIndex.analyze(texts: texts)
        var map = LivingMap.make(index) { !$0.hasPrefix("t/") }
        map.classify(index) { texts[$0] ?? "" }
        XCTAssertEqual(map.files, ["x/App.swift", "y/Store.swift", "z/tool.py"])
        XCTAssertEqual(map.systems.map(\.name), ["Around Store", "Unresolved"])
        XCTAssertEqual(map.systems[1].modules, ["Files nothing refers to"])
        let desk = try XCTUnwrap(map.units.first { $0.name == "Desk" })
        XCTAssertTrue(desk.isClass)
        XCTAssertEqual(desk.holds.map { map.units[$0].name }, ["Store"])
        XCTAssertEqual(map.bricks.map { $0.name + ":\($0.kind)" }.sorted(), ["body:0", "draw:2", "helper:6", "save:3"])
        XCTAssertEqual(map.units.first { $0.name == "tool" }?.isClass, false)
        // A function serves every system its own code shows, with the word that says so.
        let save = try XCTUnwrap(map.bricks.first { $0.name == "save" })
        XCTAssertEqual(save.systems, 1 << 2)
        XCTAssertEqual(save.signs, ["AtomicFile"])
        XCTAssertEqual(map.programs, ["x/App.swift", "Shared by several programs", "No entry point leads here"])
        XCTAssertEqual(map.runs, [0, 0, 2])
    }

    /// BUG-187: every service of a Go repository calls its type `Service`. The methods a package writes in other
    /// files belong to the type of that package, so the map shows one part for each, not one for every file.
    func testATypeOfAGoPackageIsOnePartHoweverManyFilesHoldItsMethods() throws {
        var texts: [String: String] = [:]
        for service in ["risk", "orders"] {
            texts["services/\(service)/service.go"] = "package \(service)\n\ntype Service struct {\n\tname string\n}\n\nfunc (s *Service) Start() {\n\ts.check()\n\ts.report()\n}\n"
            texts["services/\(service)/checks.go"] = "package \(service)\n\nfunc (s *Service) check() {\n\tprintln(s.name)\n}\n"
            texts["services/\(service)/report.go"] = "package \(service)\n\nfunc (s *Service) report() {\n\tprintln(s.name)\n}\n\nfunc total() int {\n\treturn 1\n}\n"
        }
        let index = SourceCodeIndex.analyze(texts: texts)
        let map = LivingMap.make(index) { _ in true }
        let services = map.units.indices.filter { map.units[$0].name == "Service" }
        XCTAssertEqual(services.map { map.files[map.units[$0].file] }.sorted(), ["services/orders/service.go", "services/risk/service.go"])
        for unit in services {
            let folder = (map.files[map.units[unit].file] as NSString).deletingLastPathComponent
            let own = map.bricks.filter { $0.unit == unit }
            XCTAssertEqual(own.map(\.name).sorted(), ["Start", "check", "report"], folder)
            XCTAssertEqual(Set(own.map { (map.files[$0.file] as NSString).deletingLastPathComponent }), [folder], "nothing of the other service")
        }
        // The free function of a file stays the part of that file.
        XCTAssertEqual(map.units.filter { $0.name == "report" && !$0.isClass }.count, 2)
    }

    /// BUG-187: a module of 50 classes was one picture of 50 bodies (203 in the reported project). The classes that
    /// call each other stand together in a group; what calls nothing there is one last group.
    func testAModuleOfMoreClassesThanAPictureShowsIsDividedByItsOwnCalls() throws {
        // Three circles of 15 classes, each calling the next three of its circle, written across three files, and
        // five classes nothing calls.
        var files = ["shop/a.swift": "", "shop/b.swift": "", "shop/c.swift": ""]
        for number in 0..<45 {
            let file = "shop/" + ["a", "b", "c"][number / 15] + ".swift"
            let calls = [3, 6, 9].map { (number + $0) % 45 }.map { "        T\($0).run\($0)()\n" }.joined()
            files[file, default: ""] += "enum T\(number) {\n    static func run\(number)() {\n\(calls)    }\n}\n"
        }
        for number in 0..<5 { files["shop/a.swift", default: ""] += "enum Lone\(number) {\n    static func alone\(number)() {}\n}\n" }
        var system = SystemMap()
        system.applications = [.init(name: "shop", kind: "service", tech: "Swift", summary: "", folders: ["shop"], declarations: [], evidence: nil)]
        let index = SourceCodeIndex.analyze(texts: files)
        var map = LivingMap.make(index, system: system) { _ in true }
        XCTAssertEqual(map.systems.map(\.name), ["shop"])
        XCTAssertEqual(map.systems[0].modules.count, 1, "the three files call each other: one part of the application")
        XCTAssertEqual(map.units.count, 50)

        func members(_ section: Int) -> [String] { map.units.filter { $0.section == section }.map(\.name) }
        XCTAssertEqual(map.sections.count, 4, "\(map.sections.map(\.name))")
        for number in 0..<3 {
            let names = members(number)
            XCTAssertEqual(names.count, 15)
            XCTAssertEqual(Set(names.map { (Int($0.dropFirst()) ?? -1) % 3 }).count, 1, "one ring in one group: \(names)")
            XCTAssertTrue(map.sections[number].name.hasPrefix("Around T"), map.sections[number].name)
            XCTAssertNil(map.sections[number].parent)
        }
        XCTAssertEqual(Set(map.sections.map(\.name) + map.systems[0].modules).count, 5, "every group has a name of its own, none the name of its module")
        XCTAssertEqual(map.sections[3].name, "Not linked inside this part")
        XCTAssertEqual(members(3).sorted(), (0..<5).map { "Lone\($0)" })
        // Nothing is left outside the groups, and no picture holds more than its capacity.
        XCTAssertTrue(map.units.allSatisfy { $0.section != nil })
        XCTAssertLessThanOrEqual(max(map.sections.count, (0..<4).map { members($0).count }.max() ?? 0), LivingMap.levelCapacity)

        // A class the person moves into a module of its own leaves its group; the groups are found again.
        LivingGroups(rules: [.init(kind: .move, file: "shop/a.swift", unit: "T0", system: "shop", module: "Own")]).apply(to: &map)
        XCTAssertNil(map.units.first { $0.name == "T0" }?.section)
        XCTAssertEqual(map.units.filter { $0.section != nil }.count, 49)

        // A module that one picture shows is not divided.
        let small = Dictionary(uniqueKeysWithValues: files.map { ($0.key, $0.value.components(separatedBy: "enum T2 ").first ?? "") })
        XCTAssertTrue(LivingMap.make(SourceCodeIndex.analyze(texts: small), system: system) { _ in true }.sections.isEmpty)
    }

    /// BUG-187: a reference to a type was counted as a link to the first class of the file that declares it.
    func testAReferenceToATypeLeadsToThatTypeNotToTheFirstOfItsFile() {
        let texts = [
            "a.swift": "enum First {\n    static func one() {}\n}\nenum Second {\n    static let limit = 3\n    static func two() {}\n}\n",
            "b.swift": "struct Helper {\n    func help() {}\n}\nstruct User {\n    let held: Second\n    func use() -> Int {\n        Second.two()\n        return Second.limit\n    }\n    func make() -> Second? {\n        nil\n    }\n}\n",
        ]
        let map = LivingMap.make(SourceCodeIndex.analyze(texts: texts)) { _ in true }
        // The property `held` is no function, yet it is User that holds a Second, not Helper, the first of the file.
        XCTAssertEqual(map.links.map { map.units[$0.from].name + " -> " + map.units[$0.to].name + " x\($0.count)" }, ["User -> Second x5"])
    }

    func testASystemRunsThroughFilesAndATestMarksWhatItCalls() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let texts = [
            "a.swift": "func tick() {\n    Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in AppLog.info(\"t\") }\n}\n",
            "b.swift": "enum Clock {\n    static func later() {\n        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { tick() }\n    }\n}\n",
            "c.swift": "import XCTest\nfinal class T: XCTestCase {\n    func testLater() {\n        Clock.later()\n    }\n}\n",
        ]
        let index = try SourceCodeIndex.snapshot(root: root, texts: texts, scope: "xray")
        var map = LivingMap.make(index) { $0 != "c.swift" }
        map.classify(index) { texts[$0] ?? "" }
        let tick = try XCTUnwrap(map.bricks.first { $0.name == "tick" })
        let later = try XCTUnwrap(map.bricks.first { $0.name == "later" })
        XCTAssertNotEqual(tick.systems & 1 << 9, 0)
        XCTAssertNotEqual(later.systems & 1 << 9, 0)
        XCTAssertNotEqual(tick.systems & 1 << 14, 0)
        XCTAssertNotEqual(later.systems & 1 << SourceEffects.testedSystem, 0)
        XCTAssertEqual(tick.systems & 1 << SourceEffects.testedSystem, 0)
        XCTAssertEqual(later.signs.last, "c.swift")
    }

    func testSearchReachesWhoCallsAndWhatIsCalledAndCallbacks() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let texts = [
            "a.py": "def start():\n    run(on_fill)\n\ndef on_fill():\n    connect_ibkr()\n\ndef run(callback):\n    callback()\n\ndef connect_ibkr():\n    socket()\n\ndef socket():\n    pass\n\ndef unrelated():\n    pass\n",
        ]
        let map = LivingMap.make(try SourceCodeIndex.snapshot(root: root, texts: texts, scope: "xray")) { _ in true }
        let search = LivingSearch.find(LivingSearch.terms("IBKR"), in: map) { texts[$0]?.components(separatedBy: "\n") ?? [] }
        let hops = Dictionary(uniqueKeysWithValues: search.hits.map { (map.bricks[$0.brick].name, $0.hop) })
        XCTAssertEqual(hops["connect_ibkr"], 0)
        XCTAssertEqual(hops["on_fill"], 0)
        XCTAssertEqual(hops["socket"], 1)
        XCTAssertEqual(hops["start"], 1, "handing a function over connects the two")
        XCTAssertNil(hops["unrelated"])
    }

    func testSearchMatchesWordsAndWeighsWhereTheyStand() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let texts = [
            "app.py": "def checkRisk():\n    pass\n\ndef orders():\n    limit = RISK_LIMIT\n\ndef stars():\n    asterisk = 1\n\ndef stop():\n    kill_switch()\n",
            "risk_engine.py": "def size():\n    pass\n",
        ]
        let map = LivingMap.make(try SourceCodeIndex.snapshot(root: root, texts: texts, scope: "xray")) { _ in true }
        let lines = { (path: String) in texts[path]?.components(separatedBy: "\n") ?? [] }
        let search = LivingSearch.find(LivingSearch.terms("risk"), in: map, lines: lines)
        let weights = Dictionary(uniqueKeysWithValues: search.hits.map { (map.bricks[$0.brick].name, $0.weight) })
        XCTAssertEqual(weights["checkRisk"], 1)
        XCTAssertEqual(weights["size"], 0.6, "the file alone says less than a name")
        XCTAssertEqual(weights["orders"], 0.4)
        XCTAssertNil(weights["stars"], "asterisk is not about risk")
        let joined = LivingSearch.find(LivingSearch.terms("killSwitch"), in: map, lines: lines)
        XCTAssertEqual(joined.hits.filter { $0.weight > 0 }.map { map.bricks[$0.brick].name }, ["stop"])

        let parts = search.parts(of: map)
        XCTAssertEqual(parts.map(\.matched).max(), 3)
        XCTAssertEqual(parts.first?.examples.first?.hasSuffix(".checkRisk"), true, "\(parts)")
        XCTAssertTrue(parts.allSatisfy { $0.mass <= Double($0.functions) && $0.matched <= $0.functions })
    }

    func testAWordBeginsAtCapitalsSeparatorsAndDigits() {
        func found(_ term: String, _ text: String) -> Bool {
            LivingSearch.terms(term).contains { LivingSearch.mentions($0, in: text) }
        }
        XCTAssertTrue(found("server", "HTTPServer"))
        XCTAssertTrue(found("risk", "preRiskCheck"))
        XCTAssertTrue(found("risk", "risky"), "a word that only begins so is about it too")
        XCTAssertTrue(found("2fa", "enable2FA"))
        XCTAssertFalse(found("risk", "brisk"))
        XCTAssertTrue(found("риск", "// Проверка Риска"))
    }

    func testFunctionsOfTwoProgramsAreWiredByTheRouteTheyName() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let texts = [
            "client.js": "function loadOrders() {\n    return fetch('/api/orders');\n}\n",
            "server.py": "def orders():\n    return requests.get('/api/orders')\n",
        ]
        let index = try SourceCodeIndex.snapshot(root: root, texts: texts, scope: "xray")
        var map = LivingMap.make(index) { _ in true }
        map.classify(index) { texts[$0] ?? "" }
        let wire = try XCTUnwrap(map.wires.first { $0.name == "/api/orders" })
        XCTAssertEqual(Set([map.bricks[wire.from].name, map.bricks[wire.to].name]), ["loadOrders", "orders"])
        XCTAssertEqual(LivingMap.carriers[wire.channel], .httpRpc)
    }

    func testEventsHooksAndRoutesWireWhoSendsToWhoWaits() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let texts = [
            "page.js": "function place() {\n    bus.emit('order.placed');\n    fetch(`/api/orders/${id}`);\n}\n",
            "bill.js": "function bill() {\n    bus.on('order.placed', charge);\n}\n",
            "server.js": "function serve() {\n    app.get('/api/orders/:key', list);\n}\n",
            "row.js": "function wire() {\n    row.onPick = choose;\n}\n",
            "list.js": "function press() {\n    this.onPick(1);\n}\n",
        ]
        let index = try SourceCodeIndex.snapshot(root: root, texts: texts, scope: "xray")
        var map = LivingMap.make(index) { _ in true }
        map.classify(index) { texts[$0] ?? "" }
        let wired = Set(map.wires.map { "\(map.bricks[$0.from].name)>\(map.bricks[$0.to].name) \($0.name ?? "")" })
        XCTAssertTrue(wired.contains("place>bill order.placed"), "\(wired)")
        XCTAssertTrue(wired.contains("place>serve /api/orders/*"), "\(wired)")
        XCTAssertTrue(wired.contains("press>wire onPick"), "\(wired)")
    }

    func testAStatementOfSQLAndAGuardAreSeenInTheLinesThatHoldThem() {
        let found = LivingResources.read(["rows = db.run(\"SELECT id FROM orders\")", "userCache[id] = rows", "checkPermission(user)", "// password", "answer = client.messages.create(prompt)"])
        XCTAssertEqual(found.map(\.resource), [LivingResources.database, LivingResources.security])
        XCTAssertEqual(found.map(\.sign), ["SELECT id FROM orders", "checkPermission"])
        XCTAssertEqual(found.map(\.line), [0, 2])
        XCTAssertTrue(LivingResources.read(["let total = price + tax"]).isEmpty)
    }

    func testAModelCallShowsItsSettingsAndItsPrompts() {
        let code = ["let reviewPrompt = \"\"\"", "    Review the order and say what is wrong.", "    \"\"\"",
                    "answer = client.messages.create(model: \"claude-x\", max_tokens: 400, system: reviewPrompt)"]
        XCTAssertEqual(LivingAI.prompts(code), [.init(name: "reviewPrompt", text: "Review the order and say what is wrong.")])
        XCTAssertEqual(LivingAI.settings(code), ["model: \"claude-x\"", "max_tokens: 400"])
    }

    private func names(_ lines: [String], _ channel: Int, sends: Bool) -> [String] {
        LivingSignals.read(lines).filter { $0.channel == channel && $0.sends == sends }.map(\.name).sorted()
    }

    func testSignalsSkipDeclarationsModifiersFilesAndPlainSwitches() {
        XCTAssertEqual(names(["router.post('/api/orders', save)", "requests.post(\"https://host.example/api\")"], LivingSignals.events, sends: true), [])
        XCTAssertEqual(names(["private func onPick(_ id: Int) {", "function onSave(event) {", "  onLoadRows(rows) {",
                              "view.onAppear { }", ".onChange(of: value) { }"], LivingSignals.hooks, sends: true), [])
        XCTAssertEqual(names(["if ready { onPick(1) }", "    onSave();"], LivingSignals.hooks, sends: true), ["onPick", "onSave"])
        XCTAssertEqual(names(["let git = URL(fileURLWithPath: \"/usr/bin/git\")", "log(\"got\", \"/var/tmp/x\")"], LivingSignals.http, sends: true), [])
        XCTAssertEqual(names(["const rows = await api.get('/api/orders')"], LivingSignals.http, sends: false), [])
    }

    func testSignalsSeeRequestsAndRoutesOfOtherLanguages() {
        XCTAssertEqual(names(["r = requests.get(f\"{BASE}/api/orders\")", "http.NewRequest(\"POST\", \"/api/pay\", body)",
                              "await fetch(`${API}/api/users/${id}`)"], LivingSignals.http, sends: true), ["/api/orders", "/api/pay", "/api/users/*"])
        XCTAssertEqual(names(["@bp.route('/api/orders')", "@api.get(\"/api/pay\")", "api.get('/api/users/:id', show)"],
                             LivingSignals.http, sends: false), ["/api/orders", "/api/pay", "/api/users/*"])
    }

    func testWritingAFileIsSeenAndReadingOneIsNot() {
        for line in ["try AtomicFile.write(data, to: url)", "try text.write(to: url, atomically: true, encoding: .utf8)",
                     "await fs.promises.writeFile(target, body)", "await writeFile(join(dir, name), body);", "fs.mkdirSync(out)",
                     "err := os.WriteFile(path, data, 0o600)", "with open(path, 'w') as out:", "Path(target).write_text(body)"] {
            XCTAssertEqual(LivingResources.read([line]).map(\.resource), [LivingResources.files], line)
        }
        for line in ["let text = try String(contentsOf: url)", "const body = await fs.promises.readFile(path)", "data, err := os.ReadFile(path)",
                     "with open(path) as source:", "if FileManager.default.fileExists(atPath: path) {", "const { writeFile } = require(\"fs\")"] {
            XCTAssertTrue(LivingResources.read([line]).isEmpty, line)
        }
    }

    func testAPythonProgramIsMappedWiredAndSearched() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let texts = [
            "api/server.py": "class Orders:\n    def listing(self):\n        cursor.execute(\"SELECT id FROM orders\")\n        bus.publish('orders.read')\n\n\n@app.get('/api/orders')\ndef orders_route():\n    return Orders().listing()\n",
            "worker/audit.py": "def watch():\n    bus.subscribe('orders.read', record)\n\ndef record(event):\n    pass\n\ndef load():\n    return requests.get('/api/orders')\n\ndef kind(name):\n    match name:\n        case 'darwin':\n            return 1\n",
        ]
        let index = try SourceCodeIndex.snapshot(root: root, texts: texts, scope: "xray")
        var map = LivingMap.make(index) { _ in true }
        map.classify(index) { texts[$0] ?? "" }
        XCTAssertTrue(map.units.contains { $0.name == "Orders" && $0.isClass })
        let wired = Set(map.wires.map { "\(map.bricks[$0.from].name)>\(map.bricks[$0.to].name) \($0.name ?? "")" })
        XCTAssertTrue(wired.contains("listing>watch orders.read"), "\(wired)")
        XCTAssertTrue(wired.contains("load>orders_route /api/orders"), "\(wired)")
        let listing = try XCTUnwrap(map.bricks.first { $0.name == "listing" })
        XCTAssertNotEqual(listing.touches & 1 << LivingResources.database, 0)
        XCTAssertFalse(try XCTUnwrap(map.bricks.first { $0.name == "kind" }).signals.contains { $0.name == "darwin" })
        let search = LivingSearch.find(LivingSearch.terms("orders.read"), in: map) { texts[$0]?.components(separatedBy: "\n") ?? [] }
        let mentioned = search.hits.filter { $0.hop == 0 }.map { map.bricks[$0.brick].name }.sorted()
        XCTAssertEqual(mentioned, ["listing", "watch"])
    }

    func testOnlyWhatReallyRunsIsACommand() {
        let texts = [
            "scripts/seed.sql": "CREATE TABLE a.b (id int);",
            "scripts/helper.ts": "export function helper() {}",
            "scripts/gen.ts": "export function gen() {}",
            "scripts/up.sh": "up() {\n  true\n}",
            "package.json": "{\"scripts\": {\"gen\": \"tsx scripts/gen.ts\"}}",
        ]
        let index = SourceCodeIndex.analyze(texts: texts.filter { $0.key != "package.json" })
        var map = LivingMap.make(index) { _ in true }
        map.classify(index) { texts[$0] ?? "" }
        XCTAssertEqual(map.commands.map { map.files[$0] }.sorted(), ["scripts/gen.ts", "scripts/up.sh"])
    }

    func testEveryTableIsABlockAndAnUnusedOneIsUnresolved() {
        let texts = [
            "db/a.sql": "CREATE TABLE chat.message (id int);",
            "db/b.sql": "CREATE TABLE legacy.thing (id int);",
            "api/send.ts": "export function send() { db.query(`SELECT 1 FROM chat.message`) }",
        ]
        let map = LivingMap.make(SourceCodeIndex.analyze(texts: texts)) { _ in true }
        XCTAssertEqual(map.bricks.map(\.name).sorted(), ["chat.message", "legacy.thing", "send"])
        let unresolved = map.systems.firstIndex { $0.name == "Unresolved" }
        XCTAssertEqual(unresolved.map { map.systems[$0].modules }, ["Database schema no code uses"])
    }
}
