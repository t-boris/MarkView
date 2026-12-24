import XCTest
@testable import MarkViewCore

/// Project Audit, REQ-010 (pull request scope): a change read from a diff, both sides measured, and what the change
/// introduced told apart from what was there.
final class AuditChangeTests: XCTestCase {
    /// A Swift function with `branches` `if` statements: complexity `branches + 1`, length `branches * 3 + 2`.
    private func function(_ name: String, branches: Int, parameters: String = "") -> String {
        var lines = ["func \(name)(\(parameters)) {"]
        for index in 0..<branches {
            lines += ["    if value == \(index) {", "        total += \(index)", "    }"]
        }
        return (lines + ["}"]).joined(separator: "\n")
    }

    func testDiffIsReadPerFileWithTheLinesOfTheNewSide() {
        let diff = """
            diff --git a/App/Cart.swift b/App/Cart.swift
            index 1111111..2222222 100644
            --- a/App/Cart.swift
            +++ b/App/Cart.swift
            @@ -3 +3,2 @@ struct Cart {
            -    let old = 1
            +    let new = 1
            +    let more = 2
            @@ -20,2 +20,0 @@ struct Cart {
            --- not a header: a removed line that starts with two dashes
            -    let gone = 3
            diff --git a/App/New File.swift b/App/New File.swift
            new file mode 100644
            --- /dev/null
            +++ b/App/New File.swift\t
            @@ -0,0 +1,3 @@
            +struct New {
            ++++ not a header either
            +}
            diff --git a/App/Old.swift b/App/Old.swift
            deleted file mode 100644
            --- a/App/Old.swift
            +++ /dev/null
            @@ -1,2 +0,0 @@
            -struct Old {
            -}
            """
        let files = AuditChange.parse(diff: diff)
        XCTAssertEqual(files.map(\.path), ["App/Cart.swift", "App/New File.swift", "App/Old.swift"])
        XCTAssertEqual(files.map(\.status), [.modified, .added, .deleted])
        XCTAssertEqual(files[0].ranges, [3...4, 20...20], "a place where lines were only removed is the line before it")
        XCTAssertEqual([files[0].added, files[0].removed], [2, 3])
        XCTAssertEqual(files[1].ranges, [1...3])
        XCTAssertEqual([files[2].added, files[2].removed], [0, 2])
    }

    func testAFunctionTheChangeTookPastAThresholdIsIntroducedAndOneThatWasOverIsPreExisting() throws {
        // `grew` goes from complexity 9 to 12; `wasBad` stays at 13 with one line changed; `calm` is not touched;
        // `fixed` goes from 13 to 3; `fresh` is new and over the threshold.
        let before = [function("grew", branches: 8), function("wasBad", branches: 12), function("calm", branches: 12),
                      function("fixed", branches: 12)].joined(separator: "\n\n")
        let after = [function("grew", branches: 11), function("wasBad", branches: 12).replacingOccurrences(of: "total += 0", with: "total += 100"),
                     function("calm", branches: 12), function("fixed", branches: 2), function("fresh", branches: 11)].joined(separator: "\n\n")
        let afterLines = after.split(separator: "\n", omittingEmptySubsequences: false)
        func line(of text: String) throws -> Int { try XCTUnwrap(afterLines.firstIndex { $0.contains(text) }) + 1 }
        let ranges = [try line(of: "func grew")...(try line(of: "func grew") + 20),
                      try line(of: "total += 100")...(try line(of: "total += 100")),
                      try line(of: "func fixed")...(try line(of: "func fixed") + 3),
                      try line(of: "func fresh")...afterLines.count]
        let file = AuditChange.DiffFile(path: "App/Engine.swift", status: .modified, ranges: ranges, added: 40, removed: 30)
        let result = AuditChange.compare([AuditChange.Input(file: file, before: before, after: after)])

        let byName = Dictionary(uniqueKeysWithValues: result.functions.map { ($0.name, $0) })
        XCTAssertEqual(Set(byName.keys), ["grew", "wasBad", "fixed", "fresh"], "a function the change did not touch is not part of it")
        XCTAssertEqual(byName["grew"]?.origin, .introduced)
        XCTAssertEqual([byName["grew"]?.before?.complexity, byName["grew"]?.after?.complexity], [9, 12])
        XCTAssertEqual(byName["wasBad"]?.origin, .preExisting)
        XCTAssertEqual(byName["fixed"]?.origin, .improved)
        XCTAssertEqual(byName["fresh"]?.origin, .introduced)
        XCTAssertNil(byName["fresh"]?.before)
        XCTAssertEqual(result.files.first?.origin, .unchanged)
        XCTAssertEqual(result.after.first?.functions.count, 5)
    }

