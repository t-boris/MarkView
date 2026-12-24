import AppKit
import Combine
import MarkViewCore
import XCTest
@testable import MarkView

extension EditorHostTests {
    @MainActor func testRealWindowCompositionIsolationAndClose() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("composition-host-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("first.json"))
        let second = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("second.json"))
        defer { second.composition.close() }
        let composition = first.composition
        XCTAssertTrue(composition.project === first.project)
        XCTAssertTrue(composition.tabs === first.tabs)
        XCTAssertTrue(composition.terminals === first.terminals)
        XCTAssertTrue(composition.browser === first.browser)
        XCTAssertTrue(composition.flow === first.flow)
        XCTAssertFalse(composition.project === second.project)
        XCTAssertFalse(composition.tabs === second.tabs)
        XCTAssertFalse(composition.polling === second.polling)
        XCTAssertTrue(composition.tabs.polling === composition.polling)
        XCTAssertTrue(composition.project.fileTree.polling === composition.polling)
        var changes = 0
        let changeSubscription = composition.changes.sink { changes += 1 }
        composition.project.objectWillChange.send()
        composition.codeXRay.objectWillChange.send()
        XCTAssertEqual(changes, 2, "Project and code changes both reach the window")
        changeSubscription.cancel()

        let repo = GitHubRepo(slug: "example/project", remote: "origin", isUpstream: false)
        composition.flow.gitHub.selectedRepo = repo
        XCTAssertEqual(composition.codeXRay.architecture.review.gitHubRepo, repo)
        XCTAssertNil(second.codeXRay.architecture.review.gitHubRepo)
        composition.flow.gitHub.selectedRepo = nil
        XCTAssertNil(composition.codeXRay.architecture.review.gitHubRepo)

