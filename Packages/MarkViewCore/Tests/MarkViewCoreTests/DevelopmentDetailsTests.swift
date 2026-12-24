import XCTest
@testable import MarkViewCore

/// The drill-down of the Development view: functions that differ, the last successful analysis that is kept while a
/// newer one fails or lags, and the Organism's diff of the session.
final class DevelopmentDetailsTests: XCTestCase {
    private func function(_ name: String, loc: Int = 3, complexity: Int = 1, body: String? = nil) -> DevelopmentFunctionMeasure {
        DevelopmentFunctionMeasure(name: name, loc: loc, complexity: complexity, body: body ?? name)
    }

    private func measure(loc: Int, complexity: Int? = 1, functions: [DevelopmentFunctionMeasure]? = []) -> DevelopmentFileMeasure {
        DevelopmentFileMeasure(language: "swift", loc: loc, complexity: complexity, functions: functions)
    }

    // MARK: Functions

    func testFunctionsAreAddedModifiedOrRemovedAndUnchangedOnesAreNotListed() {
        let before = [function("keep"), function("edit", loc: 4, complexity: 2, body: "old"), function("drop", loc: 7, complexity: 3)]
        let after = [function("keep"), function("edit", loc: 9, complexity: 5, body: "new"), function("fresh", loc: 2)]
        let changes = DevelopmentDetails.functionChanges(before: before, after: after)
        XCTAssertEqual(changes.map(\.name), ["edit", "fresh", "drop"])
        XCTAssertEqual(changes[0], DevelopmentFunctionChange(
            name: "edit", status: .modified, locBefore: 4, locAfter: 9, complexityBefore: 2, complexityAfter: 5))
        XCTAssertEqual(changes[1].status, .added)
        XCTAssertNil(changes[1].locBefore, "an added function has no size before")
        XCTAssertNil(changes[1].complexityBefore)
        XCTAssertEqual(changes[2].status, .removed)
        XCTAssertEqual(changes[2].locBefore, 7)
        XCTAssertNil(changes[2].locAfter)
    }

    func testFunctionsOfTheSameNameArePairedInOrder() {
        let before = [function("init", body: "a"), function("init", body: "b")]
        let after = [function("init", body: "a"), function("init", body: "c"), function("init", body: "d")]
        let changes = DevelopmentDetails.functionChanges(before: before, after: after)
        XCTAssertEqual(changes.map(\.status), [.modified, .added])
    }

    func testHalfWrittenBracesAreNotAnalysable() {
        XCTAssertTrue(DevelopmentDetails.hasBalancedBraces("func a() { if x { y() } }"))
        XCTAssertFalse(DevelopmentDetails.hasBalancedBraces("func a() { if x { y() }"))
        XCTAssertFalse(DevelopmentDetails.hasBalancedBraces("} func a() {"))
        XCTAssertTrue(DevelopmentDetails.hasBalancedBraces("let s = \"{\" // }\nfunc a() { /* { */ }"))
        XCTAssertTrue(DevelopmentDetails.hasBalancedBraces("no braces at all"))
    }

    // MARK: Ledger

    func testAFileNotAnalysedYetHasItsStatusOnly() {
        let ledger = DevelopmentAnalysisLedger()
        let change = DevelopmentFileChange(path: "a.swift", status: .modified, fingerprint: "one")
        let detail = ledger.detail(for: change, lastChange: nil, active: true)
        XCTAssertFalse(detail.analysed)
        XCTAssertTrue(detail.behind)
        XCTAssertEqual(detail.status, .modified)
        XCTAssertNil(detail.locAfter, "no size is shown in place of an analysis, not even zero")
        XCTAssertNil(detail.complexityAfter)
        XCTAssertNil(detail.functions)
        XCTAssertEqual(ledger.pending([change]), [change])
    }

    func testAnAnalysedFileShowsSizesComplexityAndFunctionsBeforeAndAfter() {
        var ledger = DevelopmentAnalysisLedger()
        let change = DevelopmentFileChange(path: "a.swift", status: .modified, fingerprint: "one")
        ledger.record(DevelopmentFileAnalysis(
            fingerprint: "one",
            before: measure(loc: 10, complexity: 3, functions: [function("run", body: "old")]),
            after: measure(loc: 14, complexity: 5, functions: [function("run", loc: 6, complexity: 4, body: "new")])), for: "a.swift")
        let detail = ledger.detail(for: change, lastChange: Date(timeIntervalSince1970: 50), active: false)
        XCTAssertTrue(detail.analysed)
        XCTAssertFalse(detail.behind)
        XCTAssertEqual(detail.locBefore, 10)
        XCTAssertEqual(detail.locAfter, 14)
        XCTAssertEqual(detail.complexityBefore, 3)
        XCTAssertEqual(detail.complexityAfter, 5)
        XCTAssertEqual(detail.functions?.map(\.name), ["run"])
        XCTAssertEqual(detail.lastChange, 50)
        XCTAssertTrue(ledger.pending([change]).isEmpty)
    }

