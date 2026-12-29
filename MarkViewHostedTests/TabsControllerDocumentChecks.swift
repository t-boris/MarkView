import Combine
import Foundation
import WebKit
import MarkViewCore
import XCTest
@testable import MarkView

extension TabsControllerChecks {
    /// A step from one feature to the next (the open feature's Previous and Next) shows the next overview in the tab of the one it
    /// leaves, unless that tab holds unsaved changes; a plain open adds a tab as before (step-through-features REQ-004).
    @MainActor
    static func aStepShowsTheNextFileInTheTabItLeaves() async {
        await folder { dir in
            let url = { (name: String) in dir.appendingPathComponent(name + ".md") }
            for name in ["other", "a", "b", "c", "d"] { try? "# \(name)\n".write(to: url(name), atomically: true, encoding: .utf8) }
            let tabs = TabsController(prompts: Script())
            let shown = { tabs.openTabs.map { $0.url.deletingPathExtension().lastPathComponent } }
            let open = { (name: String, previous: String?) async in
                tabs.openDocument(url(name), inPlaceOf: previous.map(url))
                for _ in 0..<200 where tabs.activeTab?.url != url(name) { try? await Task.sleep(nanoseconds: 10_000_000) }
            }
            await tabs.openTextFile(url("other"))
            await tabs.openTextFile(url("a"))

            await open("b", "a")
            check(shown() == ["other", "b"] && tabs.activeTabIndex == 1 && tabs.activeTab?.content == "# b\n",
                  "a step shows the next file in the tab it leaves (\(shown()))")
            await open("c", "b")
            await open("d", "c")
            check(shown() == ["other", "d"] && tabs.activeTabIndex == 1, "stepping on leaves one tab where the first one was (\(shown()))")

            tabs.updateTabContent("# d edited\n", documentID: tabs.openTabs[1].id)
            await open("c", "d")
            check(shown() == ["other", "d", "c"] && tabs.activeTabIndex == 2 && tabs.openTabs[1].isModified,
                  "a tab with unsaved changes stays and the next file gets a tab of its own (\(shown()))")

            await open("other", "c")
            check(shown() == ["other", "d"] && tabs.activeTabIndex == 0, "a step to a file open already selects it and closes the tab it leaves (\(shown()))")

            await open("a", nil)
            check(shown() == ["other", "d", "a"] && tabs.activeTabIndex == 2, "a plain open adds a tab (\(shown()))")
            await open("a", "a")
            await open("b", "c")
            check(shown() == ["other", "d", "a", "b"], "a step from itself or from a file with no tab replaces nothing (\(shown()))")
            tabs.shutdown()
        }
    }

    @MainActor
    static func openEditSaveReload() async {
        await folder { dir in
            let file = dir.appendingPathComponent("note.md")
            try? "# Title\n\n## Part\n".write(to: file, atomically: true, encoding: .utf8)
            let tabs = TabsController(prompts: Script())
            var events: [String] = []
            let subscription = tabs.events.sink { event in
                switch event {
                case .saved(let url): events.append("saved:" + url.lastPathComponent)
                case .reloadedFromDisk: events.append("reloaded")
                case .terminalClosed: events.append("terminal")
                case .insightClosed: events.append("insight")
                }
            }

            tabs.openDocument(file)
            for _ in 0..<200 where tabs.openTabs.isEmpty { try? await Task.sleep(nanoseconds: 10_000_000) }
            check(tabs.openTabs.count == 1 && tabs.activeTabIndex == 0, "a text file opens in a tab that becomes active")
            check(tabs.openTabs.first?.content == "# Title\n\n## Part\n", "the tab holds the text of the file")
            check(tabs.openTabs.first?.headings.map(\.text) == ["Title", "Part"], "a Markdown tab lists its headings")
            check(tabs.openTabs.first?.isModified == false, "a fresh tab is not modified")

            tabs.openDocument(file)
            check(tabs.openTabs.count == 1, "opening a file that is open selects its tab instead of adding one")

            let id = tabs.openTabs[0].id
            tabs.updateTabContent("# Title\n\nedited\n", documentID: id)
            check(tabs.openTabs[0].isModified, "typing makes the tab modified")
            check((try? String(contentsOf: file)) == "# Title\n\n## Part\n", "typing does not touch the file")
            tabs.updateTabContent("# Title\n\n## Part\n", documentID: id)
            check(!tabs.openTabs[0].isModified, "typing the original text back makes the tab clean again")

            tabs.updateTabContent("# Title\n\nsaved text\n", documentID: id)
            tabs.saveEditorDocument(documentID: id)
            check((try? String(contentsOf: file)) == "# Title\n\nsaved text\n", "saving writes the text to the file")
            check(!tabs.openTabs[0].isModified && tabs.openTabs[0].originalContent == "# Title\n\nsaved text\n", "saving makes the text the new baseline")
            check(events == ["saved:note.md"], "saving says so once (\(events))")

            // A message that names a closed tab must not land on the selected one (BUG-031).
            tabs.updateTabContent("never", documentID: UUID())
            check(tabs.openTabs[0].content == "# Title\n\nsaved text\n", "a message for a tab that is gone is dropped")

            try? "# Title\n\nfrom elsewhere\n".write(to: file, atomically: true, encoding: .utf8)
            let reloaded = tabs.reloadActiveTabFromDisk()
            check(reloaded == "# Title\n\nfrom elsewhere\n" && !tabs.openTabs[0].isModified, "reloading shows what the disk holds")
            subscription.cancel()
            tabs.shutdown()
        }
    }

