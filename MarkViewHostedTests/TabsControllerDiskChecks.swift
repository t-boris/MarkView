import Combine
import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension TabsControllerChecks {
    @MainActor
    static func followMovedFiles() async {
        await folder { dir in
            let sub = dir.appendingPathComponent("sub"), moved = dir.appendingPathComponent("moved")
            try? FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
            let file = sub.appendingPathComponent("n.md")
            try? "n\n".write(to: file, atomically: true, encoding: .utf8)
            let tabs = TabsController(prompts: Script())
            await tabs.openTextFile(file)
            tabs.follow(moved: [(sub, moved)])
            check(tabs.openTabs[0].url.path == moved.appendingPathComponent("n.md").path, "a tab of a file inside a moved folder follows it")
            tabs.follow(moved: [(dir.appendingPathComponent("other"), dir.appendingPathComponent("elsewhere"))])
            check(tabs.openTabs[0].url.path == moved.appendingPathComponent("n.md").path, "a move of something else changes nothing")
        }
    }

    @MainActor
    static func reloadFilesChangedOnDisk() async {
        await folder { dir in
            let clean = dir.appendingPathComponent("clean.md"), dirty = dir.appendingPathComponent("dirty.md")
            try? "clean 1\n".write(to: clean, atomically: true, encoding: .utf8)
            try? "dirty 1\n".write(to: dirty, atomically: true, encoding: .utf8)
            let tabs = TabsController(prompts: Script())
            var reloads = 0
            let subscription = tabs.events.sink { if case .reloadedFromDisk = $0 { reloads += 1 } }
            await tabs.openTextFile(clean)
            await tabs.openTextFile(dirty)
            tabs.updateTabContent("dirty typed\n", documentID: tabs.openTabs[1].id)

            try? "clean 2\n".write(to: clean, atomically: true, encoding: .utf8)
            try? "dirty 2\n".write(to: dirty, atomically: true, encoding: .utf8)
            await tabs.reloadChangedOpenFiles(all: true)
            check(tabs.openTabs[0].content == "clean 2\n" && !tabs.openTabs[0].isModified, "a tab without edits takes the text an assistant wrote")
            check(tabs.openTabs[1].content == "dirty typed\n" && tabs.openTabs[1].isModified, "a tab with unsaved edits keeps what was typed")
            check(reloads == 1, "the window is told once that tabs were reloaded (\(reloads))")

            await tabs.reloadChangedOpenFiles(all: true)
            check(reloads == 1, "nothing changed, so nobody is told again")

            // A document whose file is gone is not a failure of the check.
            try? FileManager.default.removeItem(at: clean)
            await tabs.reloadChangedOpenFiles(all: true)
            check(tabs.openTabs[0].content == "clean 2\n", "a file that vanished leaves its tab as it was")
            subscription.cancel()
        }
    }

    /// The watch of open files is a job of the window's scheduler: it reloads a changed file while the window is on screen, does nothing
    /// while it is not, and the window's shutdown ends it (`AR-19`). The stand-in clock turns the two-second wait into ten milliseconds.
    @MainActor
    static func openFilesAreWatchedWhileTheWindowIsOnScreen() async {
        await folder { dir in
            let file = dir.appendingPathComponent("watched.md")
            try? "one\n".write(to: file, atomically: true, encoding: .utf8)
            let tabs = TabsController(prompts: Script())
            let polling = PollingScheduler(sleep: { _ in try await Task.sleep(nanoseconds: 10_000_000) })
            tabs.polling = polling
            await tabs.openTextFile(file)
            @MainActor func reloaded(_ text: String) async -> Bool {
                for _ in 0..<300 where tabs.openTabs[0].content != text { try? await Task.sleep(nanoseconds: 10_000_000) }
                return tabs.openTabs[0].content == text
            }

            check(polling.keys.isEmpty, "a window with no terminal does not watch its files")
            tabs.startWatchingOpenFiles()
            tabs.startWatchingOpenFiles()
            check(polling.keys.count == 1, "asking again does not start a second watch")
            try? await Task.sleep(nanoseconds: 150_000_000)   // the first poll only takes the file's date
            try? "two\n".write(to: file, atomically: true, encoding: .utf8)
            check(await reloaded("two\n"), "a file an assistant changed is reloaded by the poll")

            polling.setWindowVisible(false)
            check(polling.runningCount == 0, "a window that is not on screen holds no poll")
            try? "three\n".write(to: file, atomically: true, encoding: .utf8)
            try? await Task.sleep(nanoseconds: 200_000_000)
            check(tabs.openTabs[0].content == "two\n", "and reads nothing while hidden")
            polling.setWindowVisible(true)
            check(await reloaded("three\n"), "it catches up when the window is back")

            tabs.shutdown()
            check(polling.keys.isEmpty, "closing the window ends the watch")
        }
    }

    @MainActor
    static func closeTabsUnderTrashedFolder() async {
        await folder { dir in
            let sub = dir.appendingPathComponent("trash"), keep = dir.appendingPathComponent("keep.md")
            try? FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
            let inside = sub.appendingPathComponent("in.md")
            try? "in\n".write(to: inside, atomically: true, encoding: .utf8)
            try? "keep\n".write(to: keep, atomically: true, encoding: .utf8)
            let script = Script()
            let tabs = TabsController(prompts: script)
            await tabs.openTextFile(keep)
            await tabs.openTextFile(inside)
            tabs.updateTabContent("edited\n", documentID: tabs.openTabs[1].id)
            tabs.closeTabs(under: sub)
            check(tabs.openTabs.map(\.url.lastPathComponent) == ["keep.md"], "tabs of a folder moved to the Trash close")
            check(script.asked.isEmpty, "nothing is asked: the person chose to let the folder go")
        }
    }
}
