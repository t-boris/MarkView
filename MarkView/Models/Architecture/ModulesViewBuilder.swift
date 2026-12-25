import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Modules view

/// The Modules view: the folder tree with its files, the dependencies between them
/// and the declared external packages they use.
struct ModulesViewBuilder {
    let root: URL
    let sources: [ArchitectureScanner.Source]
    let contents: [String: String]
    let manifests: Set<String>
    let declaredDeps: Set<String>
    /// The files that say how imports are resolved, path -> text.
    let configurations: [String: String]

    func build() -> ArchView {
        var tree = ModuleTree(root: root, sources: sources, contents: contents, manifests: manifests)
        tree.build()
        var links = ModuleLinks(declaredDeps: declaredDeps)
        addLinks(to: &links)
        return ArchView(id: "modules", nodes: tree.nodes + links.externalNodes, edges: Array(links.edges.values))
    }

    /// The links the Audit checks too (`SourceLinks`): what a file imports, and the types it names. A Swift `import` is not a
    /// link of its own, because the types say which files of the module are used.
    private func addLinks(to links: inout ModuleLinks) {
        let read = SourceLinks.read(texts: contents.merging(configurations) { source, _ in source })
        for (path, language) in sources {
            var names: Set<String> = []
            for found in read.imports[path] ?? [] where names.insert(found.name).inserted {
                switch found.target {
                case .file(let file), .folder(let file): links.link("m:" + path, "m:" + file, "imports")
                case .module: links.linkExternal(from: path, package: found.name)
                case .package(let name): links.linkExternal(from: path, package: language == "python" ? name.lowercased() : name)
                }
            }
            for found in read.references[path] ?? [] where names.insert(found.name).inserted {
                links.link("m:" + path, "m:" + found.file, "references")
            }
        }
    }
}

// MARK: - Folder tree

/// Builds the root, folder and file nodes, compressing a chain of single-child folders into one node.
private struct ModuleTree {
    let root: URL
    let contents: [String: String]
    private let language: [String: String]
    private let manifestDirs: Set<String>
    private var dirChildren: [String: Set<String>] = [:]     // dir → child dirs
    private var dirFiles: [String: [String]] = [:]           // dir → files
    private(set) var nodes: [ArchNode] = []

    /// File and line counts of everything under a node.
    private typealias Totals = (files: Int, loc: Int)

    init(root: URL, sources: [ArchitectureScanner.Source], contents: [String: String], manifests: Set<String>) {
        self.root = root
        self.contents = contents
        language = Dictionary(sources.map { ($0.path, $0.language) }, uniquingKeysWith: { a, _ in a })
        manifestDirs = Set(manifests.map { ($0 as NSString).deletingLastPathComponent })
        for path in Set(sources.map(\.path)) {
            let dir = (path as NSString).deletingLastPathComponent
            dirFiles[dir, default: []].append(path)
            var child = dir
            while !child.isEmpty {
                let parent = (child as NSString).deletingLastPathComponent
                dirChildren[parent, default: []].insert(child)
                child = parent
            }
        }
    }

    mutating func build() {
        nodes = [ArchNode(id: "m:", parent: nil, kind: "root", name: root.lastPathComponent, path: "")]
        var totals: Totals = (0, 0)
        for child in (dirChildren[""] ?? []).sorted() {
            let below = emit(child, parentId: "m:", prefix: "")
            totals = (totals.files + below.files, totals.loc + below.loc)
        }
        for file in (dirFiles[""] ?? []).sorted() {
            let node = fileNode(file, parent: "m:")
            nodes.append(node)
            totals = (totals.files + 1, totals.loc + node.loc)
        }
        nodes[0].files = totals.files
        nodes[0].loc = totals.loc
        nodes[0].signature = ArchitectureScanner.signature(of: nodes.filter { $0.parent == "m:" }.compactMap(\.signature))
    }

    /// Emit `dir` under `parentId`, merging single-child chains.
    private mutating func emit(_ dir: String, parentId: String, prefix: String) -> Totals {
        let childDirs = dirChildren[dir] ?? []
        let files = dirFiles[dir] ?? []
        let last = (dir as NSString).lastPathComponent
        let name = prefix.isEmpty ? last : prefix + "/" + last
        if files.isEmpty && childDirs.count == 1 && !manifestDirs.contains(dir), let only = childDirs.first {
            return emit(only, parentId: parentId, prefix: name)
        }
        let id = "m:" + dir
        let index = nodes.count
        nodes.append(ArchNode(id: id, parent: parentId, kind: manifestDirs.contains(dir) ? "package" : "dir",
                              name: name, path: dir))
        var totals: Totals = (0, 0)
        for child in childDirs.sorted() {
            let below = emit(child, parentId: id, prefix: "")
            totals = (totals.files + below.files, totals.loc + below.loc)
        }
        for file in files.sorted() {
            var node = fileNode(file, parent: id)
            node.signature = ArchitectureScanner.sourceSignature(file, root: root)
            nodes.append(node)
            totals = (totals.files + 1, totals.loc + node.loc)
        }
        nodes[index].files = totals.files
        nodes[index].loc = totals.loc
        let childSignatures = nodes[(index + 1)...].filter { $0.parent == id }.compactMap(\.signature)
        nodes[index].signature = ArchitectureScanner.signature(of: childSignatures)
        return totals
    }

    private func fileNode(_ file: String, parent: String) -> ArchNode {
        ArchNode(id: "m:" + file, parent: parent, kind: "file", name: (file as NSString).lastPathComponent, path: file,
                 language: language[file], loc: contents[file].map { $0.editorLines.count } ?? 0, files: 1)
    }
}

// MARK: - Links

/// Weighted dependency edges and the declared external packages they reach.
private struct ModuleLinks {
    let declaredDeps: Set<String>
    private(set) var edges: [String: ArchEdge] = [:]
    private var externals: Set<String> = []

    init(declaredDeps: Set<String>) { self.declaredDeps = declaredDeps }

    mutating func link(_ from: String, _ to: String, _ kind: String) {
        guard from != to else { return }
        let key = from + "→" + to
        if var edge = edges[key] {
            edge.weight += 1
            edges[key] = edge
        } else {
            edges[key] = ArchEdge(source: from, target: to, kind: kind)
        }
    }

    mutating func linkExternal(from file: String, package: String) {
        guard declaredDeps.contains(package) else { return }
        externals.insert(package)
        link("m:" + file, "x:" + package, "uses")
    }

    var externalNodes: [ArchNode] {
        guard !externals.isEmpty else { return [] }
        let group = ArchNode(id: "x:", parent: nil, kind: "externalGroup", name: "External")
        return [group] + externals.sorted().map { ArchNode(id: "x:" + $0, parent: "x:", kind: "external", name: $0) }
    }
}
