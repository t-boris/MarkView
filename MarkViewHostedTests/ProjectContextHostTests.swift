import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

@MainActor
enum ProjectContextHostFixture {
    private static let suiteName = "project-context-host-" + UUID().uuidString
    private static let defaultsSuite = UserDefaults(suiteName: suiteName)!
    static let testSettings = Settings(defaultsSuite)

    static func check(_ condition: Bool, _ message: String, line: UInt = #line) {
        XCTAssertTrue(condition, message, line: line)
    }

    /// Polls `condition` until it holds or `seconds` have passed.
    static func wait(_ seconds: Double = 10, _ condition: () async -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if await condition() { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return await condition()
    }

    static func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    /// What a feature that only needs the project sees of it, through the protocol alone.
    static func describe(_ project: any ProjectProviding) -> (root: URL?, searchRoots: [URL], hasDatabase: Bool) {
        (project.root, project.searchRoots, project.database != nil)
    }

    static func run() async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("pc-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        defaultsSuite.removePersistentDomain(forName: suiteName)
        defer {
            try? fm.removeItem(at: base)
            defaultsSuite.removePersistentDomain(forName: suiteName)
        }

        try await openFolderWithExclusions(base)
        try await recents(base)
        try linkedFolders(base)
        try markdownFiles(base)
        try await singleFileDatabase(base)
        try await staleTreeReload(base)
        try await watchPoll(base)


    }

    // MARK: - A folder opens, a folder is excluded, the exclusion outlives the window

    /// The folder `proj` with three documents, a file outside it and the recents file of the windows that open it.
    private struct OpenedProject {
        let project: URL
        let outside: URL
        let recentsFile: URL
    }

    private static func makeProject(_ base: URL) throws -> OpenedProject {
        let project = base.appendingPathComponent("proj", isDirectory: true)
        try write("# A\nalpha\n", to: project.appendingPathComponent("a.md"))
        try write("# B\nbeta\n", to: project.appendingPathComponent("docs/b.md"))
        try write("# C\ngamma\n", to: project.appendingPathComponent("skip/c.md"))
        let outside = base.appendingPathComponent("elsewhere/e.md")
        try write("# E\n", to: outside)
        let recentsFile = base.appendingPathComponent("recent-open.json")
        return OpenedProject(project: project, outside: outside, recentsFile: recentsFile)
    }

    private static func newContext(_ recentsFile: URL) -> ProjectContext {
        ProjectContext(prompts: NoPrompts(), recentFilesURL: recentsFile, settings: testSettings)
    }

    static func openFolderWithExclusions(_ base: URL) async throws {
        let fixture = try makeProject(base)
        let project = fixture.project
        let context = newContext(fixture.recentsFile)
        check(context.root == nil && !context.hasWorkspace && context.searchRoots.isEmpty, "a new project has no folder and no workspace")
        try await checkOpening(context, project: project)
        checkProjectView(context, fixture: fixture)
        try await checkExclusion(context, project: project)
        try await checkExclusionPersists(fixture)
        checkClosing(context, project: project)
        try await checkMetadata(fixture)
    }

    private static func checkOpening(_ context: ProjectContext, project: URL) async throws {
        context.beginOpening(project)
        check(context.rootOpenedAsFolder && context.indexingProgress != nil && context.root == nil,
              "opening a folder shows progress and clears the previous tree")
        check(context.recentProjects.first == project.path && defaults(Setting.lastFolder.name) == project.path,
              "the folder is the last folder and the first recent project")
        let loaded = await context.loadTree(of: project)
        check(loaded && context.root == project && context.projectFolder == project && context.aiProject == project,
              "the tree of the folder is loaded and the folder is the project")
        let names = (context.rootNode?.children ?? []).map(\.name).sorted()
        check(names == ["a.md", "docs", "skip"], "the tree lists the folder's entries (\(names))")
        check(context.searchRoots == [project], "search covers the project folder")
        let opened = try await context.openDatabase(at: project)
        check(opened && context.database != nil && context.hasWorkspace, "the project's database opens")
        check(FileManager.default.fileExists(atPath: project.appendingPathComponent(".dde/state.db").path), "the database is the folder's .dde/state.db")
    }

    private static func checkProjectView(_ context: ProjectContext, fixture: OpenedProject) {
        let (project, outside) = (fixture.project, fixture.outside)
        check(context.contains(project.appendingPathComponent("a.md")) && !context.contains(outside),
              "a file of the folder belongs to the project, a file elsewhere does not")

        let seen = describe(context)
        check(seen.root == project && seen.searchRoots == [project] && seen.hasDatabase, "a feature sees the project through ProjectProviding")
        check(context.relativePath(of: project.appendingPathComponent("docs/b.md")) == "docs/b.md", "relativePath names a file inside the project")
        check(context.cacheDirectory(for: project.appendingPathComponent("a.md")).path == project.appendingPathComponent(".dde/cache").path,
              "a project file caches in the folder's .dde/cache")
        check(context.cacheDirectory(for: outside).path == outside.deletingLastPathComponent().appendingPathComponent(".dde/cache").path,
              "a file elsewhere caches next to itself")
    }

    private static func indexDocuments(_ context: ProjectContext, project: URL) async throws -> SemanticDatabase {
        let db = context.database!
        for file in ["a.md", "docs/b.md", "skip/c.md"] {
            try await db.upsertDocument(DocumentRecord(id: context.documentId(for: project.appendingPathComponent(file)), projectId: "proj",
                                                       filePath: project.appendingPathComponent(file).path, fileName: file, fileExt: "md",
                                                       contentHash: "h-\(file)"))
        }
        for (file, word) in [("a.md", "alpha"), ("docs/b.md", "beta"), ("skip/c.md", "gamma")] {
            await db.indexDocumentFTS(documentId: file, title: file, content: word)
        }
        return db
    }

    private static func checkExclusion(_ context: ProjectContext, project: URL) async throws {
        let db = try await indexDocuments(context, project: project)
        check(await db.allDocumentMeta().keys.sorted() == ["a.md", "docs/b.md", "skip/c.md"], "the database holds the three documents")
        check(await db.search(query: "gamma").map(\.documentId) == ["skip/c.md"], "the documents are searchable before the exclusion")

        context.excludeFolder(project.appendingPathComponent("skip"))
        check(context.isExcluded(project.appendingPathComponent("skip/c.md")) && !context.isExcluded(project.appendingPathComponent("a.md")),
              "an excluded folder and the files in it are excluded, the rest is not")
        let forgotten = await wait { await db.search(query: "gamma").isEmpty }
        check(forgotten, "the excluded folder's documents leave the search index")
        let alpha = await db.search(query: "alpha").map(\.documentId), beta = await db.search(query: "beta").map(\.documentId)
        check(alpha == ["a.md"] && beta == ["docs/b.md"], "the other documents stay searchable")
    }

    private static func reopen(_ fixture: OpenedProject) async -> ProjectContext {
        let context = newContext(fixture.recentsFile)
        context.beginOpening(fixture.project)
        _ = await context.loadTree(of: fixture.project)
        return context
    }

    private static func checkExclusionPersists(_ fixture: OpenedProject) async throws {
        let project = fixture.project
        let reopened = await reopen(fixture)
        check(reopened.isExcluded(project.appendingPathComponent("skip/c.md")), "the exclusion is still there when the folder is opened again")
        let rule = reopened.fileTree.excludedFolders.first ?? ""
        reopened.includeFolder(rule)
        check(!reopened.isExcluded(project.appendingPathComponent("skip/c.md")), "an included folder is no longer excluded")
        let third = await reopen(fixture)
        check(!third.isExcluded(project.appendingPathComponent("skip/c.md")), "the inclusion is kept too")
    }

    // The database and the folder go away together when the folder closes; the recents stay.
    private static func checkClosing(_ context: ProjectContext, project: URL) {
        context.closeFolder()
        check(context.root == nil && context.database == nil && !context.hasWorkspace && context.linkedFolders.isEmpty,
              "closing the folder drops the tree, the links and the database")
        check(context.recentProjects.first == project.path, "closing the folder keeps the recent projects")
        check(context.indexingProgress == nil && context.structuralIndexProgress == nil, "closing the folder clears the progress")
    }

    // Metadata written into the folder is found and removed; documents are not touched.
    private static func checkMetadata(_ fixture: OpenedProject) async throws {
        let (fm, project) = (FileManager.default, fixture.project)
        let metadataContext = await reopen(fixture)
        try write("# Project Context — Auto-generated by MarkView DDE\n", to: project.appendingPathComponent(".claude/CLAUDE.md"))
        try write("page", to: project.appendingPathComponent(".markview-insight/p.md"))
        let items = metadataContext.metadataItems()
        check(Set(items.map(\.lastPathComponent)) == [".dde", ".markview-insight", "CLAUDE.md"], "metadata items are the index, the insight pages and the generated CLAUDE.md")
        // What the project's people made in `.dde` is not the index: it stays.
        let operations = ProjectPaths.operationsFile(project), scenario = ProjectPaths.qaFolder(project).appendingPathComponent("scenarios/checkout.json")
        try write("{}", to: operations)
        try write("{}", to: scenario)
        try write("run", to: ProjectPaths.qaFolder(project).appendingPathComponent("runs/r1/run.json"))
        check(metadataContext.deleteMetadata(items).isEmpty, "the metadata is deleted")
        check(fm.fileExists(atPath: operations.path) && fm.fileExists(atPath: scenario.path), "the operations and the QA scenarios stay")
        check((try? fm.contentsOfDirectory(atPath: ProjectPaths.localFolder(project).path).sorted()) == ["operations.json", "qa"]
              && (try? fm.contentsOfDirectory(atPath: ProjectPaths.qaFolder(project).path)) == ["scenarios"], "the index, the caches and the runs go")
        check(!fm.fileExists(atPath: project.appendingPathComponent(".claude").path)
              && fm.fileExists(atPath: project.appendingPathComponent("a.md").path), "the emptied .claude goes, the documents stay")
        // A project with nothing of that kind loses the whole folder.
        try fm.removeItem(at: operations)
        try fm.removeItem(at: scenario.deletingLastPathComponent())
        check(metadataContext.deleteMetadata(metadataContext.metadataItems()).isEmpty && !fm.fileExists(atPath: ProjectPaths.localFolder(project).path),
              "with nothing kept, the folder itself goes")
        checkDocumentResolution(metadataContext, project: project)
    }

    // A document id names a file of the project; a search hit resolves to the file.
    private static func checkDocumentResolution(_ metadataContext: ProjectContext, project: URL) {
        check(metadataContext.fileURL(forDocumentId: "docs/b.md") == project.appendingPathComponent("docs/b.md"), "a document id resolves to its file")
        check(metadataContext.fileURL(forDocumentId: "docs/missing.md") == nil, "an id of a missing file resolves to nothing")
        check(metadataContext.fileURL(filePath: "docs/b.md", fallbackDocumentId: nil) == project.appendingPathComponent("docs/b.md"),
              "a search hit's relative path resolves against the root")
        let byName = metadataContext.fileURL(filePath: nil, fallbackDocumentId: "b.md")
        check(byName?.resolvingSymlinksInPath().path == project.appendingPathComponent("docs/b.md").resolvingSymlinksInPath().path, "a search hit with only a file name finds the file in the folder (\(byName?.path ?? "nil"))")
        check(metadataContext.markdownFiles(in: project).map(\.lastPathComponent).sorted() == ["a.md", "b.md", "c.md"], "the Markdown files of the folder are listed")
    }

    static func defaults(_ key: String) -> String? { defaultsSuite.string(forKey: key) }
}

extension EditorHostTests {
    @MainActor func testProjectContextWithIsolatedSettings() async throws {
        try await ProjectContextHostFixture.run()
    }
}

extension EditorHostTests {
    @MainActor func testProjectSettingsDoNotCrossSuites() {
        let nameA = "project-context-isolation-a-" + UUID().uuidString
        let nameB = "project-context-isolation-b-" + UUID().uuidString
        let defaultsA = UserDefaults(suiteName: nameA)!
        let defaultsB = UserDefaults(suiteName: nameB)!
        defer {
            defaultsA.removePersistentDomain(forName: nameA)
            defaultsB.removePersistentDomain(forName: nameB)
        }
        let settingsA = Settings(defaultsA), settingsB = Settings(defaultsB)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("settings-isolation-" + UUID().uuidString)
        let recentFile = folder.appendingPathComponent("recent.json")
        let first = ProjectContext(prompts: NoPrompts(), recentFilesURL: recentFile, settings: settingsA)
        let second = ProjectContext(prompts: NoPrompts(), recentFilesURL: recentFile, settings: settingsB)
        first.beginOpening(folder)
        XCTAssertEqual(settingsA.value(Setting.lastFolder), folder.standardizedFileURL.path)
        XCTAssertNil(settingsB.stored(Setting.lastFolder))
        XCTAssertEqual(first.recentProjects, [folder.standardizedFileURL.path])
        XCTAssertTrue(second.recentProjects.isEmpty)
        let linked = LinkedFolder(path: folder.appendingPathComponent("linked").path, name: "linked", added: Date(timeIntervalSince1970: 0))
        LinkedFolders.save([linked], project: folder, settings: settingsA)
        XCTAssertEqual(LinkedFolders.load(project: folder, settings: settingsA), [linked])
        XCTAssertTrue(LinkedFolders.load(project: folder, settings: settingsB).isEmpty)
    }
}
