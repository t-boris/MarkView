import XCTest
@testable import MarkViewCore

final class AuditProblemsTests: XCTestCase {
    private func problems(_ path: String, _ text: String, settings: AuditRuleSettings = AuditRuleSettings()) -> [AuditProblem] {
        guard let measurement = CodeAudit.measure(path: path, text: text) else { return [] }
        return AuditScan.file(AuditScan.FileInput(measurement: measurement, text: text), settings: settings)
    }

    func testSwiftSafetyRulesNameTheLineAndTheFunction() {
        let text = """
        struct Store {
            func save() {
                do { try write() } catch { }
                // try! in a comment is not code
                let text = "as! in a string"
                let value = try! read()
                _ = try? remove()
                let name = items.first!
                if a != b { print(text, value, name) }
            }
        }
        """
        let found = problems("App/Store.swift", text)
        let swallowed = found.filter { $0.rule == .swallowedError }
        XCTAssertEqual(swallowed.map(\.line), [3, 7])
        XCTAssertEqual(swallowed.map(\.level), [.high, .warning])
        XCTAssertEqual(swallowed.first?.symbol, "Store.save")
        XCTAssertEqual(swallowed.first?.snippet, "do { try write() } catch { }")
        XCTAssertEqual(found.filter { $0.rule == .forcedUnwrap }.map(\.line), [6, 8])
    }

    func testOtherLanguagesAndTestsAreNotCheckedForSafety() {
        XCTAssertEqual(problems("api/a.py", "def load():\n    try:\n        read()\n    except Exception:\n        pass\n").map(\.rule), [.swallowedError])
        XCTAssertEqual(problems("web/a.ts", "function load() {\n  try { read() } catch (e) {}\n  fetch(u).catch(() => {})\n}\n").map(\.line), [2, 3])
        XCTAssertEqual(problems("Tests/StoreTests.swift", "func testIt() {\n    let x = try! read()\n}\n"), [])
        XCTAssertEqual(problems("App/Job.swift", "func run() async {\n    do { try await work() } catch is CancellationError {\n        // Stopped.\n    } catch {}\n}\n")
            .map { "\($0.rule.rawValue) \($0.line)" }, ["swallowedError 4"], "stopping quietly on a cancellation is not a lost failure")
    }

    func testStartingPointsAreSeriousSafetyFirstAndInTheFilesThatChangeMost() {
        func problem(_ rule: AuditRule, _ path: String, _ line: Int, _ level: AuditLevel) -> AuditProblem {
            AuditProblem(rule: rule, path: path, line: line, symbol: "f\(line)", level: level, detail: "")
        }
        var busy = AuditChurn()
        busy.commits[AuditPeriod.twelveMonths.rawValue] = 40
        let problems = [problem(.complexFunction, "a.swift", 1, .high), problem(.swallowedError, "quiet.swift", 2, .high),
                        problem(.swallowedError, "busy.swift", 3, .high), problem(.swallowedError, "busy.swift", 4, .high),
                        problem(.swallowedError, "busy.swift", 5, .high), problem(.forcedUnwrap, "busy.swift", 6, .warning)]
        XCTAssertEqual(AuditScan.startingPoints(problems, churn: ["busy.swift": busy]).map { "\($0.path):\($0.line)" },
                       ["busy.swift:3", "busy.swift:4", "quiet.swift:2", "a.swift:1"])
    }

    func testNestingLimitsAndSwitchedOffRules() {
        let text = """
        func route(_ a: Int) {
            if a > 0 {
                for i in 0..<a {
                    while i > 1 {
                        if i == 2 {
                            if a == 3 { print(i) }
                        }
                    }
                }
            }
        }
        """
        let nested = problems("App/Route.swift", text).filter { $0.rule == .deepNesting }
        XCTAssertEqual(nested.map(\.value), [6])
        XCTAssertEqual(nested.first?.level, .warning)
        var settings = AuditRuleSettings()
        settings.set(.deepNesting, warning: 6, high: 8)
        XCTAssertEqual(problems("App/Route.swift", text, settings: settings).filter { $0.rule == .deepNesting }, [])
        settings.set(.deepNesting, warning: 4, high: 6)
        XCTAssertEqual(settings, AuditRuleSettings(), "The default limits leave no entry")
        settings.set(.deepNesting, on: false)
        XCTAssertEqual(problems("App/Route.swift", text, settings: settings).filter { $0.rule == .deepNesting }, [])
    }