    @MainActor
    static func closeAsksAboutUnsavedChanges() async {
        await folder { dir in
            let file = dir.appendingPathComponent("a.md")
            try? "one\n".write(to: file, atomically: true, encoding: .utf8)
            let script = Script()
            let tabs = TabsController(prompts: script)
            await tabs.openTextFile(file)
            let id = tabs.openTabs[0].id
            tabs.updateTabContent("two\n", documentID: id)

            script.answers = [.cancel]
            tabs.closeTab(at: 0)
            check(tabs.openTabs.count == 1 && script.asked.count == 1, "Cancel keeps a modified tab open")

            script.answers = [.discard]
            tabs.closeTab(at: 0)
            check(tabs.openTabs.isEmpty && tabs.activeTabIndex == -1, "Don't Save closes the tab and returns to the Welcome tab")
            check((try? String(contentsOf: file)) == "one\n", "Don't Save leaves the file as it was")

            await tabs.openTextFile(file)
            tabs.updateTabContent("three\n", documentID: tabs.openTabs[0].id)
            script.answers = [.save]
            tabs.closeTab(at: 0)
            check(tabs.openTabs.isEmpty, "Save closes the tab")
            check((try? String(contentsOf: file)) == "three\n", "Save writes the text before the tab closes")

            await tabs.openTextFile(file)
            tabs.closeTab(at: 0)
            check(tabs.openTabs.isEmpty && script.asked.count == 3, "a tab without changes closes without a question")
        }
    }

    @MainActor
    static func closeDocuments() async {
        await folder { dir in
            let a = dir.appendingPathComponent("a.md"), b = dir.appendingPathComponent("b.md")
            try? "a\n".write(to: a, atomically: true, encoding: .utf8)
            try? "b\n".write(to: b, atomically: true, encoding: .utf8)
            let script = Script()
            let tabs = TabsController(prompts: script)
            await tabs.openTextFile(a)
            var git = OpenTab(url: dir.appendingPathComponent(".markview-tool-git"), content: "", originalContent: "")
            git.kind = .tool(.git)
            tabs.appendTab(git)
            await tabs.openTextFile(b)
            tabs.updateTabContent("b edited\n", documentID: tabs.openTabs[2].id)
            check(tabs.openTabs.map(\.isDocument) == [true, false, true], "two documents and a tool tab are open")

            script.answers = [.cancel]
            tabs.closeDocuments()
            check(tabs.openTabs.count == 3 && script.asked.count == 1, "Cancel closes nothing")

            script.answers = [.discard]
            tabs.closeDocuments()
            check(tabs.openTabs.count == 1 && tabs.openTabs[0].id == git.id, "Close Documents keeps the tool tab")
            check(tabs.activeTabIndex == 0, "the tool tab becomes the active one")
            check((try? String(contentsOf: b)) == "b\n", "Don't Save leaves the document as it was")
            check(script.asked.count == 2 && script.asked[1].contains("b.md"), "one question names the modified document (\(script.asked))")
        }
    }

