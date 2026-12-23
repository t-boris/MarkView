import Foundation
@testable import MarkView

/// A project folder and a linked folder in a temporary place, and the listings the file browser makes of them.
struct FileBrowserFixture {
    let fm = FileManager.default
    let base: URL
    let project: URL
    let linked: URL
    let projectRoot: FileBrowserRoot
    let linkedRoot: FileBrowserRoot
    let roots: [FileBrowserRoot]
    let ignoredPaths: Set<String>

    init() {
        let base = fm.temporaryDirectory.appendingPathComponent("file-browser-\(UUID().uuidString)")
        let project = base.appendingPathComponent("project", isDirectory: true)
        let linked = base.appendingPathComponent("notes", isDirectory: true)
        self.base = base
        self.project = project
        self.linked = linked
        let projectRoot = FileBrowserRoot(url: project, name: "project", linkedID: nil)
        let linkedRoot = FileBrowserRoot(url: linked, name: "Notes", linkedID: linked.path)
        let roots = [projectRoot, linkedRoot]
        self.projectRoot = projectRoot
        self.linkedRoot = linkedRoot
        self.roots = roots
        self.ignoredPaths = [FileBrowser.key(project.appendingPathComponent("build"))]
    }

    func remove() { try? fm.removeItem(at: base) }

    func path(_ root: URL, _ relative: String) -> URL { root.appendingPathComponent(relative) }
    func makeFile(_ root: URL, _ relative: String, modified: Date? = nil) throws {
        try fm.createDirectory(at: path(root, relative).deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: path(root, relative))
        if let modified { try fm.setAttributes([.modificationDate: modified], ofItemAtPath: path(root, relative).path) }
    }

    func writeProject() throws {
        // project/
        //   src/{main.swift, notes.md}   .hidden/secret.md   .env   build/out.o (ignored)   docs/deep/er/needle.md
        //   video.mov (no viewer)   readme.md   Zeta.txt   alpha.txt   image.png
        let old = Date(timeIntervalSince1970: 1_000_000)
        let mid = Date(timeIntervalSince1970: 2_000_000)
        let new = Date(timeIntervalSince1970: 3_000_000)
        try makeFile(project, "src/main.swift")
        try makeFile(project, "src/notes.md")
        try makeFile(project, ".hidden/secret.md")
        try makeFile(project, ".env")
        try makeFile(project, "build/out.o")
        try makeFile(project, "docs/deep/er/needle.md")
        try makeFile(project, "video.mov", modified: mid)
        try makeFile(project, "readme.md", modified: old)
        try makeFile(project, "Zeta.txt", modified: new)
        try makeFile(project, "alpha.txt", modified: new)
        try makeFile(project, "image.png", modified: mid)
        try makeFile(linked, "todo.md")
        try makeFile(linked, "deep/needle-linked.md")
    }

    func source(_ filter: FileBrowserFilter = FileBrowserFilter(), sort: FileTreeSortOrder = FileTreeSortOrder(),
                roots: [FileBrowserRoot]? = nil) -> FileBrowserSource {
        FileBrowserSource(roots: roots ?? self.roots, filter: filter, sort: sort,
                          hasViewer: { FileType.hasViewer($0) },
                          isIgnored: { [ignoredPaths] url, _ in
                              let key = FileBrowser.key(url)
                              return ignoredPaths.contains { key == $0 || key.hasPrefix($0 + "/") }
                          })
    }
    func names(_ entries: [FileBrowserEntry]) -> [String] { entries.map(\.name) }
    func list(_ filter: FileBrowserFilter = FileBrowserFilter(), sort: FileTreeSortOrder = FileTreeSortOrder(),
              query: Bool = true) -> [String] {
        names(FileBrowser.listing(of: project, source: source(filter, sort: sort), applyQuery: query))
    }
}
