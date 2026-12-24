import XCTest
@testable import MarkViewCore

/// Project Audit, REQ-005 and REQ-006: slices, accepted and dropped answers, verdicts, and decisions that survive a pass.
final class AuditFindingsTests: XCTestCase {
    private func sample(history: AuditHistoryState = .available) -> AuditRun {
        var record = AuditHistory.unavailable(history)
        if history == .available {
            record.churn = [
                "App/Sync/Engine.swift": AuditChurn(commits: [2, 5, 5, 9], bugFixes: [1, 2, 2, 3]),
                "App/Cart/Store.swift": AuditChurn(commits: [4, 4, 4, 4], bugFixes: [0, 0, 0, 0]),
                "App/UI/View.swift": AuditChurn(commits: [0, 1, 1, 1], bugFixes: [0, 0, 0, 0]),
            ]
        }
        func file(_ path: String, _ lines: Int, _ complexity: Int, test: Bool = false) -> AuditFile {
            AuditFile(path: path, language: "Swift", lines: lines, isTest: test, functionTotals: .init(count: 1, complexity: complexity))
        }
        return AuditRun(
            date: Date(timeIntervalSince1970: 0), git: AuditSource.GitFacts(commit: "abc1234", history: record),
            contents: AuditRun.Contents(files: [file("App/Sync/Engine.swift", 200, 100), file("App/Cart/Store.swift", 80, 30), file("App/UI/View.swift", 40, 5),
                    file("App/UI/Empty.swift", 3, 0), file("AppTests/EngineTests.swift", 90, 40, test: true)],
            functions: [
                AuditFunction(path: "App/Sync/Engine.swift", name: "Engine.load", line: 5, measures: .init(length: 10, complexity: 2, parameters: 0)),
                AuditFunction(path: "App/Sync/Engine.swift", name: "Engine.reconcile", line: 40, measures: .init(length: 120, complexity: 61, parameters: 4)),
                AuditFunction(path: "App/Cart/Store.swift", name: "Store.apply", line: 5, measures: .init(length: 40, complexity: 14, parameters: 9)),
            ],
            types: [AuditType(path: "App/Sync/Engine.swift", name: "Engine", line: 1, length: 200),
                    AuditType(path: "App/UI/View.swift", name: "ProductView", line: 2, length: 30)]))
    }

    private func draft(_ title: String = "Engine writes the database itself", principle: String = "dependency-rule", severity: String = "high",
                       path: String = "App/Sync/Engine.swift", lines: ClosedRange<Int> = 50...60) -> AuditFindingDraft {
        AuditFindingDraft(rating: .init(severity: severity, effort: "M", principle: principle),
                          advice: AuditAdvice(title: title, recommendation: "Move the write behind a store protocol.",
                                              acceptance: "SQL statements in Engine.swift = 0 (now 4)"),
                          evidence: [.init(path: path, startLine: lines.lowerBound, endLine: lines.upperBound)])
    }

    func testTargetsAreTheHotspotsOrTheMostComplexFilesWithoutHistory() {
        let all = Set(sample().files.map(\.path))
        XCTAssertEqual(AuditFindings.targets(run: sample(), period: .sixMonths, paths: all, limit: 30),
                       ["App/Sync/Engine.swift", "App/Cart/Store.swift", "App/UI/View.swift"])
        XCTAssertEqual(AuditFindings.targets(run: sample(), period: .sixMonths, paths: all, limit: 1), ["App/Sync/Engine.swift"])
        XCTAssertEqual(AuditFindings.targets(run: sample(), period: .threeMonths, paths: all, limit: 30), ["App/Sync/Engine.swift", "App/Cart/Store.swift"],
                       "a file with no commit in the period is no hotspot")
        XCTAssertEqual(AuditFindings.targets(run: sample(), period: .sixMonths, paths: ["App/Cart/Store.swift"], limit: 30), ["App/Cart/Store.swift"])
        // No history: production files that hold code, the most complex first; tests are not read.
        XCTAssertEqual(AuditFindings.targets(run: sample(history: .notARepository), period: .sixMonths, paths: all, limit: 30),
                       ["App/Sync/Engine.swift", "App/Cart/Store.swift", "App/UI/View.swift"])
    }

