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
