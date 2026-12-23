import Combine
import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension TabsControllerChecks {
    @MainActor
    static func sideTableFollowsTheTabs() async {
        await folder { dir in
            let (tabs, ids) = await openScrolledTabs(in: dir)
            tabs.closeTab(at: 0)
            check(tabs.scroll.scrollPosition(for: ids[0]) == 0 && tabs.scroll.activeHeading(for: ids[0]) == nil, "a closed tab leaves nothing in the scroll table (FU-11)")
            check(tabs.scroll.scrollPosition(for: ids[1]) == 120, "the other tabs keep their scroll position")
            tabs.closeOtherTabs(except: 0)
            check(tabs.scroll.scrollPosition(for: ids[2]) == 0, "Close Others prunes the tabs that closed")
            tabs.closeAllTabs()
            check(tabs.scroll.scrollPosition(for: ids[1]) == 0 && tabs.openTabs.isEmpty, "Close All empties the table")
        }
    }

    /// Three tabs, each with a scroll position and an active heading of its own.
    @MainActor
    private static func openScrolledTabs(in dir: URL) async -> (TabsController, [UUID]) {
        let tabs = TabsController(prompts: Script())
        var ids: [UUID] = []
        for name in ["a.md", "b.md", "c.md"] {
            let file = dir.appendingPathComponent(name)
            try? "# \(name)\n".write(to: file, atomically: true, encoding: .utf8)
            await tabs.openTextFile(file)
            ids.append(tabs.openTabs.last!.id)
        }
        for id in ids { tabs.scroll.setScrollPosition(120, for: id); tabs.scroll.setActiveHeading("h-" + id.uuidString, for: id) }
        return (tabs, ids)
    }

    @MainActor
    static func whatRedrawsWhat() async {
        await folder { dir in
            let file = dir.appendingPathComponent("typing.md")
            try? "# T\n".write(to: file, atomically: true, encoding: .utf8)
            let tabs = TabsController(prompts: Script())
            await tabs.openTextFile(file)
            let id = tabs.openTabs[0].id
            var tabsEmissions = 0, scrollEmissions = 0
            let a = tabs.objectWillChange.sink { _ in tabsEmissions += 1 }
            let b = tabs.scroll.objectWillChange.sink { _ in scrollEmissions += 1 }

            for index in 0..<20 { tabs.updateTabContent("# T\nline \(index)\n", documentID: id) }
            check(tabsEmissions == 20 && scrollEmissions == 0, "typing redraws what shows the tabs, once per change (tabs \(tabsEmissions), scroll \(scrollEmissions))")

            tabsEmissions = 0; scrollEmissions = 0
            for index in 0..<20 { tabs.scroll.setScrollPosition(CGFloat(index * 10), for: id) }
            check(tabsEmissions == 0 && scrollEmissions == 0, "scrolling redraws nothing (tabs \(tabsEmissions), scroll \(scrollEmissions))")

            tabsEmissions = 0; scrollEmissions = 0
            for index in 0..<20 { tabs.updateActiveHeading("heading \(index)") }
            check(tabsEmissions == 0 && scrollEmissions == 20, "the active heading redraws only the Contents panel (tabs \(tabsEmissions), scroll \(scrollEmissions))")
            check(tabs.scroll.activeHeading(for: id) == "heading 19", "the active heading is kept per tab")
            _ = (a, b)
        }
    }

    @MainActor
    static func closingASessionTabIsTheWindowsToFinish() async {
        await folder { dir in
            let script = Script()
            let tabs = TabsController(prompts: script)
            var closed: [String] = []
            let subscription = tabs.events.sink { event in
                switch event {
                case .insightClosed(let session): closed.append("insight:" + session.id.uuidString)
                case .terminalClosed(let id): closed.append("terminal:" + id.uuidString)
                default: break
                }
            }
            guard let cache = try? InsightCache(workspaceURL: dir, sessionId: UUID(), pagePolicy: "") else {
                check(false, "insight cache fixture created"); return
            }
            let session = InsightSession(folderURL: dir, mdFiles: [], graphRAG: nil, cache: cache)
            var insight = OpenTab(url: dir.appendingPathComponent(".insight-" + session.id.uuidString), content: "", originalContent: "")
            insight.kind = .insight(session)
            tabs.appendTab(insight)
            let terminalID = UUID()
            var shell = OpenTab(url: dir.appendingPathComponent(".markview-terminal-" + terminalID.uuidString), content: "", originalContent: "")
            shell.kind = .terminal(terminalID)
            tabs.appendTab(shell)

            tabs.closeTab(at: 0)
            check(closed == ["insight:" + session.id.uuidString], "closing an Insight tab hands its session to the window (\(closed))")
            check(tabs.openTabs.count == 2, "the Insight tab stays until the window has ended its session and removes it")
            check(script.asked.isEmpty, "an Insight tab is closed without a save question")
            tabs.removeTab(at: 0)
            tabs.closeTab(at: 0)
            check(closed.last == "terminal:" + terminalID.uuidString && tabs.openTabs.isEmpty, "closing a terminal tab says so and removes the tab")
            subscription.cancel()
            tabs.shutdown()
        }
    }

    @MainActor
    static func tabKindsOpenWithoutTextLoad() async {
        await folder { dir in
            let tabs = TabsController(prompts: Script())
            let pdf = dir.appendingPathComponent("Read only.PDF"), image = dir.appendingPathComponent("p.png"), data = dir.appendingPathComponent("rows.csv")
            for url in [pdf, image, data] { try? Data("x".utf8).write(to: url) }
            tabs.openDocument(pdf)
            tabs.openDocument(image)
            tabs.openDocument(data)
            check(tabs.openTabs.count == 3, "a PDF, an image and a data file open at once")
            if case .pdf = tabs.openTabs[0].kind {} else { check(false, "a PDF opens in the reader") }
            if case .image = tabs.openTabs[1].kind {} else { check(false, "an image opens in the viewer") }
            if case .data = tabs.openTabs[2].kind {} else { check(false, "a data file opens in its viewer") }
            check(tabs.openTabs.allSatisfy { !$0.isFileBacked || $0.content.isEmpty }, "these tabs hold no text of their own")
            let before = try? Data(contentsOf: pdf)
            tabs.activeTabIndex = 0
            tabs.saveActiveFile()
            check((try? Data(contentsOf: pdf)) == before && tabs.lastSaveError == nil, "saving a PDF tab writes nothing")
            tabs.shutdown()
        }
    }

    @MainActor
    static func xrayTabsAndOpenText() async {
        await folder { dir in
            let tabs = TabsController(prompts: Script())
            let note = dir.appendingPathComponent("note.md")
            try? "# Note\n".write(to: note, atomically: true, encoding: .utf8)
            await tabs.openTextFile(note)

            func scope(_ tab: OpenTab) -> String? {
                if case .architecture(let shown) = tab.kind { return shown }
                return nil
            }
            tabs.showArchitectureTab(scope: "", root: dir)
            check(tabs.openTabs.count == 2 && scope(tabs.openTabs[1]) == "" && tabs.activeTabIndex == 1, "the project's X-Ray opens in a tab of its own and shows")
            check(tabs.openTabs[1].url == dir.appendingPathComponent(".markview-architecture"), "the project's X-Ray tab is named for the project")
            tabs.activeTabIndex = 0
            tabs.showArchitectureTab(scope: "", root: dir)
            check(tabs.openTabs.count == 2 && tabs.activeTabIndex == 1, "showing the X-Ray again selects its tab instead of adding one")
            tabs.showArchitectureTab(scope: XRayScope.pullRequest, root: dir)
            tabs.showArchitectureTab(scope: "Sources/Core", root: dir)
            check(tabs.openTabs.count == 4 && scope(tabs.openTabs[2]) == XRayScope.pullRequest && scope(tabs.openTabs[3]) == "Sources/Core",
                  "the pull request's and a folder's X-Ray are tabs of their own")
            check(tabs.openTabs[2].url.lastPathComponent == ".markview-pr-xray" && tabs.openTabs[3].url.lastPathComponent.hasPrefix(".markview-architecture-"),
                  "each X-Ray tab has its own name")
            tabs.showArchitectureTab(scope: "Sources/Core", root: dir)
            check(tabs.openTabs.count == 4 && tabs.activeTabIndex == 3, "a folder's X-Ray is found by its folder")

            tabs.updateTabContent("# Note\n\nunsaved\n", documentID: tabs.openTabs[0].id)
            check(tabs.content(ofOpen: note) == "# Note\n\nunsaved\n", "an open file's text includes what is not saved yet")
            check(tabs.content(ofOpen: dir.appendingPathComponent("../" + dir.lastPathComponent + "/note.md")) == "# Note\n\nunsaved\n", "the file is found by its standardized path")
            check(tabs.content(ofOpen: dir.appendingPathComponent("other.md")) == nil, "a file that is not open has no text")
            tabs.shutdown()
        }
    }

    @MainActor
    static func githubTabsAndSavingBeforeAJobReadsTheDisk() async {
        await folder { dir in
            let script = Script()
            let tabs = TabsController(prompts: script)

            checkGitHubTabs(tabs, root: dir)
            await checkSavingBeforeReading(tabs, script: script, in: dir)
            await checkSavingBeforeHandoff(tabs, script: script, in: dir)
            await checkRewrittenFile(tabs, in: dir)
        }
    }

    /// The tab of a GitHub item: one per item, found again by it.
    @MainActor
    private static func checkGitHubTabs(_ tabs: TabsController, root dir: URL) {
        let issue = GitHubItem.issue(number: 7, repo: "owner/repo", title: "#7")
        tabs.showGitHubTab(issue, root: dir)
        check(tabs.openTabs.count == 1 && tabs.activeTabIndex == 0, "a GitHub issue opens in a tab that shows")
        if case .github(let item) = tabs.openTabs[0].kind { check(item == issue, "the tab carries the issue") } else { check(false, "the tab is a GitHub tab") }
        tabs.showGitHubTab(.run(id: 9, repo: "owner/repo", title: "run"), root: dir)
        tabs.activeTabIndex = 0
        tabs.showGitHubTab(.run(id: 9, repo: "owner/repo", title: "run"), root: dir)
        check(tabs.openTabs.count == 2 && tabs.activeTabIndex == 1, "showing an item again selects its tab instead of adding one")
        tabs.reset()
    }

    /// Before a research job reads a file: the person saves, or cancels.
    @MainActor
    private static func checkSavingBeforeReading(_ tabs: TabsController, script: Script, in dir: URL) async {
        let file = dir.appendingPathComponent("report.md")
        try? "one\n".write(to: file, atomically: true, encoding: .utf8)
        await tabs.openTextFile(file)
        check(tabs.saveBeforeReading(file, action: "continuing the research") && script.confirmed.isEmpty, "a document with no unsaved edits is read as it is, with no question")
        check(tabs.saveBeforeReading(dir.appendingPathComponent("not-open.md"), action: "x") && script.confirmed.isEmpty, "a file that is not open is read as it is")
        tabs.updateTabContent("two\n", documentID: tabs.openTabs[0].id)
        script.confirmations = [false]
        check(!tabs.saveBeforeReading(file, action: "continuing the research"), "Cancel stops the job")
        check(script.confirmed == ["Save changes to report.md before continuing the research?"] && (try? String(contentsOf: file)) == "one\n" && tabs.openTabs[0].isModified,
              "Cancel asks about that document and writes nothing")
        script.confirmations = [true]
        check(tabs.saveBeforeReading(file, action: "continuing the research"), "Save lets the job go on")
        check((try? String(contentsOf: file)) == "two\n" && !tabs.openTabs[0].isModified, "Save writes the edits first, so the disk is current")
    }

    /// A handoff is a snapshot of the folder: every modified document inside it is saved first.
    @MainActor
    private static func checkSavingBeforeHandoff(_ tabs: TabsController, script: Script, in dir: URL) async {
        let feature = dir.appendingPathComponent("docs/features/f1")
        try? FileManager.default.createDirectory(at: feature, withIntermediateDirectories: true)
        let inside = feature.appendingPathComponent("overview.md"), outside = dir.appendingPathComponent("elsewhere.md")
        try? "a\n".write(to: inside, atomically: true, encoding: .utf8)
        try? "b\n".write(to: outside, atomically: true, encoding: .utf8)
        await tabs.openTextFile(inside)
        await tabs.openTextFile(outside)
        for tab in tabs.openTabs where tab.url == inside || tab.url == outside { tabs.updateTabContent("changed\n", documentID: tab.id) }
        script.confirmed = []
        script.confirmations = [false]
        check(!tabs.saveBeforeHandoff(under: feature) && script.confirmed == ["Save changes to overview.md before handoff?"],
              "Cancel stops the handoff after one question about the one document inside the folder")
        script.confirmations = [true]
        check(tabs.saveBeforeHandoff(under: feature), "Save lets the handoff go on")
        check((try? String(contentsOf: inside)) == "changed\n" && (try? String(contentsOf: outside)) == "b\n",
              "only the documents inside the folder are written")
    }

    /// A job rewrote a file: a clean tab shows the new text; edits are kept by merging, or the conflict is reported.
    @MainActor
    private static func checkRewrittenFile(_ tabs: TabsController, in dir: URL) async {
        let clean = dir.appendingPathComponent("clean.md")
        try? "old\n".write(to: clean, atomically: true, encoding: .utf8)
        await tabs.openTextFile(clean)
        let cleanIndex = tabs.openTabs.count - 1
        check(tabs.fileRewritten(clean, content: "new\n", applyToEdited: { _ in nil }) && tabs.openTabs[cleanIndex].content == "new\n"
              && !tabs.openTabs[cleanIndex].isModified, "a clean tab shows what the job wrote")
        tabs.updateTabContent("new\ntyped\n", documentID: tabs.openTabs[cleanIndex].id)
        check(tabs.fileRewritten(clean, content: "newer\n", applyToEdited: { $0 + "+merged" }) && tabs.openTabs[cleanIndex].content == "new\ntyped\n+merged"
              && tabs.openTabs[cleanIndex].originalContent == "newer\n" && tabs.openTabs[cleanIndex].isModified, "unsaved edits take the change applied to them")
        check(!tabs.fileRewritten(clean, content: "newest\n", applyToEdited: { _ in nil }) && tabs.openTabs[cleanIndex].content == "new\ntyped\n+merged",
              "edits that conflict stay as typed and the conflict is reported")
        check(tabs.fileRewritten(dir.appendingPathComponent("closed.md"), content: "x", applyToEdited: { _ in nil }), "a file with no tab needs nothing")
        tabs.shutdown()
    }
}
