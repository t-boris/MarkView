import Foundation

extension BookAnnotator {
    /// Whether an answer is worth keeping: the chapter summary (first window) and summaries for
    /// at least half of the listed sections; for a document without headings, at least one
    /// section with a title, a line and a summary (a short one may get the chapter summary only).
    static func isUsable(_ answer: [String: Any], job: Job) -> Bool {
        let chapterSummary = clean((answer["chapter"] as? [String: Any])?["summary"])
        if job.window.index == 0, chapterSummary.isEmpty { return false }
        let entries = answer["sections"] as? [[String: Any]] ?? []
        let wanted = Set(job.window.sectionIds)
        if wanted.isEmpty {
            if job.chapter.sections.isEmpty, job.chapter.lines < 40 { return true }
            if job.chapter.sections.isEmpty {
                return entries.contains { !clean($0["title"]).isEmpty && ($0["line"] as? Int ?? 0) >= 1 && !clean($0["summary"]).isEmpty }
            }
            return true
        }
        let answered = Set(entries.compactMap { entry -> String? in
            let id = clean(entry["id"])
            return wanted.contains(id) && !clean(entry["summary"]).isEmpty ? id : nil
        })
        return answered.count * 2 >= wanted.count
    }

    // MARK: - Applying the chapter answer

    struct Applied {
        var view: ArchView
        /// Importance levels by rating key (`p:<path>` for the chapter, section ids for sections).
        var importance: [String: String]
    }

    /// The answer written into the view: summaries, importance, related edges, AI sections for a
    /// document without headings, and items under sections. Unknown ids, self references and
    /// references up or down the same branch are dropped; item lines are clamped into their section.
    static func apply(_ answer: [String: Any], job: Job, to view: ArchView, lines: [String]) -> Applied {
        var application = Application(job: job, lines: lines, nodes: view.nodes, edges: view.edges)
        application.applyChapter(answer)
        let entries = answer["sections"] as? [[String: Any]] ?? []
        let sections = job.chapter.sections.isEmpty
            ? application.replaceSections(with: entries)
            : application.listedSections(in: entries)
        application.removeEarlierWork(on: sections.ids)
        application.applySections(sections)
        return Applied(view: ArchView(id: view.id, nodes: application.nodes, edges: application.edges),
                       importance: application.importance)
    }

    /// The sections this window's answer may write to, with their line ranges and the answer for each.
    private struct AnsweredSections {
        var ids: Set<String>
        var ranges: [String: (Int, Int)]
        var entries: [String: [String: Any]] = [:]
    }

    /// The view while one answer is written into it.
    private struct Application {
        let job: Job
        let lines: [String]
        var nodes: [ArchNode]
        var edges: [ArchEdge]
        var importance: [String: String] = [:]

