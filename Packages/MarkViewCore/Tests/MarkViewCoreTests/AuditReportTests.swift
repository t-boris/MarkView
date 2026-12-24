import XCTest
@testable import MarkViewCore

/// Project Audit, REQ-007 and REQ-008: the control numbers and their change since the previous run, the Markdown report,
/// and what the output of an external tool becomes.
final class AuditReportTests: XCTestCase {
    private func run(branches: Int, extra: [String: String] = [:], date: TimeInterval = 1_800_000_000) -> AuditRun {
        let body = (0..<branches).map { "        if value == \($0) { return \($0) }" }.joined(separator: "\n")
        var texts = [
            "Sync/Engine.swift": "struct Engine {\n    func reconcile(_ value: Int) -> Int {\n\(body)\n        return -1\n    }\n}\n",
            "Cart/Store.swift": "struct Store {\n    func apply(a: Int, b: Int, c: Int, d: Int, e: Int, f: Int) {}\n}\n",
            "AppTests/EngineTests.swift": "func testAll(a: Int, b: Int, c: Int, d: Int, e: Int, f: Int) {}\n",
        ]
        texts.merge(extra) { $1 }
        let measured = texts.keys.sorted().compactMap { CodeAudit.measure(path: $0, text: texts[$0]!) }
        var history = AuditHistory.unavailable(.available)
        history.churn = ["Sync/Engine.swift": AuditChurn(commits: [3, 5, 8, 9], bugFixes: [1, 2, 2, 2])]
        history.commits = [3, 5, 8, 9]
        return AuditRun(date: Date(timeIntervalSince1970: date),
                        git: AuditSource.GitFacts(commit: "4f2a91c0", uncommittedFiles: 2, history: history),
                        contents: AuditRun.Contents(files: measured.map(\.file), functions: measured.flatMap(\.functions),
                                                    types: measured.flatMap(\.types), skipped: [.notSource: 3]))
    }

    private func finding(_ key: String, _ severity: AuditSeverity, path: String, gone: Bool = false) -> AuditFinding {
        var finding = AuditFinding(
            key: key, rating: AuditRating(severity: severity, effort: .medium, principle: .singleResponsibility),
            advice: AuditAdvice(title: "Engine decides and stores", recommendation: "Split the decision from the storage.",
                                acceptance: "storage calls in Engine = 0"),
            evidence: [AuditEvidence(path: path, startLine: 2, endLine: 9)])
        finding.number = 1
        finding.verdict = .confirmed
        finding.gone = gone
        return finding
    }

    func testControlNumbersAreForProductionCode() {
        let run = run(branches: 12)
        let findings = [finding("a", .high, path: "Sync/Engine.swift"), finding("b", .low, path: "Cart/Store.swift"),
                        finding("c", .critical, path: "Cart/Store.swift", gone: true)]
        let all = run.controlNumbers(findings: findings)
        XCTAssertEqual(all.totals.complexityWarning, 1)
        XCTAssertEqual(all.totals.parametersWarning, 1, "the test file's function is not counted")
        XCTAssertNil(all.violations, "the dependency rule was not checked")
        XCTAssertEqual(all.findings, [.high: 1, .low: 1], "a finding that is gone is not open")
        var expected = run.totals(of: Set(run.files.map(\.path)), tests: false)
        expected.files = 0
        expected.functions = 0
        XCTAssertEqual(all.totals, expected, "the same numbers as the Summary's cards")
    }

