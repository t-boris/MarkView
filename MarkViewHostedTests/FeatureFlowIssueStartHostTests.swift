import Foundation
import AppKit
import MarkViewCore
import XCTest
@testable import MarkView

extension EditorHostTests {
    @MainActor func testRealFeatureFlowStartIssueOnLocalBranch() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("feature-issue-host-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func git(_ args: [String]) async throws -> String { try await runFixtureGit(args, in: root) }
        _ = try await git(["init", "-q", "-b", "main"])
        _ = try await git(["config", "core.hooksPath", "/dev/null"])
        _ = try await git(["commit", "--allow-empty", "-q", "-m", "initial"])
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { window.composition.close() }
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        window.composition.gitClient.workingDirectory = root
        let assistant = FeatureFlowAssistantSpy(root: root)
        let flow = FeatureFlowCoordinator(project: window.project, assistants: assistant, tabs: window, panels: WindowPanels(layout: window.layout, chrome: window.chrome, requests: window.requests),
                                          sources: FeatureFlowSources(gitClient: window.composition.gitClient,
                                                                      research: window.composition.research))
        defer { flow.close() }
        let issue = try crashIssue()
        try await assertStartingAnIssueUsesItsBranch(flow, assistant: assistant, issue: issue, root: root)
        try await assertStartIssueWithoutARepositoryOrFolder(window, issue: issue, root: root)
    }

    /// Issue 12 with twelve comments, more than a prompt quotes.
    private func crashIssue() throws -> GHIssue {
        let comments = (0..<12).map { #"{"author":{"login":"user\#($0)"},"body":"comment \#($0)"}"# }.joined(separator: ",")
        let json = #"{"number":12,"title":"Fix the Crash on Save!","state":"OPEN","url":"https://example.invalid/12","body":"It crashes.","comments":[\#(comments)]}"#
        return try JSONDecoder().decode(GHIssue.self, from: Data(json.utf8))
    }

    @MainActor private func assertStartingAnIssueUsesItsBranch(_ flow: FeatureFlowCoordinator, assistant: FeatureFlowAssistantSpy,
                                                               issue: GHIssue, root: URL) async throws {
        func git(_ args: [String]) async throws -> String { try await runFixtureGit(args, in: root) }
        let error = await flow.startIssueWithAI(issue)
        XCTAssertNil(error)
        let branch = try await git(["branch", "--show-current"])
        XCTAssertEqual(branch, "issue-12-fix-the-crash-on-save")
        let sent = try XCTUnwrap(assistant.sent.first)
        XCTAssertTrue(sent.submit)
        XCTAssertTrue(sent.prompt.contains("Fix the Crash on Save!"))
        XCTAssertTrue(sent.prompt.contains("It crashes."))
        XCTAssertTrue(sent.prompt.contains("You are on branch issue-12-fix-the-crash-on-save"))
        XCTAssertFalse(sent.prompt.contains("- user0:"))
        XCTAssertFalse(sent.prompt.contains("- user1:"))
        XCTAssertTrue(sent.prompt.contains("- user2: comment 2"))
        XCTAssertTrue(sent.prompt.contains("- user11: comment 11"))
        _ = try await git(["switch", "-q", "main"])
        let repeated = await flow.startIssueWithAI(issue)
        XCTAssertNil(repeated)
        let branches = try await git(["branch", "--list", "issue-12*"])
        XCTAssertEqual(branches.split(separator: "\n").count, 1)
        let reopened = try await git(["branch", "--show-current"])
        XCTAssertEqual(reopened, "issue-12-fix-the-crash-on-save")
        let bare = try JSONDecoder().decode(GHIssue.self, from: Data(#"{"number":3,"title":"!!!","state":"OPEN","url":"https://example.invalid/3","body":null,"comments":[]}"#.utf8))
        let bareError = await flow.startIssueWithAI(bare)
        XCTAssertNil(bareError)
        let bareBranch = try await git(["branch", "--show-current"])
        XCTAssertEqual(bareBranch, "issue-3")
        XCTAssertTrue(assistant.sent.last?.prompt.contains("(no description)") == true)
    }

    @MainActor private func assertStartIssueWithoutARepositoryOrFolder(_ window: WorkspaceManager, issue: GHIssue, root: URL) async throws {
        let nonRepo = FileManager.default.temporaryDirectory.appendingPathComponent("feature-nonrepo-host-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: nonRepo, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: nonRepo) }
        let otherProject = ProjectContext(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("nonrepo-recent.json"))
        otherProject.fileTree.rootNode = FileNode(url: nonRepo, isDirectory: true)
        let otherAssistant = FeatureFlowAssistantSpy(root: nonRepo)
        let otherFlow = FeatureFlowCoordinator(project: otherProject, assistants: otherAssistant, tabs: window, panels: WindowPanels(layout: window.layout, chrome: window.chrome, requests: window.requests),
                                               sources: FeatureFlowSources(gitClient: GitClient(), research: window.composition.research))
        defer { otherFlow.close(); otherProject.close() }
        let noRepository = await otherFlow.startIssueWithAI(issue)
        XCTAssertTrue(noRepository?.hasPrefix("Could not switch to issue-12-fix-the-crash-on-save:") == true)
        XCTAssertTrue(otherAssistant.sent.isEmpty)
        let blank = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("blank.json"))
        defer { blank.composition.close() }
        XCTAssertNil(blank.flow.projectRoot)
        let noFolder = await blank.flow.startIssueWithAI(issue)
        XCTAssertEqual(noFolder, "No folder open.")
    }
}