    func testPublicDeclarationsNeedAComment() {
        let text = """
        /// Reads the store.
        public struct Reader {
            public init() {}
            /// Loads one item.
            @discardableResult
            public func load() -> Int { 1 }
            public static func all() -> [Int] { [] }
            func hidden() {}
        }
        public enum Kind { case a }
        """
        XCTAssertEqual(problems("Sources/Core/Reader.swift", text).filter { $0.rule == .undocumentedPublic }.map(\.symbol), ["init", "all", "Kind"])
    }

    func testRepeatedBlocksAreReportedOncePerPair() {
        let block = (1...25).map { "    let value\($0) = compute(\($0))" }.joined(separator: "\n")
        let texts = [
            "App/A.swift": "import Foundation\nfunc a() {\n\(block)\n}\n",
            "App/B.swift": "import Foundation\n\nfunc b() {\n    // same work\n\(block)\n    done()\n}\n",
            "App/C.swift": "func c() {\n    let other = 1\n}\n",
        ]
        let blocks = AuditScan.repeatedBlocks(texts, minimum: 20)
        XCTAssertEqual(blocks, [AuditScan.RepeatedBlock(path: "App/A.swift", line: 3, otherPath: "App/B.swift", otherLine: 5, lines: 25)])
        XCTAssertEqual(AuditScan.repeatedBlocks(texts, minimum: 30), [])
    }

    func testAChangeTellsNewWorseAndFixedByKeyNotByLine() {
        let before = problems("App/S.swift", "func a() {\n    do { try x() } catch { }\n}\n")
        let moved = problems("App/S.swift", "\n\n// moved down\nfunc a() {\n    do { try x() } catch { }\n}\n")
        XCTAssertTrue(AuditProblemChange.between(before, moved).isEmpty)
        let fixed = AuditProblemChange.between(before, problems("App/S.swift", "func a() {\n    do { try x() } catch { log(error) }\n}\n"))
        XCTAssertEqual(fixed.fixed.map(\.rule), [.swallowedError])
        let grown = AuditProblem(rule: .complexFunction, path: "a", line: 1, symbol: "f", level: .high, value: 41, detail: "")
        let was = AuditProblem(rule: .complexFunction, path: "a", line: 9, symbol: "f", level: .high, value: 38, detail: "")
        XCTAssertEqual(AuditProblemChange.between([was], [grown]).worse.map(\.after.value), [41])
    }

    func testComponentsJoinTheLayersOfOneFeatureAndOwnTheirFiles() {
        var texts: [String: String] = [:]
        for feature in ["Cart", "Catalog", "Checkout"] {
            for index in 1...3 {
                texts["App/Models/\(feature)/\(feature)Store\(index).swift"] = "struct \(feature)Store\(index) {\n    func load() -> Int { \(index) }\n}\n"
                texts["App/Views/\(feature)/\(feature)View\(index).swift"] = "struct \(feature)View\(index) {\n    func body() -> Int { \(index) }\n}\n"
            }
        }
        let components = AuditComponents.infer(texts: texts)
        XCTAssertEqual(components.map(\.name), ["Cart", "Catalog", "Checkout"])
        XCTAssertEqual(components.first?.folders, ["App/Models/Cart", "App/Views/Cart"])
        let index = AuditComponents.Index(components)
        XCTAssertEqual(index.name(of: index.component(of: "App/Views/Cart/CartView1.swift")), "Cart")
        XCTAssertEqual(index.name(of: index.component(of: "App/Models/Checkout/Deep/New.swift")), "Checkout")
        XCTAssertNil(index.component(of: "README.swift"))
    }