    func testChangeSinceThePreviousRunIsBetterWorseOrUnknown() {
        let before = run(branches: 12, date: 1_799_000_000)
        var now = run(branches: 4, extra: ["Sync/Extra.swift": "func extra(a: Int, b: Int, c: Int, d: Int, e: Int, f: Int) {}\n"])
        XCTAssertNil(now.previousNumbers(), "a first run has nothing to compare with")
        now.previous = AuditSnapshot(run: before, findings: [finding("a", .high, path: "Sync/Engine.swift")])
        now.layers = AuditLayerCheck(layers: ["Domain"], violations: [])

        let current = now.controlNumbers(findings: []), previous = now.previousNumbers()
        XCTAssertEqual(AuditMove(now: current.totals.complexityWarning, before: previous?.totals.complexityWarning), .better(1))
        XCTAssertEqual(AuditMove(now: current.totals.parametersWarning, before: previous?.totals.parametersWarning), .worse(1))
        XCTAssertEqual(AuditMove(now: current.totals.filesWarning, before: previous?.totals.filesWarning), .same)
        XCTAssertEqual(AuditMove(now: current.violations, before: previous?.violations), .unknown, "the rule was not checked before")
        XCTAssertEqual(AuditMove(now: current.findings[.high] ?? 0, before: previous?.findings[.high] ?? 0), .better(1))
        XCTAssertEqual([AuditMove.better(12).text, AuditMove.worse(2).text, AuditMove.same.text, AuditMove.unknown.text], ["−12", "+2", "no change", nil])

        // The snapshot is saved with the run and read back.
        let data = try? JSONEncoder().encode(now)
        XCTAssertEqual(data.flatMap { try? JSONDecoder().decode(AuditRun.self, from: $0) }, now)
    }

    /// A run with a previous one, a layer violation and two external tools, one of which failed.
    private func reportedRun() -> AuditRun {
        var now = run(branches: 12)
        now.previous = AuditSnapshot(run: run(branches: 30, date: 1_799_000_000), findings: [])
        now.layers = AuditLayerCheck(layers: ["Domain", "UI"], violations: [
            AuditViolation(path: "Cart/Store.swift", line: 2, from: "Domain", to: "UI", rule: .outward, what: "uses Screen|View", target: "App/UI/Screen.swift"),
        ], cycles: [["Domain", "UI"]], unassigned: ["Scripts/tool.swift"], notCovered: ["Go"])
        now.tools = [AuditToolResult(tool: .jscpd, state: .ran, summary: "8.3 % duplicated · 1 clone",
                                     rows: [AuditToolRow(path: "Cart/Store.swift", line: 6, what: "11 lines also in Sync/Engine.swift:4")]),
                     AuditToolResult(tool: .eslint, state: .failed, summary: "exit 2: no configuration")]
        return now
    }

    /// A semantic pass with one slice unread, one finding recorded as a bug and one dropped.
    private func reportedFindings() -> AuditFindingsFile {
        var recorded = finding("b", .medium, path: "Cart/Store.swift")
        recorded.number = 2
        recorded.decision = .recorded(kind: .bug, id: "BUG-012", path: "docs/bugs/BUG-012.md")
        recorded.verdict = .notConfirmed
        recorded.verdictReason = "the lines do not show it"
        return AuditFindingsFile(pass: .init(date: Date(timeIntervalSince1970: 1_800_000_100), commit: "4f2a91c0",
                                              assistant: "Claude Code · default model"),
                                  slices: [AuditSlice(id: 1, folder: "Sync", files: ["Sync/Engine.swift"], state: .read),
                                           AuditSlice(id: 2, folder: "Cart", files: ["Cart/Store.swift"], state: .failed)],
                                  findings: [finding("a", .high, path: "Sync/Engine.swift"), recorded], dropped: 1)
    }