        private var positions: [String: Int] {
            Dictionary(nodes.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        }

        private func level(_ value: Any?) -> String? {
            BookAnnotator.levels.contains(BookAnnotator.clean(value)) ? BookAnnotator.clean(value) : nil
        }

        /// The chapter itself (first window).
        mutating func applyChapter(_ answer: [String: Any]) {
            let chapter = job.chapter
            guard job.window.index == 0, let i = positions[chapter.id] else { return }
            if let object = answer["chapter"] as? [String: Any] {
                let summary = BookAnnotator.clean(object["summary"])
                if !summary.isEmpty { nodes[i].summary = summary }
                if let value = level(object["importance"]) { importance["p:" + chapter.path] = value }
            }
            nodes[i].summarySignature = chapter.expectedSignature
        }

        private var knownSections: AnsweredSections {
            AnsweredSections(ids: Set(job.window.sectionIds),
                             ranges: Dictionary(job.chapter.sections.map { ($0.id, ($0.line, $0.end)) },
                                                uniquingKeysWith: { a, _ in a }))
        }

        /// The answers for the headings the window listed.
        func listedSections(in entries: [[String: Any]]) -> AnsweredSections {
            var sections = knownSections
            for entry in entries {
                let id = BookAnnotator.clean(entry["id"])
                if sections.ids.contains(id) { sections.entries[id] = entry }
            }
            return sections
        }

        /// A document without headings: the AI's sections replace any earlier ones.
        mutating func replaceSections(with entries: [[String: Any]]) -> AnsweredSections {
            let chapter = job.chapter
            let old = Set(nodes.filter { $0.path == chapter.path && $0.kind != "doc" }.map(\.id))
            nodes.removeAll { old.contains($0.id) }
            edges.removeAll { old.contains($0.source) || old.contains($0.target) }
            let proposed = proposedSections(entries)
            var sections = knownSections
            let slugs = BookBuilder.uniqueSlugs(proposed.map { BookBuilder.slug($0.title) })
            for (index, item) in proposed.enumerated() {
                let end = index + 1 < proposed.count ? proposed[index + 1].line - 1 : max(lines.count, item.line)
                var node = ArchNode(id: chapter.id + "#" + slugs[index], parent: chapter.id, kind: "section", name: item.title,
                                    path: chapter.path, loc: max(1, end - item.line + 1))
                node.line = item.line
                node.endLine = max(item.line, end)
                node.anchor = lines.indices.contains(item.line - 1) ? XRayContent.anchor(lines[item.line - 1]) : nil
                nodes.append(node)
                sections.ids.insert(node.id)
                sections.ranges[node.id] = (item.line, node.endLine ?? item.line)
                sections.entries[node.id] = item.entry
            }
            return sections
        }

        /// The titled sections of the answer in line order, one per start line.
        private func proposedSections(_ entries: [[String: Any]]) -> [(title: String, line: Int, entry: [String: Any])] {
            let proposed = entries.compactMap { entry -> (title: String, line: Int, entry: [String: Any])? in
                let title = BookAnnotator.clean(entry["title"])
                guard !title.isEmpty, let line = entry["line"] as? Int else { return nil }
                return (title, min(max(line, 1), max(lines.count, 1)), entry)
            }.sorted { $0.line < $1.line }
            var seen: Set<Int> = []
            return proposed.filter { seen.insert($0.line).inserted }
        }

        /// Earlier AI work on these sections goes: related edges from them and items under them.
        mutating func removeEarlierWork(on sectionIds: Set<String>) {
            edges.removeAll { $0.kind == "related" && sectionIds.contains($0.source) }
            nodes.removeAll { node in sectionIds.contains { node.id.hasPrefix($0 + "/") } }
        }

        mutating func applySections(_ sections: AnsweredSections) {
            let position = positions
            let parentOf = Dictionary(nodes.compactMap { node in node.parent.map { (node.id, $0) } }, uniquingKeysWith: { a, _ in a })
            var added: [ArchNode] = []
            for (sectionId, entry) in sections.entries {
                guard let i = position[sectionId] else { continue }
                let summary = BookAnnotator.clean(entry["summary"])
                if !summary.isEmpty { nodes[i].summary = summary }
                if let value = level(entry["importance"]) { importance[sectionId] = value }
                addRefs(entry["refs"] as? [[String: Any]] ?? [], from: sectionId, known: position, parentOf: parentOf)
                added += itemNodes(entry["items"] as? [[String: Any]] ?? [], in: sectionId, range: sections.ranges[sectionId])
            }
            nodes += added
        }

        /// Related edges to known nodes outside the section's own branch.
        private mutating func addRefs(_ refs: [[String: Any]], from sectionId: String, known: [String: Int],
                                      parentOf: [String: String]) {
            func isAncestor(_ a: String, of b: String) -> Bool {
                var current = parentOf[b]
                while let c = current { if c == a { return true }; current = parentOf[c] }
                return false
            }
            for ref in refs {
                let target = BookAnnotator.clean(ref["target"])
                guard known[target] != nil, target != sectionId, !isAncestor(target, of: sectionId), !isAncestor(sectionId, of: target),
                      !edges.contains(where: { $0.source == sectionId && $0.target == target }) else { continue }
                let why = String(BookAnnotator.clean(ref["why"]).prefix(120))
                edges.append(ArchEdge(source: sectionId, target: target, kind: "related", weight: 1, label: why.isEmpty ? nil : why))
            }
        }

        /// Items: only when there are enough to be worth a level.
        private func itemNodes(_ rawItems: [[String: Any]], in sectionId: String, range: (Int, Int)?) -> [ArchNode] {
            guard rawItems.count >= 4, let range else { return [] }
            var groups: [String: [XRayContent.Item]] = [:]
            var order: [String] = []
            for raw in rawItems {
                let name = BookAnnotator.clean(raw["name"])
                guard !name.isEmpty else { continue }
                let type = BookAnnotator.clean(raw["type"])
                if groups[type] == nil { order.append(type) }
                groups[type, default: []].append(item(raw, name: name, range: range))
            }
            let outline = XRayContent.Outline(signature: "", collections: [
                XRayContent.Collection(name: "Items", summary: nil, groups: order.map { XRayContent.Group(name: $0, items: groups[$0] ?? []) }),
            ], source: "ai")
            return XRayContent.nodes(for: outline, path: job.chapter.path, fileId: sectionId, idBase: sectionId + "/")
        }

        private func item(_ raw: [String: Any], name: String, range: (Int, Int)) -> XRayContent.Item {
            let line = min(max((raw["line"] as? Int) ?? range.0, range.0), max(range.0, range.1))
            let summary = BookAnnotator.clean(raw["summary"])
            return XRayContent.Item(name: name, line: line, summary: summary.isEmpty ? nil : summary,
                                    anchor: lines.indices.contains(line - 1) ? XRayContent.anchor(lines[line - 1]) : nil)
        }
    }
}
