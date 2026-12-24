import Foundation

/// The chapters put together as a book: reading order, the tree of nodes and the cross-reference edges.
extension BookBuilder {

    // MARK: - Order

    /// Reading order of two paths: component by component, README and index files first in a
    /// folder, then numbers in names compared as numbers (`2-setup` before `10-api`), then letters.
    static func bookOrder(_ a: String, _ b: String) -> Bool {
        let left = a.split(separator: "/"), right = b.split(separator: "/")
        for (index, (x, y)) in zip(left, right).enumerated() where x != y {
            let lastLeft = index == left.count - 1, lastRight = index == right.count - 1
            if lastLeft != lastRight { return lastLeft }   // a file before the folders beside it
            if lastLeft {
                let xFront = isFrontMatter(String(x)), yFront = isFrontMatter(String(y))
                if xFront != yFront { return xFront }
            }
            return naturalLess(String(x), String(y))
        }
        return left.count < right.count
    }

    private static func isFrontMatter(_ name: String) -> Bool {
        ["readme", "index"].contains(((name as NSString).deletingPathExtension).lowercased())
    }

    private static func naturalLess(_ a: String, _ b: String) -> Bool {
        let order = a.compare(b, options: [.caseInsensitive, .numeric])
        return order == .orderedSame ? a < b : order == .orderedAscending
    }


    // MARK: - The book

    /// Nodes and explicit cross-reference edges of the Book view for `chapters`, in reading
    /// order. `rootName` names the book when no root README/index gives it a title.
    static func build(chapters: [Chapter], rootName: String) -> (nodes: [ArchNode], edges: [ArchEdge]) {
        let ordered = chapters.sorted { bookOrder($0.path, $1.path) }
        var tree = BookTree(rootName: bookName(ordered, fallback: rootName))
        for chapter in ordered { tree.add(chapter) }
        let edges = crossReferences(ordered, in: tree)
        tree.addFolderSizes(ordered)
        return (tree.nodes, edges)
    }

    /// The title of the root README or index when it has one of its own, else `fallback`.
    private static func bookName(_ ordered: [Chapter], fallback: String) -> String {
        guard let opener = ordered.first(where: { $0.part.isEmpty && isFrontMatter($0.path) }),
              opener.title != ((opener.path as NSString).lastPathComponent as NSString).deletingPathExtension else {
            return fallback
        }
        return opener.title
    }

    /// The nodes of the book: the root, its parts, chapters and sections.
    private struct BookTree {
        private(set) var nodes: [ArchNode]
        private var partIds: Set<String> = ["d:"]
        private var parentOf: [String: String] = [:]

        init(rootName: String) {
            nodes = [ArchNode(id: "d:", parent: nil, kind: "root", name: rootName, path: "")]
        }

        private mutating func ensurePart(_ dir: String) -> String {
            let id = BookBuilder.partId(dir)
            if !partIds.contains(id) {
                let parent = ensurePart((dir as NSString).deletingLastPathComponent)
                nodes.append(ArchNode(id: id, parent: parent, kind: "dir", name: (dir as NSString).lastPathComponent, path: dir))
                partIds.insert(id)
            }
            return id
        }

        mutating func add(_ chapter: Chapter) {
            var node = ArchNode(id: chapter.id, parent: ensurePart(chapter.part), kind: "doc", name: chapter.title,
                                path: chapter.path, language: chapter.format.rawValue, loc: chapter.lines, files: 1)
            node.signature = chapter.signature
            node.summary = chapter.lead
            nodes.append(node)
            parentOf[chapter.id] = node.parent
            for section in chapter.sections {
                var sectionNode = ArchNode(id: section.id, parent: section.parent, kind: "section", name: section.title,
                                           path: chapter.path, loc: section.loc)
                sectionNode.summary = section.lead
                sectionNode.line = section.start
                sectionNode.endLine = section.end
                sectionNode.anchor = section.anchor
                nodes.append(sectionNode)
                parentOf[section.id] = section.parent
            }
        }

        func isAncestor(_ a: String, of b: String) -> Bool {
            var current = parentOf[b]
            while let c = current { if c == a { return true }; current = parentOf[c] }
            return false
        }

        /// Gives the root and each folder the files and lines under it.
        mutating func addFolderSizes(_ chapters: [Chapter]) {
            let partParent = Dictionary(nodes.filter { $0.kind == "dir" || $0.kind == "root" }.map { ($0.id, $0.parent) },
                                        uniquingKeysWith: { a, _ in a })
            var counts: [String: (files: Int, loc: Int)] = [:]
            for chapter in chapters {
                var parent: String? = BookBuilder.partId(chapter.part)
                while let p = parent {
                    counts[p, default: (0, 0)].files += 1
                    counts[p, default: (0, 0)].loc += chapter.lines
                    parent = partParent[p] ?? nil
                }
            }
            for i in nodes.indices where nodes[i].kind == "dir" || nodes[i].kind == "root" {
                nodes[i].files = counts[nodes[i].id]?.files ?? 0
                nodes[i].loc = counts[nodes[i].id]?.loc ?? 0
            }
        }
    }

    /// One edge per pair of nodes a link joins, weighted by how often; links within a node's own line of descent are left out.
    private static func crossReferences(_ ordered: [Chapter], in tree: BookTree) -> [ArchEdge] {
        let index = Index(ordered)
        var edges: [String: ArchEdge] = [:]
        var order: [String] = []
        for chapter in ordered {
            for link in chapter.links {
                guard let target = resolve(link, from: chapter, index: index) else { continue }
                let source = chapter.section(containing: link.line)?.id ?? chapter.id
                guard source != target, !tree.isAncestor(source, of: target), !tree.isAncestor(target, of: source) else { continue }
                let key = source + "→" + target
                if edges[key] == nil {
                    edges[key] = ArchEdge(source: source, target: target, kind: "links")
                    order.append(key)
                } else {
                    edges[key]?.weight += 1
                }
            }
        }
        return order.compactMap { edges[$0] }
    }
}