    func testAPlanGroupsByFileOrdersByKindAndKnowsWhenAStepIsDone() {
        let swallowed = AuditProblem(rule: .swallowedError, path: "App/Store.swift", line: 3, symbol: "save", level: .high, detail: "the catch block is empty")
        let forced = AuditProblem(rule: .forcedUnwrap, path: "App/Store.swift", line: 9, symbol: "load", level: .warning, detail: "try! stops the program on an error")
        let complex = AuditProblem(rule: .complexFunction, path: "App/Router.swift", line: 1, symbol: "route", level: .high, value: 41, detail: "complexity 41, limit 10")
        let outward1 = AuditProblem(rule: .dependsOutward, path: "Domain/A.swift", line: 2, symbol: "Domain → UI|View", level: .high, detail: "Domain → UI: A.swift uses View")
        let outward2 = AuditProblem(rule: .dependsOutward, path: "Domain/B.swift", line: 5, symbol: "Domain → UI|Screen", level: .high, detail: "Domain → UI: B.swift uses Screen")
        var plan = AuditPlan()
        plan.add([complex, outward1, forced, swallowed, outward2])
        XCTAssertEqual(plan.steps.map(\.group), [.safety, .architecture, .cleanCode])
        XCTAssertEqual(plan.steps.map(\.problemKeys.count), [2, 2, 1])
        XCTAssertEqual(plan.steps[1].title, "Remove the dependency Domain → UI (2 places)")
        plan.add([complex, swallowed])
        XCTAssertEqual(plan.steps.map(\.problemKeys.count), [2, 2, 1], "A planned problem is not added twice")
        XCTAssertEqual(plan.open(plan.steps[0], in: [forced, complex]), 1)
        XCTAssertEqual(plan.open(plan.steps[0], in: [complex]), 0)
        XCTAssertTrue(plan.text(project: "shop", problems: [complex]).contains("1. Simplify Router.swift") == false)
        XCTAssertTrue(plan.text(project: "shop", problems: [complex]).contains("3. Simplify Router.swift (1 problem)"))
    }

    func testTheFeedKeepsWhatAChangeBroughtNewestFirst() {
        let old = AuditProblem(rule: .complexFunction, path: "a.swift", line: 1, symbol: "f", level: .high, value: 38, detail: "complexity 38, limit 10")
        let grown = AuditProblem(rule: .complexFunction, path: "a.swift", line: 4, symbol: "f", level: .high, value: 41, detail: "complexity 41, limit 10")
        let new = AuditProblem(rule: .swallowedError, path: "a.swift", line: 9, symbol: "g", level: .high, detail: "the catch block is empty")
        var feed = AuditFeed()
        let first = Date(timeIntervalSince1970: 1_000)
        feed.add(AuditProblemChange.between([old], [grown, new]), at: first)
        XCTAssertEqual(feed.events.map(\.title), ["New: Error swallowed in g", "f grew from complexity 38 to 41"])
        feed.add(AuditProblemChange.between([grown, new], [grown]), at: first.addingTimeInterval(60))
        XCTAssertEqual(feed.events.first?.title, "Fixed: Error swallowed in g")
        XCTAssertEqual(feed.counts(since: first).appeared, 1)
        XCTAssertEqual(feed.counts(since: first).fixed, 1)
        XCTAssertEqual(feed.counts(since: first.addingTimeInterval(30)).appeared, 0)
    }

    func testACheckMeasuresOnlyWhatChangedAndGivesTheSameProblemsAsAFreshOne() async {
        var texts = [
            "App/Store.swift": "struct Store {\n    func save() {\n        do { try write() } catch { }\n    }\n}\n",
            "App/Other.swift": "struct Other {\n    func load() -> Int { 1 }\n}\n",
        ]
        var state = AuditCheckState()
        let settings = AuditRuleSettings()
        let first = await AuditCheck.update(&state, texts: texts, settings: settings)
        XCTAssertEqual(first, ["App/Store.swift", "App/Other.swift"])
        var run = AuditRun(date: Date(timeIntervalSince1970: 0), commit: nil, uncommittedFiles: 0, history: .unavailable(.notARepository),
                           files: [], functions: [], types: [], skipped: [:])
        AuditCheck.apply(state, to: &run, rulesFile: nil, settings: settings)
        XCTAssertEqual(run.problems?.map(\.rule), [.swallowedError])
        XCTAssertEqual(run.files.map(\.path), ["App/Other.swift", "App/Store.swift"])

        texts["App/Store.swift"] = "struct Store {\n    func save() throws {\n        try write()\n    }\n}\n"
        texts["App/New.swift"] = "func make() {\n    let x = try! build()\n}\n"
        texts["App/Other.swift"] = nil
        let second = await AuditCheck.update(&state, texts: texts, settings: settings)
        XCTAssertEqual(second, ["App/Store.swift", "App/New.swift", "App/Other.swift"])
        let before = run.problems ?? []
        AuditCheck.apply(state, to: &run, rulesFile: nil, settings: settings)
        let change = AuditProblemChange.between(before, run.problems ?? [])
        XCTAssertEqual(change.fixed.map(\.rule), [.swallowedError])
        XCTAssertEqual(change.appeared.map(\.rule), [.forcedUnwrap])
        XCTAssertEqual(run.files.map(\.path), ["App/New.swift", "App/Store.swift"])

        var fresh = AuditCheckState()
        await AuditCheck.update(&fresh, texts: texts, settings: settings)
        var freshRun = run
        AuditCheck.apply(fresh, to: &freshRun, rulesFile: nil, settings: settings)
        XCTAssertEqual(freshRun.problems, run.problems)
        let untouched = await AuditCheck.update(&state, texts: texts, settings: settings)
        XCTAssertEqual(untouched, [])
    }

