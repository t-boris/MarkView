import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The project of a semantic pass check and the stand-ins around it.
private struct AuditPassScene {
    let root: URL
    let features: FeatureStore
    let assistant: AuditAssistant
    let script: AuditScript
    let opened: AuditOpenedLog
}

extension AuditHostTests {
    @MainActor func testSemanticPassFindingsAndTheThreeChoices() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("audit-pass-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        try writeModulesOfDifferentComplexity(in: root)

        let suite = "audit-pass-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let features = FeatureStore(settings: Settings(defaults))
        features.setup(root: root)
        features.reloadSync()
        defer { features.reset() }
        let scene = AuditPassScene(root: root, features: features, assistant: AuditAssistant(root: root), script: AuditScript(),
                                   opened: AuditOpenedLog())
        let script = scene.script, assistant = scene.assistant
        let host = makeHost(in: scene)

        AIAssistantRunner.setTestRunner { request, _, _ in
            try CLICompletion.Result(text: "", structured: try await script.answer(request), inputTokens: 0, outputTokens: 0, costUSD: nil)
        }
        defer { AIAssistantRunner.setTestRunner(nil) }
        host.prepare(root)
        XCTAssertNil(host.passPlan, "REQ-005: there is nothing to read before the project is measured")
        host.start()
        await waitUntil("the measurement ends") { host.stage == nil }

        let assistantName = try assertPlanIsToldBeforeThePass(host, script: script)
        let key = try await assertPassKeepsWhatTheSlicesGave(host, assistantName: assistantName, in: scene)
        XCTAssertTrue(assistant.prompts.isEmpty, "REQ-006: nothing is sent without the person")

        let (work, measured) = try assertMeasuredItemBecomesOneFinding(host)
        // Keep, for both at once.
        host.keep([key, measured])
        XCTAssertEqual(host.findings.findings.map(\.decision), [.kept, .kept])

        guard let bug = try await assertBugIsRecordedOnce(host, key: key, in: scene) else { return }
        let fresh = try await assertFindingsAreRecognisedByKey(host, key: key, bug: bug, in: scene)
        guard let second = try await assertFeatureIsRecordedOnce(fresh, work: work, in: scene) else { return }
        try assertFixGoesInOneRequest(fresh, keys: [key, second], bug: bug, assistant: assistant)
        try await assertCancelledAndRepeatedPasses(fresh, script: script)
    }

    @MainActor private func makeHost(in scene: AuditPassScene) -> AuditHost {
        makeHost(scene.root, features: scene.features, assistant: scene.assistant) { scene.opened.urls.append($0) }
    }

    private func writeModulesOfDifferentComplexity(in root: URL) throws {
        let fm = FileManager.default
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
    }

    private func passFinding(_ title: String, _ principle: String, path: String, lines: ClosedRange<Int>) -> [String: Any] {
        ["title": title, "severity": "high", "effort": "M", "principle": principle,
         "evidence": [["path": path, "start_line": lines.lowerBound, "end_line": lines.upperBound]],
         "recommendation": "Move the rule into one place.", "acceptance": "copies of the rule = 1 (now 12)"]
    }

    /// REQ-005: before it starts, the pass says what it will read and who reads it; nothing is called.
    @MainActor private func assertPlanIsToldBeforeThePass(_ host: AuditHost, script: AuditScript) throws -> String {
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
        return plan.assistant
    }

