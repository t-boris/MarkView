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
            AuditProblem(rule: rule, at: AuditProblemSite(path: path, line: line, symbol: "f\(line)"), found: AuditReading(level: level, detail: ""))
        }
        var busy = AuditChurn()
        busy.commits[AuditPeriod.twelveMonths.rawValue] = 40
        let problems = [problem(.complexFunction, "a.swift", 1, .high), problem(.swallowedError, "quiet.swift", 2, .high),
                        problem(.swallowedError, "busy.swift", 3, .high), problem(.swallowedError, "busy.swift", 4, .high),
                        problem(.swallowedError, "busy.swift", 5, .high), problem(.forcedUnwrap, "busy.swift", 6, .warning)]
        XCTAssertEqual(AuditScan.startingPoints(problems, churn: ["busy.swift": busy]).map { "\($0.path):\($0.line)" },
                       ["busy.swift:3", "busy.swift:4", "quiet.swift:2", "a.swift:1"])
    }

    /// REQ-011: a rule reads some languages only, and the run names the project's languages it does not read.
    func testARuleNamesTheLanguagesItDoesNotRead() {
        XCTAssertEqual(problems("app/A.kt", "class A {\n    fun size(b: String?): Int {\n        return b!!.length\n    }\n}\n")
            .map { "\($0.rule.rawValue) \($0.line)" }, ["forcedUnwrap 3"], "Kotlin is read by the forced-unwrap rule")
        XCTAssertEqual(problems("src/lib.rs", "fn size(b: Option<String>) -> usize {\n    b.unwrap().len()\n}\n").map(\.rule), [.forcedUnwrap])
        XCTAssertEqual(problems("src/A.java", "class A {\n    int size(String b) {\n        return b.length();\n    }\n}\n"), [],
                       "Java has no forced unwrap to read")
        let nested = """
        class A {
            int route(int a) {
                if (a > 0) {
                    for (int i = 0; i < a; i++) {
                        while (i > 1) {
                            if (i == 2) {
                                if (a == 3) { return i; }
                            }
                        }
                    }
                }
                return 0;
            }
        }
        """
        XCTAssertEqual(problems("src/A.java", nested).filter { $0.rule == .deepNesting }.map(\.value), [6], "the C family's blocks are braces")

        let texts = ["App/Store.swift": "struct Store {}\n", "app/A.kt": "class A {}\n", "api/a.py": "def a():\n    return 1\n",
                     "lib/tool.rb": "def a\nend\n", "src/lib.rs": "fn a() {}\n", "AppTests/T.go": "package t\n"]
        let measured = texts.keys.sorted().compactMap { CodeAudit.measure(path: $0, text: texts[$0] ?? "") }
        let run = AuditRun(date: Date(timeIntervalSince1970: 0), git: AuditSource.GitFacts(history: .unavailable(.notARepository)),
                           contents: AuditRun.Contents(files: measured.map(\.file), functions: [], types: []))
        let unread = run.languagesNotRead()
        XCTAssertEqual(unread[.forcedUnwrap], ["Python", "Ruby"])
        XCTAssertEqual(unread[.undocumentedPublic], ["Kotlin", "Python", "Ruby", "Rust"])
        XCTAssertEqual(unread[.swallowedError], ["Ruby", "Rust"])
        XCTAssertEqual(unread[.complexFunction], ["Ruby"])
        XCTAssertEqual(unread[.dependsOutward], ["Ruby", "Rust"])
        XCTAssertNil(unread[.largeFile], "every file has a size; a test file's language (Go) is not the production code's")
    }

    /// REQ-002 and REQ-003: the run says which files it left out, and why there is no change history.
    func testTheRunSaysWhatWasSkippedAndWhyThereIsNoHistory() {
        let run = AuditRun(date: Date(timeIntervalSince1970: 0), git: AuditSource.GitFacts(history: .unavailable(.timedOut)),
                           contents: AuditRun.Contents(files: [], functions: [], types: [], skipped: [.notSource: 3, .tooLarge: 1]))
        XCTAssertEqual(run.skippedLines, ["1 file: over 512 KB", "3 files: configuration, data and documents"])
        XCTAssertEqual(run.history.missing, "reading the git history timed out")
        XCTAssertEqual(AuditHistoryState.notARepository.missing, "no git history: the folder is not a git repository")
        XCTAssertNil(AuditHistoryState.available.missing)
    }

    func testAContinuedPythonLineIsNotABlock() {
        let text = "def save(self):\n    cursor = self.run(\n        \"INSERT INTO orders (product, quantity, total) VALUES (?, ?, ?)\",\n        (1, 2),\n    )\n    return cursor\n"
        XCTAssertEqual(problems("store.py", text).filter { $0.rule == .deepNesting }, [])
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

    func testEveryRuleSaysWhatItIsAndWhyItMatters() {
        for rule in AuditRule.allCases {
            XCTAssertFalse(rule.title.isEmpty, rule.rawValue)
            XCTAssertFalse(rule.why.isEmpty, rule.rawValue)
        }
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
        let grown = AuditProblem(rule: .complexFunction, at: AuditProblemSite(path: "a", line: 1, symbol: "f"),
                                 found: AuditReading(level: .high, value: 41, detail: ""))
        let was = AuditProblem(rule: .complexFunction, at: AuditProblemSite(path: "a", line: 9, symbol: "f"),
                               found: AuditReading(level: .high, value: 38, detail: ""))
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

    func testAPlanIsBatchesByKindOrderedByKindAndKnowsWhenABatchIsDone() {
        let swallowed = AuditProblem(rule: .swallowedError, at: AuditProblemSite(path: "App/Store.swift", line: 3, symbol: "save"),
                                     found: AuditReading(level: .high, detail: "the catch block is empty"))
        let swallowedElsewhere = AuditProblem(rule: .swallowedError, at: AuditProblemSite(path: "App/Cache.swift", line: 7, symbol: "drop"),
                                              found: AuditReading(level: .high, detail: "the catch block is empty"))
        let complex = AuditProblem(rule: .complexFunction, at: AuditProblemSite(path: "App/Router.swift", line: 1, symbol: "route"),
                                   found: AuditReading(level: .high, value: 41, detail: "complexity 41, limit 10"))
        let outward1 = AuditProblem(rule: .dependsOutward, at: AuditProblemSite(path: "Domain/A.swift", line: 2, symbol: "Domain → UI|View"),
                                    found: AuditReading(level: .high, detail: "Domain → UI: A.swift uses View"))
        let outward2 = AuditProblem(rule: .dependsOutward, at: AuditProblemSite(path: "Domain/B.swift", line: 5, symbol: "Domain → UI|Screen"),
                                    found: AuditReading(level: .high, detail: "Domain → UI: B.swift uses Screen"))
        var plan = AuditPlan()
        plan.add([complex, outward1, swallowedElsewhere, swallowed, outward2])
        XCTAssertEqual(plan.steps.map(\.rule), ["swallowedError", "dependsOutward", "complexFunction"], "one batch a kind, whatever the files")
        XCTAssertEqual(plan.steps.map(\.problemKeys.count), [2, 2, 1])
        XCTAssertEqual(plan.steps[0].title, "Error swallowed: 2 places")
        plan.add([complex, swallowed])
        XCTAssertEqual(plan.steps.map(\.problemKeys.count), [2, 2, 1], "A planned problem is not added twice")
        XCTAssertEqual(plan.open(plan.steps[0], in: [swallowed.key, complex.key]), 1)
        XCTAssertEqual(plan.open(plan.steps[0], in: [complex.key]), 0)
        let text = plan.text(project: "shop", open: [complex.key, swallowed.key])
        XCTAssertTrue(text.contains("1. Error swallowed: 2 places") && text.contains("App/Store.swift:3") && !text.contains("App/Cache.swift"),
                      "only the places still open are handed over")
        XCTAssertTrue(text.contains("2. Function too complex: 1 place") && !text.contains("Inner layer"), "a finished batch is left out")
        XCTAssertTrue(text.contains("once for the whole batch"))
        XCTAssertFalse(plan.text(project: "shop", open: [complex.key, swallowed.key], only: [plan.steps[0].id]).contains("Function too complex"))
    }

    func testAKindWithManyPlacesIsOneBatchAComponentAndAnOldPlanIsRegrouped() {
        let many = (0..<50).map { index in
            AuditProblem(rule: .forcedUnwrap, at: AuditProblemSite(path: index < 30 ? "Shop/F\(index).swift" : "Pay/F\(index).swift", line: 1, symbol: "f"),
                         found: AuditReading(level: .warning, detail: "try! stops the program on an error"))
        }
        let component: AuditPlan.ComponentOf = { path in path.hasPrefix("Shop/") ? ("shop", "Shop") : ("pay", "Payments") }
        var plan = AuditPlan()
        plan.add(Array(many.prefix(40)), component: component)
        XCTAssertEqual(plan.steps.count, 1, "forty places are one batch")
        plan.steps[0].record = "docs/features/x.md"
        plan.add(many, component: component)
        XCTAssertEqual(plan.steps.map(\.title), ["Forced unwrap, cast or try: 30 places in Shop", "Forced unwrap, cast or try: 20 places in Payments"])
        XCTAssertEqual(plan.problemKeys.count, 50)
        // A plan saved before batches: one step a file.
        var old = AuditPlan(steps: many.map { problem in
            AuditPlanStep(id: "safety|\(problem.path)", title: "Handle the forced values", group: .safety, path: problem.path,
                          problemKeys: [problem.key], lines: ["\(problem.place): forced value"], record: nil)
        })
        XCTAssertTrue(old.needsBatches)
        old.regroup(component: component)
        XCTAssertEqual(old.steps.map(\.problemKeys.count), [30, 20])
        XCTAssertFalse(old.needsBatches)
        XCTAssertEqual(old.steps.flatMap(\.lines).count, 50, "no place is lost")
        // A batch of more than forty places is handed over a line a file, not a line a place.
        var large = AuditPlan()
        large.add((0..<90).map { index in
            AuditProblem(rule: .swallowedError, at: AuditProblemSite(path: "Shop/F\(index % 3).swift", line: index + 1, symbol: "f\(index)"),
                         found: AuditReading(level: .high, detail: "the error is dropped"))
        }, component: { _ in ("shop", "Shop") })
        let text = large.text(project: "Shop", open: large.problemKeys)
        XCTAssertEqual(text.components(separatedBy: "\n").filter { $0.hasPrefix("   - ") }.count, 3)
        XCTAssertTrue(text.contains("   - Shop/F0.swift: 30 places, at lines 1, 4, 7"), text)
    }

    func testTheHistoryOfCountsAddsAPointOnlyWhenTheCountsChange() {
        let one = AuditProblem(rule: .swallowedError, at: AuditProblemSite(path: "a.swift", line: 1), found: AuditReading(level: .high, detail: "x"))
        let two = AuditProblem(rule: .complexFunction, at: AuditProblemSite(path: "a.swift", line: 2), found: AuditReading(level: .high, value: 30, detail: "y"))
        var history = AuditCountHistory()
        XCTAssertTrue(history.add([one, two], at: Date(timeIntervalSince1970: 10)))
        XCTAssertFalse(history.add([two, one], at: Date(timeIntervalSince1970: 20)))
        XCTAssertTrue(history.add([two], at: Date(timeIntervalSince1970: 30)))
        XCTAssertEqual(history.points.map(\.total), [2, 1])
        XCTAssertEqual(history.points.last?.counts, ["cleanCode": 1])
    }

    func testTheFeedKeepsWhatAChangeBroughtNewestFirst() {
        let old = AuditProblem(rule: .complexFunction, at: AuditProblemSite(path: "a.swift", line: 1, symbol: "f"),
                               found: AuditReading(level: .high, value: 38, detail: "complexity 38, limit 10"))
        let grown = AuditProblem(rule: .complexFunction, at: AuditProblemSite(path: "a.swift", line: 4, symbol: "f"),
                                 found: AuditReading(level: .high, value: 41, detail: "complexity 41, limit 10"))
        let new = AuditProblem(rule: .swallowedError, at: AuditProblemSite(path: "a.swift", line: 9, symbol: "g"),
                               found: AuditReading(level: .high, detail: "the catch block is empty"))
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
        var run = AuditRun(date: Date(timeIntervalSince1970: 0), git: AuditSource.GitFacts(history: .unavailable(.notARepository)),
                           contents: AuditRun.Contents(files: [], functions: [], types: []))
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
        // A line of the picture is answered with its places: each place against the rule names its edge.
        let check = AuditLayers.check(rules, files: measured.map(\.file), dependencies: dependencies)
        let places = AuditArchitecture.edges(of: check, components: components)
        XCTAssertEqual(Array(places.values), ["cart|Domain>cart|UI"])
        XCTAssertEqual(places.keys.first?.hasPrefix("App/Models/Cart/CartStore.swift|Domain → UI|"), true)
        // The editor of the layers counts the files of each layer as they are edited, and refuses what cannot be checked.
        var edited = rules
        edited.layers[0].paths = ["App/Models/Price"]
        let spread = AuditLayers.assignment(edited, files: measured.map(\.file))
        XCTAssertEqual(spread.counts, [1, 1])
        XCTAssertEqual(spread.unassigned, ["App/Models/Cart/CartStore.swift"])
        XCTAssertNil(edited.problem)
        edited.layers[1].name = "Domain"
        XCTAssertEqual(edited.problem?.message, "audit-rules.json names the layer Domain twice.")
        let none = AuditArchitecture.make(files: measured.map(\.file), dependencies: dependencies, rules: nil, components: components)
        XCTAssertEqual(Set(none.nodes.map(\.id)), ["cart|", "price|"])
        XCTAssertNil(none.conformance)
    }
}