    func testSlicesGroupByModuleInGroupsOfFive() {
        let files = (1...7).map { "App/Sync/F\($0).swift" } + ["App/UI/View.swift", "main.swift", "App/Sync/Late.swift"]
        let slices = AuditFindings.slices(files: files, modules: ["App/Sync", "App/UI"])
        XCTAssertEqual(slices.map(\.id), [1, 2, 3, 4])
        XCTAssertEqual(slices.map(\.folder), ["App/Sync", "App/Sync", "App/UI", ""])
        XCTAssertEqual(slices.map(\.files.count), [5, 3, 1, 1])
        XCTAssertEqual(slices[1].files, ["App/Sync/F6.swift", "App/Sync/F7.swift", "App/Sync/Late.swift"])
        XCTAssertTrue(slices.allSatisfy { $0.state == .notRead })
        XCTAssertTrue(AuditFindings.slices(files: [], modules: []).isEmpty)
    }

    func testAnAnswerIsAcceptedOnlyWhenItsFilesAndLinesExist() {
        let result = AuditFindings.accept([
            draft(),
            draft("Second of the same kind in the same function", lines: 70...70),
            draft("In another function", lines: 6...8),
            draft("Before any function", path: "./App/UI/View.swift", lines: 2...3),
            draft("No such file", path: "App/Sync/Ghost.swift"),
            draft("Lines past the end", lines: 190...201),
            draft("Backwards", lines: 9...9).with { $0.evidence[0].startLine = 12 },
            draft("Line zero", lines: 1...4).with { $0.evidence[0].startLine = 0 },
            draft("Unknown principle", principle: "vibes"),
            draft("Unknown severity", severity: "urgent"),
            draft("No evidence").with { $0.evidence = [] },
            draft("   "),
            draft("One real and one invented place").with { $0.evidence.append(.init(path: "App/Cart/Store.swift", startLine: 79, endLine: 81)) },
        ], run: sample())
        XCTAssertEqual(result.dropped, 9)
        XCTAssertEqual(result.findings.map(\.key), [
            "dependency-rule|App/Sync/Engine.swift|Engine.reconcile",
            "dependency-rule|App/Sync/Engine.swift|Engine.reconcile#2",
            "dependency-rule|App/Sync/Engine.swift|Engine.load",
            "dependency-rule|App/UI/View.swift|ProductView",
        ])
        let first = result.findings[0]
        XCTAssertEqual([first.severity.rawValue, first.effort.rawValue, first.principle.title], ["high", "M", "Dependency rule"])
        XCTAssertEqual(first.evidence.map(\.text), ["App/Sync/Engine.swift:50-60"])
        XCTAssertEqual(result.findings[1].evidence.map(\.text), ["App/Sync/Engine.swift:70"])
        XCTAssertEqual(result.findings[3].evidence[0].path, "App/UI/View.swift", "a leading ./ is not part of the path")
        XCTAssertTrue(result.findings.allSatisfy { $0.verdict == .notChecked && $0.decision == .undecided && !$0.measured })
    }

    func testAFindingIsConfirmedOnlyByTheSecondCallsAnswer() {
        let found = AuditFindings.accept([draft(), draft("B", lines: 6...8), draft("C", path: "App/Cart/Store.swift", lines: 5...9),
                                          draft("D", path: "App/UI/View.swift", lines: 2...3)], run: sample()).findings
        let checked = AuditFindings.verified(found, by: [
            AuditVerdictDraft(index: 1, verdict: "confirmed", reason: " Lines 52-58 run SQL. "),
            AuditVerdictDraft(index: 2, verdict: "not_confirmed", reason: "The lines only read a constant."),
            AuditVerdictDraft(index: 4, verdict: "maybe", reason: "Unsure"),
            AuditVerdictDraft(index: 9, verdict: "confirmed", reason: "No such finding"),
            AuditVerdictDraft(index: 0, verdict: "confirmed", reason: "No such finding"),
        ])
        XCTAssertEqual(checked.map(\.verdict), [.confirmed, .notConfirmed, .notChecked, .notChecked])
        XCTAssertEqual(checked.map(\.verdictReason), ["Lines 52-58 run SQL.", "The lines only read a constant.", "", ""])
        XCTAssertEqual(AuditFindings.verified(found, by: []).map(\.verdict), [.notChecked, .notChecked, .notChecked, .notChecked])
    }