    /// Lines the report of `reportedRun` and `reportedFindings` must contain.
    private static let reportLines = [
        "# Audit report: storefront",
        "commit 4f2a91c0 · 2 uncommitted files",
        "## How it was measured",
        "- MarkView read 2 production source files and 1 test file; the numbers below are for production code.",
        "- The dependency rule was checked against `audit-rules.json`: layers, inner first, Domain → UI.",
        "- Semantic pass: Claude Code · default model,",
        "1 of 2 slices read.",
        "- jscpd (duplicated code) ran as the project has it set up.",
        "## What was not covered",
        "- Skipped: 3 files, configuration, data and documents.",
        "- Dependency rule, imports not resolved: Go.",
        "- 1 file in no layer.",
        "- 1 slice of the semantic pass not read.",
        "- 1 finding dropped: the cited file or lines do not exist.",
        "- ESLint: failed: exit 2: no configuration.",
        "| Control number | Now | Before | Change |",
        "| Functions over complexity 10 | 1 | 1 | no change |",
        "| Functions over complexity 25 | 0 | 1 | −1 better |",
        "| Layer violations | 1 | not checked |  |",
        "| Open findings: high | 1 | 0 | +1 worse |",
        "| `Sync/Engine.swift` | 5 | 2 | 13 | 65 |",
        "1 violation, 1 cycle between layers: Domain ↔ UI.",
        "| `Cart/Store.swift` | 2 | Domain → UI | depends outward | uses Screen\\|View |",
        "### F-001 Engine decides and stores",
        "- Severity: high · effort M · Single responsibility",
        "- Check: confirmed by the second call",
        "- Decision: undecided",
        "- Evidence: `Sync/Engine.swift:2-9`",
        "- Done when: storage calls in Engine = 0",
        "- Check: not confirmed: the lines do not show it",
        "- Decision: recorded as bug BUG-012 (`docs/bugs/BUG-012.md`)",
        "### jscpd: 8.3 % duplicated · 1 clone",
        "| `Cart/Store.swift` | 6 | 11 lines also in Sync/Engine.swift:4 |",
    ]

    func testReportSaysHowItWasMeasuredWhatWasNotCoveredAndWhatWasFound() {
        let report = AuditReport.markdown(project: "storefront", run: reportedRun(), from: .init(findings: reportedFindings(), period: .sixMonths, settings: AuditRuleSettings()))
        for expected in Self.reportLines {
            XCTAssertTrue(report.contains(expected), "missing: \(expected)\n\(report)")
        }
        XCTAssertFalse(report.contains("### ESLint"), "a tool that did not run has no results section")
    }

    /// REQ-011: what a turned-off rule found is in no number of the run as the project checks it, nor in the report.
    func testATurnedOffRuleIsInNoCountAndNotInTheReport() {
        let run = reportedRun()
        var settings = AuditRuleSettings()
        XCTAssertEqual(settings.checked(run), run, "with every rule on the run is as it was measured")
        settings.set(.dependsOutward, on: false)
        settings.set(.complexFunction, on: false)
        settings.set(.hotspot, on: false)
        let checked = settings.checked(run)
        XCTAssertEqual(checked.layers?.violations, [], "the violation is of the rule that is off")
        XCTAssertEqual(checked.layers?.cycles, [["Domain", "UI"]], "the cycle rule is still on")
        XCTAssertEqual(settings.rulesOff, [.dependsOutward, .hotspot, .complexFunction])
        let report = AuditReport.markdown(project: "storefront", run: run,
                                          from: .init(findings: reportedFindings(), period: .sixMonths, settings: settings))
        XCTAssertTrue(report.contains("- Turned off for this project, so in no number below: Inner layer depends on an outer one; "
                                      + "Complex file that changes often; Function too complex."), report)
        for gone in ["Functions over complexity", "Complexity >10", "## Hotspots", "A hotspot is", "depends outward", "| `Sync/Engine.swift` | 5 |"] {
            XCTAssertFalse(report.contains(gone), "still reported: \(gone)\n\(report)")
        }
        XCTAssertTrue(report.contains("| Layer violations | 0 |"), "the pure-layer rule is on and found nothing")
        XCTAssertTrue(report.contains("0 violations, 1 cycle between layers: Domain ↔ UI."))
        XCTAssertTrue(report.contains("| Language | Files | Functions | Length >50 | Parameters >5 | Files >500 | Types >300 |"))

        settings.set(.pureLayer, on: false)
        settings.set(.layerCycle, on: false)
        let none = AuditReport.markdown(project: "storefront", run: run,
                                        from: .init(findings: reportedFindings(), period: .sixMonths, settings: settings))
        XCTAssertFalse(none.contains("## Dependency rule") || none.contains("Layer violations"), none)
    }

