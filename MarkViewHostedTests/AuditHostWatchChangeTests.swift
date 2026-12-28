import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

@discardableResult
private func auditGit(in root: URL, _ arguments: [String]) async -> String {
    let result = await Subprocess.run(SubprocessSpec(
        executable: "git", arguments: ["-C", root.path, "-c", "user.name=Audit", "-c", "user.email=audit@example.com",
                                       "-c", "commit.gpgsign=false"] + arguments, timeout: 30))
    XCTAssertTrue(result.succeeded, "git \(arguments.joined(separator: " ")): \(result.stderr)")
    return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
}

private func changedEngine(work: Int, firstOfOld: String) -> String {
    func branches(_ count: Int, first: String? = nil) -> String {
        (0..<count).map { $0 == 0 && first != nil ? "        if value == 0 { return \(first!) }" : "        if value == \($0) { return \($0) }" }
            .joined(separator: "\n")
    }
    return "struct Engine {\n    func work(_ value: Int) -> Int {\n\(branches(work))\n        return -1\n    }\n"
        + "    func old(_ value: Int) -> Int {\n\(branches(12, first: firstOfOld))\n        return -2\n    }\n}\n"
}

extension AuditHostTests {
    /// REQ-011, REQ-012, REQ-015: a rule is turned off and given its own limit, a problem is ignored, the chosen problems become
    /// a plan whose step is done when the code is corrected, and a watched project reports what a saved file changed.
    @MainActor func testRulesWatchFeedAndPlan() async throws {
        // Under the home folder: the temporary folder is behind a link, and the file events name its real path.
        let root = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".markview-audit-watch-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        try fm.createDirectory(at: root.appendingPathComponent("App/Sync"), withIntermediateDirectories: true)
        try writeWatchedEngine(branches: 12, swallow: true, in: root)

        let assistant = AuditAssistant(root: root)
        let host = makeHost(root, assistant: assistant)
        defer { host.close() }
        host.prepare(root)
        host.start()
        await waitUntil("the first check ends", polls: 750) { host.stage == nil && host.run != nil }
        XCTAssertEqual(Set(host.problems.map(\.rule)), [.complexFunction, .swallowedError])
        XCTAssertTrue(host.feed.events.isEmpty, "the first check has nothing to compare with")
        _ = try XCTUnwrap(host.problems.first { $0.rule == .complexFunction })
        let swallowed = try XCTUnwrap(host.problems.first { $0.rule == .swallowedError })
        XCTAssertEqual(swallowed.line, 18)

        try await assertRulesAreTheProjectsOwn(host, root: root)
        assertChosenProblemsBecomeAPlan(host)
        assertABatchIsHandedToTheAssistant(host, assistant: assistant)
        try await assertSavedFilesAreChecked(host, root: root)
        try await assertWatchingBelongsToTheProject(host, root: root)
    }

    private func writeWatchedEngine(branches: Int, swallow: Bool, in root: URL) throws {
        let lines = (0..<branches).map { "        if value == \($0) { return \($0) }" }.joined(separator: "\n")
        let source = "struct Engine {\n    func reconcile(_ value: Int) -> Int {\n\(lines)\n        return -1\n    }\n"
            + (swallow ? "    func load() {\n        do { try read() } catch {}\n    }\n    func read() throws {}\n" : "") + "}\n"
        try source.write(to: root.appendingPathComponent("App/Sync/Engine.swift"), atomically: true, encoding: .utf8)
    }