    func testDecisionsSurviveAPassAndAFindingNotFoundAgainIsGone() throws {
        var file = AuditFindingsFile()
        let first = AuditFindings.accept([draft(), draft("Store validates nothing", principle: "boundary-validation", path: "App/Cart/Store.swift", lines: 5...9),
                                          draft("View names the database", path: "App/UI/View.swift", lines: 2...3)], run: sample()).findings
        file.take(first, readFiles: ["App/Sync/Engine.swift", "App/Cart/Store.swift", "App/UI/View.swift"])
        XCTAssertEqual(file.findings.map(\.label), ["F-001", "F-002", "F-003"])
        let engine = first[0].key, store = first[1].key, view = first[2].key
        file.decide([engine], .recorded(kind: .bug, id: "BUG-007", path: "docs/bugs/BUG-007-engine.md"))
        file.decide([store], .kept)

        // The second pass reads the engine and the store again, not the view. It words the engine finding differently and
        // moves its lines, finds nothing in the store, and finds something new.
        let second = AuditFindings.accept([draft("The engine talks to SQLite directly", severity: "critical", lines: 90...99),
                                           draft("Engine.load swallows the error", principle: "error-handling", lines: 6...8)], run: sample()).findings
        file.take(second, readFiles: ["App/Sync/Engine.swift", "App/Cart/Store.swift"])
        XCTAssertEqual(file.findings.map(\.label), ["F-001", "F-002", "F-003", "F-004"])
        let again = try XCTUnwrap(file.findings.first { $0.key == engine })
        XCTAssertEqual(again.title, "The engine talks to SQLite directly")
        XCTAssertEqual(again.severity, .critical)
        XCTAssertEqual(again.decision, .recorded(kind: .bug, id: "BUG-007", path: "docs/bugs/BUG-007-engine.md"), "found again: the decision stays")
        XCTAssertFalse(again.gone)
        XCTAssertEqual(file.findings.first { $0.key == store }?.gone, true, "read again and not found: gone")
        XCTAssertEqual(file.findings.first { $0.key == store }?.decision, .kept)
        XCTAssertEqual(file.findings.first { $0.key == view }?.gone, false, "its file was not read: nothing is known")
        XCTAssertEqual(file.ordered.map(\.label), ["F-001", "F-003", "F-004", "F-002"], "worst first, gone last")

        // The third pass reads everything and finds only the engine: the undecided ones go after one pass as gone, the kept one stays.
        file.take([second[0]], readFiles: ["App/Sync/Engine.swift", "App/Cart/Store.swift", "App/UI/View.swift"])
        XCTAssertEqual(file.findings.map(\.label), ["F-001", "F-002", "F-003", "F-004"])
        XCTAssertEqual(file.findings.map(\.gone), [false, true, true, true])
        file.take([second[0]], readFiles: ["App/Sync/Engine.swift", "App/Cart/Store.swift", "App/UI/View.swift"])
        XCTAssertEqual(file.findings.map(\.label), ["F-001", "F-002"], "a gone finding nobody decided on is forgotten; the kept one is not")
        // Found once more: it is back, with its decision.
        file.take([first[1]], readFiles: ["App/Cart/Store.swift"])
        XCTAssertEqual(file.findings.first { $0.key == store }?.gone, false)
        XCTAssertEqual(file.findings.first { $0.key == store }?.decision, .kept)

        let data = try JSONEncoder().encode(file)
        XCTAssertEqual(try JSONDecoder().decode(AuditFindingsFile.self, from: data), file)
    }

