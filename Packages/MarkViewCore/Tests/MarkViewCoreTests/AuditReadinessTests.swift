import XCTest
@testable import MarkViewCore

/// Audit: AI readiness of files and modules, REQ-001 and REQ-004: every number on a fixture with known files, the order
/// of the files, the findings made from the reasons and the report.
final class AuditReadinessTests: XCTestCase {
    /// A Swift file of exactly `bytes` bytes with a stated purpose and no repeated line.
    static func sized(_ bytes: Int, type: String) -> String {
        let head = "/// The table the importer reads its constants from.\nstruct \(type) {}\n// "
        return head + String(repeating: "x", count: bytes - head.utf8.count - 1) + "\n"
    }

    /// One function of 57 code lines: three copies of one line, two of another, the rest unlike each other.
    static let engine: String = {
        var body = (0..<50).map { "        let step\($0) = value + \($0) * weight" }
        body += Array(repeating: "        let first = compute(value, weight)", count: 3)
        body += Array(repeating: "        store.append(first + second)", count: 2)
        return "struct Engine {\n    func reconcile(_ value: Int, weight: Int) {\n" + body.joined(separator: "\n") + "\n    }\n}\n"
    }()

    static let texts: [String: String] = [
        "App/Cart/Store.swift": "import Foundation\n\n/// Keeps the cart and its totals for the checkout.\nstruct Store {\n    let engine = Engine()\n"
            + "    let price = Price()\n    func apply() {}\n}\n",
        "App/Sync/Engine.swift": engine,
        "App/Domain/Price.swift": "//  Price.swift\n//  Created by Someone on 1/1/26.\n//  Copyright 2026 Someone. All rights reserved.\n\n"
            + "struct Price {}\nstruct Config {}\n",
        "App/UI/Config.swift": "// The settings the screens are drawn with: sizes and colours.\nstruct Config {}\nextension Price {}\n",
        "App/Big/Huge.swift": sized(100_004, type: "Huge"),
        "App/Big/Half.swift": sized(50_004, type: "Half"),
        "App/Big/Edge.swift": sized(100_000, type: "Edge"),
        "web/util.js": "export function formatTotal(amount) {\n  return amount\n}\n",
        "web/util.test.js": "import { formatTotal } from './util'\ntest('formats', () => formatTotal(1))\n",
        "scripts/tool.rb": "# Deploys the site to the staging server.\nputs 1\n",
        "AppTests/StoreTests.swift": "final class StoreTests {\n    func testApply() { _ = Store() }\n}\n",
    ]

    static func measure(_ texts: [String: String], project: AuditProjectReadiness? = nil) -> AuditReadiness {
        let measured = texts.keys.sorted().compactMap { CodeAudit.measure(path: $0, text: texts[$0] ?? "") }
        let facts = Dictionary(uniqueKeysWithValues: measured.map { ($0.file.path, AuditReadiness.facts(of: $0, text: texts[$0.file.path] ?? "")) })
        let dependencies = AuditLayers.read(texts: texts, types: measured.flatMap(\.types))
        return AuditReadiness.measure(AuditReadiness.Inputs(measurements: measured, facts: facts, dependencies: dependencies), project: project)
    }

    private func file(_ path: String, in readiness: AuditReadiness, line: UInt = #line) throws -> AuditFileReadiness {
        try XCTUnwrap(readiness.files.first { $0.path == path }, "\(path) is ranked", line: line)
    }

