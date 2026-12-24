import Foundation
import AppKit
import Darwin
import MarkViewCore
import XCTest
@testable import MarkView

/// A `gh` stand-in that only works inside its fixture folder and answers the calls of the checkout test.
private let checkoutFixtureGHScript = #"""
    #!/bin/sh
    set -eu
    fixture_root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
    [ "$(pwd -P)" = "$fixture_root" ] || exit 91
    [ -f "$fixture_root/fixture-gh" ] || exit 92
    [ -z "${GH_TOKEN:-}${GITHUB_TOKEN:-}" ] || exit 93
    [ "${GH_CONFIG_DIR##*/}" = '.test-gh-config' ] || exit 94
    config_parent=$(CDPATH= cd -- "$(dirname -- "$GH_CONFIG_DIR")" && pwd -P)
    [ "$config_parent" = "$fixture_root" ] || exit 95
    printf '%s\n' "$*" >> "$fixture_root/fixture-gh.log"
    case "${1:-} ${2:-} ${3:-}" in
      'pr checkout 5') exec /usr/bin/git switch -q pr-5 ;;
      'pr checkout 7') exec /usr/bin/git switch -q pr-7 ;;
      'pr checkout 8') echo 'fixture checkout failed' >&2; exit 1 ;;
      'pr view 5') printf '{"number":5,"title":"Fixture 5","headRefName":"pr-5","baseRefName":"main","state":"OPEN","url":"https://example.invalid/5"}\n' ;;
      'pr view 7') printf '{"number":7,"title":"Fixture 7","headRefName":"pr-7","baseRefName":"main","state":"OPEN","url":"https://example.invalid/7"}\n' ;;
      'run view 1')
        case " $* " in
          *' --json jobs '*) printf '{"jobs":[{"databaseId":11,"name":"Build","status":"completed","conclusion":"failure","steps":[{"name":"Build","number":1,"status":"completed","conclusion":"failure"}]}]}\n' ;;
          *) printf '{"databaseId":1,"number":1,"displayTitle":"CI","workflowName":"CI","status":"completed","conclusion":"failure","headBranch":"other","event":"push","createdAt":"2026-01-01T00:00:00Z","url":"https://example.invalid/1"}\n' ;;
        esac ;;
      'api repos/fixture-org/fixture/actions/jobs/11/logs ')
        if [ -f "$fixture_root/block-log" ]; then
          /bin/sleep 30 &
          child=$!
          printf '%s %s\n' "$$" "$child" >> "$fixture_root/blocked-pids"
          wait "$child"
        fi
        printf '##[group]Run Build\nerror: fixture build failed\n' ;;
      *) printf '[]\n' ;;
    esac
    """#

/// The window, flow and recorded hand-offs of the checkout test on one local repository.
@MainActor
private struct CheckoutFixture {
    let root: URL
    let window: WorkspaceManager
    let assistant: FeatureFlowAssistantSpy
    let flow: FeatureFlowCoordinator
    let evidence: LifecycleLog
    var tracked: URL { root.appendingPathComponent("tracked.md") }
    var log: URL { root.appendingPathComponent("fixture-gh.log") }

    func git(_ args: [String]) async throws -> String { try await runFixtureGit(args, in: root) }

    /// A second flow is closed before it opened the external issue page it was asked for.
    func assertClosingCancelsTheIssuePage() async throws {
        let fallback = FeatureFlowCoordinator(project: window.project, assistants: assistant, tabs: window, panels: WindowPanels(layout: window.layout, chrome: window.chrome, requests: window.requests),
                                              sources: FeatureFlowSources(gitClient: window.composition.gitClient,
                                                                          research: window.composition.research))
        defer { fallback.close() }
        fallback.openGitHubIssue(13)
        fallback.reset()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertTrue(window.tabs.openTabs.isEmpty, "Closing the flow cancels opening the external issue page")
    }

    func activateGitHub() async throws {
        flow.setUp(at: root)
        XCTAssertFalse(GitHubSettings.enabled)
        let activation = await flow.activateGitHub(expecting: "FIXTURE-ORG/FIXTURE", in: root)
        XCTAssertNil(activation)
        XCTAssertTrue(GitHubSettings.enabled)
        for _ in 0..<500 where flow.gitHub.client == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(flow.gitHub.selectedRepo?.slug, "fixture-org/fixture")
    }

    func assertAPollReachesTheLifecycle() async throws {
        window.composition.gitClient.branchReports.send("fixture-branch")
        XCTAssertEqual(flow.gitHub.branch, "fixture-branch")
        let lifecycleFeature = try XCTUnwrap(flow.features.createFeature(title: "Poll fixture", idea: "A fixture"))
        flow.features.updateFeature(lifecycleFeature) { front, _ in front.set("issue", "#42") }
        _ = evidence.record(.workStarted, project: root.standardizedFileURL.path, feature: lifecycleFeature, actor: "Tester")
        await evidence.drainTestWrites()
        let pollLog = log
        XCTAssertFalse((try String(contentsOf: pollLog, encoding: .utf8)).contains("api graphql"))
        let pollClient = try XCTUnwrap(flow.gitHub.client)
        flow.gitHub.polls.send(pollClient)
        for _ in 0..<500 {
            if ((try? String(contentsOf: pollLog, encoding: .utf8)) ?? "").contains("api graphql") { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue((try String(contentsOf: pollLog, encoding: .utf8)).contains("api graphql"), "A GitHub poll reaches feature lifecycle synchronization")
    }

    func assertTheIssueTabOpens() {
        flow.openGitHubIssue(12)
        guard case .github(let item)? = window.tabs.activeTab?.kind else { return XCTFail("The issue tab was not opened") }
        XCTAssertEqual(item, .issue(number: 12, repo: "fixture-org/fixture", title: "#12"))
    }

    func assertABugIntakeCommentsOnItsIssue() async throws {
        let bugFixture = FeatureIntakeFixture()
        await bugFixture.setMode(.bugAnswer)
        AIAssistantRunner.setTestRunner { request, delta, activity in try await bugFixture.run(request, delta, activity) }
        defer { AIAssistantRunner.setTestRunner(nil) }
        var intakeResults: [String?] = []
        window.requests.intake = IntakeRequest(kind: .bug)
        flow.submitIntake(.bug, IntakeMaterial(input: "A synthetic failure", attachments: [], linkedIssue: 42, commentOnIssue: true)) { intakeResults.append($0) }
        for _ in 0..<500 where intakeResults.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(intakeResults.count, 1)
        XCTAssertNil(intakeResults.first ?? "missing")
        let bug = try XCTUnwrap(flow.features.bugs.first)
        let bugFront = FrontMatter.split(try String(contentsOf: bug.url, encoding: .utf8)).0
        XCTAssertEqual(bugFront.string("issue"), "#42")
        let localLog = root.appendingPathComponent("fixture-gh.log")
        XCTAssertTrue((try String(contentsOf: localLog, encoding: .utf8)).contains("issue comment 42"))
        AIAssistantRunner.setTestRunner(nil)
    }

    func assertACleanCopyIsCheckedOut() async throws {
        let checkout = await flow.checkoutPullRequest(5)
        XCTAssertNil(checkout)
        let firstBranch = try await git(["branch", "--show-current"])
        XCTAssertEqual(firstBranch, "pr-5")
        XCTAssertEqual(window.composition.gitClient.branch, "pr-5")
        for _ in 0..<200 where window.project.fileTree.rootNode?.children?.contains(where: { $0.name == "tracked.md" }) != true {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(window.project.fileTree.rootNode?.children?.contains(where: { $0.name == "tracked.md" }) == true)
        let log = root.appendingPathComponent("fixture-gh.log")
        let before = try String(contentsOf: log, encoding: .utf8).components(separatedBy: "pr checkout 5").count
        let sameBranch = await flow.fixInPullRequest(5, prompt: "Fix the fixture.", work: .parts)
        XCTAssertNil(sameBranch)
        // The spy's terminal runs Claude Code: the request to work in parallel follows the prompt, in Claude Code's words.
        XCTAssertEqual(assistant.sent.last?.prompt, ParallelWork.parts.ask("Fix the fixture.", tool: CLITool(rawValue: "claude")))
        XCTAssertNotEqual(assistant.sent.last?.prompt, "Fix the fixture.")
        let after = try String(contentsOf: log, encoding: .utf8).components(separatedBy: "pr checkout 5").count
        XCTAssertEqual(after, before, "A pull request already checked out is not checked out again")
    }

    func assertModifiedAndUntrackedFiles() async throws {
        try "modified\n".write(to: tracked, atomically: true, encoding: .utf8)
        let refused = await flow.checkoutPullRequest(6)
        XCTAssertTrue(refused?.contains("uncommitted changes") == true)
        XCTAssertTrue(refused?.contains("#6") == true)
        XCTAssertFalse((try String(contentsOf: log, encoding: .utf8)).contains("pr checkout 6"))
        _ = try await git(["checkout", "--", "tracked.md"])
        try "untracked\n".write(to: root.appendingPathComponent("new.md"), atomically: true, encoding: .utf8)
        let untracked = await flow.fixInPullRequest(7, prompt: "Fix the other fixture.", work: .parts)
        XCTAssertNil(untracked)
        XCTAssertEqual(assistant.sent.last?.prompt, ParallelWork.parts.ask("Fix the other fixture.", tool: CLITool(rawValue: "claude")))
        let secondBranch = try await git(["branch", "--show-current"])
        XCTAssertEqual(secondBranch, "pr-7")
        let failure = await flow.checkoutPullRequest(8)
        XCTAssertTrue(failure?.contains("fixture checkout failed") == true)
    }

    /// Fix with AI on a finished run carries its log; the returned run model stays open until the test ends.
    func assertFixingARunSendsItsLog() async throws -> (client: GitHubClient, model: GitHubRunModel) {
        let client = try XCTUnwrap(flow.gitHub.client)
        let model = GitHubRunModel(runId: 1, client: client, store: flow.gitHub)
        for _ in 0..<500 where model.run == nil || model.jobs.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertNotNil(model.run)
        XCTAssertEqual(model.jobs.count, 1)
        let oldCount = assistant.sent.count
        flow.fixRunWithAI(model)
        for _ in 0..<500 where assistant.sent.count == oldCount { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(assistant.sent.count, oldCount + 1)
        let runPrompt = try XCTUnwrap(assistant.sent.last?.prompt)
        XCTAssertTrue(runPrompt.contains("fixture build failed"))
        XCTAssertTrue(runPrompt.contains("the run was on branch other; the working copy is on pr-7"))
        XCTAssertTrue(runPrompt.contains("\nFind the cause in this repository and fix it.\n\n"))
        XCTAssertTrue(runPrompt.hasSuffix(try XCTUnwrap(ParallelWork.parts.request(for: CLITool(rawValue: "claude")!.provider))))
        return (client, model)
    }

    func assertClosingCancelsAPendingLogHandoff(client: GitHubClient) async throws {
        let block = root.appendingPathComponent("block-log")
        try Data().write(to: block)
        let delayed = GitHubRunModel(runId: 1, client: client, store: flow.gitHub)
        defer { delayed.close() }
        for _ in 0..<500 where delayed.run == nil || delayed.jobs.isEmpty || !delayed.loadingLog.contains(11) {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(delayed.loadingLog.contains(11))
        let beforeStop = assistant.sent.count
        flow.fixRunWithAI(delayed)
        let pids = try await blockedProcesses()
        XCTAssertGreaterThanOrEqual(pids.count, 4, "Both log requests must be running before cancellation")
        flow.close()
        delayed.close()
        try FileManager.default.removeItem(at: root.appendingPathComponent("block-log"))
        for _ in 0..<500 where pids.contains(where: { Darwin.kill($0, 0) == 0 }) { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(pids.allSatisfy { Darwin.kill($0, 0) != 0 }, "Every blocked fixture process must end")
        XCTAssertEqual(assistant.sent.count, beforeStop, "Closing cancels a log hand-off that has not completed")
    }

    private func blockedProcesses() async throws -> [Int32] {
        let pidsFile = root.appendingPathComponent("blocked-pids")
        var pids: [Int32] = []
        for _ in 0..<500 {
            let text = (try? String(contentsOf: pidsFile, encoding: .utf8)) ?? ""
            pids = text.split(whereSeparator: { $0.isWhitespace }).compactMap { Int32($0) }
            if pids.count >= 4 { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        return pids
    }
}

extension EditorHostTests {
    @MainActor func testRealFeatureFlowGitHubCheckoutWithLocalFixture() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("feature-checkout-host-" + UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try await makeCheckoutRepository(in: root)
        let fixture = root.appendingPathComponent("fixture-gh")
        try checkoutFixtureGHScript.write(to: fixture, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fixture.path)
        GitHubClient.setTestGHExecutable(nil)
        let disabled = await GitHubClient.execute(["--version"], in: root)
        XCTAssertEqual(disabled.status, -1, "The test host must never discover the user's gh")
        GitHubClient.setTestGHExecutable(fixture)
        defer { GitHubClient.setTestGHExecutable(nil) }
        let preflight = await GitHubClient.execute(["--version"], in: root)
        guard preflight.status == 0 else { return XCTFail("Fixture preflight exited \(preflight.status): \(preflight.stderr)") }
        let settings = Settings.standard
        let previous = settings.stored(Setting.gitHubEnabled)
        settings.set(false, for: Setting.gitHubEnabled)
        defer {
            if let previous { settings.set(previous, for: Setting.gitHubEnabled) } else { settings.remove(Setting.gitHubEnabled) }
        }
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { window.composition.close() }
        openKeepingFolderHistory(window, root)
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        window.composition.gitClient.workingDirectory = root
        let assistant = FeatureFlowAssistantSpy(root: root)
        let flow = FeatureFlowCoordinator(project: window.project, assistants: assistant, tabs: window, panels: WindowPanels(layout: window.layout, chrome: window.chrome, requests: window.requests),
                                          sources: FeatureFlowSources(gitClient: window.composition.gitClient,
                                                                      research: window.composition.research))
        defer { flow.close() }
        let evidence = LifecycleLog(testURL: root.appendingPathComponent("test-lifecycle-events.jsonl"))
        flow.features.testLifecycleLog = evidence
        let checkout = CheckoutFixture(root: root, window: window, assistant: assistant, flow: flow, evidence: evidence)
        try await checkout.assertClosingCancelsTheIssuePage()
        try await checkout.activateGitHub()
        try await checkout.assertAPollReachesTheLifecycle()
        checkout.assertTheIssueTabOpens()
        try await checkout.assertABugIntakeCommentsOnItsIssue()
        try await checkout.assertACleanCopyIsCheckedOut()
        try await checkout.assertModifiedAndUntrackedFiles()
        let run = try await checkout.assertFixingARunSendsItsLog()
        defer { run.model.close() }
        try await checkout.assertClosingCancelsAPendingLogHandoff(client: run.client)
        await evidence.drainTestWrites()
    }

    /// A repository with one commit, the branches the fixture `gh` checks out and a GitHub origin.
    @MainActor private func makeCheckoutRepository(in root: URL) async throws {
        func git(_ args: [String]) async throws -> String { try await runFixtureGit(args, in: root) }
        _ = try await git(["init", "-q", "-b", "main"])
        _ = try await git(["config", "core.hooksPath", "/dev/null"])
        let tracked = root.appendingPathComponent("tracked.md")
        try "initial\n".write(to: tracked, atomically: true, encoding: .utf8)
        _ = try await git(["add", "tracked.md"])
        _ = try await git(["commit", "-q", "-m", "initial"])
        _ = try await git(["branch", "pr-5"])
        _ = try await git(["branch", "pr-7"])
        _ = try await git(["remote", "add", "origin", "https://github.com/fixture-org/fixture.git"])
    }
}