    func testANewerContentKeepsTheLastSuccessfulAnalysisAndSaysItIsBehind() {
        var ledger = DevelopmentAnalysisLedger()
        ledger.record(DevelopmentFileAnalysis(fingerprint: "one", before: measure(loc: 10), after: measure(loc: 14)), for: "a.swift")
        let newer = DevelopmentFileChange(path: "a.swift", status: .modified, fingerprint: "two")
        let detail = ledger.detail(for: newer, lastChange: nil, active: true)
        XCTAssertTrue(detail.analysed)
        XCTAssertTrue(detail.behind)
        XCTAssertEqual(detail.locAfter, 14, "the last successful analysis stays on show")
        XCTAssertTrue(ledger.isBehind(newer))
        XCTAssertEqual(ledger.pending([newer]), [newer])
    }

    func testAnAddedFileHasNoBeforeAndARemovedOneNoAfter() {
        var ledger = DevelopmentAnalysisLedger()
        ledger.record(DevelopmentFileAnalysis(
            fingerprint: "one", before: nil, after: measure(loc: 5, functions: [function("fresh")])), for: "new.swift")
        ledger.record(DevelopmentFileAnalysis(
            fingerprint: "", before: measure(loc: 8, functions: [function("gone")]), after: nil), for: "old.swift")
        let added = ledger.detail(
            for: DevelopmentFileChange(path: "new.swift", status: .added, fingerprint: "one"), lastChange: nil, active: false)
        XCTAssertNil(added.locBefore)
        XCTAssertEqual(added.locAfter, 5)
        XCTAssertEqual(added.functions?.map(\.status), [.added])
        let removed = ledger.detail(
            for: DevelopmentFileChange(path: "old.swift", status: .removed, fingerprint: ""), lastChange: nil, active: false)
        XCTAssertEqual(removed.locBefore, 8)
        XCTAssertNil(removed.locAfter)
        XCTAssertEqual(removed.functions?.map(\.status), [.removed])
    }

    func testALanguageWithoutComplexityOrFunctionsSaysSoInsteadOfZero() {
        var ledger = DevelopmentAnalysisLedger()
        let css = DevelopmentFileMeasure(language: "css", loc: 20, complexity: nil, functions: nil)
        ledger.record(DevelopmentFileAnalysis(fingerprint: "one", before: css, after: css), for: "site.css")
        let detail = ledger.detail(
            for: DevelopmentFileChange(path: "site.css", status: .modified, fingerprint: "one"), lastChange: nil, active: false)
        XCTAssertEqual(detail.complexitySupported, false)
        XCTAssertNil(detail.complexityAfter)
        XCTAssertEqual(detail.functionsSupported, false)
        XCTAssertNil(detail.functions)
        XCTAssertEqual(detail.locAfter, 20)
    }

    func testFilesThatMatchTheBaselineAgainAreForgotten() {
        var ledger = DevelopmentAnalysisLedger()
        ledger.record(DevelopmentFileAnalysis(fingerprint: "one", before: measure(loc: 1), after: measure(loc: 2)), for: "a.swift")
        ledger.keep(only: [])
        let again = DevelopmentFileChange(path: "a.swift", status: .modified, fingerprint: "one")
        XCTAssertFalse(ledger.detail(for: again, lastChange: nil, active: false).analysed)
    }

    // MARK: Organism

    func testTheOrganismDiffOfASessionNamesChangedAddedAndRemovedFiles() {
        let baseline = [
            "Sources/App/Main.swift": "import Foundation\nfunc main() {\n    run()\n}\n",
            "Sources/App/Old.swift": "func old() {\n    print(1)\n}\n",
            "Sources/Net/Client.swift": "func fetch() {\n    print(2)\n}\n"
        ]
        var current = baseline
        current["Sources/App/Main.swift"] = "import Foundation\nfunc main() {\n    run()\n    stop()\n}\nfunc stop() {\n}\n"
        current["Sources/App/Old.swift"] = nil
        current["Sources/App/New.swift"] = "func fresh() {\n}\n"
        let base = DevelopmentOrganismDiff.side(files: baseline, label: "Session baseline", includeTestsAndDocs: false)
        let now = DevelopmentOrganismDiff.side(files: current, label: "Working tree", includeTestsAndDocs: false)
        let diff = DevelopmentOrganismDiff.diff(baseline: base, current: now, includeTestsAndDocs: false)
        XCTAssertEqual(diff.baseLabel, "Session baseline")
        let files = diff.files
        func status(_ path: String) -> OrganismDiffStatus? { files.first { $0.filePath == path }?.status }
        XCTAssertEqual(status("Sources/App/Main.swift"), .modified)
        XCTAssertEqual(status("Sources/App/Old.swift"), .removed)
        XCTAssertEqual(status("Sources/App/New.swift"), .added)
        XCTAssertNil(status("Sources/Net/Client.swift"), "an unchanged file is not listed")
    }

    func testTheOrganismDiffOfAnUnchangedSessionIsEmpty() {
        let files = ["Sources/App/Main.swift": "func main() {\n}\n"]
        let side = DevelopmentOrganismDiff.side(files: files, label: "Session baseline", includeTestsAndDocs: false)
        let diff = DevelopmentOrganismDiff.diff(baseline: side, current: side, includeTestsAndDocs: false)
        XCTAssertTrue(diff.modules.allSatisfy { $0.status == .unchanged })
    }
}
