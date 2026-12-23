import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension ProjectContextHostFixture {
    // MARK: - Linked folders

    /// A project with a README, and a folder of documents elsewhere that can be linked to it.
    private struct LinkedProject {
        let base: URL
        let project: URL
        let shared: URL
        let recentsFile: URL
        var intro: URL { shared.appendingPathComponent("guides/intro.md") }
    }

    static func linkedFolders(_ base: URL) throws {
        let project = base.appendingPathComponent("linked-proj", isDirectory: true)
        let shared = base.appendingPathComponent("shared/docs", isDirectory: true)
        try write("# Intro\n", to: shared.appendingPathComponent("guides/intro.md"))
        try write("# Home\n", to: project.appendingPathComponent("README.md"))
        let fixture = LinkedProject(base: base, project: project, shared: shared, recentsFile: base.appendingPathComponent("recent-linked.json"))

        let nothing = ProjectContext(prompts: NoPrompts(), recentFilesURL: fixture.recentsFile, settings: testSettings)
        check(nothing.linkFolders([shared]).count == 1 && nothing.linkedFolders.isEmpty, "nothing can be linked while no folder is open")

        let prompts = ScriptedPrompts()
        let context = openedContext(fixture, prompts: prompts)
        checkLinking(context, fixture: fixture)
        try checkChosenFolders(context, fixture: fixture, prompts: prompts)
        checkDocumentIds(context, fixture: fixture)
        checkUnlinking(context, fixture: fixture)
    }

    /// A window that has the project open, with its tree and linked folders loaded.
    private static func openedContext(_ fixture: LinkedProject, prompts: any UserPrompts) -> ProjectContext {
        let project = fixture.project
        let context = ProjectContext(prompts: prompts, recentFilesURL: fixture.recentsFile, settings: testSettings)
        context.beginOpening(project)
        context.fileTree.setRootNode(FileNode.buildTree(from: project, sortOrder: context.fileTree.sortOrder))
        context.loadLinkedFolders()
        return context
    }

    private static func checkLinking(_ context: ProjectContext, fixture: LinkedProject) {
        let (project, shared) = (fixture.project, fixture.shared)
        check(context.linkFolders([shared]).isEmpty && context.linkedFolders.map(\.url.path) == [shared.path], "a folder elsewhere is linked")
        check(context.searchRoots == [project, shared], "search covers the project and its linked folder")
        check(context.searchRootsKey.contains(shared.path), "the searchable roots change when a folder is linked")
        check(context.linkFolders([project.appendingPathComponent("sub")]).count == 1 && context.linkFolders([shared]).count == 1,
              "a folder inside the project and a folder linked twice are refused with a reason")
    }

    private static func checkChosenFolders(_ context: ProjectContext, fixture: LinkedProject, prompts: ScriptedPrompts) throws {
        let (base, project, shared) = (fixture.base, fixture.project, fixture.shared)
        // AR-22: the folders the person chose in the panel are linked; what cannot be linked is told in a notice, once, with the reasons.
        let before = context.linkedFolders.count
        let second = base.appendingPathComponent("shared/more", isDirectory: true)
        try write("# More\n", to: second.appendingPathComponent("more.md"))
        context.linkChosenFolders([second])
        check(context.linkedFolders.count == before + 1 && prompts.asked.isEmpty, "folders that link are linked and nothing is said")
        context.unlinkFolder(context.linkedFolders.first { $0.url.path == second.path }!.id)
        context.linkChosenFolders([shared])
        check(prompts.asked == [UserPrompt(title: "The folder was not linked.", detail: context.linkFolders([shared]).joined(separator: "\n"))],
              "one folder that cannot be linked is told with its reason and an OK (\(prompts.asked))")
        prompts.script = [.dismiss]
        context.linkChosenFolders([shared, project.appendingPathComponent("sub")])
        check(prompts.asked.count == 2 && prompts.asked[1].title == "Some folders were not linked." && prompts.asked[1].detail.contains("\n"),
              "several that cannot are told together, and a window that cannot show the notice changes nothing")
        check(context.linkedFolders.map(\.url.path) == [shared.path], "the refused folders are not linked")
    }

    private static func checkDocumentIds(_ context: ProjectContext, fixture: LinkedProject) {
        let (base, project, shared, intro) = (fixture.base, fixture.project, fixture.shared, fixture.intro)
        check(context.linkedFolder(containing: intro)?.url.path == shared.path, "the linked folder of a file is found")
        check(context.containerRoot(for: intro)?.path == shared.path && context.containerRoot(for: project.appendingPathComponent("README.md"))?.path == project.path
              && context.containerRoot(for: base.appendingPathComponent("x.md")) == nil, "the root a file belongs to is the project, a linked folder, or none")
        let documentId = context.relativePath(of: intro)
        check(documentId.hasPrefix(LinkedFolders.documentIdPrefix) && context.fileURL(forDocumentId: documentId)?.path == intro.path,
              "a file in a linked folder has a document id that resolves back to the file")
    }

    private static func checkUnlinking(_ context: ProjectContext, fixture: LinkedProject) {
        let (project, shared, intro) = (fixture.project, fixture.shared, fixture.intro)
        let restarted = openedContext(fixture, prompts: NoPrompts())
        check(restarted.linkedFolders.map(\.url.path) == [shared.path], "the link is still there when the folder is opened again")
        restarted.unlinkFolder(restarted.linkedFolders[0].id)
        check(restarted.linkedFolders.isEmpty && restarted.searchRoots == [project], "an unlinked folder leaves the search roots")
        context.loadLinkedFolders()
        check(context.linkedFolders.isEmpty, "the unlink is stored")
        check(FileManager.default.fileExists(atPath: intro.path), "unlinking leaves the folder alone")
    }

    // MARK: - A single file's database is for the window that is still open

    static func singleFileDatabase(_ base: URL) async throws {
        let fm = FileManager.default
        let notes = base.appendingPathComponent("notes", isDirectory: true)
        let todo = notes.appendingPathComponent("todo.md")
        try write("# Todo\nbuy zebra milk\n", to: todo)
        let file = base.appendingPathComponent("recent-single.json")

        let context = ProjectContext(prompts: NoPrompts(), recentFilesURL: file, settings: testSettings)
        context.openSingleFile(todo)
        check(!context.rootOpenedAsFolder && context.root == notes && context.projectFolder == nil && context.aiProject == nil,
              "a single file's folder is the root but not a project")
        check(context.hasWorkspace && context.contains(todo), "the single file belongs to the workspace while its database is being made")
        let ready = await wait { context.database != nil }
        check(ready && fm.fileExists(atPath: notes.appendingPathComponent(".dde/file_todo.db").path), "the single file's database is named after the file")
        let indexed = await wait { await context.database?.search(query: "zebra").isEmpty == false }
        check(indexed, "the single file is indexed for search")
        context.releaseDatabase()
        check(context.database == nil, "releasing the database drops it")

        // A window that closes while the database is still being made never publishes it.
        let closing = ProjectContext(prompts: NoPrompts(), recentFilesURL: file, settings: testSettings)
        closing.openSingleFile(todo)
        closing.closeFolder()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        check(closing.database == nil && closing.root == nil, "a database that finishes after the folder closed is not published")

        let closed = ProjectContext(prompts: NoPrompts(), recentFilesURL: file, settings: testSettings)
        closed.openSingleFile(todo)
        closed.close()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        check(closed.database == nil, "closing the window stops the single file's setup")
    }

    // MARK: - A tree rebuilt for a folder that has closed is dropped

    static func staleTreeReload(_ base: URL) async throws {
        let project = base.appendingPathComponent("reload-proj", isDirectory: true)
        try write("# One\n", to: project.appendingPathComponent("one.md"))
        let context = ProjectContext(prompts: NoPrompts(), recentFilesURL: base.appendingPathComponent("recent-reload.json"), settings: testSettings)
        context.beginOpening(project)
        _ = await context.loadTree(of: project)
        check((context.rootNode?.children ?? []).count == 1, "the folder starts with one entry")

        try write("# Two\n", to: project.appendingPathComponent("two.md"))
        context.fileTree.refresh()
        let refreshed = await wait { (context.rootNode?.children ?? []).count == 2 }
        check(refreshed, "refreshing the tree shows the file added on disk")

        context.fileTree.refresh()
        context.closeFolder()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        check(context.rootNode == nil && context.root == nil, "a rebuild that finishes after the folder closed does not bring the old tree back")
    }

    // MARK: - The folder watch is a job of the window's scheduler, and ends with the folder and the window

    static func watchPoll(_ base: URL) async throws {
        let project = base.appendingPathComponent("watch-proj", isDirectory: true)
        try write("# One\n", to: project.appendingPathComponent("one.md"))
        let context = ProjectContext(prompts: NoPrompts(), recentFilesURL: base.appendingPathComponent("recent-watch.json"), settings: testSettings)
        let polling = PollingScheduler()
        context.fileTree.polling = polling
        context.beginOpening(project)
        _ = await context.loadTree(of: project)
        check(polling.keys.isEmpty, "a folder that is not watched polls nothing")
        context.fileTree.startWatchingCurrentRoot()
        check(polling.keys.count == 1 && polling.runningCount == 1, "watching the folder starts one poll in the window's scheduler")
        polling.setAppActive(false)
        check(polling.runningCount == 0, "an app in the background does not poll the folder")
        polling.setAppActive(true)
        check(polling.runningCount == 1, "and does again when it is back")
        context.fileTree.stopWatching()
        check(polling.keys.isEmpty, "stopping the watch ends the poll")
        context.fileTree.startWatchingCurrentRoot()
        context.closeFolder()
        check(polling.keys.isEmpty, "closing the folder ends the poll")
        context.fileTree.startWatchingCurrentRoot()
        check(polling.keys.isEmpty, "a closed folder has no root to watch")
        polling.stopAll()
    }
}