    /// REQ-011: a rule's limit is the project's own, and a rule can be off.
    @MainActor private func assertRulesAreTheProjectsOwn(_ host: AuditHost, root: URL) async throws {
        let complex = try XCTUnwrap(host.problems.first { $0.rule == .complexFunction })
        host.set(.complexFunction, warning: 20, high: 30)
        await waitUntil("the rules are applied again", polls: 750) { host.stage == nil && !host.problems.contains { $0.rule == .complexFunction } }
        host.set(.complexFunction, warning: 10, high: 20)
        await waitUntil("the limit is back", polls: 750) { host.stage == nil && host.problems.contains { $0.rule == .complexFunction } }
        host.set(.swallowedError, on: false)
        XCTAssertEqual(host.problems.map(\.rule), [.complexFunction], "a rule that is off reports nothing")
        host.set(.swallowedError, on: true)
        host.ignore([complex.key])
        XCTAssertEqual(host.problems.map(\.rule), [.swallowedError], "an ignored problem is not listed")
        let reopened = makeHost(root)
        reopened.prepare(root)
        await waitUntil("the saved check is read") { !reopened.isLoading }
        XCTAssertEqual(reopened.settings, host.settings, "the rules of a project are saved with it")
        XCTAssertEqual(reopened.problems.map(\.rule), [.swallowedError])
        host.restoreIgnored()
        XCTAssertEqual(host.problems.count, 2)
    }

    /// REQ-015: the chosen problems become a plan, safety first; nothing is sent to an assistant.
    @MainActor private func assertChosenProblemsBecomeAPlan(_ host: AuditHost) {
        host.addToPlan(Set(host.problems.map(\.key)))
        XCTAssertEqual(host.plan.steps.map(\.rule), ["swallowedError", "complexFunction"], "one batch a kind of problem")
        XCTAssertEqual(host.plan.steps.map { host.open($0) }, [1, 1])
        XCTAssertTrue(host.planText.contains("App/Sync/Engine.swift") && host.planText.contains("once for the whole batch"))
        XCTAssertEqual(host.history.points.last?.total, 2, "the counts of the check are kept for the chart")
    }

    /// Fix hands one batch, or every open one, to the window's assistant as one request, and nothing while it is working.
    @MainActor private func assertABatchIsHandedToTheAssistant(_ host: AuditHost, assistant: AuditAssistant) {
        assistant.assistantIsBusy = true
        host.fixPlan()
        XCTAssertTrue(assistant.prompts.isEmpty, "nothing is sent to an assistant that is working")
        assistant.assistantIsBusy = false
        host.fixPlan([host.plan.steps[0].id])
        XCTAssertEqual(assistant.prompts.count, 1)
        XCTAssertTrue(assistant.prompts[0].contains("Error swallowed: 1 place") && !assistant.prompts[0].contains("Function too complex"),
                      "only the chosen batch is handed over")
        XCTAssertNotNil(host.plan.steps[0].sent)
        XCTAssertNil(host.plan.steps[1].sent)
        host.fixPlan()
        XCTAssertTrue(assistant.prompts.last?.contains("Function too complex: 1 place") == true && assistant.prompts.last?.contains("once for the whole batch") == true)
        XCTAssertEqual(host.plan.steps.compactMap(\.sent).count, 2)
    }

    /// REQ-012: a watched project is checked when a file is saved, and what changed is listed.
    @MainActor private func assertSavedFilesAreChecked(_ host: AuditHost, root: URL) async throws {
        host.setWatching(true)
        XCTAssertTrue(host.watching)
        try? await Task.sleep(nanoseconds: 600_000_000)
        try writeWatchedEngine(branches: 12, swallow: false, in: root)
        await waitUntil("the saved file is checked", polls: 750) { !host.problems.contains { $0.rule == .swallowedError } }
        XCTAssertEqual(host.feed.events.map { "\($0.kind.rawValue) \($0.problem.rule.rawValue)" }, ["fixed swallowedError"])
        XCTAssertEqual(host.plan.steps.map { host.open($0) }, [0, 1], "a step is done when the check no longer finds its problems")
        try writeWatchedEngine(branches: 24, swallow: false, in: root)
        await waitUntil("the worse function is noticed", polls: 750) { host.feed.events.count == 2 }
        XCTAssertEqual(host.feed.events.first.map { "\($0.kind.rawValue) \($0.problem.rule.rawValue) \($0.problem.value ?? 0)" }, "worse complexFunction 25")
        XCTAssertNotNil(host.lastCheck)
    }