    func testAMeasuredItemBecomesAFindingOnceAndGoesWhenItIsFixed() throws {
        let measured = sample()
        var file = AuditFindingsFile()
        let reconcile = try XCTUnwrap(measured.functions.first { $0.name == "Engine.reconcile" })
        let key = file.add(AuditFindings.finding(for: reconcile))
        XCTAssertEqual(file.add(AuditFindings.finding(for: reconcile)), key)
        XCTAssertEqual(file.findings.count, 1, "the same item twice is one finding")
        let finding = file.findings[0]
        XCTAssertTrue(finding.measured)
        XCTAssertEqual([finding.label, finding.severity.rawValue, finding.principle.rawValue], ["F-001", "high", "complexity"])
        XCTAssertEqual(finding.evidence.map(\.text), ["App/Sync/Engine.swift:40"])
        XCTAssertEqual(finding.acceptance, "complexity of Engine.reconcile ≤ 10 (now 61); length of Engine.reconcile ≤ 50 lines (now 120)")
        let apply = AuditFindings.finding(for: try XCTUnwrap(measured.functions.first { $0.name == "Store.apply" }))
        XCTAssertEqual(apply.acceptance, "complexity of Store.apply ≤ 10 (now 14); parameters of Store.apply ≤ 5 (now 9)")
        XCTAssertEqual(apply.severity, .high, "nine parameters is past the high threshold")

        // A hotspot finding made by an earlier version is still in the file of a project.
        file.add(AuditFinding(key: "measured|hotspot|App/Sync/Engine.swift",
                              rating: AuditRating(severity: .medium, effort: .large, principle: .size),
                              advice: AuditAdvice(title: "App/Sync/Engine.swift: changed in 25 commits", recommendation: "Split it.",
                                                  acceptance: "hotspot score below 500"),
                              evidence: [AuditEvidence(path: "App/Sync/Engine.swift", startLine: 1, endLine: 200)], measured: true))
        file.decide([key], .sent(assistant: "Claude Code"))

        // A pass that reads the file leaves a measured finding alone.
        file.take([], readFiles: ["App/Sync/Engine.swift"])
        XCTAssertEqual(file.findings.map(\.gone), [false, false])
        // The function is fixed and the file is still there.
        let fixed = AuditRun(date: measured.date, git: AuditSource.GitFacts(history: .unavailable(.notARepository)),
                             contents: AuditRun.Contents(files: measured.files, functions: [AuditFunction(path: "App/Sync/Engine.swift", name: "Engine.reconcile", line: 40, measures: .init(length: 20, complexity: 6, parameters: 4))],
                                                         types: []))
        file.refreshMeasured(run: fixed)
        XCTAssertEqual(file.findings.map(\.gone), [true, false])
        XCTAssertEqual(file.findings[0].decision, .sent(assistant: "Claude Code"))
        file.refreshMeasured(run: measured)
        XCTAssertEqual(file.findings.map(\.gone), [false, false])
    }

    func testTheTextOfARecordCarriesEvidenceAndTheAcceptanceCount() {
        var finding = AuditFindings.accept([draft()], run: sample()).findings[0]
        XCTAssertTrue(finding.reportText.contains("Not checked by a second pass."))
        finding = AuditFindings.verified([finding], by: [AuditVerdictDraft(index: 1, verdict: "not_confirmed", reason: "It reads a constant.")])[0]
        let text = finding.reportText
        XCTAssertTrue(text.contains("**Not confirmed** by the second pass: It reads a constant."))
        XCTAssertTrue(text.contains("- `App/Sync/Engine.swift:50-60`"))
        XCTAssertTrue(text.contains("## Recommendation\n\nMove the write behind a store protocol."))
        XCTAssertTrue(text.hasSuffix("## Acceptance\n\nSQL statements in Engine.swift = 0 (now 4)"))
    }
}

private extension AuditFindingDraft {
    func with(_ change: (inout AuditFindingDraft) -> Void) -> AuditFindingDraft {
        var copy = self
        change(&copy)
        return copy
    }
}
