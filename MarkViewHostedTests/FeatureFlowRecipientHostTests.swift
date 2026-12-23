import Foundation
import AppKit
import MarkViewCore
import XCTest
@testable import MarkView

/// The flow whose routing picks the terminal `spy.target`, and the three assistants' terminals it can pick.
@MainActor
private struct RecipientFixture {
    let root: URL
    let claude: CLITool
    let codex: CLITool
    let copilot: CLITool
    let flow: FeatureFlowCoordinator
    let spy: FeatureFlowRoutingSpy
    let claudeTerminal: TerminalSession
    let codexTerminal: TerminalSession
    let copilotTerminal: TerminalSession

    /// The request to run independent work in parallel is written for the receiving assistant: a single bug is a task with
    /// parts, a basket a list of items.
    private func parallelRequest(_ work: ParallelWork, _ tool: CLITool) throws -> String { try XCTUnwrap(work.request(for: tool.provider)) }

    /// Project default is Claude, but normal routing picks an open Codex terminal. Both take bug fixes as a goal, so
    /// single and batch Fix with AI send Codex's own `/goal`, with the parallel request written for Codex, not Claude.
    func assertCodexRecipientOverridesClaudeDefault() throws {
        AssistantChoice(project: root).setTool(claude.rawValue)
        spy.target = codexTerminal
        let bug1 = try flow.features.createBug(BugReportDraft(title: "Single codex recipient", body: "Detail", provenance: "Test"))
        flow.fixBugWithAI(bug1.url)
        let sentSingleCodex = try XCTUnwrap(spy.sent.last)
        XCTAssertTrue(sentSingleCodex.submit)
        XCTAssertTrue(sentSingleCodex.terminal === codexTerminal)
        XCTAssertTrue(sentSingleCodex.prompt.hasPrefix("/goal fix the bug described in "))
        XCTAssertTrue(sentSingleCodex.prompt.contains(try parallelRequest(.parts, codex)))
        XCTAssertFalse(sentSingleCodex.prompt.contains(try parallelRequest(.parts, claude)))
        XCTAssertEqual(flow.features.lifecycle.storedStatus(.bug, bug1.id), "fixing")

        let bug2 = try flow.features.createBug(BugReportDraft(title: "Batch codex one", body: "Detail", provenance: "Test"))
        let bug3 = try flow.features.createBug(BugReportDraft(title: "Batch codex two", body: "Detail", provenance: "Test"))
        flow.bugBatch.toggle(try XCTUnwrap(flow.features.bug(at: bug2.url)))
        flow.bugBatch.toggle(try XCTUnwrap(flow.features.bug(at: bug3.url)))
        flow.fixBasketWithAI()
        let sentBatchCodex = try XCTUnwrap(spy.sent.last)
        XCTAssertTrue(sentBatchCodex.submit)
        XCTAssertTrue(sentBatchCodex.terminal === codexTerminal)
        XCTAssertTrue(sentBatchCodex.prompt.hasPrefix("/goal fix this batch of 2 bugs"))
        // The request is part of the goal; the bugs' lifecycle block follows it.
        XCTAssertTrue(sentBatchCodex.prompt.components(separatedBy: "\n\n")[0].contains(try parallelRequest(.items, codex)))
        XCTAssertTrue(sentBatchCodex.prompt.contains(try parallelRequest(.items, codex)))
        XCTAssertFalse(sentBatchCodex.prompt.contains("in turn"))
        XCTAssertEqual(flow.features.lifecycle.storedStatus(.bug, bug2.id), "fixing")
        XCTAssertEqual(flow.features.lifecycle.storedStatus(.bug, bug3.id), "fixing")
    }

