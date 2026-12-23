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
    let goModules: [(module: String, dir: String)]

    func build() -> ArchView {
        var tree = ModuleTree(root: root, sources: sources, contents: contents, manifests: manifests)
        tree.build()
        var links = ModuleLinks(declaredDeps: declaredDeps)
        addImports(to: &links)
        addTypeReferences(to: &links)
        return ArchView(id: "modules", nodes: tree.nodes + links.externalNodes, edges: Array(links.edges.values))
    }

    private func addImports(to links: inout ModuleLinks) {
        let resolver = ImportResolver(files: sources.map(\.path), goModules: goModules)
        for (path, language) in sources {
            guard let text = contents[path] else { continue }
            for target in resolver.resolve(path: path, language: language, text: text) {
                add(target, importedBy: path, resolver: resolver, to: &links)
            }
        }
    }

    private func add(_ target: ImportResolver.Target, importedBy path: String, resolver: ImportResolver,
                     to links: inout ModuleLinks) {
        switch target {
        case .file(let other): links.link("m:" + path, "m:" + other, "imports")
        case .directory(let dir):
            // Directory targets (Go packages) point at one of the files inside.
            if let file = resolver.file(in: dir) { links.link("m:" + path, "m:" + file, "imports") }
        case .package(let name): links.linkExternal(from: path, package: name)
        }
    }

    /// Type references for languages without file-level imports.
    private func addTypeReferences(to links: inout ModuleLinks) {
        let typeFiles = sources.filter { ArchitectureScanner.typeReferenceLanguages.contains($0.language) }
        guard !typeFiles.isEmpty else { return }
        let owners = typeOwners(in: typeFiles)
        let identifier = ArchitectureScanner.pattern(#"\b[A-Z][A-Za-z0-9_]{2,}\b"#)
        for (path, _) in typeFiles {
            guard let text = contents[path] else { continue }
            for name in Set(ArchitectureScanner.matches(identifier, in: text, group: 0)) {
                if let owner = owners[name], owner != path { links.link("m:" + path, "m:" + owner, "references") }
            }
        }
    }

    /// Type name → the only file that declares it; names declared twice are left out.
    private func typeOwners(in typeFiles: [ArchitectureScanner.Source]) -> [String: String] {
        var declared: [String: Set<String>] = [:]
        let declaration = ArchitectureScanner.pattern(#"\b(?:class|struct|enum|protocol|actor|interface|record|object|trait|typealias)\s+([A-Z][A-Za-z0-9_]*)"#)
        for (path, _) in typeFiles {
            guard let text = contents[path] else { continue }
            for name in ArchitectureScanner.matches(declaration, in: text) { declared[name, default: []].insert(path) }
        }
        return declared.compactMapValues { $0.count == 1 ? $0.first : nil }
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