    func testEveryNumberOfTheFixtureIsTheExpectedOne() throws {
        let readiness = Self.measure(Self.texts)

        XCTAssertEqual(Set(readiness.files.map(\.path)),
                       ["App/Cart/Store.swift", "App/Sync/Engine.swift", "App/Domain/Price.swift", "App/UI/Config.swift", "App/Big/Huge.swift",
                        "App/Big/Half.swift", "App/Big/Edge.swift", "web/util.js", "scripts/tool.rb"],
                       "test files are not ranked")

        // Tokens: bytes ÷ 4, rounded up; over 25,000 is high, over 12,500 a warning, a value equal to a limit is not over it.
        let huge = try file("App/Big/Huge.swift", in: readiness), half = try file("App/Big/Half.swift", in: readiness)
        let edge = try file("App/Big/Edge.swift", in: readiness)
        XCTAssertEqual([huge.tokens, half.tokens, edge.tokens], [25_001, 12_501, 25_000])
        XCTAssertEqual([huge.level(of: .tokens), half.level(of: .tokens), edge.level(of: .tokens)], [.high, .warning, .warning])
        XCTAssertEqual(try file("web/util.js", in: readiness).tokens, 14, "53 bytes")

        // Uses, from the reading the dependency rule uses; a language it does not resolve has no number and is named.
        let store = try file("App/Cart/Store.swift", in: readiness), price = try file("App/Domain/Price.swift", in: readiness)
        XCTAssertEqual([store.uses, store.usedBy], [2, 1], "Store uses Engine and Price; its test uses it")
        XCTAssertEqual([price.uses, price.usedBy], [0, 2], "Store and the extension in Config.swift use Price")
        XCTAssertEqual(try file("web/util.js", in: readiness).usedBy, 1)
        let ruby = try file("scripts/tool.rb", in: readiness)
        XCTAssertNil(ruby.uses)
        XCTAssertNil(ruby.longFunctions, "no function reader")
        XCTAssertEqual(readiness.notCovered, ["Ruby"])

        // Long functions and repeated lines.
        let engine = try file("App/Sync/Engine.swift", in: readiness)
        XCTAssertEqual(engine.longFunctions, 1, "reconcile is 57 lines, over 50")
        XCTAssertEqual(engine.repeatedLines, 5, "three copies of one line and two of another")
        XCTAssertEqual([store.longFunctions, store.repeatedLines], [0, 0])

        // A type declared in more than one file, with every file that declares it; an extension declares nothing.
        XCTAssertEqual(readiness.duplicates.map(\.name), ["Config"])
        XCTAssertEqual(readiness.duplicates.first?.places.map(\.text), ["App/Domain/Price.swift:6", "App/UI/Config.swift:2"])
        XCTAssertEqual(price.duplicateTypes, ["Config"])
        XCTAssertEqual(store.duplicateTypes, [])

        // Purpose: a comment on the main type or before the first declaration; a "created by" header is none.
        XCTAssertTrue(store.purposeStated, "a comment on its main type")
        XCTAssertTrue(try file("App/UI/Config.swift", in: readiness).purposeStated, "a comment at the top of the file")
        XCTAssertTrue(ruby.purposeStated)
        XCTAssertFalse(price.purposeStated, "a file name, an author and a copyright say nothing about the purpose")
        XCTAssertFalse(engine.purposeStated)
        XCTAssertEqual([store.mainType, price.mainType, try file("web/util.js", in: readiness).mainType], ["Store", "Price", ""])

        // A test file names one of its types, or one of its functions when it declares no type.
        XCTAssertTrue(store.testNamesIt, "StoreTests names Store")
        XCTAssertTrue(try file("web/util.js", in: readiness).testNamesIt, "util.test.js names formatTotal")
        XCTAssertFalse(engine.testNamesIt)
        XCTAssertFalse(price.testNamesIt)
    }

    func testFilesAreOrderedByTheNumberAndLevelOfTheirReasons() throws {
        let readiness = Self.measure(Self.texts)
        // Huge: one high reason and one warning (no test). Engine: four warnings. Then the files with three, two and one.
        XCTAssertEqual(readiness.files.prefix(2).map(\.path), ["App/Big/Huge.swift", "App/Sync/Engine.swift"])
        let counts = readiness.files.map { [$0.reasonCount(at: .high), $0.reasonCount(at: .warning)] }
        XCTAssertEqual(counts, counts.sorted { ($0[0], $0[1]) > ($1[0], $1[1]) }, "worst first")
        XCTAssertEqual(readiness.files.last?.path, "App/Cart/Store.swift", "no reason at all")
        XCTAssertFalse(try file("App/Cart/Store.swift", in: readiness).hasReason)

        let engine = try file("App/Sync/Engine.swift", in: readiness)
        XCTAssertEqual(engine.reasons(functionLength: 50).map(\.kind), [.longFunctions, .purpose, .test])
        XCTAssertEqual(engine.reasons(functionLength: 50).map(\.level), [.warning, .warning, .warning])
        XCTAssertEqual(try file("App/Big/Huge.swift", in: readiness).reasons(functionLength: 50).map(\.kind), [.tokens, .test],
                       "the high reason comes first")

        let totals = readiness.totals()
        XCTAssertEqual([totals.files, totals.hard, totals.tooLarge, totals.large, totals.noPurpose, totals.noTest, totals.duplicateNames],
                       [9, 1, 1, 2, 3, 7, 1])
        let sync = readiness.totals { $0.hasPrefix("App/Sync/") }
        XCTAssertEqual([sync.files, sync.hard, sync.noPurpose, sync.noTest, sync.duplicateNames], [1, 0, 1, 1, 0], "the numbers of one module")
        XCTAssertEqual(readiness.totals { $0.hasPrefix("App/UI/") }.duplicateNames, 1)
    }