    func testAFileThatCrossesTheSizeThresholdAndAFunctionRemovedWhileOverOne() {
        let small = String(repeating: "let a = 1\n", count: 400)
        let large = String(repeating: "let a = 1\n", count: 600)
        let grown = AuditChange.DiffFile(path: "App/Table.swift", status: .modified, ranges: [401...600], added: 200, removed: 0)
        let removed = AuditChange.DiffFile(path: "App/Old.swift", status: .deleted, ranges: [], added: 0, removed: 40)
        let added = AuditChange.DiffFile(path: "App/New.swift", status: .added, ranges: [1...5], added: 5, removed: 0)
        let notSource = AuditChange.DiffFile(path: "README.md", status: .modified, ranges: [1...1], added: 1, removed: 1)
        let result = AuditChange.compare([
            AuditChange.Input(file: grown, before: small, after: large),
            AuditChange.Input(file: removed, before: function("legacy", branches: 12), after: nil),
            AuditChange.Input(file: added, before: nil, after: function("tidy", branches: 1)),
            AuditChange.Input(file: notSource, before: "a", after: "b"),
        ])
        let files = Dictionary(uniqueKeysWithValues: result.files.map { ($0.path, $0) })
        XCTAssertEqual(Set(files.keys), ["App/Table.swift", "App/Old.swift", "App/New.swift"], "a file that is not source is not listed")
        XCTAssertEqual(files["App/Table.swift"]?.origin, .introduced)
        XCTAssertEqual([files["App/Table.swift"]?.before?.lines, files["App/Table.swift"]?.after?.lines], [400, 600])
        XCTAssertNil(files["App/Old.swift"]?.after)
        XCTAssertEqual(result.functions.map(\.name).sorted(), ["legacy", "tidy"])
        XCTAssertEqual(result.functions.first { $0.name == "legacy" }?.origin, .improved)
        XCTAssertEqual(result.functions.first { $0.name == "tidy" }?.origin, .unchanged)
        XCTAssertEqual(result.after.map(\.file.path), ["App/New.swift", "App/Table.swift"], "the measured side after the change has no deleted file")
    }

    func testTheListingNumbersEveryLineAndMarksTheChangedOnes() {
        let text = (1...60).map { "line \($0)" }.joined(separator: "\n")
        let listing = AuditChange.listing(path: "App/A.swift", text: text, ranges: [10...11, 14...14, 50...50], context: 2)
        let lines = listing.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.first, "=== App/A.swift (60 lines)")
        XCTAssertTrue(lines.contains("+   10  line 10"))
        XCTAssertTrue(lines.contains("    12  line 12"))
        XCTAssertTrue(lines.contains("+   14  line 14"))
        XCTAssertTrue(lines.contains("    16  line 16"))
        XCTAssertFalse(lines.contains { $0.hasSuffix("line 17") }, "lines outside the context are left out")
        XCTAssertTrue(lines.contains("+   50  line 50"))
        XCTAssertEqual(lines.filter { $0 == "     ..." }.count, 2, "the two parts are separated")
    }

    func testAFindingOfAChangeIsPreExistingUnlessTheReviewerSaysIntroducedAndItsEvidenceTouchesTheChange() {
        let file = AuditFile(path: "App/A.swift", language: "Swift", lines: 100, isTest: false, functionTotals: .init(count: 1, complexity: 3))
        let work = AuditFunction(path: "App/A.swift", name: "work", line: 5, measures: .init(length: 90, complexity: 3, parameters: 0))
        let run = AuditRun(date: Date(timeIntervalSince1970: 0), git: AuditSource.GitFacts(history: .unavailable(.available)),
                           contents: AuditRun.Contents(files: [file], functions: [work], types: []))
        func draft(_ title: String, lines: ClosedRange<Int>, introduced: Bool?) -> AuditFindingDraft {
            var draft = AuditFindingDraft(rating: .init(severity: "medium", effort: "S", principle: "naming"),
                                          advice: AuditAdvice(title: title, recommendation: "Rename.", acceptance: "names = 0 (now 1)"),
                                          evidence: [.init(path: "App/A.swift", startLine: lines.lowerBound, endLine: lines.upperBound)])
            draft.introduced = introduced
            return draft
        }
        let accepted = AuditFindings.accept([
            draft("in the change", lines: 18...22, introduced: true),
            draft("said introduced, outside the change", lines: 60...62, introduced: true),
            draft("in the changed lines, said to be old", lines: 20...20, introduced: false),
        ], run: run, changed: ["App/A.swift": [20...30]])
        XCTAssertEqual(accepted.findings.map(\.preExisting), [false, true, true])
        XCTAssertNil(AuditFindings.accept([draft("whole project", lines: 1...2, introduced: nil)], run: run).findings.first?.preExisting)
    }
}