    func testArchitecturePutsAComponentInEachOfItsLayersAndCountsWhatBreaksTheRule() throws {
        let texts = [
            "App/Models/Cart/CartStore.swift": "struct CartStore {\n    let view = CartView()\n    func total() -> Int { 1 }\n}\n",
            "App/Views/Cart/CartView.swift": "struct CartView {\n    let store = CartStore()\n    let price = PriceRule()\n}\n",
            "App/Models/Price/PriceRule.swift": "struct PriceRule {\n    func apply() -> Int { 2 }\n}\n",
        ]
        let measured = texts.keys.sorted().compactMap { CodeAudit.measure(path: $0, text: texts[$0] ?? "") }
        let rules = try XCTUnwrap(try? AuditRules.parse(Data(#"{"layers":[{"name":"Domain","paths":["App/Models"]},{"name":"UI","paths":["App/Views"]}]}"#.utf8)).get())
        let components = AuditComponents.Index([AuditComponent(id: "cart", name: "Cart", folders: ["App/Models/Cart", "App/Views/Cart"]),
                                                AuditComponent(id: "price", name: "Price", folders: ["App/Models/Price"])])
        let dependencies = AuditLayers.read(texts: texts, types: measured.flatMap(\.types))
        let architecture = AuditArchitecture.make(files: measured.map(\.file), dependencies: dependencies, rules: rules, components: components)
        XCTAssertEqual(architecture.layers, ["Domain", "UI"])
        XCTAssertEqual(Set(architecture.nodes.map(\.id)), ["cart|Domain", "cart|UI", "price|Domain"])
        XCTAssertEqual(architecture.edges.first, AuditArchitecture.Edge(from: "cart|Domain", to: "cart|UI", count: 1, forbidden: 1))
        XCTAssertEqual(architecture.dependencies, 3)
        XCTAssertEqual(architecture.forbidden, 1)
        XCTAssertEqual(architecture.conformance, 66)
        let none = AuditArchitecture.make(files: measured.map(\.file), dependencies: dependencies, rules: nil, components: components)
        XCTAssertEqual(Set(none.nodes.map(\.id)), ["cart|", "price|"])
        XCTAssertNil(none.conformance)
    }

    /// Not a check: prints what the rules find in this repository, to judge their noise. Run with AUDIT_TRIAL=<repo root>.
    func testTrialOnARealProject() async throws {
        guard let root = ProcessInfo.processInfo.environment["AUDIT_TRIAL"] else { throw XCTSkip("no AUDIT_TRIAL") }
        let started = Date()
        let files = await AuditSource.readFiles(root: URL(fileURLWithPath: root))
        let measured = await AuditSource.measure(files.texts)
        let read = Date()
        var all: [AuditProblem] = []
        for measurement in measured { all += AuditScan.file(AuditScan.FileInput(measurement: measurement, text: files.texts[measurement.file.path] ?? "")) }
        let scanned = Date()
        let production = Set(measured.filter { !$0.file.isTest && $0.file.hasFunctionReader }.map(\.file.path))
        let blocks = AuditScan.repeatedBlocks(files.texts.filter { production.contains($0.key) }, minimum: 20)
        print("TRIAL files \(measured.count) read+measure \(read.timeIntervalSince(started)) scan \(scanned.timeIntervalSince(read)) dup \(Date().timeIntervalSince(scanned)) blocks \(blocks.count)")
        for rule in AuditRule.allCases {
            let of = all.filter { $0.rule == rule }
            print("TRIAL", rule.rawValue, of.count, "high", of.filter { $0.level == .high }.count)
            for problem in of.prefix(4) { print("TRIAL    ", problem.place, "|", problem.title, "|", problem.snippet.prefix(70)) }
        }
        for block in blocks.sorted(by: { $0.lines > $1.lines }).prefix(6) { print("TRIAL dup", block.lines, block.path, block.line, block.otherPath, block.otherLine) }
    }
}