    @MainActor private func assertPassKeepsWhatTheSlicesGave(_ host: AuditHost, assistantName: String,
                                                            in scene: AuditPassScene) async throws -> String {
        let fm = FileManager.default
        let root = scene.root, script = scene.script
        // The engine slice answers with one real finding and one whose lines do not exist; the store slice fails; the screen has nothing.
        script.set(findings: ["App/Sync/Engine.swift": [passFinding("Engine repeats the rule twelve times", "duplication", path: "App/Sync/Engine.swift", lines: 3...14),
                                                        passFinding("Invented", "naming", path: "App/Sync/Engine.swift", lines: 400...410)]],
                   failing: ["App/Cart/Store.swift"],
                   verdicts: [["index": 1, "verdict": "confirmed", "reason": "Lines 3 to 14 are the same comparison."]])
        host.startPass()
        XCTAssertNotNil(host.pass)
        await waitUntil("the pass ends") { host.pass == nil }
        XCTAssertEqual(host.findings.slices.map(\.state), [.read, .failed, .read], "REQ-005: a failed slice does not lose the others")
        XCTAssertEqual(host.findings.slices[1].problem, "The assistant returned no answer.")
        XCTAssertEqual(host.findings.dropped, 1, "REQ-005: a finding whose lines do not exist is dropped and counted")
        XCTAssertEqual(host.findings.findings.map(\.title), ["Engine repeats the rule twelve times"])
        let key = try XCTUnwrap(host.findings.findings.first?.key)
        XCTAssertEqual(key, "duplication|App/Sync/Engine.swift|Engine.work")
        XCTAssertEqual(host.findings.findings[0].verdict, .confirmed)
        XCTAssertEqual(host.findings.findings[0].verdictReason, "Lines 3 to 14 are the same comparison.")
        XCTAssertEqual(host.findings.assistant, assistantName)
        // Three reads and one check (only the slice with a finding is checked), each reading the project folder only.
        XCTAssertEqual(script.seen.map(\.label).sorted(), ["Audit: check findings", "Audit: read a slice", "Audit: read a slice", "Audit: read a slice"])
        XCTAssertTrue(script.seen.allSatisfy { $0.readableFolder == root && $0.extraReadableFolders.isEmpty && $0.jsonSchema != nil && !$0.allowWeb })
        XCTAssertEqual(try fm.subpathsOfDirectory(atPath: root.path).filter { $0.hasPrefix(".dde/audit") || $0.hasPrefix("docs") }.sorted(),
                       [".dde/audit", ".dde/audit/counts.json", ".dde/audit/findings.json", ".dde/audit/last-run.json"], "REQ-006: nothing is recorded without the person")
        return key
    }

    /// REQ-006: a measured item becomes a finding, once.
    @MainActor private func assertMeasuredItemBecomesOneFinding(_ host: AuditHost) throws -> (work: AuditFunction, key: String) {
        let work = try XCTUnwrap(host.run?.functions.first { $0.name == "Engine.work" })
        let measured = host.makeFinding(function: work)
        XCTAssertEqual(host.makeFinding(function: work), measured)
        XCTAssertEqual(host.findings.findings.map(\.label), ["F-001", "F-002"])
        XCTAssertEqual(host.findings.findings[1].measured, true)
        return (work, measured)
    }

    /// Record as a bug: the project's own store writes it, with the evidence and the count; twice is one bug, and the second opens it.
    @MainActor private func assertBugIsRecordedOnce(_ host: AuditHost, key: String,
                                                   in scene: AuditPassScene) async throws -> (id: String, path: String)? {
        let root = scene.root, features = scene.features, opened = scene.opened
        host.record([key], as: .bug)
        await waitUntil("the bug is recorded") { host.findings.findings[0].decision != .kept }
        guard case .recorded(.bug, let bugID, let bugPath) = host.findings.findings[0].decision else {
            XCTFail("not recorded as a bug")
            return nil
        }
        let bugURL = root.appendingPathComponent(bugPath)
        let report = try String(contentsOf: bugURL, encoding: .utf8)
        XCTAssertEqual(FrontMatter.split(report).0.string("audit_key"), key)
        XCTAssertEqual(FrontMatter.split(report).0.string("severity"), "high")
        XCTAssertTrue(report.contains("- `App/Sync/Engine.swift:3-14`") && report.contains("copies of the rule = 1 (now 12)"))
        XCTAssertEqual(features.bugs.map(\.key), [bugID])
        XCTAssertTrue(opened.urls.isEmpty)
        host.record([key], as: .bug)
        await waitUntil("the existing bug is opened") { !opened.urls.isEmpty }
        XCTAssertEqual(opened.urls.map(\.standardizedFileURL.path), [bugURL.standardizedFileURL.path])
        XCTAssertEqual(features.bugs.count, 1)
        return (bugID, bugPath)
    }

    /// The saved findings are read again by a new window; without them, the bug is still found by its key.
    @MainActor private func assertFindingsAreRecognisedByKey(_ host: AuditHost, key: String, bug: (id: String, path: String),
                                                            in scene: AuditPassScene) async throws -> AuditHost {
        let fm = FileManager.default
        let root = scene.root, features = scene.features, script = scene.script
        let bugID = bug.id, bugPath = bug.path
        let reopened = makeHost(in: scene)
        reopened.prepare(root)
        XCTAssertEqual(reopened.findings, host.findings)
        try fm.removeItem(at: AuditHost.findingsFile(root))
        let fresh = makeHost(in: scene)
        fresh.prepare(root)
        XCTAssertTrue(fresh.findings.findings.isEmpty)
        fresh.start()
        await waitUntil("measured again") { fresh.stage == nil && fresh.run != nil }
        script.set(findings: ["App/Sync/Engine.swift": [passFinding("The same rule, worded anew", "duplication", path: "App/Sync/Engine.swift", lines: 5...9)]])
        fresh.startPass()
        await waitUntil("the second pass ends") { fresh.pass == nil && fresh.findings.date != nil }
        XCTAssertEqual(fresh.findings.findings.map(\.key), [key], "the same place and principle is the same finding")
        XCTAssertEqual(fresh.findings.findings[0].verdict, .notChecked, "REQ-005: not confirmed unless the second call says so")
        fresh.record([key], as: .bug)
        await waitUntil("the bug is found by its key") { fresh.findings.findings[0].decision != .undecided }
        XCTAssertEqual(fresh.findings.findings[0].decision, .recorded(kind: .bug, id: bugID, path: bugPath))
        XCTAssertEqual(features.bugs.count, 1, "REQ-006: recording the same finding twice makes no second record")
        return fresh
    }

