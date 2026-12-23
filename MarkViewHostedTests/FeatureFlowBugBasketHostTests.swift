import Foundation
import AppKit
import MarkViewCore
import XCTest
@testable import MarkView

extension EditorHostTests {
    @MainActor func testRealFeatureFlowConflictAndBugBasketHandoffs() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("feature-basket-host-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try saveWorkflowWithRestrictedBugs(in: root)
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { window.composition.close() }
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        let assistant = FeatureFlowAssistantSpy(root: root)
        let git = window.composition.gitClient
        let flow = FeatureFlowCoordinator(project: window.project, assistants: assistant, tabs: window, panels: WindowPanels(layout: window.layout, chrome: window.chrome, requests: window.requests),
                                          sources: FeatureFlowSources(gitClient: git, research: window.composition.research))
        defer { flow.close() }
        try assertConflictResolutionHandoffs(flow, assistant: assistant, git: git)
        flow.features.setup(root: root)
        let (first, second) = try assertBasketNeedsTwoBugsAndAFreeAssistant(flow, assistant: assistant)
        try assertBasketLeavesRestrictedBugs(flow, assistant: assistant, first: first, second: second)
        try assertFullBasketClearsItsNotice(flow)
    }

    /// The standard workflow plus a bug variant whose start no person may make.
    @MainActor private func saveWorkflowWithRestrictedBugs(in root: URL) throws {
        var workflow = ProjectWorkflow.standard
        var restricted = workflow.bug.rules
        let start = try XCTUnwrap(restricted.firstIndex { $0.kind == .start })
        restricted[start].needs.removeValue(forKey: .human)
        workflow.variants.append(RuleVariant(id: "restricted-bug", name: "Restricted bug", kind: .bug,
                                             integration: .directToMain, checks: false, rules: restricted))
        _ = try ProjectWorkflowStore(projectRoot: root).save(workflow, expectedRevision: 0)
    }

    @MainActor private func assertConflictResolutionHandoffs(_ flow: FeatureFlowCoordinator, assistant: FeatureFlowAssistantSpy, git: GitClient) throws {
        flow.resolveConflictsWithAI()
        XCTAssertTrue(assistant.sent.isEmpty)
        git.branch = "feature"
        git.operationInProgress = "merge"
        git.repoStatus = GitRepoStatus.parse("u UU N... 100644 100644 100644 100644 aaaa bbbb cccc src/a.swift\0u UU N... 100644 100644 100644 100644 aaaa bbbb cccc src/b.swift\0")
        assistant.assistantIsBusy = true
        flow.resolveConflictsWithAI()
        XCTAssertTrue(assistant.sent.isEmpty)
        XCTAssertTrue(git.lastError?.contains("still working") == true)
        assistant.assistantIsBusy = false
        flow.resolveConflictsWithAI()
        let conflict = try XCTUnwrap(assistant.sent.last)
        for text in ["src/a.swift", "src/b.swift", "merge", "feature"] { XCTAssertTrue(conflict.prompt.contains(text)) }
        XCTAssertTrue(conflict.submit)
        // Two conflicted files are a list of items: the Claude Code terminal is asked for a workflow over them.
        let claude = try XCTUnwrap(CLITool(rawValue: "claude"))
        XCTAssertTrue(conflict.prompt.hasSuffix(try XCTUnwrap(ParallelWork.items.request(for: claude.provider))))
        git.repoStatus = GitRepoStatus.parse("u UU N... 100644 100644 100644 100644 aaaa bbbb cccc src/a.swift\0")
        flow.resolveConflictsWithAI()
        XCTAssertTrue(try XCTUnwrap(assistant.sent.last).prompt.hasSuffix(try XCTUnwrap(ParallelWork.parts.request(for: claude.provider))),
                      "one file is one task, not a list")
    }