    func testTheLengthThresholdIsTheOneOfTheRun() {
        let measured = Self.texts.keys.sorted().compactMap { CodeAudit.measure(path: $0, text: Self.texts[$0] ?? "") }
        let facts = Dictionary(uniqueKeysWithValues: measured.map { ($0.file.path, AuditReadiness.facts(of: $0, text: Self.texts[$0.file.path] ?? "")) })
        let readiness = AuditReadiness.measure(AuditReadiness.Inputs(measurements: measured, facts: facts, dependencies: AuditDependencies(),
                                                                     functionLength: 60))
        XCTAssertEqual(readiness.files.first { $0.path == "App/Sync/Engine.swift" }?.longFunctions, 0, "57 lines are not over 60")
        XCTAssertEqual(readiness.functionLength, 60)
    }

    func testACheckMeasuresReadinessAndKeepsItForFilesThatDidNotChange() async throws {
        var state = AuditCheckState()
        await AuditCheck.update(&state, texts: Self.texts, settings: AuditRuleSettings())
        var run = AuditRun(date: Date(timeIntervalSince1970: 1_800_000_000), git: AuditSource.GitFacts(history: .unavailable(.notARepository)),
                           contents: AuditRun.Contents(files: [], functions: [], types: []))
        let project = AuditInstructions.check([], looked: ["CLAUDE.md"], sourcePaths: [])
        run.readiness = AuditReadiness(project: project)
        AuditCheck.apply(state, to: &run, rulesFile: nil, settings: AuditRuleSettings())
        XCTAssertEqual(run.readiness, Self.measure(Self.texts, project: project), "the run holds what the fixture measures, and the project's checks stay")

        // A watched change: the purpose is stated and a test names the type now.
        var changed = Self.texts
        changed["App/Sync/Engine.swift"] = "/// Brings the local cart in line with the server's.\n" + Self.engine
        changed["AppTests/EngineTests.swift"] = "func testReconcile() { Engine().reconcile(1, weight: 2) }\n"
        let differ = await AuditCheck.update(&state, texts: changed, settings: AuditRuleSettings())
        XCTAssertEqual(differ, ["App/Sync/Engine.swift", "AppTests/EngineTests.swift"])
        AuditCheck.apply(state, to: &run, rulesFile: nil, settings: AuditRuleSettings())
        let engine = try XCTUnwrap(run.readiness?.files.first { $0.path == "App/Sync/Engine.swift" })
        XCTAssertTrue(engine.purposeStated)
        XCTAssertTrue(engine.testNamesIt)
        XCTAssertEqual(run.readiness?.project, project)

        // The person's own limit of the long-function rule is the threshold.
        var settings = AuditRuleSettings()
        settings.set(.longFunction, warning: 60, high: 120)
        await AuditCheck.update(&state, texts: changed, settings: settings)
        AuditCheck.apply(state, to: &run, rulesFile: nil, settings: settings)
        XCTAssertEqual(run.readiness?.files.first { $0.path == "App/Sync/Engine.swift" }?.longFunctions, 0)
    }