    /// Record as a feature.
    @MainActor private func assertFeatureIsRecordedOnce(_ fresh: AuditHost, work: AuditFunction,
                                                       in scene: AuditPassScene) async throws -> String? {
        let root = scene.root, features = scene.features
        let second = fresh.makeFinding(function: work)
        fresh.record([second], as: .feature)
        await waitUntil("the feature is recorded") { fresh.findings.findings.first { $0.key == second }?.decision != .undecided }
        guard case .recorded(.feature, let slug, let overview)? = fresh.findings.findings.first(where: { $0.key == second })?.decision else {
            XCTFail("not recorded as a feature")
            return nil
        }
        XCTAssertEqual(features.feature(slug)?.front.string("audit_key"), second)
        XCTAssertTrue(try String(contentsOf: root.appendingPathComponent(overview), encoding: .utf8).contains("complexity of Engine.work ≤ 10 (now 13)"))
        fresh.record([second], as: .feature)
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(features.features.count, 1)
        return second
    }

    /// Fix: nothing is sent while the assistant works; then both go in one request with their evidence and counts.
    @MainActor private func assertFixGoesInOneRequest(_ fresh: AuditHost, keys: Set<String>, bug: (id: String, path: String),
                                                     assistant: AuditAssistant) throws {
        let bugID = bug.id, bugPath = bug.path
        assistant.assistantIsBusy = true
        fresh.fix(keys)
        XCTAssertTrue(assistant.prompts.isEmpty)
        XCTAssertNotNil(fresh.findingsProblem)
        XCTAssertEqual(fresh.findings.findings[0].decision, .recorded(kind: .bug, id: bugID, path: bugPath), "a request that was not sent changes no decision")
        assistant.assistantIsBusy = false
        fresh.fix(keys)
        XCTAssertNil(fresh.findingsProblem)
        XCTAssertEqual(assistant.prompts.count, 1)
        let request = try XCTUnwrap(assistant.prompts.first)
        for part in ["F-001", "F-002", "App/Sync/Engine.swift:5-9", "App/Sync/Engine.swift:2", "copies of the rule = 1 (now 12)", "complexity of Engine.work ≤ 10 (now 13)"] {
            XCTAssertTrue(request.contains(part), part)
        }
        XCTAssertEqual(fresh.findings.findings.map(\.decision), [.sent(assistant: "Claude Code"), .sent(assistant: "Claude Code")])
    }

    @MainActor private func assertCancelledAndRepeatedPasses(_ fresh: AuditHost, script: AuditScript) async throws {
        // REQ-005: a cancelled pass keeps what there was and marks its slices not read.
        let before = fresh.findings.findings
        script.set(findings: [:], hold: true)
        fresh.startPass()
        await waitUntil("the slices are being read") { script.seen.filter { $0.label == "Audit: read a slice" }.count >= 4 + 1 }
        fresh.cancelPass()
        XCTAssertEqual(fresh.pass?.cancelling, true)
        await waitUntil("the cancelled pass ends") { fresh.pass == nil }
        XCTAssertEqual(fresh.findings.slices.map(\.state), [.notRead, .notRead, .notRead])
        XCTAssertEqual(fresh.findings.findings, before)

        // REQ-006: a finding that is not found again is shown as gone and keeps its decision.
        script.set(findings: [:])
        fresh.startPass()
        await waitUntil("the last pass ends") { fresh.pass == nil && fresh.findings.slices.allSatisfy { $0.state == .read } }
        XCTAssertEqual(fresh.findings.findings.map(\.gone), [true, false], "the assistant's finding is gone; the measured one is still over its threshold")
        XCTAssertEqual(fresh.findings.findings[0].decision, .sent(assistant: "Claude Code"))
    }
}
