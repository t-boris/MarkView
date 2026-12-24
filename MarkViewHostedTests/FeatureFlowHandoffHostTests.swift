import Foundation
import AppKit
import os
import MarkViewCore
import XCTest
@testable import MarkView

/// The flow of the hand-off test: one project with a saved workflow, and the assistant that records what reaches it.
@MainActor
private struct HandoffFixture {
    let root: URL
    let window: WorkspaceManager
    let assistant: FeatureFlowAssistantSpy
    let flow: FeatureFlowCoordinator

    func assertAFeatureMustSayWhetherItChangesTheUI(slug: String, folder: URL) {
        flow.implementWithAI(folder)
        XCTAssertNil(window.requests.doneRequest)
        XCTAssertTrue(flow.features.lastError?.contains("does not record whether it changes the UI") == true)
        flow.features.lastError = nil
        flow.features.setChangesUI(slug, false)
        flow.implementWithAI(folder)
        XCTAssertEqual(window.requests.doneRequest, folder)
        XCTAssertTrue(assistant.sent.isEmpty)
    }

    func assertImplementationIsHandedOverOnce(slug: String, folder: URL) throws -> (log: LifecycleLog, file: URL) {
        let before = try XCTUnwrap(flow.features.feature(slug)?.status)
        assistant.sends = false
        flow.startImplementation(folder, done: .standard)
        XCTAssertTrue(assistant.sent.isEmpty)
        XCTAssertEqual(flow.features.feature(slug)?.status, before)
        assistant.sends = true
        flow.startImplementation(root.appendingPathComponent("notes.md"), done: .standard)
        XCTAssertEqual(assistant.sent.count, 1)
        XCTAssertTrue(assistant.sent[0].submit)
        XCTAssertTrue(assistant.sent[0].prompt.contains("notes.md"))
        XCTAssertFalse(assistant.sent[0].prompt.contains("MarkView issue lifecycle"))
        XCTAssertEqual(flow.features.feature(slug)?.status, before)
        let evidenceURL = root.appendingPathComponent("test-lifecycle-events.jsonl")
        let evidence = LifecycleLog(testURL: evidenceURL)
        flow.features.testLifecycleLog = evidence
        flow.features.updateFeature(slug) { front, _ in front.set("status", "ready") }
        XCTAssertEqual(flow.features.feature(slug)?.status, "ready")
        flow.startImplementation(folder, done: .standard)
        XCTAssertEqual(assistant.sent.count, 2)
        let sentFeature = try XCTUnwrap(assistant.sent.last)
        XCTAssertTrue(sentFeature.submit)
        XCTAssertTrue(sentFeature.prompt.contains("docs/features/\(slug)"))
        XCTAssertTrue(sentFeature.prompt.contains("MarkView issue lifecycle for feature \(slug)"))
        XCTAssertEqual(flow.features.feature(slug)?.status, "implementing")
        XCTAssertEqual(flow.features.lifecycle.history(.feature, slug)?.changes.last?.actor.kind, .human)
        return (evidence, evidenceURL)
    }

    func assertTheStartIsRecorded(slug: String, in evidence: LifecycleLog, file evidenceURL: URL) async throws {
        for _ in 0..<500 where evidence.events(project: root.standardizedFileURL.path, feature: slug).isEmpty {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let events = evidence.events(project: root.standardizedFileURL.path, feature: slug)
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.stage, .workStarted)
        await evidence.drainTestWrites()
        let persisted = try String(contentsOf: evidenceURL, encoding: .utf8)
        let line = try XCTUnwrap(persisted.split(separator: "\n").first)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let recorded = try decoder.decode(LifecycleEvent.self, from: Data(line.utf8))
        XCTAssertEqual(recorded.feature, slug)
        XCTAssertEqual(recorded.project, root.standardizedFileURL.path)
        XCTAssertEqual(recorded.stage, .workStarted)
        XCTAssertTrue(recorded.note?.contains("Claude") == true)
    }

