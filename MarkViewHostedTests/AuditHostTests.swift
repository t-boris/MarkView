import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

@MainActor
private final class AuditProject: ProjectProviding {
    let root: URL?
    init(root: URL) { self.root = root }
    var aiProject: URL? { root }
    var linkedFolderURLs: [URL] { [] }
    var searchRoots: [URL] { root.map { [$0] } ?? [] }
    var database: SemanticDatabase? { nil }
    func relativePath(of url: URL) -> String {
        guard let root else { return url.path }
        let base = root.standardizedFileURL.path + "/", path = url.standardizedFileURL.path
        return path.hasPrefix(base) ? String(path.dropFirst(base.count)) : path
    }
    func markdownFiles(in folder: URL) -> [URL] { [] }
    func cacheDirectory(for url: URL) -> URL { url.deletingLastPathComponent() }
    func refreshFileTree() {}
    func containerRoot(for url: URL) -> URL? { root }
}

/// The assistant terminal of the window: a Claude Code session that is never started.
@MainActor
private final class AuditAssistant: AssistantPrompting {
    var assistantIsBusy = false
    let session: TerminalSession
    private(set) var prompts: [String] = []
    init(root: URL) { session = TerminalSession(directory: root, profile: .assistant(CLITool(rawValue: "claude")!)) }
    func sendToAssistant(submit: Bool, to terminal: TerminalSession?, promptFor: (TerminalSession) -> String?) -> TerminalSession? {
        guard submit, let prompt = promptFor(terminal ?? session) else { return nil }
        prompts.append(prompt)
        return terminal ?? session
    }
}

/// The scripted assistant: what it answers for a file, and every request it got.
private final class AuditScript: @unchecked Sendable {
    struct Failed: LocalizedError { var errorDescription: String? { "The assistant returned no answer." } }
    private let lock = NSLock()
    private var requests: [CLICompletion.Request] = []
    private var findings: [String: [[String: Any]]] = [:]
    private var failing: Set<String> = []
    private var verdicts: [[String: Any]] = []
    private var hold = false

    func set(findings: [String: [[String: Any]]], failing: Set<String> = [], verdicts: [[String: Any]] = [], hold: Bool = false) {
        lock.lock(); defer { lock.unlock() }
        self.findings = findings; self.failing = failing; self.verdicts = verdicts; self.hold = hold
    }
    var seen: [CLICompletion.Request] { lock.lock(); defer { lock.unlock() }; return requests }
    func forget() { lock.lock(); requests = []; lock.unlock() }
    private var held: Bool { lock.lock(); defer { lock.unlock() }; return hold }

    func answer(_ request: CLICompletion.Request) async throws -> [String: Any] {
        lock.lock(); requests.append(request); lock.unlock()
        while held { try await Task.sleep(nanoseconds: 10_000_000) }
        lock.lock(); defer { lock.unlock() }
        if request.label == "Audit: check findings" { return ["verdicts": verdicts] }
        if failing.contains(where: { request.prompt.contains($0) }) { throw Failed() }
        // A file is named in the list of a project slice, or heads its listing in a slice of a change.
        return ["findings": findings.first { request.prompt.contains("- " + $0.key + " (") || request.prompt.contains("=== " + $0.key + " (") }?.value ?? []]
    }
}

/// The Audit tool's host over a real folder (Project Audit REQ-001, REQ-003, REQ-005, REQ-006, REQ-007, REQ-009, REQ-010).
final class AuditHostTests: XCTestCase {
    @MainActor private func makeHost(_ root: URL, features: FeatureStore? = nil, assistant: AuditAssistant? = nil,
                                     open: @escaping (URL) -> Void = { _ in }) -> AuditHost {
        AuditHost(project: AuditProject(root: root), features: features ?? FeatureStore(), assistants: assistant ?? AuditAssistant(root: root),
                  gitHubRepo: { nil }, open: open)
    }

