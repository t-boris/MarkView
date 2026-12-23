import Foundation
import AppKit
import MarkViewCore
import XCTest
@testable import MarkView

extension EditorHostTests {
    @MainActor func testRealFeatureFlowProjectLifecycle() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("feature-lifecycle-host-" + UUID().uuidString)
        let first = base.appendingPathComponent("first", isDirectory: true)
        let second = base.appendingPathComponent("second", isDirectory: true)
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        _ = try ProjectWorkflowStore(projectRoot: first).save(.standard, expectedRevision: 0)
        _ = try ProjectWorkflowStore(projectRoot: second).save(.standard, expectedRevision: 0)
        let settings = Settings.standard
        let previous = settings.stored(Setting.gitHubEnabled)
        settings.set(false, for: Setting.gitHubEnabled)
        defer {
            if let previous { settings.set(previous, for: Setting.gitHubEnabled) } else { settings.remove(Setting.gitHubEnabled) }
        }
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: base.appendingPathComponent("recent.json"))
        defer { window.composition.close() }
        window.project.fileTree.rootNode = FileNode(url: first, isDirectory: true)
        let flow = window.flow
        flow.setUp(at: first)
        XCTAssertEqual(flow.features.root, first)
        XCTAssertTrue(flow.features.assistant.project === window.project)
        XCTAssertNil(flow.gitHub.root)
        let bug = try flow.features.createBug(BugReportDraft(title: "First", body: "Fixture", provenance: "Test"))
        flow.bugBatch.toggle(try XCTUnwrap(flow.features.bug(at: bug.url)))
        XCTAssertEqual(flow.bugBatch.basket.count, 1)
        flow.setUp(at: first)
        XCTAssertEqual(flow.bugBatch.basket.count, 1, "Reopening the same folder keeps its basket")
        window.project.fileTree.rootNode = FileNode(url: second, isDirectory: true)
        flow.cancelWork()
        flow.setUp(at: second)
        XCTAssertEqual(flow.features.root, second)
        XCTAssertTrue(flow.bugBatch.basket.isEmpty, "A different folder starts with an empty basket")
        XCTAssertNil(flow.gitHub.root)
        settings.set(true, for: Setting.gitHubEnabled)
        for _ in 0..<200 where flow.gitHub.root != second { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(flow.gitHub.root, second)
        settings.set(false, for: Setting.gitHubEnabled)
        for _ in 0..<200 where flow.gitHub.root != nil { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertNil(flow.gitHub.root)
        flow.reset()
        XCTAssertNil(flow.features.root)
        XCTAssertNil(flow.gitHub.root)
        flow.close()
        settings.set(true, for: Setting.gitHubEnabled)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertNil(flow.gitHub.root, "A closed window no longer follows the integration setting")
    }

    @MainActor func testRealFeatureFlowResearchComment() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("feature-comment-host-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("research.md")
        try "# Research\n\n## Findings\n\nThe selected passage.\n".write(to: file, atomically: true, encoding: .utf8)
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { window.composition.close() }
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        await window.tabs.openTextFile(file)
        let fixture = FeatureIntakeFixture()
        await fixture.setMode(.text)
        AIAssistantRunner.setTestRunner { request, delta, activity in try await fixture.run(request, delta, activity) }
        defer { AIAssistantRunner.setTestRunner(nil) }
        window.flow.runFeatureAction("comment", text: "The selected passage.", question: "Tighten this")
        XCTAssertTrue(window.research.jobs.isRunning(on: file))
        for _ in 0..<500 where window.research.jobs.isRunning(on: file) { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertFalse(window.research.jobs.isRunning(on: file))
        let request = await fixture.lastRequest()
        let sent = try XCTUnwrap(request)
        XCTAssertTrue(sent.prompt.contains("The selected passage."))
        XCTAssertTrue(sent.prompt.contains("Tighten this"))
        XCTAssertEqual(sent.project?.standardizedFileURL.path, root.standardizedFileURL.path)
        let revised = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(revised.contains("Fixture answer"))
        XCTAssertTrue(revised.contains("## Findings"))
    }

    @MainActor func testRealFeatureFlowSelectedTextAction() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("feature-selection-host-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try ProjectWorkflowStore(projectRoot: root).save(.standard, expectedRevision: 0)
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { window.composition.close() }
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        let tabs = FeatureFlowTabsSpy()
        let assistant = FeatureFlowAssistantSpy(root: root)
        let flow = FeatureFlowCoordinator(project: window.project, assistants: assistant, tabs: tabs, panels: WindowPanels(layout: window.layout, chrome: window.chrome, requests: window.requests),
                                          sources: FeatureFlowSources(gitClient: window.composition.gitClient,
                                                                      research: window.composition.research))
        defer { flow.close() }
        flow.features.setup(root: root)
        let slug = try XCTUnwrap(flow.features.createFeature(title: "Test feature", idea: "An idea"))
        let overview = try XCTUnwrap(flow.features.feature(slug)?.overviewURL)
        tabs.activeTab = OpenTab(url: overview, content: "", originalContent: "")
        let fixture = FeatureIntakeFixture()
        await fixture.setMode(.text)
        AIAssistantRunner.setTestRunner { request, delta, activity in try await fixture.run(request, delta, activity) }
        defer { AIAssistantRunner.setTestRunner(nil) }
        flow.runFeatureAction("ask", text: "selected passage", question: "why?")
        for _ in 0..<500 {
            if flow.features.assistant.results.first?.pending == false { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let result = try XCTUnwrap(flow.features.assistant.results.first)
        XCTAssertFalse(result.pending)
        XCTAssertEqual(result.text, "Fixture answer")
        XCTAssertEqual(result.feature, slug)
        let request = await fixture.lastRequest()
        let sent = try XCTUnwrap(request)
        XCTAssertTrue(sent.prompt.contains("selected passage"))
        XCTAssertTrue(sent.prompt.contains("why?"))
        XCTAssertTrue(sent.prompt.contains("docs/features/\(slug)/overview.md"))
        XCTAssertEqual(window.layout.navigatorTab, .feature)
        XCTAssertTrue(window.chrome.showTOC)
        flow.runFeatureAction("nonsense", text: "ignored", question: "")
        try await Task.sleep(nanoseconds: 100_000_000)
        let count = await fixture.count()
        XCTAssertEqual(count, 1)
    }

    @MainActor func testRealFeatureFlowLocalBranches() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("feature-git-host-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func git(_ args: [String]) async throws -> String { try await runFixtureGit(args, in: root) }
        _ = try await git(["init", "-q", "-b", "main"])
        _ = try await git(["config", "core.hooksPath", "/dev/null"])
        let file = root.appendingPathComponent("tracked.md")
        try "main\n".write(to: file, atomically: true, encoding: .utf8)
        _ = try await git(["add", "tracked.md"])
        _ = try await git(["commit", "-q", "-m", "initial"])
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { window.composition.close() }
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        window.composition.gitClient.workingDirectory = root
        await window.tabs.openTextFile(file)
        let createError = await window.flow.createBranch("topic", from: "main")
        XCTAssertNil(createError)
        let topic = try await git(["branch", "--show-current"])
        XCTAssertEqual(topic, "topic")
        try "topic\n".write(to: file, atomically: true, encoding: .utf8)
        _ = try await git(["add", "tracked.md"])
        _ = try await git(["commit", "-q", "-m", "topic"])
        let switchError = await window.flow.switchBranch("main")
        XCTAssertNil(switchError)
        for _ in 0..<300 where window.tabs.activeTab?.content != "main\n" { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(window.tabs.activeTab?.content, "main\n")
        let main = try await git(["branch", "--show-current"])
        XCTAssertEqual(main, "main")
        let againError = await window.flow.switchBranch("topic")
        XCTAssertNil(againError)
        for _ in 0..<300 where window.tabs.activeTab?.content != "topic\n" { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(window.tabs.activeTab?.content, "topic\n")
        let duplicateError = await window.flow.createBranch("topic", from: "main")
        XCTAssertNotNil(duplicateError)
        try "modified\n".write(to: file, atomically: true, encoding: .utf8)
        let checkoutError = await window.flow.checkoutPullRequest(6)
        XCTAssertTrue(checkoutError?.contains("uncommitted changes") == true)
        XCTAssertTrue(checkoutError?.contains("#6") == true)
        let current = try await git(["branch", "--show-current"])
        XCTAssertEqual(current, "topic")
        let blank = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("blank.json"))
        defer { blank.composition.close() }
        let noFolder = await blank.flow.checkoutPullRequest(1)
        XCTAssertEqual(noFolder, "No folder open.")
    }

    @MainActor func testRealFeatureFlowGitHubTabs() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("feature-github-tabs-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let blank = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("blank.json"))
        defer { blank.composition.close() }
        blank.flow.openGitHubTab(.issue(number: 4, repo: "o/r", title: "#4"))
        XCTAssertTrue(blank.tabs.openTabs.isEmpty)
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { window.composition.close() }
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        window.chrome.showCenter = false
        let run = GitHubItem.run(id: 3, repo: "o/r", title: "run")
        window.flow.openGitHubTab(run)
        XCTAssertEqual(window.layout.gitSection, .actions)
        XCTAssertEqual(window.layout.workSection, .git)
        XCTAssertEqual(window.layout.workspaceArea, .files)
        XCTAssertTrue(window.chrome.showCenter)
        guard case .github(let openedRun)? = window.tabs.activeTab?.kind else { return XCTFail("Run tab was not opened") }
        XCTAssertEqual(openedRun, run)
        let issue = GitHubItem.issue(number: 4, repo: "o/r", title: "#4")
        window.flow.openGitHubTab(issue)
        XCTAssertEqual(window.layout.gitSection, .issues)
        guard case .github(let openedIssue)? = window.tabs.activeTab?.kind else { return XCTFail("Issue tab was not opened") }
        XCTAssertEqual(openedIssue, issue)
        let pull = GitHubItem.pullRequest(number: 5, repo: "o/r", title: "#5")
        window.flow.openGitHubTab(pull)
        XCTAssertEqual(window.layout.gitSection, .pullRequests)
        guard case .github(let openedPull)? = window.tabs.activeTab?.kind else { return XCTFail("Pull request tab was not opened") }
        XCTAssertEqual(openedPull, pull)
        let count = window.tabs.openTabs.count
        window.flow.openGitHubTab(run)
        XCTAssertEqual(window.tabs.openTabs.count, count)
        guard case .github(let selected)? = window.tabs.activeTab?.kind else { return XCTFail("Run tab was not selected") }
        XCTAssertEqual(selected, run)
    }

    @MainActor func testRealFeatureFlowResumeHandoff() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("feature-resume-host-" + UUID().uuidString)
        let root = base.appendingPathComponent("project", isDirectory: true).resolvingSymlinksInPath()
        let outside = base.appendingPathComponent("outside.md")
        let docs = root.appendingPathComponent("docs", isDirectory: true)
        try FileManager.default.createDirectory(at: docs.appendingPathComponent("folder"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let file = docs.appendingPathComponent("a.md")
        try "inside".write(to: file, atomically: true, encoding: .utf8)
        try "outside".write(to: outside, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: docs.appendingPathComponent("link.md"), withDestinationURL: outside)
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: base.appendingPathComponent("recent.json"))
        defer { window.composition.close() }
        openKeepingFolderHistory(window, root)
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        let flow = window.flow
        XCTAssertEqual(flow.projectRoot?.standardizedFileURL.path, root.standardizedFileURL.path)
        flow.resumeHandoff(slug: "f1", title: "No project", linkedFiles: ["docs/a.md"])
        XCTAssertNil(window.requests.handoffResume)
        flow.features.setup(root: root)
        flow.resumeHandoff(slug: "f1", title: "Cancelled", linkedFiles: ["docs/a.md"])
        flow.cancelWork()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertNil(window.requests.handoffResume)
        XCTAssertTrue(window.tabs.openTabs.isEmpty)
        let missing = ["docs/gone.md", "docs/folder", "/etc/hosts", "../escape.md", "docs/link.md", "docs//a.md", ""]
        flow.resumeHandoff(slug: "f1", title: "Feature one", linkedFiles: ["docs/a.md"] + missing)
        for _ in 0..<200 where window.requests.handoffResume == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        let resume = try XCTUnwrap(window.requests.handoffResume)
        XCTAssertEqual(resume.slug, "f1")
        XCTAssertEqual(resume.title, "Feature one")
        XCTAssertEqual(resume.missingFiles, missing)
        for _ in 0..<200 where window.tabs.activeTab?.url != file { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(window.tabs.openTabs.filter(\.isFileBacked).map(\.url), [file])
        XCTAssertEqual(window.layout.workspaceArea, .files)
        window.requests.handoffResume = nil
        flow.resumeHandoff(slug: "f2", title: "Old project", linkedFiles: ["docs/a.md"])
        let other = base.appendingPathComponent("other", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        flow.features.setup(root: other)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertNil(window.requests.handoffResume, "A result from the previous folder is dropped")
    }
}
