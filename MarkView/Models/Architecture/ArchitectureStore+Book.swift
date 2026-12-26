import Foundation

#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - What the Book is told besides the code map

extension ArchitectureStore {
    /// The names the analysis gave the program, its deployment map and its traced processes.
    func bookContext(root: URL) -> LivingBook.Context {
        var context = LivingBook.Context()
        context.name = snapshot?.codeModel?.name ?? snapshot?.systemName ?? root.lastPathComponent
        context.purpose = snapshot?.codeModel?.purpose ?? snapshot?.systemPurpose ?? ""
        context.configPaths = (snapshot?.deploymentHints ?? []).sorted()
        context.processes = (snapshot?.processGraphs ?? []).map(\.graph)
        guard let deployment = snapshot?.view("deployment") else { return context }
        let nodes = deployment.nodes.filter { !["root", "moduleRef", "step"].contains($0.kind) }.prefix(30)
        context.jobs = nodes.filter { $0.kind == "job" }.map { job in
            let steps = deployment.nodes.filter { $0.parent == job.id && $0.kind == "step" }
            return LivingBook.Card(title: job.name, sub: job.tech ?? "", rows: steps.prefix(14).map(\.name),
                                   path: job.path, line: job.line)
        }
        let shown = Set(nodes.map(\.id))
        let edges = deployment.edges.filter { shown.contains($0.source) && shown.contains($0.target) }.prefix(50)
        // Each node stands one column after the furthest node that reaches it.
        var column: [String: Int] = [:]
        for _ in 0..<min(nodes.count, 6) {
            for edge in edges where edge.source != edge.target {
                column[edge.target] = max(column[edge.target] ?? 0, min((column[edge.source] ?? 0) + 1, 4))
            }
        }
        context.deploymentNodes = nodes.map {
            LivingBook.Node(id: $0.id, title: $0.name, sub: [$0.kind, $0.tech ?? ""].filter { !$0.isEmpty }.joined(separator: " · "),
                            column: column[$0.id] ?? 0, path: $0.path, line: $0.line)
        }
        context.deploymentEdges = edges.map { LivingBook.Edge(from: $0.source, to: $0.target, label: $0.label ?? "") }
        return context
    }
}

// MARK: - Book sections and what a rescan keeps

extension ArchitectureStore {
    /// A Book section with the lines it spans.
    typealias BookSection = (id: String, path: String, line: Int, end: Int)

    nonisolated static func bookSections(in snapshot: ArchitectureSnapshot?) -> [BookSection] {
        (snapshot?.view("docs")?.nodes ?? []).compactMap { node in
            guard node.kind == "section", let path = node.path, let line = node.line else { return nil }
            return (node.id, path, line, node.endLine ?? Int.max)
        }
    }

    /// Annotated Book sections whose title or summary mention the question's words: where the
    /// ⚡ search should read first, as `- path:start-end "title" — summary` lines (at most 15).
    nonisolated static func bookHints(for criterion: String, in snapshot: ArchitectureSnapshot) -> [String] {
        let words = Set(criterion.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 2 })
        guard !words.isEmpty, let book = snapshot.view("docs") else { return [] }
        return book.nodes.compactMap { node -> (Int, String)? in
            guard node.kind == "section", let path = node.path, let line = node.line,
                  let summary = node.summary, !summary.isEmpty else { return nil }
            let text = (node.name + " " + summary).lowercased()
            let score = words.filter { text.contains($0) }.count
            guard score > 0 else { return nil }
            return (score, "- \(path):\(line)-\(node.endLine ?? line) \"\(node.name)\" — \(summary.prefix(140))")
        }.sorted { $0.0 > $1.0 }.prefix(15).map(\.1)
    }

    /// Ratings keyed by Book node ids survive only while the node exists (a renamed heading, or
    /// a section id of the form the Docs view used before the Book, lapses).
    nonisolated static func keepBookRatings(_ ratings: [String: ImportanceRater.Rating], docs: ArchView)
        -> [String: ImportanceRater.Rating] {
        let ids = Set(docs.nodes.map(\.id))
        return ratings.filter { key, _ in !key.hasPrefix("d:") || ids.contains(key) }
    }

    /// The AI's work on the previous Book carried into a rescanned one, so a reopened or rescanned
    /// book keeps what was written: part and book summaries by id; for an unchanged chapter (same
    /// content signature) its summary, section summaries, items and related links. A changed
    /// chapter keeps the fresh scan's provisional texts (its first paragraphs) and, with a different
    /// `summarySignature`, is annotated again by the next Analyze.
    nonisolated static func carryBookAnnotations(from previous: ArchView?, into docs: ArchView) -> ArchView {
        guard let previous else { return docs }
        var next = docs
        let before = Dictionary(previous.nodes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let ids = Set(next.nodes.map(\.id))
        let unchanged = carryChapterSummaries(before, into: &next)
        carrySummaries(before, unchanged: unchanged, into: &next)
        // Items of unchanged chapters, when the section they hang under still exists.
        var carried: [ArchNode] = []
        for node in previous.nodes where ["collection", "group", "entity"].contains(node.kind) {
            guard let path = node.path, unchanged.contains(path) else { continue }
            carried.append(node)
        }
        let carriedIds = Set(carried.map(\.id))
        let known = ids.union(carriedIds)
        next.nodes += carried.filter { $0.parent.map { known.contains($0) } ?? false }
        carryRelatedEdges(previous.edges, unchanged: unchanged, into: &next)
        return next
    }

    /// Summaries of the chapters whose content did not change; returns their paths.
    nonisolated private static func carryChapterSummaries(_ before: [String: ArchNode], into next: inout ArchView) -> Set<String> {
        var unchanged: Set<String> = []
        for i in next.nodes.indices where next.nodes[i].kind == "doc" {
            guard let old = before[next.nodes[i].id], old.signature == next.nodes[i].signature else { continue }
            next.nodes[i].summary = old.summary ?? next.nodes[i].summary
            next.nodes[i].summarySignature = old.summarySignature
            if let path = next.nodes[i].path { unchanged.insert(path) }
        }
        return unchanged
    }

    /// Summaries of the parts, the book and the sections of unchanged chapters.
    nonisolated private static func carrySummaries(_ before: [String: ArchNode], unchanged: Set<String>,
                                                   into next: inout ArchView) {
        for i in next.nodes.indices {
            guard let old = before[next.nodes[i].id], let summary = old.summary, !summary.isEmpty else { continue }
            switch next.nodes[i].kind {
            case "root", "dir":
                next.nodes[i].summary = summary
            case "section":
                if let path = next.nodes[i].path, unchanged.contains(path) { next.nodes[i].summary = summary }
            default:
                continue
            }
        }
    }

    nonisolated private static func carryRelatedEdges(_ edges: [ArchEdge], unchanged: Set<String>, into next: inout ArchView) {
        let present = Set(next.nodes.map(\.id))
        let chapterOf = Dictionary(next.nodes.compactMap { node in node.path.map { (node.id, $0) } }, uniquingKeysWith: { a, _ in a })
        for edge in edges where edge.kind == "related" {
            guard present.contains(edge.source), present.contains(edge.target),
                  let path = chapterOf[edge.source], unchanged.contains(path) else { continue }
            next.edges.append(edge)
        }
    }
}