    /// The choice to watch and the feed are the project's: another window finds them.
    @MainActor private func assertWatchingBelongsToTheProject(_ host: AuditHost, root: URL) async throws {
        let fm = FileManager.default
        let later = makeHost(root)
        defer { later.close() }
        later.prepare(root)
        await waitUntil("the saved check is read") { !later.isLoading }
        XCTAssertTrue(later.watching)
        XCTAssertEqual(later.feed.events.count, 2)
        XCTAssertEqual(later.plan, host.plan)
        host.setWatching(false)
        try writeWatchedEngine(branches: 3, swallow: false, in: root)
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        XCTAssertEqual(host.feed.events.count, 2, "a project that is not watched is checked only on request")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: ProjectPaths.auditFolder(root).path).sorted(),
                       ["counts.json", "feed.json", "last-run.json", "plan.json", "rule-settings.json", "watch.json"], "REQ-009: the only writes are under .dde/audit")
    }

    /// REQ-010, pull request scope: a branch is audited against the default branch without a checkout, what it introduced is told
    /// apart from what was there, and the change keeps its own run and findings.
    @MainActor func testAChangeIsAuditedWithoutCheckoutAndKeepsItsOwnFindings() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("audit-change-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root.appendingPathComponent("App"), withIntermediateDirectories: true)
        let featureCommit = try await makeRepositoryWithAFeatureBranch(in: root)

        let assistant = AuditAssistant(root: root)
        let host = makeHost(root, assistant: assistant)
        let script = AuditScript()
        AIAssistantRunner.setTestRunner { request, _, _ in
            try CLICompletion.Result(text: "", structured: try await script.answer(request), inputTokens: 0, outputTokens: 0, costUSD: nil)
        }
        defer { AIAssistantRunner.setTestRunner(nil) }
        let branch = try await assertChoosingTheScopeReadsNothing(host, root: root)
        try await assertChangeIsReadWithoutCheckout(host, branch: branch, featureCommit: featureCommit, root: root)
        try await assertPassKeepsTheChangesFindings(host, script: script, branch: branch, root: root)
        let reopened = try assertEachChangeKeepsItsFindings(host, assistant: assistant, branch: branch, root: root)
        try await assertWorkingCopyIsAChangeOfItsOwn(reopened, listedBy: host, root: root)
    }

    private func makeRepositoryWithAFeatureBranch(in root: URL) async throws -> String {
        let enginePath = root.appendingPathComponent("App/Engine.swift")
        await auditGit(in: root, ["init", "-q", "-b", "main"])
        try changedEngine(work: 8, firstOfOld: "0").write(to: enginePath, atomically: true, encoding: .utf8)
        try "# Notes\n".write(to: root.appendingPathComponent("NOTES.md"), atomically: true, encoding: .utf8)
        await auditGit(in: root, ["add", "."])
        await auditGit(in: root, ["commit", "-q", "-m", "Engine"])
        await auditGit(in: root, ["checkout", "-q", "-b", "feature"])
        try changedEngine(work: 11, firstOfOld: "100").write(to: enginePath, atomically: true, encoding: .utf8)
        try "func fresh() {}\n".write(to: root.appendingPathComponent("App/New.swift"), atomically: true, encoding: .utf8)
        // A file a tool wrote, committed with the change.
        try ("// Generated using a strings tool\n// swiftlint:disable all\n" + changedEngine(work: 30, firstOfOld: "200").replacingOccurrences(of: "Engine", with: "Strings"))
            .write(to: root.appendingPathComponent("App/Strings.swift"), atomically: true, encoding: .utf8)
        try "# Notes\n\nMore.\n".write(to: root.appendingPathComponent("NOTES.md"), atomically: true, encoding: .utf8)
        await auditGit(in: root, ["add", "."])
        await auditGit(in: root, ["commit", "-q", "-m", "Work grows"])
        let featureCommit = await auditGit(in: root, ["rev-parse", "HEAD"])
        await auditGit(in: root, ["checkout", "-q", "main"])
        return featureCommit
    }

    /// Choosing the scope lists the changes and writes nothing.
    @MainActor private func assertChoosingTheScopeReadsNothing(_ host: AuditHost, root: URL) async throws -> PRSource {
        let fm = FileManager.default
        host.prepare(root)
        host.show(mode: .change)
        await waitUntil("the changes are listed") { !host.listingChanges }
        XCTAssertEqual(host.changeSources.map(\.id), ["local", "rev:feature"], "this checkout, then the other branches; no pull request without GitHub")
        XCTAssertEqual(host.changeSource?.id, "local", "before a commit: the scope opens on the working copy")
        let branch = try XCTUnwrap(host.changeSources.last)
        host.choose(change: branch)
        XCTAssertNil(host.change)
        XCTAssertNil(host.stage, "REQ-001: choosing a change reads nothing")
        XCTAssertFalse(fm.fileExists(atPath: ProjectPaths.auditFolder(root).path))
        return branch
    }

    @MainActor private func assertChangeIsReadWithoutCheckout(_ host: AuditHost, branch: PRSource, featureCommit: String,
                                                             root: URL) async throws {
        let fm = FileManager.default
        host.startChange()
        XCTAssertEqual(host.stage, .change)
        await waitUntil("the change is read") { host.stage == nil }
        let change = try XCTUnwrap(host.change)
        XCTAssertNil(host.changeProblem)
        XCTAssertEqual([change.baseName, change.head], ["main", String(featureCommit.prefix(8))])
        XCTAssertEqual(change.files.map(\.path), ["App/Engine.swift", "App/New.swift"])
        XCTAssertEqual(change.files.map(\.status), [.modified, .added])
        XCTAssertEqual(change.notMeasured, 2, "the changed document and the file a tool wrote are counted, not measured")
        let functions = Dictionary(uniqueKeysWithValues: change.functions.map { ($0.name, $0) })
        XCTAssertEqual(Set(functions.keys), ["Engine.work", "Engine.old", "fresh"])
        XCTAssertEqual([functions["Engine.work"]?.before?.complexity, functions["Engine.work"]?.after?.complexity], [9, 12])
        XCTAssertEqual(functions["Engine.work"]?.origin, .introduced, "the change took it past complexity 10")
        XCTAssertEqual(functions["Engine.old"]?.origin, .preExisting, "over the threshold before and after")
        XCTAssertEqual(change.count(.introduced).functions, 1)
        // AI readiness: the changed production files with their numbers on both sides.
        let readiness = try XCTUnwrap(change.readiness)
        XCTAssertEqual(readiness.map(\.path).sorted(), ["App/Engine.swift", "App/New.swift"])
        let engine = try XCTUnwrap(readiness.first { $0.path == "App/Engine.swift" })
        XCTAssertLessThan(try XCTUnwrap(engine.before?.tokens), try XCTUnwrap(engine.after?.tokens), "the file grew")
        XCTAssertNil(readiness.first { $0.path == "App/New.swift" }?.before, "a new file has no numbers before")
        XCTAssertEqual(change.after.readiness?.files.count, 2)
        // The working copy stays as it is: still on main, with nothing changed and the branch's file not in it.
        let branchNow = await auditGit(in: root, ["rev-parse", "--abbrev-ref", "HEAD"])
        let statusNow = await auditGit(in: root, ["status", "--porcelain", "--", ".", ":(exclude).dde"])
        XCTAssertEqual([branchNow, statusNow], ["main", ""], "REQ-010: nothing is checked out")
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("App/New.swift").path))
        // Saved apart from the project's run, which does not exist.
        let folder = AuditHost.changeFolder(root, source: branch)
        XCTAssertTrue(fm.fileExists(atPath: folder.appendingPathComponent("run.json").path))
        XCTAssertFalse(fm.fileExists(atPath: AuditHost.runFile(root).path))
    }

    /// The pass reads the change: the listing is in the request, and a finding is the change's only when the reviewer says
    /// so and its evidence touches a changed line.
    @MainActor private func assertPassKeepsTheChangesFindings(_ host: AuditHost, script: AuditScript, branch: PRSource,
                                                             root: URL) async throws {
        let fm = FileManager.default
        let folder = AuditHost.changeFolder(root, source: branch)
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
        await waitUntil("the pass ends") { host.pass == nil && host.stage == nil && host.findings.date != nil }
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
    }

    /// A fix request says which revision the lines belong to; each change and the project keep their own findings.
    @MainActor private func assertEachChangeKeepsItsFindings(_ host: AuditHost, assistant: AuditAssistant, branch: PRSource,
                                                            root: URL) throws -> AuditHost {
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
        return reopened
    }

    /// This checkout: commits, uncommitted changes and new files, read from the folder.
    @MainActor private func assertWorkingCopyIsAChangeOfItsOwn(_ reopened: AuditHost, listedBy host: AuditHost, root: URL) async throws {
        let enginePath = root.appendingPathComponent("App/Engine.swift")
        try changedEngine(work: 8, firstOfOld: "7").write(to: enginePath, atomically: true, encoding: .utf8)
        try "func untracked() {}\n".write(to: root.appendingPathComponent("App/Untracked.swift"), atomically: true, encoding: .utf8)
        let local = try XCTUnwrap(reopened.changeSources.first ?? host.changeSources.first)
        reopened.choose(change: local)
        XCTAssertTrue(reopened.findings.findings.isEmpty, "another change has its own findings")
        reopened.startChange()
        await waitUntil("this checkout is read") { reopened.stage == nil }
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
        let before = try contents(of: root)
        AIAssistantRunner.setTestRunner { request, delta, activity in
            try await CLICompletion.run(request, onDelta: delta, onActivity: activity)
        }
        defer { AIAssistantRunner.setTestRunner(nil) }
        let host = makeHost(root)
        host.prepare(root)
        if let change = env["MARKVIEW_MANUAL_AUDIT_CHANGE"] {
            // `..._AUDIT_CHANGE=rev:<branch>` (or `local`): the pass reads that change instead of the project.
            try await startAuditOfChange(change, on: host)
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
        printLiveFindings(of: host)
        XCTAssertTrue(host.findings.slices.allSatisfy { $0.state == .read }, "every slice is read by the real assistant")
        XCTAssertTrue(host.findings.findings.allSatisfy { $0.verdict != .notChecked }, "every finding has the second call's answer")
        XCTAssertEqual(try contents(of: root), before, "REQ-005: the assistant changes nothing in the project")
    }

    /// Every file of the folder but MarkView's own and git's, with its bytes.
    private func contents(of root: URL) throws -> [String: Data] {
        let fm = FileManager.default
        var all: [String: Data] = [:]
        for path in try fm.subpathsOfDirectory(atPath: root.path) where !path.hasPrefix(".dde") && !path.hasPrefix(".git/") {
            var isDirectory: ObjCBool = false
            let url = root.appendingPathComponent(path)
            if fm.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue { all[path] = try Data(contentsOf: url) }
        }
        return all
    }

    @MainActor private func startAuditOfChange(_ change: String, on host: AuditHost) async throws {
        host.show(mode: .change)
        for _ in 0..<200 where host.listingChanges || host.changeSources.isEmpty { try? await Task.sleep(nanoseconds: 50_000_000) }
        host.choose(change: try XCTUnwrap(host.changeSources.first { $0.id == change }, "the change is in the list"))
        host.startChange()
    }

    @MainActor private func printLiveFindings(of host: AuditHost) {
        for slice in host.findings.slices { print("AUDIT-LIVE slice \(slice.id) \(slice.files) \(slice.state.rawValue) \(slice.problem)") }
        for finding in host.findings.ordered {
            print("AUDIT-LIVE \(finding.label) [\(finding.severity.rawValue)/\(finding.effort.rawValue)/\(finding.principle.rawValue)] \(finding.verdict.rawValue) pre-existing=\(String(describing: finding.preExisting)): "
                  + "\(finding.title) | \(finding.evidence.map(\.text).joined(separator: ", ")) | done when: \(finding.acceptance) | \(finding.verdictReason)")
        }
        print("AUDIT-LIVE dropped \(host.findings.dropped)")
    }
}