    @MainActor private func assertBasketNeedsTwoBugsAndAFreeAssistant(_ flow: FeatureFlowCoordinator, assistant: FeatureFlowAssistantSpy) throws
        -> (first: (id: String, url: URL), second: (id: String, url: URL)) {
        let first = try flow.features.createBug(BugReportDraft(title: "First bug", body: "First", provenance: "Test"))
        let second = try flow.features.createBug(BugReportDraft(title: "Second bug", body: "Second", provenance: "Test"))
        let firstReport = try XCTUnwrap(flow.features.bug(at: first.url))
        let secondReport = try XCTUnwrap(flow.features.bug(at: second.url))
        flow.bugBatch.toggle(firstReport)
        flow.fixBasketWithAI()
        XCTAssertEqual(assistant.sent.count, 2, "One bug is not a batch")
        flow.bugBatch.toggle(secondReport)
        XCTAssertEqual(flow.bugBatch.eligible.count, 2)
        assistant.assistantIsBusy = true
        flow.fixBasketWithAI()
        XCTAssertEqual(assistant.sent.count, 2)
        XCTAssertEqual(flow.bugBatch.eligible.count, 2)
        assistant.assistantIsBusy = false
        assistant.sends = false
        flow.fixBasketWithAI()
        XCTAssertEqual(assistant.sent.count, 2)
        XCTAssertEqual(flow.bugBatch.eligible.count, 2)
        XCTAssertEqual(flow.features.lifecycle.storedStatus(.bug, first.id), "open")
        XCTAssertEqual(flow.features.lifecycle.storedStatus(.bug, second.id), "open")
        XCTAssertNotNil(flow.bugBatch.notice)
        return (first, second)
    }

    @MainActor private func assertBasketLeavesRestrictedBugs(_ flow: FeatureFlowCoordinator, assistant: FeatureFlowAssistantSpy,
                                                             first: (id: String, url: URL), second: (id: String, url: URL)) throws {
        let third = try flow.features.createBug(BugReportDraft(title: "Restricted bug", body: "Third", provenance: "Test"))
        flow.bugBatch.toggle(try XCTUnwrap(flow.features.bug(at: third.url)))
        XCTAssertTrue(flow.features.lifecycle.assignVariant(.bug, third.id, to: "restricted-bug", by: .human("Tester")))
        XCTAssertFalse(flow.features.lifecycle.canStartByHandoff(.bug, third.id))
        assistant.sends = true
        flow.fixBasketWithAI()
        XCTAssertEqual(assistant.sent.count, 3)
        let sent = try XCTUnwrap(assistant.sent.last)
        XCTAssertTrue(sent.prompt.contains(first.id))
        XCTAssertTrue(sent.prompt.contains(second.id))
        XCTAssertFalse(sent.prompt.contains(third.id))
        XCTAssertTrue(sent.submit)
        XCTAssertEqual(flow.features.lifecycle.storedStatus(.bug, first.id), "fixing")
        XCTAssertEqual(flow.features.lifecycle.storedStatus(.bug, second.id), "fixing")
        XCTAssertEqual(flow.features.lifecycle.storedStatus(.bug, third.id), "open")
        XCTAssertTrue(flow.bugBatch.notice?.contains(third.id) == true)
        XCTAssertTrue(flow.bugBatch.basket.isEmpty)
    }

    @MainActor private func assertFullBasketClearsItsNotice(_ flow: FeatureFlowCoordinator) throws {
        let fourth = try flow.features.createBug(BugReportDraft(title: "Fourth bug", body: "Fourth", provenance: "Test"))
        let fifth = try flow.features.createBug(BugReportDraft(title: "Fifth bug", body: "Fifth", provenance: "Test"))
        flow.bugBatch.toggle(try XCTUnwrap(flow.features.bug(at: fourth.url)))
        flow.bugBatch.toggle(try XCTUnwrap(flow.features.bug(at: fifth.url)))
        flow.fixBasketWithAI()
        XCTAssertEqual(flow.features.lifecycle.storedStatus(.bug, fourth.id), "fixing")
        XCTAssertEqual(flow.features.lifecycle.storedStatus(.bug, fifth.id), "fixing")
        XCTAssertTrue(flow.bugBatch.basket.isEmpty)
        XCTAssertNil(flow.bugBatch.notice)
    }
}