    func assertASingleFileWorkspaceUsesTheStandardDone(folder: URL) {
        let singleFileProject = ProjectContext(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("single-recent.json"))
        singleFileProject.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        let singleFileAssistant = FeatureFlowAssistantSpy(root: root)
        let singleFileRequests = WindowRequests()
        let singleFileFlow = FeatureFlowCoordinator(project: singleFileProject, assistants: singleFileAssistant, tabs: window,
                                                    panels: WindowPanels(layout: window.layout, chrome: window.chrome,
                                                                         requests: singleFileRequests),
                                                    sources: FeatureFlowSources(gitClient: window.composition.gitClient,
                                                                                research: window.composition.research))
        defer { singleFileFlow.close(); singleFileProject.close() }
        singleFileFlow.implementWithAI(folder)
        XCTAssertNil(singleFileRequests.doneRequest)
        XCTAssertEqual(singleFileAssistant.sent.count, 1, "A single-file workspace uses the standard definition of done")
    }

    func assertABugIsHandedOverUnlessClosed() throws {
        let bug = try flow.features.createBug(BugReportDraft(title: "Broken", body: "A fixture", provenance: "Test"))
        let bugStatus = try XCTUnwrap(flow.features.bug(at: bug.url)?.status)
        let canStart = flow.features.lifecycle.canStartByHandoff(.bug, bug.id)
        let target = flow.features.lifecycle.startTarget(.bug, from: bugStatus, issue: bug.id)
        XCTAssertTrue(canStart, "Bug \(bug.id), stored status \(flow.features.lifecycle.storedStatus(.bug, bug.id) ?? "nil"), target \(target ?? "nil"), error \(flow.features.lastError ?? "none")")
        assistant.sends = false
        flow.fixBugWithAI(bug.url)
        XCTAssertEqual(flow.features.bug(at: bug.url)?.status, bugStatus)
        assistant.sends = true
        flow.fixBugWithAI(bug.url)
        XCTAssertEqual(assistant.sent.count, 3)
        let sentBug = try XCTUnwrap(assistant.sent.last)
        XCTAssertTrue(sentBug.prompt.contains(bug.url.lastPathComponent))
        XCTAssertTrue(sentBug.prompt.contains("MarkView issue lifecycle for bug \(bug.id)"))
        XCTAssertTrue(sentBug.submit)
        XCTAssertNotEqual(flow.features.bug(at: bug.url)?.status, bugStatus)
        XCTAssertEqual(flow.features.lifecycle.history(.bug, bug.id)?.changes.last?.actor.kind, .human)
        XCTAssertTrue(flow.features.updateBug(bug.url) { front, _ in front.set("status", "closed") })
        let beforeClosed = assistant.sent.count
        flow.fixBugWithAI(bug.url)
        XCTAssertEqual(assistant.sent.count, beforeClosed)
        XCTAssertTrue(flow.features.lastError?.contains("closed") == true)
        let otherTerminal = TerminalSession(directory: root, profile: .assistant(CLITool(rawValue: "codex")!))
        flow.fixBugWithAI(root.appendingPathComponent("loose.md"), in: otherTerminal)
        XCTAssertEqual(assistant.sent.count, beforeClosed + 1)
        XCTAssertTrue(assistant.sent.last?.terminal === otherTerminal)
    }