    /// Project default is Copilot (its goal is `/autopilot`), but normal routing picks an open Claude terminal.
    /// Both single and batch Fix with AI must use Claude's `/goal` syntax matching the actual recipient.
    func assertClaudeRecipientOverridesCopilotDefault() throws {
        AssistantChoice(project: root).setTool(copilot.rawValue)
        spy.target = claudeTerminal
        let bug4 = try flow.features.createBug(BugReportDraft(title: "Single claude recipient", body: "Detail", provenance: "Test"))
        flow.fixBugWithAI(bug4.url)
        let sentSingleClaude = try XCTUnwrap(spy.sent.last)
        XCTAssertTrue(sentSingleClaude.terminal === claudeTerminal)
        XCTAssertTrue(sentSingleClaude.prompt.hasPrefix("/goal fix the bug described in "))
        // One line: the request is part of the goal, not a second prompt.
        XCTAssertTrue(sentSingleClaude.prompt.components(separatedBy: "\n\n")[0].contains(try parallelRequest(.parts, claude)))
        XCTAssertEqual(flow.features.lifecycle.storedStatus(.bug, bug4.id), "fixing")

        let bug5 = try flow.features.createBug(BugReportDraft(title: "Batch claude one", body: "Detail", provenance: "Test"))
        let bug6 = try flow.features.createBug(BugReportDraft(title: "Batch claude two", body: "Detail", provenance: "Test"))
        flow.bugBatch.toggle(try XCTUnwrap(flow.features.bug(at: bug5.url)))
        flow.bugBatch.toggle(try XCTUnwrap(flow.features.bug(at: bug6.url)))
        // Failed handoff leaves bugs unmarked and basket intact.
        spy.sends = false
        flow.fixBasketWithAI()
        XCTAssertEqual(flow.features.lifecycle.storedStatus(.bug, bug5.id), "open")
        XCTAssertEqual(flow.features.lifecycle.storedStatus(.bug, bug6.id), "open")
        XCTAssertEqual(flow.bugBatch.eligible.count, 2)

        spy.sends = true
        flow.fixBasketWithAI()
        let sentBatchClaude = try XCTUnwrap(spy.sent.last)
        XCTAssertTrue(sentBatchClaude.terminal === claudeTerminal)
        XCTAssertTrue(sentBatchClaude.prompt.hasPrefix("/goal fix this batch of 2 bugs"))
        XCTAssertTrue(sentBatchClaude.prompt.contains(try parallelRequest(.items, claude)))
        XCTAssertTrue(sentBatchClaude.prompt.contains("use a workflow"))
        XCTAssertEqual(flow.features.lifecycle.storedStatus(.bug, bug5.id), "fixing")
        XCTAssertEqual(flow.features.lifecycle.storedStatus(.bug, bug6.id), "fixing")
        XCTAssertTrue(flow.bugBatch.basket.isEmpty)
    }

    /// An explicit terminal override also beats both the project default and the shown terminal.
    func assertAnExplicitTerminalWins() throws {
        let bug7 = try flow.features.createBug(BugReportDraft(title: "Explicit copilot", body: "Detail", provenance: "Test"))
        flow.fixBugWithAI(bug7.url, in: copilotTerminal)
        let sentExplicit = try XCTUnwrap(spy.sent.last)
        XCTAssertTrue(sentExplicit.terminal === copilotTerminal)
        XCTAssertTrue(sentExplicit.prompt.hasPrefix("/autopilot fix the bug described in "), "Copilot gets its own goal command")
        XCTAssertTrue(sentExplicit.prompt.contains(try parallelRequest(.parts, copilot)))
        XCTAssertEqual(flow.features.lifecycle.storedStatus(.bug, bug7.id), "fixing")
    }
}

extension EditorHostTests {
    @MainActor func testFixBugAndBatchBuildPromptForActualReceivingTerminal() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("feature-recipient-host-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let claude = try XCTUnwrap(CLITool(rawValue: "claude"))
        let codex = try XCTUnwrap(CLITool(rawValue: "codex"))
        let copilot = try XCTUnwrap(CLITool(rawValue: "copilot"))
        let originalBackend = AIAssistantPreferences.backend(project: root)
        defer { AssistantChoice(project: root).setTool(originalBackend.rawValue) }
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { window.composition.close() }
        window.project.beginOpening(root)
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        _ = try ProjectWorkflowStore(projectRoot: root).save(.standard, expectedRevision: 0)

        let claudeTerminal = TerminalSession(directory: root, profile: .assistant(claude))
        let codexTerminal = TerminalSession(directory: root, profile: .assistant(codex))
        let copilotTerminal = TerminalSession(directory: root, profile: .assistant(copilot))
        let spy = FeatureFlowRoutingSpy(target: codexTerminal)
        let flow = FeatureFlowCoordinator(project: window.project, assistants: spy, tabs: window, panels: WindowPanels(layout: window.layout, chrome: window.chrome, requests: window.requests),
                                          sources: FeatureFlowSources(gitClient: window.composition.gitClient,
                                                                      research: window.composition.research))
        defer { flow.close() }
        flow.features.setup(root: root)
        let recipients = RecipientFixture(root: root, claude: claude, codex: codex, copilot: copilot, flow: flow, spy: spy,
                                          claudeTerminal: claudeTerminal, codexTerminal: codexTerminal, copilotTerminal: copilotTerminal)
        try recipients.assertCodexRecipientOverridesClaudeDefault()
        try recipients.assertClaudeRecipientOverridesCopilotDefault()
        try recipients.assertAnExplicitTerminalWins()
    }
}