    @MainActor func testRunIsOnDemandSavedAndReadAgain() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("audit-host-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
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

        func settle(_ host: AuditHost) async {
            for _ in 0..<600 where host.stage != nil { try? await Task.sleep(nanoseconds: 20_000_000) }
        }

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
        XCTAssertEqual(run.files.map(\.path), ["App/Cart/Store.swift", "App/Sync/Engine.swift", "App/UI/Screen.swift", "AppTests/EngineTests.swift"])
        XCTAssertEqual(run.history, .notARepository, "REQ-003: a folder that is not a repository is measured without history")
        XCTAssertEqual(run.skippedCount(.notSource), 1)
        let reconcile = try XCTUnwrap(host.problems.first { $0.rule == .complexFunction })
        XCTAssertEqual([reconcile.symbol, "\(reconcile.value ?? 0)", "\(reconcile.line)", reconcile.path], ["Engine.reconcile", "13", "2", "App/Sync/Engine.swift"],
                       "REQ-011: what a rule finds is a problem with its place and its number")
        XCTAssertNil(host.problem)
        let written = try fm.subpathsOfDirectory(atPath: root.path).filter { $0.hasPrefix(".dde") }.sorted()
        XCTAssertEqual(written, [".dde", ".dde/audit", ".dde/audit/last-run.json"], "REQ-009: the only writes are under .dde/audit")

        // REQ-013: the components come from the grouping Code Organism uses, and every problem belongs to one.
        XCTAssertFalse(host.components.components.isEmpty)
        XCTAssertNotNil(host.components.component(of: reconcile.path))
        XCTAssertFalse(try XCTUnwrap(run.architecture).nodes.isEmpty)

        // REQ-007: the saved run is shown again by a new window.
        let reopened = makeHost(root)
        reopened.prepare(root)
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
        func write(_ path: String, _ text: String) throws {
            let url = root.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        try write("App/Domain/Order.swift", "import Foundation\nimport SwiftUI\nstruct Order {\n    let screen: OrderScreen? = nil\n}\n")
        try write("App/UI/OrderScreen.swift", "import SwiftUI\nstruct OrderScreen {\n    let order: Order\n}\n")
        try write("Scripts/tool.swift", "struct Tool {}\n")
        func settle(_ host: AuditHost) async {
            for _ in 0..<600 where host.stage != nil { try? await Task.sleep(nanoseconds: 20_000_000) }
        }
        var opened: [URL] = []
        let host = makeHost(root, open: { opened.append($0) })
        let rulesFile = AuditHost.rulesFile(root)
        host.prepare(root)
        host.start()
        await settle(host)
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

        // A violation becomes a finding, and is gone when the next run no longer reports it.
        let key = host.makeFinding(violation: check.violations[1])
        XCTAssertEqual(host.findings.findings.map(\.principle), [.dependencyRule])
        try write("App/Domain/Order.swift", "import Foundation\nimport SwiftUI\nstruct Order {}\n")
        host.start()
        await settle(host)
        XCTAssertEqual(host.run?.layers?.violations.map(\.what), ["imports SwiftUI (UI)"])
        XCTAssertEqual(host.findings.findings.first { $0.key == key }?.gone, true)

        // The person's file is edited by the person only: Edit opens it, and nothing MarkView does replaces it.
        let edited = #"{"layers": [{"name": "Everything", "paths": ["App"]}]}"#
        try edited.write(to: rulesFile, atomically: true, encoding: .utf8)
        host.editRules()
        host.acceptProposal()
        await settle(host)
        XCTAssertEqual(opened.map(\.lastPathComponent), [AuditRules.fileName])
        XCTAssertEqual(try String(contentsOf: rulesFile, encoding: .utf8), edited)
        XCTAssertEqual(host.run?.layers?.layers, ["Everything"])
        XCTAssertEqual(host.run?.layers?.unassigned, ["Scripts/tool.swift"], "a file that matches no layer is listed")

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
        func write(_ path: String, _ text: String, executable: Bool = false) throws {
            let url = root.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
            if executable { try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path) }
        }
        func engine(branches: Int) -> String {
            "export function reconcile(value: number): number {\n"
                + (0..<branches).map { "  if (value === \($0)) { return \($0) }" }.joined(separator: "\n") + "\n  return -1\n}\n"
        }
        try write("src/engine.ts", engine(branches: 14))
        try write("src/cart.ts", "var total = 1\nexport const cart = () => total\n")
        // The project's own tools: one that reports and ends with a code as linters do, one that fails.
        try write("node_modules/.bin/eslint", "#!/bin/sh\nprintf '[{\"filePath\":\"%s/src/cart.ts\",\"messages\":[{\"ruleId\":\"no-var\",\"severity\":2,"
                  + "\"message\":\"Unexpected var.\",\"line\":1}]}]' \"$PWD\"\nexit 1\n", executable: true)
        try write("node_modules/.bin/jscpd", "#!/bin/sh\necho 'boom' >&2\nexit 3\n", executable: true)
        func settle(_ host: AuditHost) async {
            for _ in 0..<1500 where host.stage != nil { try? await Task.sleep(nanoseconds: 20_000_000) }
        }

        let host = makeHost(root)
        host.prepare(root)
        XCTAssertTrue(host.toolsOn.isEmpty, "every tool is off until the person turns it on")
        host.start()
        await settle(host)
        let first = try XCTUnwrap(host.run)
        XCTAssertNil(first.previous, "a first run has nothing before it")
        XCTAssertNil(first.tools, "no tool ran")
        XCTAssertEqual(first.controlNumbers(findings: []).totals.complexityWarning, 1)

        // The tools are looked for, not run; the choice is the project's and is read again.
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
        try write("src/engine.ts", engine(branches: 3))
        host.start()
        await settle(host)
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

        // The report goes where the person said, and names what ran and what did not.
        let report = root.appendingPathComponent("docs/audit.md")
        try fm.createDirectory(at: report.deletingLastPathComponent(), withIntermediateDirectories: true)
        host.writeReport(to: report)
        XCTAssertEqual(host.reportNotice, "Report saved: docs/audit.md")
        let text = try String(contentsOf: report, encoding: .utf8)
        XCTAssertTrue(text.hasPrefix("# Audit report: \(root.lastPathComponent)\n"))
        XCTAssertTrue(text.contains("| Functions over complexity 10 | 0 | 1 | −1 better |"), text)
        XCTAssertTrue(text.contains("- jscpd: failed: exit 3: boom."))
        XCTAssertTrue(text.contains("### ESLint: 1 error · 0 warnings"))

        // A tool that is turned off no longer runs; cancelling a run ends the tool and keeps the previous result.
        host.set(.jscpd, on: false)
        try write("node_modules/.bin/eslint", "#!/bin/sh\nsleep 60\n", executable: true)
        host.start()
        for _ in 0..<1500 where host.stage != .tool("ESLint") { try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(host.stage, .tool("ESLint"))
        host.cancel()
        XCTAssertNil(host.stage)
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(host.run, second, "a cancelled run changes nothing")
    }

    @MainActor func testSemanticPassFindingsAndTheThreeChoices() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("audit-pass-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        for folder in ["App/Cart", "App/Sync", "App/UI"] {
            try fm.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        func source(_ type: String, branches: Int) -> String {
            let lines = (0..<branches).map { "        if value == \($0) { return \($0) }" }.joined(separator: "\n")
            return "struct \(type) {\n    func work(_ value: Int) -> Int {\n\(lines)\n        return -1\n    }\n}\n"
        }
        try source("Engine", branches: 12).write(to: root.appendingPathComponent("App/Sync/Engine.swift"), atomically: true, encoding: .utf8)
        try source("Store", branches: 6).write(to: root.appendingPathComponent("App/Cart/Store.swift"), atomically: true, encoding: .utf8)
        try source("Screen", branches: 2).write(to: root.appendingPathComponent("App/UI/Screen.swift"), atomically: true, encoding: .utf8)

        let suite = "audit-pass-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let features = FeatureStore(settings: Settings(defaults))
        features.setup(root: root)
        features.reloadSync()
        defer { features.reset() }
        let assistant = AuditAssistant(root: root)
        var opened: [URL] = []
        let host = makeHost(root, features: features, assistant: assistant) { opened.append($0) }

        let script = AuditScript()
        AIAssistantRunner.setTestRunner { request, _, _ in
            try CLICompletion.Result(text: "", structured: try await script.answer(request), inputTokens: 0, outputTokens: 0, costUSD: nil)
        }
        defer { AIAssistantRunner.setTestRunner(nil) }
        func wait(_ what: String, until done: () -> Bool) async {
            for _ in 0..<500 where !done() { try? await Task.sleep(nanoseconds: 20_000_000) }
            XCTAssertTrue(done(), what)
        }
        func finding(_ title: String, _ principle: String, path: String, lines: ClosedRange<Int>) -> [String: Any] {
            ["title": title, "severity": "high", "effort": "M", "principle": principle,
             "evidence": [["path": path, "start_line": lines.lowerBound, "end_line": lines.upperBound]],
             "recommendation": "Move the rule into one place.", "acceptance": "copies of the rule = 1 (now 12)"]
        }

        host.prepare(root)
        XCTAssertNil(host.passPlan, "REQ-005: there is nothing to read before the project is measured")
        host.start()
        await wait("the measurement ends") { host.stage == nil }

        // REQ-005: before it starts, the pass says what it will read and who reads it; nothing is called.
        let plan = try XCTUnwrap(host.passPlan)
        XCTAssertEqual(plan.slices.map(\.files), [["App/Sync/Engine.swift"], ["App/Cart/Store.swift"], ["App/UI/Screen.swift"]],
                       "one slice per module, the most complex file first")
        XCTAssertEqual(plan.files, 3)
        XCTAssertFalse(plan.assistant.isEmpty)
        host.fileLimit = 2
        XCTAssertEqual(host.passPlan?.files, 2, "REQ-005: the person chooses how many files are read")
        host.fileLimit = AuditFindings.defaultFileCount
        XCTAssertTrue(script.seen.isEmpty)
        XCTAssertNil(host.findings.date)

        // The engine slice answers with one real finding and one whose lines do not exist; the store slice fails; the screen has nothing.
        script.set(findings: ["App/Sync/Engine.swift": [finding("Engine repeats the rule twelve times", "duplication", path: "App/Sync/Engine.swift", lines: 3...14),
                                                        finding("Invented", "naming", path: "App/Sync/Engine.swift", lines: 400...410)]],
                   failing: ["App/Cart/Store.swift"],
                   verdicts: [["index": 1, "verdict": "confirmed", "reason": "Lines 3 to 14 are the same comparison."]])
        host.startPass()
        XCTAssertNotNil(host.pass)
        await wait("the pass ends") { host.pass == nil }
        XCTAssertEqual(host.findings.slices.map(\.state), [.read, .failed, .read], "REQ-005: a failed slice does not lose the others")
        XCTAssertEqual(host.findings.slices[1].problem, "The assistant returned no answer.")
        XCTAssertEqual(host.findings.dropped, 1, "REQ-005: a finding whose lines do not exist is dropped and counted")
        XCTAssertEqual(host.findings.findings.map(\.title), ["Engine repeats the rule twelve times"])
        let key = try XCTUnwrap(host.findings.findings.first?.key)
        XCTAssertEqual(key, "duplication|App/Sync/Engine.swift|Engine.work")
        XCTAssertEqual(host.findings.findings[0].verdict, .confirmed)
        XCTAssertEqual(host.findings.findings[0].verdictReason, "Lines 3 to 14 are the same comparison.")
        XCTAssertEqual(host.findings.assistant, plan.assistant)
        // Three reads and one check (only the slice with a finding is checked), each reading the project folder only.
        XCTAssertEqual(script.seen.map(\.label).sorted(), ["Audit: check findings", "Audit: read a slice", "Audit: read a slice", "Audit: read a slice"])
        XCTAssertTrue(script.seen.allSatisfy { $0.readableFolder == root && $0.extraReadableFolders.isEmpty && $0.jsonSchema != nil && !$0.allowWeb })
        XCTAssertEqual(try fm.subpathsOfDirectory(atPath: root.path).filter { $0.hasPrefix(".dde/audit") || $0.hasPrefix("docs") }.sorted(),
                       [".dde/audit", ".dde/audit/findings.json", ".dde/audit/last-run.json"], "REQ-006: nothing is recorded without the person")
        XCTAssertTrue(assistant.prompts.isEmpty, "REQ-006: nothing is sent without the person")

        // REQ-006: a measured item becomes a finding, once.
        let work = try XCTUnwrap(host.run?.functions.first { $0.name == "Engine.work" })
        let measured = host.makeFinding(function: work)
        XCTAssertEqual(host.makeFinding(function: work), measured)
        XCTAssertEqual(host.findings.findings.map(\.label), ["F-001", "F-002"])
        XCTAssertEqual(host.findings.findings[1].measured, true)

        // Keep, for both at once.
        host.keep([key, measured])
        XCTAssertEqual(host.findings.findings.map(\.decision), [.kept, .kept])

        // Record as a bug: the project's own store writes it, with the evidence and the count; twice is one bug, and the second opens it.
        host.record([key], as: .bug)
        await wait("the bug is recorded") { host.findings.findings[0].decision != .kept }
        guard case .recorded(.bug, let bugID, let bugPath) = host.findings.findings[0].decision else { return XCTFail("not recorded as a bug") }
        let bugURL = root.appendingPathComponent(bugPath)
        let report = try String(contentsOf: bugURL, encoding: .utf8)
        XCTAssertEqual(FrontMatter.split(report).0.string("audit_key"), key)
        XCTAssertEqual(FrontMatter.split(report).0.string("severity"), "high")
        XCTAssertTrue(report.contains("- `App/Sync/Engine.swift:3-14`") && report.contains("copies of the rule = 1 (now 12)"))
        XCTAssertEqual(features.bugs.map(\.key), [bugID])
        XCTAssertTrue(opened.isEmpty)
        host.record([key], as: .bug)
        await wait("the existing bug is opened") { !opened.isEmpty }
        XCTAssertEqual(opened.map(\.standardizedFileURL.path), [bugURL.standardizedFileURL.path])
        XCTAssertEqual(features.bugs.count, 1)

        // The saved findings are read again by a new window; without them, the bug is still found by its key.
        let reopened = makeHost(root, features: features, assistant: assistant) { opened.append($0) }
        reopened.prepare(root)
        XCTAssertEqual(reopened.findings, host.findings)
        try fm.removeItem(at: AuditHost.findingsFile(root))
        let fresh = makeHost(root, features: features, assistant: assistant) { opened.append($0) }
        fresh.prepare(root)
        XCTAssertTrue(fresh.findings.findings.isEmpty)
        fresh.start()
        await wait("measured again") { fresh.stage == nil && fresh.run != nil }
        script.set(findings: ["App/Sync/Engine.swift": [finding("The same rule, worded anew", "duplication", path: "App/Sync/Engine.swift", lines: 5...9)]])
        fresh.startPass()
        await wait("the second pass ends") { fresh.pass == nil && fresh.findings.date != nil }
        XCTAssertEqual(fresh.findings.findings.map(\.key), [key], "the same place and principle is the same finding")
        XCTAssertEqual(fresh.findings.findings[0].verdict, .notChecked, "REQ-005: not confirmed unless the second call says so")
        fresh.record([key], as: .bug)
        await wait("the bug is found by its key") { fresh.findings.findings[0].decision != .undecided }
        XCTAssertEqual(fresh.findings.findings[0].decision, .recorded(kind: .bug, id: bugID, path: bugPath))
        XCTAssertEqual(features.bugs.count, 1, "REQ-006: recording the same finding twice makes no second record")

        // Record as a feature.
        let second = fresh.makeFinding(function: work)
        fresh.record([second], as: .feature)
        await wait("the feature is recorded") { fresh.findings.findings.first { $0.key == second }?.decision != .undecided }
        guard case .recorded(.feature, let slug, let overview)? = fresh.findings.findings.first(where: { $0.key == second })?.decision else {
            return XCTFail("not recorded as a feature")
        }
        XCTAssertEqual(features.feature(slug)?.front.string("audit_key"), second)
        XCTAssertTrue(try String(contentsOf: root.appendingPathComponent(overview), encoding: .utf8).contains("complexity of Engine.work ≤ 10 (now 13)"))
        fresh.record([second], as: .feature)
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(features.features.count, 1)

        // Fix: nothing is sent while the assistant works; then both go in one request with their evidence and counts.
        assistant.assistantIsBusy = true
        fresh.fix([key, second])
        XCTAssertTrue(assistant.prompts.isEmpty)
        XCTAssertNotNil(fresh.findingsProblem)
        XCTAssertEqual(fresh.findings.findings[0].decision, .recorded(kind: .bug, id: bugID, path: bugPath), "a request that was not sent changes no decision")
        assistant.assistantIsBusy = false
        fresh.fix([key, second])
        XCTAssertNil(fresh.findingsProblem)
        XCTAssertEqual(assistant.prompts.count, 1)
        let request = try XCTUnwrap(assistant.prompts.first)
        for part in ["F-001", "F-002", "App/Sync/Engine.swift:5-9", "App/Sync/Engine.swift:2", "copies of the rule = 1 (now 12)", "complexity of Engine.work ≤ 10 (now 13)"] {
            XCTAssertTrue(request.contains(part), part)
        }
        XCTAssertEqual(fresh.findings.findings.map(\.decision), [.sent(assistant: "Claude Code"), .sent(assistant: "Claude Code")])

        // REQ-005: a cancelled pass keeps what there was and marks its slices not read.
        let before = fresh.findings.findings
        script.set(findings: [:], hold: true)
        fresh.startPass()
        await wait("the slices are being read") { script.seen.filter { $0.label == "Audit: read a slice" }.count >= 4 + 1 }
        fresh.cancelPass()
        XCTAssertEqual(fresh.pass?.cancelling, true)
        await wait("the cancelled pass ends") { fresh.pass == nil }
        XCTAssertEqual(fresh.findings.slices.map(\.state), [.notRead, .notRead, .notRead])
        XCTAssertEqual(fresh.findings.findings, before)

        // REQ-006: a finding that is not found again is shown as gone and keeps its decision.
        script.set(findings: [:])
        fresh.startPass()
        await wait("the last pass ends") { fresh.pass == nil && fresh.findings.slices.allSatisfy { $0.state == .read } }
        XCTAssertEqual(fresh.findings.findings.map(\.gone), [true, false], "the assistant's finding is gone; the measured one is still over its threshold")
        XCTAssertEqual(fresh.findings.findings[0].decision, .sent(assistant: "Claude Code"))
    }

    /// REQ-011, REQ-012, REQ-015: a rule is turned off and given its own limit, a problem is ignored, the chosen problems become
    /// a plan whose step is done when the code is corrected, and a watched project reports what a saved file changed.
    @MainActor func testRulesWatchFeedAndPlan() async throws {
        // Under the home folder: the temporary folder is behind a link, and the file events name its real path.
        let root = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".markview-audit-watch-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        try fm.createDirectory(at: root.appendingPathComponent("App/Sync"), withIntermediateDirectories: true)
        func engine(branches: Int, swallow: Bool) -> String {
            let lines = (0..<branches).map { "        if value == \($0) { return \($0) }" }.joined(separator: "\n")
            return "struct Engine {\n    func reconcile(_ value: Int) -> Int {\n\(lines)\n        return -1\n    }\n"
                + (swallow ? "    func load() {\n        do { try read() } catch {}\n    }\n    func read() throws {}\n" : "") + "}\n"
        }
        func write(_ text: String) throws {
            try text.write(to: root.appendingPathComponent("App/Sync/Engine.swift"), atomically: true, encoding: .utf8)
        }
        func wait(_ what: String, until done: () -> Bool) async {
            for _ in 0..<750 where !done() { try? await Task.sleep(nanoseconds: 20_000_000) }
            XCTAssertTrue(done(), what)
        }
        try write(engine(branches: 12, swallow: true))

        let host = makeHost(root)
        defer { host.close() }
        host.prepare(root)
        host.start()
        await wait("the first check ends") { host.stage == nil && host.run != nil }
        XCTAssertEqual(Set(host.problems.map(\.rule)), [.complexFunction, .swallowedError])
        XCTAssertTrue(host.feed.events.isEmpty, "the first check has nothing to compare with")
        let complex = try XCTUnwrap(host.problems.first { $0.rule == .complexFunction })
        let swallowed = try XCTUnwrap(host.problems.first { $0.rule == .swallowedError })
        XCTAssertEqual(swallowed.line, 18)

        // REQ-011: a rule's limit is the project's own, and a rule can be off.
        host.set(.complexFunction, warning: 20, high: 30)
        await wait("the rules are applied again") { host.stage == nil && !host.problems.contains { $0.rule == .complexFunction } }
        host.set(.complexFunction, warning: 10, high: 20)
        await wait("the limit is back") { host.stage == nil && host.problems.contains { $0.rule == .complexFunction } }
        host.set(.swallowedError, on: false)
        XCTAssertEqual(host.problems.map(\.rule), [.complexFunction], "a rule that is off reports nothing")
        host.set(.swallowedError, on: true)
        host.ignore([complex.key])
        XCTAssertEqual(host.problems.map(\.rule), [.swallowedError], "an ignored problem is not listed")
        let reopened = makeHost(root)
        reopened.prepare(root)
        XCTAssertEqual(reopened.settings, host.settings, "the rules of a project are saved with it")
        XCTAssertEqual(reopened.problems.map(\.rule), [.swallowedError])
        host.restoreIgnored()
        XCTAssertEqual(host.problems.count, 2)

        // REQ-015: the chosen problems become a plan, safety first; nothing is sent to an assistant.
        host.addToPlan(Set(host.problems.map(\.key)))
        XCTAssertEqual(host.plan.steps.map(\.group), [.safety, .cleanCode])
        XCTAssertEqual(host.plan.steps.map { host.open($0) }, [1, 1])
        XCTAssertTrue(host.planText.contains("App/Sync/Engine.swift"))

        // REQ-012: a watched project is checked when a file is saved, and what changed is listed.
        host.setWatching(true)
        XCTAssertTrue(host.watching)
        try? await Task.sleep(nanoseconds: 600_000_000)
        try write(engine(branches: 12, swallow: false))
        await wait("the saved file is checked") { !host.problems.contains { $0.rule == .swallowedError } }
        XCTAssertEqual(host.feed.events.map { "\($0.kind.rawValue) \($0.problem.rule.rawValue)" }, ["fixed swallowedError"])
        XCTAssertEqual(host.plan.steps.map { host.open($0) }, [0, 1], "a step is done when the check no longer finds its problems")
        try write(engine(branches: 24, swallow: false))
        await wait("the worse function is noticed") { host.feed.events.count == 2 }
        XCTAssertEqual(host.feed.events.first.map { "\($0.kind.rawValue) \($0.problem.rule.rawValue) \($0.problem.value ?? 0)" }, "worse complexFunction 25")
        XCTAssertNotNil(host.lastCheck)

        // The choice to watch and the feed are the project's: another window finds them.
        let later = makeHost(root)
        defer { later.close() }
        later.prepare(root)
        XCTAssertTrue(later.watching)
        XCTAssertEqual(later.feed.events.count, 2)
        XCTAssertEqual(later.plan, host.plan)
        host.setWatching(false)
        try write(engine(branches: 3, swallow: false))
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        XCTAssertEqual(host.feed.events.count, 2, "a project that is not watched is checked only on request")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: ProjectPaths.auditFolder(root).path).sorted(),
                       ["feed.json", "last-run.json", "plan.json", "rule-settings.json", "watch.json"], "REQ-009: the only writes are under .dde/audit")
    }

    /// REQ-010, pull request scope: a branch is audited against the default branch without a checkout, what it introduced is told
    /// apart from what was there, and the change keeps its own run and findings.
    @MainActor func testAChangeIsAuditedWithoutCheckoutAndKeepsItsOwnFindings() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("audit-change-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root.appendingPathComponent("App"), withIntermediateDirectories: true)
        @discardableResult func git(_ arguments: [String]) async -> String {
            let result = await Subprocess.run(SubprocessSpec(
                executable: "git", arguments: ["-C", root.path, "-c", "user.name=Audit", "-c", "user.email=audit@example.com",
                                               "-c", "commit.gpgsign=false"] + arguments, timeout: 30))
            XCTAssertTrue(result.succeeded, "git \(arguments.joined(separator: " ")): \(result.stderr)")
            return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func engine(work: Int, firstOfOld: String) -> String {
            func branches(_ count: Int, first: String? = nil) -> String {
                (0..<count).map { $0 == 0 && first != nil ? "        if value == 0 { return \(first!) }" : "        if value == \($0) { return \($0) }" }
                    .joined(separator: "\n")
            }
            return "struct Engine {\n    func work(_ value: Int) -> Int {\n\(branches(work))\n        return -1\n    }\n"
                + "    func old(_ value: Int) -> Int {\n\(branches(12, first: firstOfOld))\n        return -2\n    }\n}\n"
        }
        let enginePath = root.appendingPathComponent("App/Engine.swift")
        await git(["init", "-q", "-b", "main"])
        try engine(work: 8, firstOfOld: "0").write(to: enginePath, atomically: true, encoding: .utf8)
        try "# Notes\n".write(to: root.appendingPathComponent("NOTES.md"), atomically: true, encoding: .utf8)
        await git(["add", "."])
        await git(["commit", "-q", "-m", "Engine"])
        await git(["checkout", "-q", "-b", "feature"])
        try engine(work: 11, firstOfOld: "100").write(to: enginePath, atomically: true, encoding: .utf8)
        try "func fresh() {}\n".write(to: root.appendingPathComponent("App/New.swift"), atomically: true, encoding: .utf8)
        try "# Notes\n\nMore.\n".write(to: root.appendingPathComponent("NOTES.md"), atomically: true, encoding: .utf8)
        await git(["add", "."])
        await git(["commit", "-q", "-m", "Work grows"])
        let featureCommit = await git(["rev-parse", "HEAD"])
        await git(["checkout", "-q", "main"])

        let assistant = AuditAssistant(root: root)
        let host = makeHost(root, assistant: assistant)
        let script = AuditScript()
        AIAssistantRunner.setTestRunner { request, _, _ in
            try CLICompletion.Result(text: "", structured: try await script.answer(request), inputTokens: 0, outputTokens: 0, costUSD: nil)
        }
        defer { AIAssistantRunner.setTestRunner(nil) }
        func wait(_ what: String, until done: () -> Bool) async {
            for _ in 0..<500 where !done() { try? await Task.sleep(nanoseconds: 20_000_000) }
            XCTAssertTrue(done(), what)
        }

        // Choosing the scope lists the changes and writes nothing.
        host.prepare(root)
        host.show(mode: .change)
        await wait("the changes are listed") { !host.listingChanges }
        XCTAssertEqual(host.changeSources.map(\.id), ["local", "rev:feature"], "this checkout, then the other branches; no pull request without GitHub")
        XCTAssertEqual(host.changeSource?.id, "local", "before a commit: the scope opens on the working copy")
        let branch = try XCTUnwrap(host.changeSources.last)
        host.choose(change: branch)
        XCTAssertNil(host.change)
        XCTAssertNil(host.stage, "REQ-001: choosing a change reads nothing")
        XCTAssertFalse(fm.fileExists(atPath: ProjectPaths.auditFolder(root).path))

        host.startChange()
        XCTAssertEqual(host.stage, .change)
        await wait("the change is read") { host.stage == nil }
        let change = try XCTUnwrap(host.change)
        XCTAssertNil(host.changeProblem)
        XCTAssertEqual([change.baseName, change.head], ["main", String(featureCommit.prefix(8))])
        XCTAssertEqual(change.files.map(\.path), ["App/Engine.swift", "App/New.swift"])
        XCTAssertEqual(change.files.map(\.status), [.modified, .added])
        XCTAssertEqual(change.notMeasured, 1, "the changed document is counted, not measured")
        let functions = Dictionary(uniqueKeysWithValues: change.functions.map { ($0.name, $0) })
        XCTAssertEqual(Set(functions.keys), ["Engine.work", "Engine.old", "fresh"])
        XCTAssertEqual([functions["Engine.work"]?.before?.complexity, functions["Engine.work"]?.after?.complexity], [9, 12])
        XCTAssertEqual(functions["Engine.work"]?.origin, .introduced, "the change took it past complexity 10")
        XCTAssertEqual(functions["Engine.old"]?.origin, .preExisting, "over the threshold before and after")
        XCTAssertEqual(change.count(.introduced).functions, 1)
        // The working copy stays as it is: still on main, with nothing changed and the branch's file not in it.
        let branchNow = await git(["rev-parse", "--abbrev-ref", "HEAD"])
        let statusNow = await git(["status", "--porcelain", "--", ".", ":(exclude).dde"])
        XCTAssertEqual([branchNow, statusNow], ["main", ""], "REQ-010: nothing is checked out")
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("App/New.swift").path))
        // Saved apart from the project's run, which does not exist.
        let folder = AuditHost.changeFolder(root, source: branch)
        XCTAssertTrue(fm.fileExists(atPath: folder.appendingPathComponent("run.json").path))
        XCTAssertFalse(fm.fileExists(atPath: AuditHost.runFile(root).path))

        // The pass reads the change: the listing is in the request, and a finding is the change's only when the reviewer says
        // so and its evidence touches a changed line.
        XCTAssertEqual(host.passPlan?.slices.map(\.files), [["App/Engine.swift", "App/New.swift"]])
        func finding(_ title: String, lines: ClosedRange<Int>, introduced: Bool) -> [String: Any] {
            ["title": title, "severity": "medium", "effort": "S", "principle": "duplication",
             "evidence": [["path": "App/Engine.swift", "start_line": lines.lowerBound, "end_line": lines.upperBound]],
             "recommendation": "Use a table.", "acceptance": "comparisons = 1 (now 11)", "introduced": introduced]
        }
        script.set(findings: ["App/Engine.swift": [finding("work repeats the comparison", lines: 3...13, introduced: true),
                                                   finding("old repeats it too", lines: 20...22, introduced: true)]],
                   verdicts: [["index": 1, "verdict": "confirmed", "reason": "Eleven equal lines."]])
        host.startPass()
        await wait("the pass ends") { host.pass == nil && host.stage == nil && host.findings.date != nil }
        XCTAssertEqual(host.findings.findings.map(\.title), ["work repeats the comparison", "old repeats it too"])
        XCTAssertEqual(host.findings.findings.map(\.preExisting), [false, true], "REQ-010: a problem outside the changed lines predates the change")
        XCTAssertEqual(host.findings.findings.map(\.verdict), [.confirmed, .notChecked])
        let read = try XCTUnwrap(script.seen.first { $0.label == "Audit: read a slice" })
        XCTAssertTrue(read.prompt.contains("=== App/Engine.swift (") && read.prompt.contains("+   17          if value == 0 { return 100 }"),
                      "the changed lines are in the request, numbered and marked")
        XCTAssertTrue(read.prompt.contains("trust the listing below, not the folder"), "the folder is at another revision")
        let check = try XCTUnwrap(script.seen.first { $0.label == "Audit: check findings" })
        XCTAssertTrue(check.prompt.contains("=== App/Engine.swift ("), "the check reads the cited lines from the listing, not from the folder")
        XCTAssertTrue(fm.fileExists(atPath: folder.appendingPathComponent("findings.json").path))
        XCTAssertFalse(fm.fileExists(atPath: AuditHost.findingsFile(root).path), "REQ-010: the change's findings are not the project's")

        // A fix request says which revision the lines belong to.
        let key = try XCTUnwrap(host.findings.findings.first?.key)
        host.fix([key])
        XCTAssertTrue(assistant.prompts.first?.contains("Branch feature vs main, which may not be what is checked out here") == true)

        // The project's findings are its own; the change's are shown again when it is chosen, by a new window too.
        let saved = host.findings
        host.show(mode: .project)
        XCTAssertTrue(host.findings.findings.isEmpty)
        let reopened = makeHost(root, assistant: assistant)
        reopened.prepare(root)
        reopened.show(mode: .change)
        reopened.choose(change: branch)
        // The pass read the change again, so the saved audit is the one the host shows now (its time may be a second later).
        XCTAssertEqual(reopened.change, host.change)
        XCTAssertEqual(reopened.findings, saved)

        // This checkout: commits, uncommitted changes and new files, read from the folder.
        try engine(work: 8, firstOfOld: "7").write(to: enginePath, atomically: true, encoding: .utf8)
        try "func untracked() {}\n".write(to: root.appendingPathComponent("App/Untracked.swift"), atomically: true, encoding: .utf8)
        let local = try XCTUnwrap(reopened.changeSources.first ?? host.changeSources.first)
        reopened.choose(change: local)
        XCTAssertTrue(reopened.findings.findings.isEmpty, "another change has its own findings")
        reopened.startChange()
        await wait("this checkout is read") { reopened.stage == nil }
        let working = try XCTUnwrap(reopened.change)
        XCTAssertNil(working.head, "the working copy has no commit of its own")
        XCTAssertEqual(working.files.map(\.path), ["App/Engine.swift", "App/Untracked.swift"])
        XCTAssertEqual(working.functions.map(\.name).sorted(), ["Engine.old", "untracked"])
    }

    /// Manual: one real semantic pass by the project's assistant over a folder, with the installed CLI's login and allowance.
    /// `TEST_RUNNER_MARKVIEW_MANUAL_AUDIT=1 TEST_RUNNER_MARKVIEW_MANUAL_AUDIT_ROOT=<folder>`, and `..._AUDIT_CHANGE=rev:<branch>` to read a
    /// change of it; the folder gets `.dde/audit` only.
    @MainActor func testManualLiveSemanticPass() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["MARKVIEW_MANUAL_AUDIT"] == "1" else { throw XCTSkip("The manual live semantic pass is not enabled.") }
        let root = URL(fileURLWithPath: try XCTUnwrap(env["MARKVIEW_MANUAL_AUDIT_ROOT"]), isDirectory: true)
        let fm = FileManager.default
        func sources() throws -> [String: Data] {
            var all: [String: Data] = [:]
            for path in try fm.subpathsOfDirectory(atPath: root.path) where !path.hasPrefix(".dde") && !path.hasPrefix(".git/") {
                var isDirectory: ObjCBool = false
                let url = root.appendingPathComponent(path)
                if fm.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue { all[path] = try Data(contentsOf: url) }
            }
            return all
        }
        let before = try sources()
        AIAssistantRunner.setTestRunner { request, delta, activity in
            try await CLICompletion.run(request, onDelta: delta, onActivity: activity)
        }
        defer { AIAssistantRunner.setTestRunner(nil) }
        let host = makeHost(root)
        host.prepare(root)
        if let change = env["MARKVIEW_MANUAL_AUDIT_CHANGE"] {
            // `..._AUDIT_CHANGE=rev:<branch>` (or `local`): the pass reads that change instead of the project.
            host.show(mode: .change)
            for _ in 0..<200 where host.listingChanges || host.changeSources.isEmpty { try? await Task.sleep(nanoseconds: 50_000_000) }
            host.choose(change: try XCTUnwrap(host.changeSources.first { $0.id == change }, "the change is in the list"))
            host.startChange()
        } else {
            host.start()
        }
        for _ in 0..<600 where host.stage != nil { try? await Task.sleep(nanoseconds: 50_000_000) }
        let plan = try XCTUnwrap(host.passPlan)
        print("AUDIT-LIVE plan: \(plan.files) files, \(plan.slices.count) slices, \(plan.assistant)")
        host.startPass()
        // A change is read again before its pass, so the pass starts when that reading ends.
        while host.stage != nil || host.pass != nil { try? await Task.sleep(nanoseconds: 200_000_000) }
        XCTAssertFalse(host.findings.slices.isEmpty, "the pass ran")
        for slice in host.findings.slices { print("AUDIT-LIVE slice \(slice.id) \(slice.files) \(slice.state.rawValue) \(slice.problem)") }
        for finding in host.findings.ordered {
            print("AUDIT-LIVE \(finding.label) [\(finding.severity.rawValue)/\(finding.effort.rawValue)/\(finding.principle.rawValue)] \(finding.verdict.rawValue) pre-existing=\(String(describing: finding.preExisting)): "
                  + "\(finding.title) | \(finding.evidence.map(\.text).joined(separator: ", ")) | done when: \(finding.acceptance) | \(finding.verdictReason)")
        }
        print("AUDIT-LIVE dropped \(host.findings.dropped)")
        XCTAssertTrue(host.findings.slices.allSatisfy { $0.state == .read }, "every slice is read by the real assistant")
        XCTAssertTrue(host.findings.findings.allSatisfy { $0.verdict != .notChecked }, "every finding has the second call's answer")
        XCTAssertEqual(try sources(), before, "REQ-005: the assistant changes nothing in the project")
    }
}