    /// BUG-141: a bug is not handed over while the assistant answers in its discussion; it is once the reply is in.
    func assertADiscussionTurnHoldsTheBugHandoff() async throws {
        let talked = try flow.features.createBug(BugReportDraft(title: "Talked about", body: "## Summary\n\nA fixture", provenance: "Test"))
        let released = OSAllocatedUnfairLock(initialState: false)
        AIAssistantRunner.setTestRunner { _, _, _ in
            while !released.withLock({ $0 }) { try await Task.sleep(nanoseconds: 10_000_000) }
            return try CLICompletion.Result(text: "", structured: ["reply": "Noted.", "agreed": [String](), "settled": [String](),
                                                                   "questions": [Any](), "ready_to_fix": false],
                                            inputTokens: 0, outputTokens: 0, costUSD: nil)
        }
        defer { AIAssistantRunner.setTestRunner(nil) }
        let turnStarted = flow.features.assistant.start("discuss:bug:" + talked.id) { await $0.discussBug(talked.url, message: "Is it urgent?") }
        XCTAssertTrue(turnStarted)
        for _ in 0..<500 where !flow.features.assistant.isWorkingOnBug(talked.id) { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(flow.features.assistant.isWorkingOnBug(talked.id))
        let beforeTurn = assistant.sent.count
        flow.fixBugWithAI(talked.url)
        XCTAssertEqual(assistant.sent.count, beforeTurn, "No hand-off while the reply is being written")
        XCTAssertTrue(flow.features.lastError?.contains("still answering") == true)
        released.withLock { $0 = true }
        for _ in 0..<500 where flow.features.assistant.isWorkingOnBug(talked.id) { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertFalse(flow.features.assistant.isWorkingOnBug(talked.id))
        flow.fixBugWithAI(talked.url)
        XCTAssertEqual(assistant.sent.count, beforeTurn + 1)
    }

    func assertPullRequestPromptsFollowTheWork() async {
        let result = await flow.fixInPullRequest(14, prompt: "Please fix.", work: .parts)
        XCTAssertNil(result)
        XCTAssertEqual(assistant.sent.last?.prompt, ParallelWork.parts.ask("Please fix.\n\nNote: this is pull request #14; its branch may not be the one checked out here.",
                                                                          tool: CLITool(rawValue: "claude")))
        let plain = await flow.fixInPullRequest(nil, prompt: "Review it.", work: .items)
        XCTAssertNil(plain)
        XCTAssertEqual(assistant.sent.last?.prompt, ParallelWork.items.ask("Review it.", tool: CLITool(rawValue: "claude")))
        XCTAssertTrue(assistant.sent.last?.prompt.contains("use a workflow") == true)
    }
}

extension EditorHostTests {
    @MainActor func testRealFeatureFlowAssistantHandoffs() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("feature-handoff-host-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "feature-handoff-host-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let project = ProjectContext(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"), settings: Settings(defaults))
        project.beginOpening(root)
        project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("window-recent.json"))
        defer { window.composition.close() }
        let assistant = FeatureFlowAssistantSpy(root: root)
        let flow = FeatureFlowCoordinator(project: project, assistants: assistant, tabs: window, panels: WindowPanels(layout: window.layout, chrome: window.chrome, requests: window.requests),
                                          sources: FeatureFlowSources(gitClient: window.composition.gitClient,
                                                                      research: window.composition.research))
        defer { flow.close(); project.close() }
        _ = try ProjectWorkflowStore(projectRoot: root).save(.standard, expectedRevision: 0)
        flow.features.setup(root: root)
        let slug = try XCTUnwrap(flow.features.createFeature(title: "A feature", idea: "A fixture"))
        let folder = root.appendingPathComponent("docs/features/\(slug)")
        let handoff = HandoffFixture(root: root, window: window, assistant: assistant, flow: flow)
        // A feature that says nothing about the UI is not handed over; one with no visible change needs no preview.
        handoff.assertAFeatureMustSayWhetherItChangesTheUI(slug: slug, folder: folder)
        let evidence = try handoff.assertImplementationIsHandedOverOnce(slug: slug, folder: folder)
        try await handoff.assertTheStartIsRecorded(slug: slug, in: evidence.log, file: evidence.file)
        handoff.assertASingleFileWorkspaceUsesTheStandardDone(folder: folder)
        try handoff.assertABugIsHandedOverUnlessClosed()
        try await handoff.assertADiscussionTurnHoldsTheBugHandoff()
        await handoff.assertPullRequestPromptsFollowTheWork()
    }
}