    func testARunSavedBeforeTheFeatureLoadsWithoutReadiness() throws {
        var run = AuditRun(date: Date(timeIntervalSince1970: 1_800_000_000), git: AuditSource.GitFacts(history: .unavailable(.notARepository)),
                           contents: AuditRun.Contents(files: [], functions: [], types: []))
        run.readiness = Self.measure(Self.texts)
        let encoded = try JSONEncoder().encode(run)
        XCTAssertEqual(try JSONDecoder().decode(AuditRun.self, from: encoded), run, "a saved run is read back as it was")

        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object["readiness"] = nil
        let old = try JSONDecoder().decode(AuditRun.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(old.readiness)
    }

    // MARK: Findings (REQ-004)

    func testAFileBecomesAFindingWithItsReasonsNumbersAndAMeasurableAcceptance() throws {
        let readiness = Self.measure(Self.texts)
        let huge = try file("App/Big/Huge.swift", in: readiness)
        let finding = try XCTUnwrap(AuditFindings.finding(for: huge, functionLength: readiness.functionLength))
        XCTAssertTrue(finding.measured)
        XCTAssertEqual(finding.evidence.map(\.path), ["App/Big/Huge.swift"])
        XCTAssertEqual(finding.title, "App/Big/Huge.swift is hard for an assistant: \(25_001.formatted()) tokens, no test names it")
        XCTAssertEqual(finding.recommendation, "Split the file along its types or extensions, each part under \(12_500.formatted()) tokens. Add a test that names Huge.")
        XCTAssertEqual(finding.acceptance, "tokens of App/Big/Huge.swift and of every file split from it ≤ \(12_500.formatted()) (now \(25_001.formatted())); "
                       + "test names App/Big/Huge.swift = yes")
        XCTAssertEqual(finding.severity, .high)
        XCTAssertEqual(finding.decision, .undecided)

        let price = try XCTUnwrap(AuditFindings.finding(for: try file("App/Domain/Price.swift", in: readiness), functionLength: 50))
        XCTAssertEqual(price.severity, .medium)
        XCTAssertEqual(price.recommendation, "State the purpose at the top of the file: two lines on what Price is for. Add a test that names Price. "
                       + "Rename or merge the duplicate type Config.")
        XCTAssertNil(AuditFindings.finding(for: try file("App/Cart/Store.swift", in: readiness), functionLength: 50), "a file with no reason")

        let duplicate = AuditFindings.finding(for: try XCTUnwrap(readiness.duplicates.first))
        XCTAssertEqual(duplicate.acceptance, "files that declare Config = 1 (now 2)")
        XCTAssertEqual(duplicate.evidence.map(\.text), ["App/Domain/Price.swift:6", "App/UI/Config.swift:2"])
    }

    func testAFindingIsGoneWhenTheNextRunNoLongerMeasuresItsReason() throws {
        func run(_ texts: [String: String], project: AuditProjectReadiness?) -> AuditRun {
            var run = AuditRun(date: Date(timeIntervalSince1970: 1_800_000_000), git: AuditSource.GitFacts(history: .unavailable(.notARepository)),
                               contents: AuditRun.Contents(files: [], functions: [], types: []))
            run.readiness = Self.measure(texts, project: project)
            return run
        }
        let none = AuditInstructions.check([], looked: ["CLAUDE.md"], sourcePaths: ["App/a.swift"])
        let first = run(Self.texts, project: none)
        let readiness = try XCTUnwrap(first.readiness)
        var file = AuditFindingsFile()
        let engine = file.add(try XCTUnwrap(AuditFindings.finding(for: try self.file("App/Sync/Engine.swift", in: readiness), functionLength: 50)))
        let config = file.add(AuditFindings.finding(for: try XCTUnwrap(readiness.duplicates.first)))
        let instructions = file.add(try XCTUnwrap(AuditFindings.finding(for: .instructions, in: none)))
        let build = file.add(try XCTUnwrap(AuditFindings.finding(for: .build, in: none)))
        XCTAssertEqual(file.findings.map(\.label), ["F-001", "F-002", "F-003", "F-004"])

        file.refreshMeasured(run: first)
        XCTAssertEqual(file.findings.filter(\.gone).count, 0, "everything is still measured")

        // Engine gets a purpose, a test and short functions; Config is declared once; the instructions file names a build command.
        var fixed = Self.texts
        fixed["App/Sync/Engine.swift"] = "/// Brings the local cart in line with the server's.\nstruct Engine {\n    func reconcile() {}\n}\n"
        fixed["AppTests/EngineTests.swift"] = "func testReconcile() { Engine().reconcile() }\n"
        fixed["App/UI/Config.swift"] = "// The settings the screens are drawn with: sizes and colours.\nstruct Layout {}\n"
        let written = AuditInstructions.check([AuditInstructions.File(name: "CLAUDE.md", text: "Build with `swift build`.\n")],
                                              looked: ["CLAUDE.md"], sourcePaths: ["App/a.swift"])
        file.refreshMeasured(run: run(fixed, project: written))
        XCTAssertEqual(Set(file.findings.filter(\.gone).map(\.key)), [engine, config, instructions, build])

        // A run from before the feature, and a watched change that did not look at the project, judge nothing.
        file.refreshMeasured(run: first)
        XCTAssertEqual(file.findings.filter(\.gone).count, 0)
        var old = first
        old.readiness = nil
        file.refreshMeasured(run: run(fixed, project: nil))
        XCTAssertEqual(Set(file.findings.filter(\.gone).map(\.key)), [engine, config], "the project's findings wait for a run that looked")
        file.refreshMeasured(run: first)
        file.refreshMeasured(run: old)
        XCTAssertEqual(file.findings.filter(\.gone).count, 0, "an old run does not say a readiness finding is gone")
    }

    // MARK: The report (REQ-004)

    func testTheReportHasTheCardsTheChecksAndTheHardestFiles() throws {
        var run = AuditRun(date: Date(timeIntervalSince1970: 1_800_000_000), git: AuditSource.GitFacts(history: .unavailable(.notARepository)),
                           contents: AuditRun.Contents(files: [], functions: [], types: []))
        var project = AuditInstructions.check([AuditInstructions.File(name: "AGENTS.md", text: "Source is in `App/`.\n\n```\nswift build\n```\n")],
                                              looked: ["CLAUDE.md", "AGENTS.md"], sourcePaths: ["App/a.swift"])
        project.generated = [AuditProjectReadiness.Folder(folder: "web/vendor", count: 31)]
        run.readiness = Self.measure(Self.texts, project: project)
        let report = AuditReport.markdown(project: "storefront", run: run, from: .init(findings: AuditFindingsFile(), period: .twelveMonths, settings: AuditRuleSettings()))
        let part = try XCTUnwrap(report.components(separatedBy: "## AI readiness").last?.components(separatedBy: "\n## ").first)
        for line in ["| Hard for an assistant: at least one reason past its high limit | 1 |",
                     "| Too large to read in one go (over \(25_000.formatted()) tokens) | 1 |",
                     "| No stated purpose | 3 |", "| No test names them | 7 |", "| Type names declared more than once | 1 |",
                     "- Instructions file for assistants: found, `AGENTS.md`",
                     "- It names the folders of the project: found (`AGENTS.md:1`). names 1 of 1 top-level folders that hold source",
                     "- It names a command to build: found (`AGENTS.md:4`). swift build",
                     "- It names a command to test: not found. an assistant has to guess how to check its work",
                     "- Generated, minified or vendored files an assistant can open: 31: web/vendor (31). Tracked by git and excluded by no ignore file of an assistant.",
                     "### The 8 hardest files",
                     "| `App/Big/Huge.swift` | \(25_001.formatted()) | 0 | 0 | 0 | yes | no | **high** \(25_001.formatted()) tokens: 1.0 times what an assistant "
                         + "reads in one go; it works on this file in pieces; No test names it: an assistant cannot check its change |",
                     "- `Config`: `App/Domain/Price.swift:6`, `App/UI/Config.swift:2`",
                     "- Not covered, uses not resolved: Ruby."] {
            XCTAssertTrue(part.contains(line), "the AI readiness part has: \(line)\n\(part)")
        }
        XCTAssertFalse(part.contains("App/Cart/Store.swift"), "a file with no reason is not among the hardest")

        // More than twenty files with a reason: the twenty hardest are listed.
        var many = Self.texts
        for index in 0..<30 { many["App/More/File\(index).swift"] = "struct More\(index) {}\n" }
        run.readiness = Self.measure(many)
        let long = AuditReport.markdown(project: "storefront", run: run, from: .init(findings: AuditFindingsFile(), period: .twelveMonths, settings: AuditRuleSettings()))
        XCTAssertTrue(long.contains("### The 20 hardest files"))
        XCTAssertEqual(long.components(separatedBy: "\n").filter { $0.hasPrefix("| `App/") || $0.hasPrefix("| `web/") || $0.hasPrefix("| `scripts/") }.count, 20)

        run.readiness = nil
        XCTAssertTrue(AuditReport.markdown(project: "storefront", run: run, from: .init(findings: AuditFindingsFile(), period: .twelveMonths, settings: AuditRuleSettings()))
            .contains("this run is from before AI readiness was measured"))
    }
}