    func testArchitectureIsNotJudgedByARuleThatIsOff() {
        var run = reportedRun()
        run.architecture = AuditArchitecture(layers: ["Domain", "UI"], nodes: [],
                                             edges: [AuditArchitecture.Edge(from: "cart|Domain", to: "ui|UI", count: 4, forbidden: 1)])
        var settings = AuditRuleSettings()
        XCTAssertEqual(settings.conformance(of: run), 75)
        XCTAssertEqual(settings.checked(run).architecture?.forbidden, 1)
        settings.set(.dependsOutward, on: false)
        XCTAssertNil(settings.conformance(of: run), "not judged, not 100 %")
        XCTAssertEqual(settings.checked(run).architecture?.edges.map(\.forbidden), [0], "no red line")
        XCTAssertEqual(settings.checked(run).architecture?.dependencies, 4)
    }

    func testFirstReportSaysWhatWasNotDone() {
        let first = AuditReport.markdown(project: "storefront", run: run(branches: 12), from: .init(findings: AuditFindingsFile(), period: .sixMonths, settings: AuditRuleSettings()))
        XCTAssertTrue(first.contains("| Control number | Now |\n|---|---:|\n"), "a first run has no change column")
        XCTAssertTrue(first.contains("- The dependency rule was not checked: no layers are declared (`audit-rules.json`)."))
        XCTAssertTrue(first.contains("- No semantic pass was run"))
        XCTAssertTrue(first.contains("No findings."))
        XCTAssertEqual(AuditReport.fileName(for: Date(timeIntervalSince1970: 1_800_000_000)).count, "audit-report-2027-01-15.md".count)
    }

    // MARK: External tools (REQ-008)

    func testToolsApplyByLanguage() {
        let languages = ["Swift", "TypeScript", "Python"]
        XCTAssertEqual(AuditTool.jscpd.applies(to: languages), languages)
        XCTAssertEqual(AuditTool.swiftlint.applies(to: languages), ["Swift"])
        XCTAssertEqual(AuditTool.eslint.applies(to: languages), ["TypeScript"])
        XCTAssertEqual(AuditTool.periphery.applies(to: ["Python"]), [], "a tool for another language does not apply")
    }

    func testSwiftLintOutputBecomesRowsEvenWhenItEndsWithACode() {
        let stdout = """
            [
              { "character" : 15, "file" : "/tmp/work/storefront/App/UI/ProductView.swift", "line" : 5,
                "reason" : "Variable name 'p0' should be between 3 and 40 characters long", "rule_id" : "identifier_name",
                "severity" : "Warning", "type" : "Identifier Name" },
              { "character" : 5, "file" : "/tmp/work/storefront/Cart/CartStore.swift", "line" : 6,
                "reason" : "Function should have 5 parameters or less: it currently has 9", "rule_id" : "function_parameter_count",
                "severity" : "Error", "type" : "Function Parameter Count" }
            ]
            """
        let result = AuditTools.result(of: .swiftlint, run: SubprocessResult(exitCode: 2, stdout: stdout, stderr: ""), root: "/private/tmp/work/storefront")
        XCTAssertEqual(result.state, .ran)
        XCTAssertEqual(result.summary, "1 error · 1 warning")
        XCTAssertEqual(result.rows, [
            AuditToolRow(path: "Cart/CartStore.swift", line: 6, what: "Function should have 5 parameters or less: it currently has 9 (function_parameter_count)"),
            AuditToolRow(path: "App/UI/ProductView.swift", line: 5, what: "Variable name 'p0' should be between 3 and 40 characters long (identifier_name)"),
        ], "errors first; /tmp and /private/tmp are the same folder")
    }