        let pending = Task { @MainActor in
            while !Task.isCancelled { try? await Task.sleep(nanoseconds: 10_000_000) }
        }
        composition.taskBag.store(pending, for: "composition-test")
        composition.polling.every(60, key: "composition-test") {}
        XCTAssertEqual(composition.taskBag.activeCount, 1)
        XCTAssertTrue(composition.polling.keys.contains("composition-test"))
        composition.close()
        XCTAssertTrue(pending.isCancelled)
        XCTAssertEqual(composition.taskBag.activeCount, 0)
        XCTAssertTrue(composition.polling.keys.isEmpty)
        composition.flow.gitHub.selectedRepo = repo
        XCTAssertNil(composition.codeXRay.architecture.review.gitHubRepo)
        composition.flow.gitHub.selectedRepo = nil
        await pending.value
    }

    @MainActor func testRealWindowCompositionReloadsProjectTree() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("composition-reload-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let document = root.appendingPathComponent("document.md")
        try "before".write(to: document, atomically: true, encoding: .utf8)
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { window.composition.close() }
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        await window.tabs.openTextFile(document)
        XCTAssertEqual(window.tabs.activeTab?.content, "before")
        try "after".write(to: document, atomically: true, encoding: .utf8)
        let added = root.appendingPathComponent("added.md")
        try "new".write(to: added, atomically: true, encoding: .utf8)
        await window.tabs.reloadChangedOpenFiles(all: true)
        XCTAssertEqual(window.tabs.activeTab?.content, "after")
        for _ in 0..<100 {
            if window.project.fileTree.rootNode?.children?.contains(where: { $0.url == added }) == true { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(window.project.fileTree.rootNode?.children?.contains(where: { $0.url == added }) == true,
                      "Reloading an externally changed tab refreshes the real project tree")
    }

    @MainActor func testRealWindowCompositionClosesInsightTab() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("composition-insight-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { window.composition.close() }
        let cache = try InsightCache(workspaceURL: root, sessionId: UUID(), pagePolicy: "")
        let session = InsightSession(folderURL: root, mdFiles: [], graphRAG: nil, cache: cache)
        window.showInsightTab(session, placeholder: root.appendingPathComponent(".insight-test"))
        var releasedWhileTabPresent = false
        let subscription = window.insight.blobReleases.sink {
            releasedWhileTabPresent = window.tabs.openTabs.contains { tab in
                if case .insight(let current) = tab.kind { return current.id == session.id }
                return false
            }
        }
        window.tabs.closeTab(at: 0)
        for _ in 0..<100 where !window.tabs.openTabs.isEmpty {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(releasedWhileTabPresent, "The window releases blob URLs before removing the Insight tab")
        XCTAssertTrue(window.tabs.openTabs.isEmpty, "The window removes the tab after session cancellation")
        subscription.cancel()
    }

    @MainActor func testRealWindowCompositionClosesTerminalTab() throws {
        let root = URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent("mvct-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let previousSocketDirectory = getenv("MARKVIEW_SOCKET_DIR").map { String(cString: $0) }
        setenv("MARKVIEW_SOCKET_DIR", root.path, 1)
        defer {
            if let previousSocketDirectory { setenv("MARKVIEW_SOCKET_DIR", previousSocketDirectory, 1) }
            else { unsetenv("MARKVIEW_SOCKET_DIR") }
            try? FileManager.default.removeItem(at: root)
        }
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        let terminal = window.openTerminal(in: root, startupCommand: nil)
        let socketPath = AgentToolServer.socketPath
        let createdListener = socketPath?.hasPrefix(root.path + "/") == true
        defer {
            window.composition.close()
            AgentToolServer.unregister(window.browser.controlID)
            if createdListener { AgentToolServer.shutdown() }
        }
        XCTAssertTrue(window.terminals.tabTerminal(terminal.id) === terminal)
        XCTAssertNotNil(socketPath, "The test host can register the terminal's control socket")
        XCTAssertEqual(window.tabs.openTabs.count, 1)
        XCTAssertFalse(terminal.isRunning, "Creating the fixture does not start a shell")
        window.tabs.closeTab(at: 0)
        XCTAssertNil(window.terminals.tabTerminal(terminal.id), "Closing the tab removes its owned terminal")
        XCTAssertTrue(window.tabs.openTabs.isEmpty)
    }

    @MainActor func testRealWindowCompositionRefreshesGitOnActivation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("composition-git-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let restoreGitEnvironment = isolateGitEnvironment()
        defer { restoreGitEnvironment() }
        guard await makeCommittedRepository(at: root) else { return }
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { window.composition.close() }
        let git = window.gitClient
        git.workingDirectory = root
        var reports: [String] = []
        let subscription = git.branchReports.sink { reports.append($0) }
        defer { subscription.cancel() }

        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertTrue(reports.isEmpty, "A window without a detected repository does not refresh")
        git.isGitRepo = true
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        for _ in 0..<100 where reports.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(reports.first, "main", "Activation refreshes the actual repository")
        git.isOperating = true
        let reportCount = reports.count
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        window.project.fileTree.timerBeats.send()
        XCTAssertFalse(window.taskBag.contains(key: "git-status"), "A file watcher beat does not refresh Git during an operation")
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(reports.count, reportCount, "Activation does not refresh while Git is busy")
        window.composition.close()
        git.isOperating = false
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(reports.count, reportCount, "A closed window no longer responds to activation")
    }

    /// Points Git at no user or system configuration and clears the repository variables; the result puts the old values back.
    private func isolateGitEnvironment() -> () -> Void {
        let variables = ["GIT_CONFIG_GLOBAL", "GIT_CONFIG_SYSTEM", "GIT_CONFIG_NOSYSTEM", "GIT_TERMINAL_PROMPT",
                         "GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_CONFIG_COUNT"]
        let previous = variables.map { name in (name, getenv(name).map { String(cString: $0) }) }
        for name in variables { unsetenv(name) }
        setenv("GIT_CONFIG_GLOBAL", "/dev/null", 1)
        setenv("GIT_CONFIG_SYSTEM", "/dev/null", 1)
        setenv("GIT_CONFIG_NOSYSTEM", "1", 1)
        setenv("GIT_TERMINAL_PROMPT", "0", 1)
        return {
            for (name, value) in previous {
                if let value { setenv(name, value, 1) } else { unsetenv(name) }
            }
        }
    }

    /// Makes `root` a repository with one empty commit on `main`; false when Git failed, which is already reported.
    @MainActor private func makeCommittedRepository(at root: URL) async -> Bool {
        let initialized = await Subprocess.run(.init(executable: "/usr/bin/git", arguments: ["init", "-q", "-b", "main"], cwd: root))
        XCTAssertEqual(initialized.exitCode, 0)
        guard initialized.exitCode == 0 else { return false }
        let committed = await Subprocess.run(.init(executable: "/usr/bin/git", arguments: ["-c", "user.name=Test",
            "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null",
            "commit", "--allow-empty", "-qm", "fixture"], cwd: root))
        XCTAssertEqual(committed.exitCode, 0)
        guard committed.exitCode == 0 else { return false }
        return true
    }

    @MainActor func testRealWindowCompositionRoutesSavedFiles() async throws {
        guard Bundle.main.bundleIdentifier == "com.markview.tests.apphost" else {
            XCTFail("The automatic-analysis setting may only be changed in the isolated test host")
            return
        }
        let original = Settings.standard.stored(Setting.autoAnalyze)
        Settings.standard.set(false, for: Setting.autoAnalyze)
        defer { Settings.standard.set(original, for: Setting.autoAnalyze) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("composition-save-" + UUID().uuidString)
        let sibling = URL(fileURLWithPath: root.path + "-other", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: sibling) }
        let inside = root.appendingPathComponent("inside.md")
        let outside = sibling.appendingPathComponent("outside.md")
        for url in [inside, outside] { try "fixture".write(to: url, atomically: true, encoding: .utf8) }
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { window.composition.close() }
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        await window.tabs.openTextFile(outside)
        await window.tabs.openTextFile(inside)
        let architecture = window.codeXRay.architecture
        architecture.startAutomaticCodeAnalysis(root: root, db: nil)
        XCTAssertEqual(architecture.automaticState, .off)
        func recordedChange() throws -> Date? {
            let scheduler = try XCTUnwrap(Mirror(reflecting: architecture).children.first { $0.label == "scheduler" }?.value as? AutoAnalysisScheduler)
            return scheduler.lastChange
        }
        XCTAssertNil(try recordedChange())
        window.tabs.saveFile(at: 0)
        XCTAssertNil(try recordedChange(), "A sibling folder with the same prefix is outside the project")
        window.tabs.saveFile(at: 1)
        XCTAssertNotNil(try recordedChange(), "Saving in the project notifies its actual analysis scheduler")
        window.composition.close()
        architecture.startAutomaticCodeAnalysis(root: root, db: nil)
        defer { architecture.reset() }
        XCTAssertNil(try recordedChange())
        window.tabs.saveFile(at: 1)
        XCTAssertNil(try recordedChange(), "A closed window no longer forwards saved-file events")
    }

    @MainActor func testRealWindowCompositionConstructsPartsOnDemand() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("composition-lazy-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { window.composition.close() }
        let composition = window.composition
        func isConstructed(_ name: String) throws -> Bool {
            let stored = try XCTUnwrap(Mirror(reflecting: composition).children.first { $0.label?.hasSuffix("_" + name) == true })
            let value = Mirror(reflecting: stored.value)
            XCTAssertEqual(value.displayStyle, .optional, "Lazy storage for \(name) must be observable as an optional")
            return !value.children.isEmpty
        }
        for name in ["research", "terminals", "flow", "codeXRay"] {
            XCTAssertTrue(try isConstructed(name), "Connecting the window constructs \(name)")
        }
        for name in ["browser", "toolTabs", "fileOperations", "translator", "insight"] {
            XCTAssertFalse(try isConstructed(name), "An unused \(name) is not constructed")
        }
        let browser = composition.browser
        XCTAssertTrue(try isConstructed("browser"))
        XCTAssertTrue(browser === composition.browser, "The same browser host is reused")
        XCTAssertFalse(try isConstructed("toolTabs"), "Opening the browser does not construct the tool tabs")
    }

    @MainActor func testRealWindowCompositionSharesPrompts() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("composition-prompts-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let prompts = ScriptedPrompts()
        let window = WorkspaceManager(prompts: prompts, recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { window.composition.close() }
        let composition = window.composition
        for component in [composition.project as AnyObject, composition.tabs, composition.terminals,
                          composition.browser, composition.codeXRay, composition.insight] {
            let injected = try XCTUnwrap(Mirror(reflecting: component).children.first { $0.label == "prompts" }?.value as? any UserPrompts)
            XCTAssertTrue(injected as AnyObject === prompts, "Each real component receives the window's prompt handler")
        }
        let document = root.appendingPathComponent("document.md")
        try "before".write(to: document, atomically: true, encoding: .utf8)
        await composition.tabs.openTextFile(document)
        let id = try XCTUnwrap(composition.tabs.activeTab?.id)
        composition.tabs.updateTabContent("changed", documentID: id)
        prompts.script = [.press("Cancel"), .press("Don't Save")]
        composition.tabs.closeTab(at: 0)
        XCTAssertEqual(composition.tabs.openTabs.count, 1)
        composition.tabs.closeTab(at: 0)
        XCTAssertTrue(composition.tabs.openTabs.isEmpty)
        XCTAssertEqual(prompts.titles, ["Save changes?", "Save changes?"])
        XCTAssertEqual(try String(contentsOf: document, encoding: .utf8), "before")
    }

    @MainActor func testRealWindowCompositionSharesWindowParts() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("composition-parts-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { window.composition.close() }
        let parts = window.composition
        func check(_ owner: AnyObject, _ field: String, _ expected: AnyObject, line: UInt = #line) throws {
            let actual = try XCTUnwrap(Mirror(reflecting: owner).children.first { $0.label == field }?.value, line: line)
            XCTAssertTrue(actual as AnyObject === expected, "\(type(of: owner)).\(field) must use this window's component", line: line)
        }
        try check(parts.terminals, "projectContext", parts.project)
        try check(parts.terminals.activity, "tasks", parts.taskBag)
        try check(parts.terminals.activity, "polling", parts.polling)
        XCTAssertFalse(window.chrome.agentsVisible)
        parts.terminals.showAIConsole()
        XCTAssertTrue(window.chrome.agentsVisible, "The terminal controller calls its own window host")
        try check(parts.research, "project", parts.project)
        try check(parts.research, "tasks", parts.taskBag)
        try check(parts.flow, "project", parts.project)
        try check(parts.flow, "assistants", parts.terminals)
        try check(parts.flow, "tabs", window)
        try check(parts.flow, "gitClient", parts.gitClient)
        try check(parts.flow, "research", parts.research)
        try check(parts.browser, "project", parts.project)
        try check(parts.browser, "tabs", parts.tabs)
        try check(parts.browser, "terminals", parts.terminals)
        try check(parts.codeXRay, "project", parts.project)
        try check(parts.insight, "project", parts.project)
        try check(parts.insight, "tasks", parts.taskBag)
        try check(parts.translator, "project", parts.project)
        try check(parts.translator, "tabs", parts.tabs)
        try check(parts.translator, "tasks", parts.taskBag)
        try check(parts.fileOperations, "project", parts.project)
        try check(parts.fileOperations, "tabs", parts.tabs)
        try check(parts.fileOperations, "tasks", parts.taskBag)
        try check(parts.toolTabs, "project", parts.project)
        try check(parts.toolTabs, "tabs", parts.tabs)
        try check(parts.toolTabs, "terminals", parts.terminals)
        XCTAssertTrue(parts.toolTabs.features === parts.flow.features)
    }
}
