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
        return ["findings": findings.first { request.prompt.contains("- " + $0.key + " (") }?.value ?? []]
    }
}

/// The Audit tool's host over a real folder (Project Audit REQ-001, REQ-003, REQ-005, REQ-006, REQ-007, REQ-009, REQ-010).
final class AuditHostTests: XCTestCase {
    @MainActor private func makeHost(_ root: URL, features: FeatureStore? = nil, assistant: AuditAssistant? = nil,
                                     open: @escaping (URL) -> Void = { _ in }) -> AuditHost {
        AuditHost(project: AuditProject(root: root), features: features ?? FeatureStore(), assistants: assistant ?? AuditAssistant(root: root), open: open)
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
        let reconcile = try XCTUnwrap(run.functionsOverThreshold(of: host.scopePaths, tests: false).first)
        XCTAssertEqual([reconcile.name, "\(reconcile.complexity)", "\(reconcile.line)"], ["Engine.reconcile", "13", "2"])
        XCTAssertNil(host.problem)
        let written = try fm.subpathsOfDirectory(atPath: root.path).filter { $0.hasPrefix(".dde") }.sorted()
        XCTAssertEqual(written, [".dde", ".dde/audit", ".dde/audit/last-run.json"], "REQ-009: the only writes are under .dde/audit")

        // REQ-010: a module is a view over the run.
        XCTAssertEqual(run.modules, ["App/Cart", "App/Sync", "App/UI"])
        host.show(module: "App/Cart")
        XCTAssertEqual(host.scopePaths, ["App/Cart/Store.swift"])
        XCTAssertTrue(run.functionsOverThreshold(of: host.scopePaths, tests: false).isEmpty)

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
        XCTAssertTrue(host.scope.isEmpty)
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
        host.show(module: "App/Cart")
        XCTAssertEqual(host.passPlan?.slices.map(\.files), [["App/Cart/Store.swift"]], "REQ-010: a pass reads the chosen modules")
        host.show(module: nil)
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

    /// Manual: one real semantic pass by the project's assistant over a folder, with the installed CLI's login and allowance.
    /// `TEST_RUNNER_MARKVIEW_MANUAL_AUDIT=1 TEST_RUNNER_MARKVIEW_MANUAL_AUDIT_ROOT=<folder>`; the folder gets `.dde/audit` only.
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
        host.start()
        for _ in 0..<600 where host.stage != nil { try? await Task.sleep(nanoseconds: 50_000_000) }
        let plan = try XCTUnwrap(host.passPlan)
        print("AUDIT-LIVE plan: \(plan.files) files, \(plan.slices.count) slices, \(plan.assistant)")
        host.startPass()
        while host.pass != nil { try? await Task.sleep(nanoseconds: 200_000_000) }
        for slice in host.findings.slices { print("AUDIT-LIVE slice \(slice.id) \(slice.files) \(slice.state.rawValue) \(slice.problem)") }
        for finding in host.findings.ordered {
            print("AUDIT-LIVE \(finding.label) [\(finding.severity.rawValue)/\(finding.effort.rawValue)/\(finding.principle.rawValue)] \(finding.verdict.rawValue): "
                  + "\(finding.title) | \(finding.evidence.map(\.text).joined(separator: ", ")) | done when: \(finding.acceptance) | \(finding.verdictReason)")
        }
        print("AUDIT-LIVE dropped \(host.findings.dropped)")
        XCTAssertTrue(host.findings.slices.allSatisfy { $0.state == .read }, "every slice is read by the real assistant")
        XCTAssertTrue(host.findings.findings.allSatisfy { $0.verdict != .notChecked }, "every finding has the second call's answer")
        XCTAssertEqual(try sources(), before, "REQ-005: the assistant changes nothing in the project")
    }
}
