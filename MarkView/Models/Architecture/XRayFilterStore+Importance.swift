import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The importance rating of the items inside one container, asked for as the map is zoomed.
extension XRayFilterStore {
    // MARK: - Importance

    /// Drop ratings of files and folders whose content changed since they were rated.
    nonisolated static func keepCurrentRatings(_ ratings: [String: ImportanceRater.Rating],
                                               modules: ArchView) -> [String: ImportanceRater.Rating] {
        let signatures = Dictionary(modules.nodes.compactMap { node in node.path.map { ("p:" + $0, node.signature) } },
                                    uniquingKeysWith: { a, _ in a })
        return ratings.filter { key, rating in
            guard key.hasPrefix("p:"), let current = signatures[key] else { return true }
            return rating.signature == nil || rating.signature == current
        }
    }

    /// What one importance run asks about: the items of one container, under one filter.
    private struct RatingJob {
        let filter: ImportanceRater.Filter
        /// "<filter>|<view>|<parent>".
        let key: String
        let subject: ImportanceRater.Subject
        let context: String
        let items: [ImportanceRater.Item]
        /// Item key -> content signature of the file or folder it was rated from.
        let signatures: [String: String]
    }

    /// Rate the children of `parentId` (components, folders, files, documents or
    /// document sections) with the AI. Called as the user zooms in with the
    /// Importance overlay on.
    func rateImportance(viewId: String, parentId: String, filterId: String, root: URL, db: SemanticDatabase?) {
        guard let current = host.snapshot, let view = current.view(viewId),
              let filter = allFilters.first(where: { $0.id == filterId }),
              !rating.contains(filterId + "|" + viewId + "|" + parentId) else { return }
        let existing = current.ratings[filterId] ?? [:]
        let children = view.nodes.filter { $0.parent == parentId }
        guard !children.isEmpty else { return }

        var reader = RatingItemReader(root: root, usedBy: Self.fanIn(in: current))
        children.forEach { reader.add($0) }
        let items = reader.items.filter { existing[$0.key] == nil }
        guard !items.isEmpty else { return }

        let parent = view.nodes.first { $0.id == parentId }
        run(RatingJob(filter: filter, key: filterId + "|" + viewId + "|" + parentId,
                      subject: viewId == "docs" ? .documentation : .code,
                      context: Self.ratingContext(current, root: root, parent: parent),
                      items: items, signatures: reader.signatures),
            db: db)
    }

    /// Fan-in from the Structure view's file edges, as a hint for code.
    private static func fanIn(in snapshot: ArchitectureSnapshot) -> [String: Int] {
        var usedBy: [String: Int] = [:]
        if let modules = snapshot.view("modules") {
            for edge in modules.edges where edge.source.hasPrefix("m:") { usedBy[edge.target, default: 0] += 1 }
        }
        return usedBy
    }

    /// Where the items are: the system, and the container that holds them.
    private static func ratingContext(_ snapshot: ArchitectureSnapshot, root: URL, parent: ArchNode?) -> String {
        var context = "System: \(snapshot.systemName ?? root.lastPathComponent)"
        if let purpose = snapshot.systemPurpose { context += " — " + purpose }
        if let parent, parent.kind != "root" {
            context += "\nThese items are inside \(parent.kind == "doc" ? "the document" : "") \(parent.path ?? parent.name)"
            if let summary = parent.summary { context += ": " + summary }
        }
        return context
    }

    private func run(_ job: RatingJob, db: SemanticDatabase?) {
        let filter = job.filter
        rating.insert(job.key)
        let progress = "Rating \(filter.name.lowercased())…"
        host.setStatus(progress)
        tasks.store(Task {
            defer { finishRating(job.key, progress: progress) }
            do {
                try await rate(job, db: db)
            } catch is CancellationError {
                // Cancelled by `reset` or a deleted filter: nothing of this run is written.
            } catch {
                host.setError("\(filter.name) rating failed: \(error.localizedDescription)")
            }
        }, for: "rate:" + job.key)
    }

    /// A task cancelled by `reset` finds `rating` cleared and the status reset, and leaves them alone.
    private func finishRating(_ key: String, progress: String) {
        guard !Task.isCancelled else { return }
        rating.remove(key)
        if host.status == progress { host.setStatus(nil) }
    }

    private func rate(_ job: RatingJob, db: SemanticDatabase?) async throws {
        let filter = job.filter
        let request = ImportanceRater.request(.init(context: job.context, items: job.items),
                                              subject: job.subject, filter: filter,
                                              language: ArchitectureStore.reasonLanguage, project: host.project)
        // A zoom draws many containers at once; their ratings share the store's slots instead of all starting together.
        let (ratings, result) = try await ratingSlots.run {
            try await ImportanceRater.operation(keys: Set(job.items.map(\.key)), filter: filter).execute(request)
        }
        result.record(in: db)
        guard var next = host.snapshot else { return }
        for (k, var value) in ratings {
            value.signature = job.signatures[k]
            next.ratings[filter.id, default: [:]][k] = value
        }
        host.commit(next, db: db)
    }

    /// Describes the nodes to be rated: a label and what the model may judge it by.
    private struct RatingItemReader {
        let root: URL
        let usedBy: [String: Int]
        private(set) var items: [ImportanceRater.Item] = []
        private(set) var signatures: [String: String] = [:]
        private var documentText: [String: String] = [:]

        init(root: URL, usedBy: [String: Int]) {
            self.root = root
            self.usedBy = usedBy
        }

        mutating func add(_ node: ArchNode) {
            switch node.kind {
            case "component":
                let key = "c:" + node.id.replacingOccurrences(of: "l:c:", with: "")
                items.append(.init(key: key, label: node.name,
                                   detail: "Component: \(node.summary ?? "") (\(node.files) files, \(node.loc) lines)"))
            case "dir", "package", "file":
                addSource(node)
            case "doc":
                guard let path = node.path else { return }
                let body = text(of: path)
                items.append(.init(key: "p:" + path, label: node.name,
                                   detail: "Document \(path), \(node.loc) lines\n" + String(body.prefix(700))))
            case "section":
                guard let path = node.path, let line = node.line else { return }
                items.append(.init(key: node.id, label: node.name,
                                   detail: ImportanceRater.sectionText(text(of: path), fromLine: line, toLine: node.endLine ?? Int.max)))
            default:
                return
            }
        }

        private mutating func addSource(_ node: ArchNode) {
            guard let path = node.path else { return }
            let fanIn = node.kind == "file" ? usedBy["m:" + path] ?? 0 : 0
            var detail = "\(node.kind == "file" ? "File" : "Folder") \(path), \(node.loc) lines"
            if node.kind != "file" { detail += ", \(node.files) files" }
            if fanIn > 0 { detail += ", imported by \(fanIn) files" }
            if let summary = node.summary { detail += "\nWhat it does: " + summary }
            if let tags = node.tags, !tags.isEmpty { detail += "\nTags: " + tags.joined(separator: ", ") }
            items.append(.init(key: "p:" + path, label: node.name, detail: detail))
            if let signature = node.signature { signatures["p:" + path] = signature }
        }

        private mutating func text(of path: String) -> String {
            if let cached = documentText[path] { return cached }
            let value = (try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)) ?? ""
            documentText[path] = value
            return value
        }
    }
}
