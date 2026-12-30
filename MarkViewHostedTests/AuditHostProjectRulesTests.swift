import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The assistant of a check of the project's rules: what it says breaks a rule in words, and how often it was asked.
private final class ProjectRulesScript: @unchecked Sendable {
    struct Failed: LocalizedError { var errorDescription: String? { "The assistant returned no answer." } }
    private let lock = NSLock()
    private var violations: [[String: Any]] = []
    private var failing = false
    private var checks = 0

    func set(violations: [[String: Any]], failing: Bool = false) {
        lock.lock(); defer { lock.unlock() }
        self.violations = violations
        self.failing = failing
    }

    /// How many times the rules in words were given to the assistant.
    var asked: Int { lock.lock(); defer { lock.unlock() }; return checks }

    func answer(_ request: CLICompletion.Request) throws -> [String: Any] {
        lock.lock(); defer { lock.unlock() }
        guard request.label == "Audit: check own rules" else { return ["findings": []] }
        checks += 1
        if failing { throw Failed() }
        return ["violations": violations]
    }
}

extension AuditHostTests {
    @MainActor private func places(_ host: AuditHost, _ rule: AuditCustomRule) -> [String]? {
        host.ownRules.places(of: rule)?.map { "\($0.path):\($0.line)" }.sorted()
    }

    @MainActor private func answering(_ script: ProjectRulesScript) {
        AIAssistantRunner.setTestRunner { request, _, _ in
            try CLICompletion.Result(text: "", structured: try script.answer(request), inputTokens: 0, outputTokens: 0, costUSD: nil)
        }
    }

