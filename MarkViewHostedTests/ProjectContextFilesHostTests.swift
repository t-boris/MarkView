import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension ProjectContextHostFixture {
    // MARK: - The Markdown files of a folder, for Recursive Insight

    static func markdownFiles(_ base: URL) throws {
        let fm = FileManager.default
        let sandbox = base.appendingPathComponent("markdown-files", isDirectory: true)
        let outside = sandbox.appendingPathComponent("outside", isDirectory: true)
        let sibling = sandbox.appendingPathComponent("projectX", isDirectory: true)
        let project = sandbox.appendingPathComponent("project", isDirectory: true)
        try write("secret", to: outside.appendingPathComponent("secret.md"))
        try write("sibling", to: sibling.appendingPathComponent("other.md"))
        try write("# a", to: project.appendingPathComponent("a.md"))
        try write("# b", to: project.appendingPathComponent("docs/b.MD"))
        try write("text", to: project.appendingPathComponent("c.txt"))
        try write("# hidden", to: project.appendingPathComponent(".hidden/d.md"))
        try write("# dde", to: project.appendingPathComponent("tools.dde/e.md"))
        try write("# pkg", to: project.appendingPathComponent("Thing.app/Contents/f.md"))
        try write("# inner", to: project.appendingPathComponent("real/inner.md"))
        try fm.createSymbolicLink(at: project.appendingPathComponent("escape.md"), withDestinationURL: outside.appendingPathComponent("secret.md"))
        try fm.createSymbolicLink(at: project.appendingPathComponent("prefix.md"), withDestinationURL: sibling.appendingPathComponent("other.md"))
        try fm.createSymbolicLink(at: project.appendingPathComponent("inside.md"), withDestinationURL: project.appendingPathComponent("a.md"))
        let context = ProjectContext(prompts: NoPrompts(), recentFilesURL: base.appendingPathComponent("markdown-files-recents.json"), settings: testSettings)
        // The enumerator reports /private/var paths for a /var folder, so the names are taken after the project's own folder name.
        let found = Set(context.markdownFiles(in: project).compactMap { $0.path.components(separatedBy: "/project/").last })
        check(found == ["a.md", "docs/b.MD", "real/inner.md", "inside.md"],
              "hidden, `.dde`, package and non-Markdown files are skipped; the case of the extension does not matter (found: \(found.sorted()))")
        check(!found.contains("escape.md") && !found.contains("prefix.md"),
              "a symlink out of the folder, also to a sibling that shares the folder's name prefix, is skipped")
        check(context.markdownFiles(in: sandbox.appendingPathComponent("missing")).isEmpty, "a folder that does not exist has no files")
    }

    // MARK: - Recent files and recent folders survive a restart

    static func recents(_ base: URL) async throws {
        let file = base.appendingPathComponent("recent-files.json")
        let first = ProjectContext(prompts: NoPrompts(), recentFilesURL: file, settings: testSettings)
        let urls = (0..<25).map { base.appendingPathComponent("f\($0).md") }
        urls.forEach { first.addRecentFile($0) }
        check(first.recentFiles.count == ProjectContext.maxRecentFiles && first.recentFiles.first == urls[24], "recent files keep the newest \(ProjectContext.maxRecentFiles)")
        first.addRecentFile(urls[10])
        check(first.recentFiles.first == urls[10] && first.recentFiles.filter { $0 == urls[10] }.count == 1, "opening a file again moves it to the front")
        let restarted = ProjectContext(prompts: NoPrompts(), recentFilesURL: file, settings: testSettings)
        check(restarted.recentFiles == first.recentFiles, "recent files are read back from disk in the same order")

        let folders = (0..<32).map { base.appendingPathComponent("folder\($0)", isDirectory: true) }
        for folder in folders { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let projects = ProjectContext(prompts: NoPrompts(), recentFilesURL: file, settings: testSettings)
        folders.forEach { projects.beginOpening($0) }
        check(projects.recentProjects.count == ProjectContext.maxRecentProjects && projects.recentProjects.first == folders[31].path,
              "recent projects keep the newest \(ProjectContext.maxRecentProjects)")
        let victim = projects.recentProjects[3]
        projects.removeRecentProject(victim)
        check(!projects.recentProjects.contains(victim) && projects.recentProjects.count == ProjectContext.maxRecentProjects - 1,
              "a removed recent project leaves the list")
        check(ProjectContext(prompts: NoPrompts(), recentFilesURL: file, settings: testSettings).recentProjects == projects.recentProjects, "recent projects are shared by every window and read back")
        check(FileManager.default.fileExists(atPath: folders[0].path), "removing a recent project leaves the folder alone")
    }
}
