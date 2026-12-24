import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The Audit tool's host over a real folder (Project Audit REQ-001, REQ-003, REQ-005, REQ-006, REQ-007, REQ-009, REQ-010).
final class AuditHostTests: XCTestCase {
    @MainActor func testRunIsOnDemandSavedAndReadAgain() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("audit-host-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        try writeRunFixture(in: root)

        let host = makeHost(root)
        host.prepare(root)
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertNil(host.stage, "REQ-001: opening the tab starts nothing")
        XCTAssertNil(host.run, "REQ-001: a project that was never audited has no run")
        XCTAssertFalse(fm.fileExists(atPath: ProjectPaths.auditFolder(root).path), "REQ-009: opening the tab writes nothing")

        host.start()
        XCTAssertNotNil(host.stage, "REQ-001: the run shows its stage")
        await settle(host)
        let run = try XCTUnwrap(host.run)
        try await assertFirstRunMeasures(host, run: run, root: root)
        try await assertSavedRunIsReadAgain(host, run: run, root: root)
    }

    private func writeRunFixture(in root: URL) throws {
        let fm = FileManager.default
        for folder in ["App/Cart", "App/Sync", "App/UI", "AppTests"] {
            try fm.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        let branches = (0..<12).map { "        if value == \($0) { return \($0) }" }.joined(separator: "\n")
        try "struct Engine {\n    func reconcile(_ value: Int) -> Int {\n\(branches)\n        return -1\n    }\n}\n"
            .write(to: root.appendingPathComponent("App/Sync/Engine.swift"), atomically: true, encoding: .utf8)
        try "struct Store {\n    func apply() {}\n}\n".write(to: root.appendingPathComponent("App/Cart/Store.swift"), atomically: true, encoding: .utf8)
        try "struct Screen {\n    func draw() {}\n}\n".write(to: root.appendingPathComponent("App/UI/Screen.swift"), atomically: true, encoding: .utf8)
        try "func testAll() {}\n".write(to: root.appendingPathComponent("AppTests/EngineTests.swift"), atomically: true, encoding: .utf8)
        try "{}".write(to: root.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
    }

    @MainActor private func assertFirstRunMeasures(_ host: AuditHost, run: AuditRun, root: URL) async throws {
        let fm = FileManager.default
        XCTAssertEqual(run.files.map(\.path), ["App/Cart/Store.swift", "App/Sync/Engine.swift", "App/UI/Screen.swift", "AppTests/EngineTests.swift"])
        XCTAssertEqual(run.history, .notARepository, "REQ-003: a folder that is not a repository is measured without history")
        XCTAssertEqual(run.skippedCount(.notSource), 1)
        let reconcile = try XCTUnwrap(host.problems.first { $0.rule == .complexFunction })
        XCTAssertEqual([reconcile.symbol, "\(reconcile.value ?? 0)", "\(reconcile.line)", reconcile.path], ["Engine.reconcile", "13", "2", "App/Sync/Engine.swift"],
                       "REQ-011: what a rule finds is a problem with its place and its number")
        XCTAssertNil(host.problem)
        // The run is written off the main thread.
        await waitUntil("the check is saved") { fm.fileExists(atPath: AuditHost.runFile(root).path) }
        let written = try fm.subpathsOfDirectory(atPath: root.path).filter { $0.hasPrefix(".dde") }.sorted()
        XCTAssertEqual(written, [".dde", ".dde/audit", ".dde/audit/counts.json", ".dde/audit/last-run.json"], "REQ-009: the only writes are under .dde/audit")

        // REQ-013: the components come from the grouping Code Organism uses, and every problem belongs to one.
        XCTAssertFalse(host.components.components.isEmpty)
        XCTAssertNotNil(host.components.component(of: reconcile.path))
        XCTAssertFalse(try XCTUnwrap(run.architecture).nodes.isEmpty)
    }

    @MainActor private func assertSavedRunIsReadAgain(_ host: AuditHost, run: AuditRun, root: URL) async throws {
        // REQ-007: the saved run is shown again by a new window.
        let reopened = makeHost(root)
        reopened.prepare(root)
        await waitUntil("the saved check is read") { !reopened.isLoading }
        XCTAssertEqual(reopened.run, run)
        XCTAssertNil(reopened.stage)

        // REQ-001: a cancelled run leaves the previous result in place.
        reopened.start()
        reopened.cancel()
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertNil(reopened.stage)
        XCTAssertEqual(reopened.run, run)

        // REQ-007: an unreadable run file is reported, not shown as "never audited" without a word.
        try "{ not json".write(to: AuditHost.runFile(root), atomically: true, encoding: .utf8)
        let damaged = makeHost(root)
        damaged.prepare(root)
        await waitUntil("the saved check is read") { !damaged.isLoading }
        XCTAssertNil(damaged.run)
        XCTAssertNotNil(damaged.problem)

        // The folder changes: the other project's run is not shown.
        host.projectClosed()
        XCTAssertNil(host.run)
        XCTAssertTrue(host.problems.isEmpty)
    }

    /// REQ-004: no rules file -> a proposal and nothing checked; accepted -> the file is in the project and the rule is checked;
    /// a violation becomes a finding and goes when the code is corrected; a file that cannot be used is reported.
    @MainActor func testLayersAreProposedAcceptedCheckedAndNeverOverwritten() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("audit-layers-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        try writeLayeredSources(in: root)
        let opened = AuditOpenedLog()
        let host = makeHost(root, open: { opened.urls.append($0) })
        let rulesFile = AuditHost.rulesFile(root)
        host.prepare(root)
        host.start()
        await settle(host)
        let check = try await assertProposalIsOnlyAppliedWhenAccepted(host, root: root)
        try await assertViolationBecomesAFindingAndGoes(host, check: check, root: root)
        try await assertRulesFileIsThePersonsOwn(host, opened: opened, rulesFile: rulesFile)
    }

    private func writeLayeredSources(in root: URL) throws {
        try write("import Foundation\nimport SwiftUI\nstruct Order {\n    let screen: OrderScreen? = nil\n}\n", to: "App/Domain/Order.swift", in: root)
        try write("import SwiftUI\nstruct OrderScreen {\n    let order: Order\n}\n", to: "App/UI/OrderScreen.swift", in: root)
        try write("struct Tool {}\n", to: "Scripts/tool.swift", in: root)
    }

    @MainActor private func assertProposalIsOnlyAppliedWhenAccepted(_ host: AuditHost, root: URL) async throws -> AuditLayerCheck {
        let fm = FileManager.default
        let rulesFile = AuditHost.rulesFile(root)
        var run = try XCTUnwrap(host.run)
        XCTAssertNil(run.layers, "nothing is checked until the person accepts or edits the proposal")
        XCTAssertEqual(run.proposal?.layers, [AuditLayer(name: "Domain", paths: ["App/Domain/**", "Scripts/**"], pure: true),
                                              AuditLayer(name: "UI", paths: ["App/UI/**"])])
        XCTAssertEqual(run.proposalUnassigned, 0)
        XCTAssertFalse(fm.fileExists(atPath: rulesFile.path), "a run writes no rules file")

        host.acceptProposal()
        await settle(host)
        run = try XCTUnwrap(host.run)
        XCTAssertEqual(try AuditRules.parse(Data(contentsOf: rulesFile)).get(), run.proposal ?? AuditRules(layers: [
            AuditLayer(name: "Domain", paths: ["App/Domain/**", "Scripts/**"], pure: true), AuditLayer(name: "UI", paths: ["App/UI/**"]),
        ]), "the accepted proposal is the project's rules file")
        XCTAssertNil(run.proposal, "with a rules file nothing is proposed")
        let check = try XCTUnwrap(run.layers)
        XCTAssertEqual(check.violations.map { "\($0.path):\($0.line) \($0.layers) \($0.what)" },
                       ["App/Domain/Order.swift:2 Domain imports SwiftUI (UI)", "App/Domain/Order.swift:4 Domain → UI uses OrderScreen"])
        XCTAssertEqual(check.cycles, [["Domain", "UI"]])
        XCTAssertEqual(host.problems.filter { $0.group == .architecture }.map { "\($0.rule.rawValue) \($0.path):\($0.line)" }.sorted(),
                       ["dependsOutward App/Domain/Order.swift:4", "layerCycle :0", "pureLayer App/Domain/Order.swift:2"],
                       "REQ-011: what breaks the dependency rule is listed with the other problems")
        XCTAssertEqual(SchemaVersionedStore<AuditRun>().load(from: AuditHost.runFile(root)).value, run, "the check is saved with the run")
        return check
    }

    /// A violation becomes a finding, and is gone when the next run no longer reports it.
    @MainActor private func assertViolationBecomesAFindingAndGoes(_ host: AuditHost, check: AuditLayerCheck, root: URL) async throws {
        let key = host.makeFinding(violation: check.violations[1])
        XCTAssertEqual(host.findings.findings.map(\.principle), [.dependencyRule])
        try write("import Foundation\nimport SwiftUI\nstruct Order {}\n", to: "App/Domain/Order.swift", in: root)
        host.start()
        await settle(host)
        XCTAssertEqual(host.run?.layers?.violations.map(\.what), ["imports SwiftUI (UI)"])
        XCTAssertEqual(host.findings.findings.first { $0.key == key }?.gone, true)
    }

    /// The person's file is the person's: a run or an accepted proposal never replaces it; only what the person saves in the
    /// editor of the layers does.
    @MainActor private func assertRulesFileIsThePersonsOwn(_ host: AuditHost, opened: AuditOpenedLog, rulesFile: URL) async throws {
        let edited = #"{"layers": [{"name": "Everything", "paths": ["App"]}]}"#
        try edited.write(to: rulesFile, atomically: true, encoding: .utf8)
        host.editRules()
        host.acceptProposal()
        await settle(host)
        XCTAssertEqual(opened.urls.map(\.lastPathComponent), [AuditRules.fileName])
        XCTAssertEqual(try String(contentsOf: rulesFile, encoding: .utf8), edited)
        XCTAssertEqual(host.run?.layers?.layers, ["Everything"])
        XCTAssertEqual(host.run?.layers?.unassigned, ["Scripts/tool.swift"], "a file that matches no layer is listed")

        // Edited in the app: the layers the person saves become the file and are checked; layers that cannot be checked are not saved.
        var draft = host.rulesDraft()
        XCTAssertEqual(draft.layers.map(\.name), ["Everything"], "the editor starts from the project's own file")
        draft.layers.append(AuditLayer(name: "Tools", paths: ["Scripts/**"]))
        host.saveRules(draft)
        await settle(host)
        XCTAssertEqual(try AuditRules.parse(Data(contentsOf: rulesFile)).get(), draft)
        XCTAssertEqual(host.run?.layers?.layers, ["Everything", "Tools"])
        XCTAssertEqual(host.run?.layers?.unassigned, [])
        host.saveRules(AuditRules(layers: [AuditLayer(name: "", paths: ["App"])]))
        XCTAssertEqual(try AuditRules.parse(Data(contentsOf: rulesFile)).get(), draft)

        // A file that cannot be used: the reason is shown and nothing is checked.
        try "{ not json".write(to: rulesFile, atomically: true, encoding: .utf8)
        host.start()
        await settle(host)
        XCTAssertNil(host.run?.layers)
        XCTAssertNil(host.run?.proposal)
        XCTAssertEqual(host.run?.rulesProblem, "audit-rules.json is not valid JSON.")
    }

    /// REQ-007, REQ-008: a run keeps the control numbers of the run before it, the report is written where the person says,
    /// and a tool the person turned on adds its rows; a tool that fails says so and changes nothing else.
    @MainActor func testPreviousRunReportAndExternalTools() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("audit-tools-\(UUID().uuidString)", isDirectory: true).resolvingSymlinksInPath()
        defer { try? fm.removeItem(at: root) }
        try writeProjectWithItsOwnTools(in: root)

        let host = makeHost(root)
        host.prepare(root)
        XCTAssertTrue(host.toolsOn.isEmpty, "every tool is off until the person turns it on")
        host.start()
        await settle(host, polls: 1500)
        let first = try XCTUnwrap(host.run)
        XCTAssertNil(first.previous, "a first run has nothing before it")
        XCTAssertNil(first.tools, "no tool ran")
        XCTAssertEqual(first.controlNumbers(findings: []).totals.complexityWarning, 1)
        let second = try await assertChosenToolsRunWithTheNextCheck(host, first: first, root: root)
        try assertReportNamesWhatRan(host, root: root)
        try await assertCancelledToolRunChangesNothing(host, kept: second, root: root)
    }

    private func engineSource(branches: Int) -> String {
        "export function reconcile(value: number): number {\n"
            + (0..<branches).map { "  if (value === \($0)) { return \($0) }" }.joined(separator: "\n") + "\n  return -1\n}\n"
    }

    private func writeProjectWithItsOwnTools(in root: URL) throws {
        try write(engineSource(branches: 14), to: "src/engine.ts", in: root)
        try write("var total = 1\nexport const cart = () => total\n", to: "src/cart.ts", in: root)
        // The project's own tools: one that reports and ends with a code as linters do, one that fails.
        try write("#!/bin/sh\nprintf '[{\"filePath\":\"%s/src/cart.ts\",\"messages\":[{\"ruleId\":\"no-var\",\"severity\":2,"
                  + "\"message\":\"Unexpected var.\",\"line\":1}]}]' \"$PWD\"\nexit 1\n", to: "node_modules/.bin/eslint", in: root, executable: true)
        try write("#!/bin/sh\necho 'boom' >&2\nexit 3\n", to: "node_modules/.bin/jscpd", in: root, executable: true)
    }

    /// The tools are looked for, not run; the choice is the project's and is read again.
    @MainActor private func assertChosenToolsRunWithTheNextCheck(_ host: AuditHost, first: AuditRun, root: URL) async throws -> AuditRun {
        host.lookForTools()
        for _ in 0..<300 where host.toolsInstalled == nil { try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(host.toolsInstalled?[.eslint], true, "the project's own node_modules/.bin counts as installed")
        XCTAssertEqual(host.run, first, "looking for tools runs nothing")
        host.set(.eslint, on: true)
        host.set(.jscpd, on: true)
        host.set(.swiftlint, on: true)
        let reopened = makeHost(root)
        reopened.prepare(root)
        XCTAssertEqual(reopened.toolsOn, [.eslint, .jscpd, .swiftlint])

        _ = host.makeFinding(function: try XCTUnwrap(first.functions.first { $0.name == "reconcile" }))
        try write(engineSource(branches: 3), to: "src/engine.ts", in: root)
        host.start()
        await settle(host, polls: 1500)
        let second = try XCTUnwrap(host.run)
        XCTAssertEqual(second.previous?.date, first.date)
        let now = second.controlNumbers(findings: host.findings.findings), before = try XCTUnwrap(second.previousNumbers())
        XCTAssertEqual([before.totals.complexityWarning, now.totals.complexityWarning], [1, 0], "the Summary can say: 1 fewer, better")
        XCTAssertEqual([before.openFindings, now.openFindings], [1, 0], "the finding was open before this run and is gone after it")
        XCTAssertEqual(second.tools?.map(\.tool), [.jscpd, .eslint], "SwiftLint is on but the project has no Swift: it does not run")
        XCTAssertEqual(second.tools?.map(\.line), ["failed: exit 3: boom", "1 error · 0 warnings"])
        XCTAssertEqual(second.tools?.last?.rows, [AuditToolRow(path: "src/cart.ts", line: 1, what: "Unexpected var. (no-var)")])
        XCTAssertEqual(second.files.map(\.path), ["src/cart.ts", "src/engine.ts"], "a failed tool leaves the built-in results as they are")
        XCTAssertEqual(SchemaVersionedStore<AuditRun>().load(from: AuditHost.runFile(root)).value, second)
        return second
    }

    /// The report goes where the person said, and names what ran and what did not.
    @MainActor private func assertReportNamesWhatRan(_ host: AuditHost, root: URL) throws {
        let fm = FileManager.default
        let report = root.appendingPathComponent("docs/audit.md")
        try fm.createDirectory(at: report.deletingLastPathComponent(), withIntermediateDirectories: true)
        host.writeReport(to: report)
        XCTAssertEqual(host.reportNotice, "Report saved: docs/audit.md")
        let text = try String(contentsOf: report, encoding: .utf8)
        XCTAssertTrue(text.hasPrefix("# Audit report: \(root.lastPathComponent)\n"))
        XCTAssertTrue(text.contains("| Functions over complexity 10 | 0 | 1 | −1 better |"), text)
        XCTAssertTrue(text.contains("- jscpd: failed: exit 3: boom."))
        XCTAssertTrue(text.contains("### ESLint: 1 error · 0 warnings"))
    }

    /// A tool that is turned off no longer runs; cancelling a run ends the tool and keeps the previous result.
    @MainActor private func assertCancelledToolRunChangesNothing(_ host: AuditHost, kept second: AuditRun, root: URL) async throws {
        host.set(.jscpd, on: false)
        try write("#!/bin/sh\nsleep 60\n", to: "node_modules/.bin/eslint", in: root, executable: true)
        host.start()
        for _ in 0..<1500 where host.stage != .tool("ESLint") { try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(host.stage, .tool("ESLint"))
        host.cancel()
        XCTAssertNil(host.stage)
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(host.run, second, "a cancelled run changes nothing")
    }
}