    /// A rule of the project has a state of its own: a pattern is looked for when it is written, a rule in words waits for the
    /// assistant, a changed rule loses the places it had, and a failed assistant takes nothing away.
    @MainActor func testEachProjectRuleIsCheckedAsItIsWrittenNow() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("audit-rules-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try write("const a = 1\nconsole.log(a)\n", to: "src/a.ts", in: root)
        try write("debugger\n", to: "src/b.ts", in: root)
        let script = ProjectRulesScript()
        answering(script)
        defer { AIAssistantRunner.setTestRunner(nil) }
        let host = makeHost(root)
        defer { host.close() }
        host.prepare(root)

        var pattern = AuditCustomRule(id: "log", title: "No console", kind: .pattern, statement: #"console\.log\("#)
        host.change { $0.rules.append(pattern) }
        XCTAssertNil(host.ownRules.places(of: pattern), "a rule nobody looked at is not a rule with no place")
        await waitUntil("the pattern is looked for by itself") { self.places(host, pattern) != nil }
        XCTAssertEqual(places(host, pattern), ["src/a.ts:2"])

        let words = AuditCustomRule(id: "errors", title: "Every error is logged", kind: .words, statement: "Every error is logged")
        host.change { $0.rules.append(words) }
        XCTAssertEqual(places(host, pattern), ["src/a.ts:2"], "another rule keeps its places")
        XCTAssertNil(host.ownRules.places(of: words))
        XCTAssertEqual(script.asked, 0, "writing a rule asks no assistant")

        pattern.statement = "debugger"
        host.change { $0.rules[0] = pattern }
        XCTAssertNil(host.ownRules.places(of: pattern), "the places of what the rule said before are not its places")
        await waitUntil("the changed pattern is looked for") { self.places(host, pattern) != nil }
        XCTAssertEqual(places(host, pattern), ["src/b.ts:1"])

        script.set(violations: [["rule": "R1", "path": "src/a.ts", "line": 1, "note": "The error is dropped"],
                                ["rule": "R1", "path": "src/a.ts", "line": 99, "note": "No such line"],
                                ["rule": "R7", "path": "src/a.ts", "line": 1, "note": "No such rule"]])
        host.checkOwnRules()
        await waitUntil("the check ends") { !host.ownRules.checking }
        XCTAssertEqual(places(host, words), ["src/a.ts:1"])
        XCTAssertTrue(host.ownRules.message.hasPrefix("2 answers"), host.ownRules.message)
        let checkedAt = try XCTUnwrap(host.ownRules.checkedAt)

        // The assistant fails: the rule in words keeps what it had, the pattern is looked for again, the date stays.
        try write("debugger\n", to: "src/c.ts", in: root)
        script.set(violations: [], failing: true)
        host.checkOwnRules()
        await waitUntil("the failed check ends") { !host.ownRules.checking }
        XCTAssertEqual(places(host, words), ["src/a.ts:1"])
        XCTAssertEqual(places(host, pattern), ["src/b.ts:1", "src/c.ts:1"])
        XCTAssertTrue(host.ownRules.message.contains("could not check"), host.ownRules.message)
        XCTAssertEqual(host.ownRules.checkedAt, checkedAt)

        // The name and the switch are not what a check answers for.
        host.change {
            $0.rules[0].title = "No debugger"
            $0.rules[1].enabled = false
        }
        pattern.title = "No debugger"
        XCTAssertEqual(places(host, pattern), ["src/b.ts:1", "src/c.ts:1"])
        XCTAssertEqual(places(host, words), ["src/a.ts:1"])

        // Another window of the project reads the same rules and the same places.
        let second = makeHost(root)
        defer { second.close() }
        second.prepare(root)
        XCTAssertEqual(second.ownRules.rules, host.ownRules.rules)
        XCTAssertEqual(places(second, pattern), ["src/b.ts:1", "src/c.ts:1"])
        XCTAssertEqual(places(second, words), ["src/a.ts:1"])
        XCTAssertEqual(second.ownRules.checkedAt, checkedAt)

        host.change { $0.rules.removeAll { $0.id == words.id } }
        XCTAssertFalse(host.ownRules.violations.contains { $0.rule == words.id })
        XCTAssertNil(host.ownRules.checked[words.id])
    }

    /// The usual check of the project runs its rules that are on with the built-in ones: a full check looks for the patterns
    /// and asks the assistant about the rules in words; the watch of a saved file looks for the patterns and asks nobody.
    @MainActor func testTheUsualCheckRunsTheProjectRulesThatAreOn() async throws {
        // Under the home folder: the temporary folder is behind a link, and the file events name its real path.
        let root = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".markview-audit-rules-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try write("func load() {\n    print(1)\n}\n", to: "App/Store.swift", in: root)
        let script = ProjectRulesScript()
        script.set(violations: [["rule": "R1", "path": "App/Store.swift", "line": 1, "note": "Not documented"]])
        answering(script)
        defer { AIAssistantRunner.setTestRunner(nil) }

        // The rules are written by one window and off in part; the window that checks only reads them.
        let pattern = AuditCustomRule(id: "print", title: "No print", kind: .pattern, statement: #"print\("#)
        let words = AuditCustomRule(id: "docs", title: "Every function says why", kind: .words, statement: "Every function says why")
        let off = AuditCustomRule(id: "off", title: "No load", kind: .pattern, statement: "load", enabled: false)
        let writer = makeHost(root)
        writer.prepare(root)
        writer.change { $0.rules = [pattern, words, off] }
        await waitUntil("the writer looked for its pattern") { self.places(writer, pattern) != nil }
        writer.close()
        try write("func load() {\n    print(1)\n    print(2)\n}\n", to: "App/Store.swift", in: root)

        let host = makeHost(root)
        defer { host.close() }
        host.prepare(root)
        XCTAssertEqual(places(host, pattern), ["App/Store.swift:2"], "what the last check found is read with the project")
        host.start()
        await waitUntil("the check of the project ends", polls: 750) { host.stage == nil && host.run != nil }
        await waitUntil("its rules are checked with it", polls: 750) { !host.ownRules.checking && host.ownRules.checkedAt != nil }
        XCTAssertEqual(places(host, pattern), ["App/Store.swift:2", "App/Store.swift:3"])
        XCTAssertEqual(places(host, words), ["App/Store.swift:1"])
        XCTAssertNil(host.ownRules.places(of: off), "a rule that is off is not checked")
        XCTAssertEqual(script.asked, 1)

        host.setWatching(true)
        await waitUntil("the watch has looked at the files") { host.stage == nil }
        try write("func load() {\n}\n", to: "App/Store.swift", in: root)
        await waitUntil("the saved file is looked at for the patterns", polls: 750) { self.places(host, pattern) == [] }
        XCTAssertEqual(places(host, words), ["App/Store.swift:1"], "a rule in words waits for a full check")
        XCTAssertEqual(script.asked, 1, "a saved file asks no assistant")
        host.setWatching(false)
    }

    /// Results saved before each rule had a state of its own are read, say nothing about any rule, and are replaced without
    /// being taken for a damaged file.
    @MainActor func testResultsOfAnEarlierVersionLeaveTheRulesNotChecked() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("audit-rules-old-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try write("debugger\n", to: "src/a.ts", in: root)
        let rule = AuditCustomRule(id: "debug", title: "No debugger", kind: .pattern, statement: "debugger")
        let first = makeHost(root)
        first.prepare(root)
        first.change { $0.rules = [rule] }
        await waitUntil("the pattern is looked for") { self.places(first, rule) != nil }
        first.close()
        let folder = ProjectPaths.auditFolder(root)
        let old = #"{"schema":1,"updatedAt":"2026-12-29T10:00:00Z","data":{"violations":[{"rule":"debug","path":"src/gone.ts","line":4,"note":"debugger"}]}}"#
        try old.write(to: folder.appendingPathComponent("custom-results.json"), atomically: true, encoding: .utf8)

        let host = makeHost(root)
        defer { host.close() }
        host.prepare(root)
        XCTAssertNil(host.ownRules.places(of: rule))
        XCTAssertTrue(host.ownRules.violations.isEmpty)
        host.loadOwnRules()
        await waitUntil("the pattern is looked for again") { self.places(host, rule) != nil }
        XCTAssertEqual(places(host, rule), ["src/a.ts:1"])
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertFalse(names.contains { $0.contains("corrupt") }, "\(names)")
    }
}