    func testESLintOutputAndItsFailureWithoutAConfiguration() {
        let stdout = #"[{"filePath":"/work/app/src/cart.ts","messages":[{"ruleId":"no-unused-vars","severity":2,"message":"'x' is defined but never used.","line":3,"column":7},{"ruleId":null,"severity":1,"message":"Unused eslint-disable directive","line":9,"column":1}],"errorCount":1,"warningCount":1},{"filePath":"/work/app/src/ok.ts","messages":[]}]"#
        let result = AuditTools.result(of: .eslint, run: SubprocessResult(exitCode: 1, stdout: stdout, stderr: ""), root: "/work/app")
        XCTAssertEqual(result.line, "1 error · 1 warning")
        XCTAssertEqual(result.rows.map { "\($0.path):\($0.line) \($0.what)" },
                       ["src/cart.ts:3 'x' is defined but never used. (no-unused-vars)", "src/cart.ts:9 Unused eslint-disable directive"])

        let failed = AuditTools.result(of: .eslint, run: SubprocessResult(exitCode: 2, stdout: "",
                                       stderr: "\nOops! Something went wrong! :(\n\nESLint: 9.24.0\n\nESLint couldn't find an eslint.config.(js|mjs|cjs) file.\n\nFrom ESLint v9.0.0\n"), root: "/work/app")
        XCTAssertEqual(failed.state, .failed)
        XCTAssertEqual(failed.line, "failed: exit 2: Oops! Something went wrong! :( ESLint: 9.24.0 ESLint couldn't find an eslint.config.(js|mjs|cjs) file.")
        XCTAssertTrue(failed.rows.isEmpty)
    }

    func testJscpdReportPeripheryOutputAndTheWaysATooldoesNotRun() {
        let report = #"{"statistics":{"total":{"lines":1157,"sources":21,"clones":2,"duplicatedLines":96,"percentage":8.3}},"duplicates":[{"format":"swift","lines":5,"firstFile":{"name":"App/A.swift","start":20,"end":24},"secondFile":{"name":"App/B.swift","start":1,"end":5}},{"format":"swift","lines":11,"firstFile":{"name":"Cart/CartStore.swift","start":6,"end":16},"secondFile":{"name":"Sync/SyncEngine.swift","start":4,"end":14}}]}"#
        let clones = AuditTools.result(of: .jscpd, run: SubprocessResult(exitCode: 0, stdout: "", stderr: ""), report: Data(report.utf8), root: "/work/app")
        XCTAssertEqual(clones.line, "8.3 % duplicated · 2 clones")
        XCTAssertEqual(clones.rows.map { "\($0.path):\($0.line) \($0.what)" },
                       ["Cart/CartStore.swift:6 11 lines also in Sync/SyncEngine.swift:4", "App/A.swift:20 5 lines also in App/B.swift:1"],
                       "the longest clone first")
        XCTAssertEqual(AuditTools.result(of: .jscpd, run: SubprocessResult(exitCode: 0, stdout: "", stderr: ""), root: "/work/app").line, "failed: exit 0",
                       "no report file is a failure")

        let unused = #"[{"kind":"function.free","name":"neverCalled()","modules":["tiny"],"location":"/work/app/Sources/tiny/main.swift:2:6","hints":["unused"],"accessibility":"internal"}]"#
        let periphery = AuditTools.result(of: .periphery, run: SubprocessResult(exitCode: 0, stdout: unused, stderr: ""), root: "/work/app")
        XCTAssertEqual(periphery.line, "1 unused declaration")
        XCTAssertEqual(periphery.rows, [AuditToolRow(path: "Sources/tiny/main.swift", line: 2, what: "unused: function free neverCalled()")])
        let broken = AuditTools.result(of: .periphery, run: SubprocessResult(exitCode: 1, stdout: "", stderr: "Error: index store path does not exist: /work/app/.build/debug/index/store\n"), root: "/work/app")
        XCTAssertEqual(broken.line, "failed: exit 1: Error: index store path does not exist: /work/app/.build/debug/index/store")

        XCTAssertEqual(AuditTools.result(of: .periphery, run: SubprocessResult(exitCode: 15, stdout: "", stderr: "", ending: .init(timedOut: true)), root: "/work/app").line, "timed out after 15 minutes")
        XCTAssertEqual(AuditTools.result(of: .swiftlint, run: SubprocessResult(exitCode: 0, stdout: "[", stderr: "", ending: .init(truncated: true)), root: "/work/app").line,
                       "failed: its output is too large to read")
        XCTAssertEqual(AuditToolResult(tool: .eslint, state: .missing, summary: "").line, "not installed")
        let many = AuditToolResult(tool: .swiftlint, state: .ran, summary: "", rows: (0..<600).map { AuditToolRow(path: "a.swift", line: $0, what: "x") })
        XCTAssertEqual([many.rows.count, many.total], [500, 600], "the rows are capped and the total is kept")
    }
}