    /// "Close Browser" closes every page of the web, a site in the browser or a GitHub item alike, and stops the sites; the
    /// documents and the tool tabs stay, with their unsaved changes, and nothing is asked.
    @MainActor
    static func closeBrowser() async {
        await folder { dir in
            let note = dir.appendingPathComponent("note.md")
            try? "note\n".write(to: note, atomically: true, encoding: .utf8)
            let script = Script()
            let tabs = TabsController(prompts: script)
            let site = BrowserSession(url: nil, dataStore: .nonPersistent(), prompts: script)
            let other = BrowserSession(url: nil, dataStore: .nonPersistent(), prompts: script)
            func page(_ session: BrowserSession, _ name: String) -> OpenTab {
                var tab = OpenTab(url: dir.appendingPathComponent(".markview-browser-" + name), content: "", originalContent: "")
                tab.kind = .browser(session)
                return tab
            }
            var git = OpenTab(url: dir.appendingPathComponent(".markview-tool-git"), content: "", originalContent: "")
            git.kind = .tool(.git)

            tabs.appendTab(page(site, "a"))
            await tabs.openTextFile(note)
            let document = tabs.openTabs[1].id
            tabs.updateTabContent("note edited\n", documentID: document)
            tabs.showGitHubTab(.issue(number: 7, repo: "owner/repo", title: "#7"), root: dir)
            tabs.appendTab(git)
            tabs.appendTab(page(other, "b"))
            tabs.showGitHubTab(.run(id: 9, repo: "owner/repo", title: "run"), root: dir)
            check(tabs.openTabs.map(\.isWebPage) == [true, false, true, false, true, true],
                  "two sites, two GitHub items, a document and a tool tab are open")
            check(tabs.activeTabIndex == 5, "the last page is the active tab")

            tabs.closeBrowser()
            check(tabs.openTabs.map(\.id) == [document, git.id], "Close Browser keeps the document and the tool tab (\(tabs.openTabs.map(\.displayName)))")
            check(tabs.activeTabIndex == 1, "the nearest tab that stays becomes the active one (\(tabs.activeTabIndex))")
            check(site.isClosed && other.isClosed, "the sites are stopped")
            check(tabs.openTabs[0].isModified && script.asked.isEmpty, "the document keeps its unsaved changes and nothing is asked")

            tabs.closeBrowser()
            check(tabs.openTabs.count == 2, "with no page open Close Browser closes nothing")
        }
    }

    @MainActor
    static func closeFolderQuestionAndFailedSave() async {
        await folder { dir in
            let file = dir.appendingPathComponent("locked.md")
            try? "x\n".write(to: file, atomically: true, encoding: .utf8)
            let script = Script()
            let tabs = TabsController(prompts: script)
            await tabs.openTextFile(file)
            tabs.updateTabContent("y\n", documentID: tabs.openTabs[0].id)

            check(tabs.resolveUnsavedChanges(at: [0], before: "closing the folder") == false && script.asked.count == 1, "no answer means nothing closes")
            script.answers = [.discard]
            check(tabs.resolveUnsavedChanges(at: [0], before: "closing the folder"), "Don't Save lets the folder close")

            // A folder nobody can write into: the save fails, the person is told, and nothing closes over unsaved work.
            _ = try? FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path)
            script.answers = [.save]
            let closed = tabs.resolveUnsavedChanges(at: [0], before: "closing the folder")
            check(!closed && script.failedSaves == ["locked.md"], "a failed save stops the close and says which file (\(script.failedSaves))")
            check(tabs.lastSaveError != nil, "a failed save leaves the banner text")
            check(tabs.openTabs[0].isModified, "the tab stays modified after a failed save")
            _ = try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
            tabs.saveFile(at: 0)
            check(tabs.lastSaveError == nil && !tabs.openTabs[0].isModified, "a later successful save clears the banner text")
        }
    }
}
