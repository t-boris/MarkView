import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// A criterion rated over the whole project: keyword levels first, then the AI confirms the strongest.
extension XRayFilterStore {
    /// One run of a filter over the whole project: the criterion, the words it is searched by and where.
    private struct KeywordSearch {
        let filter: ImportanceRater.Filter
        let terms: [String]
        let root: URL
        /// The system the files belong to.
        let context: String
    }

    /// The keyword hits of the code files and of the document sections.
    private struct KeywordMatches: Sendable {
        var byFile: [String: FilterSearch.Match]
        var bySection: [String: FilterSearch.Match]
    }

    /// A user (or quick) filter over the whole project at once. A keyword search gives
    /// every file and document section a provisional level in seconds; the AI then
    /// confirms the strongest candidates, shown as each answer streams in.
    func searchFilter(filterId: String, root: URL, db: SemanticDatabase?) {
        // I Need to Understand owns a separate answer job, started before the scan finishes.
        if understandingAnswers[filterId] != nil { return }
        guard let current = host.snapshot, filterId != ImportanceRater.importance.id,
              let filter = allFilters.first(where: { $0.id == filterId }),
              rating.insert("search|" + filterId).inserted else { return }
        // The ⚡ quick filter is a search: only what really matters is marked.
        if ImportanceRater.isTemporary(filterId) {
            aiSearch(filter: filter, snapshot: current, root: root, db: db)
            return
        }
        let files = current.view("modules")?.nodes.filter { $0.kind == "file" }.compactMap(\.path) ?? []
        let sections = ArchitectureStore.bookSections(in: current)
        let names = Dictionary((current.view("docs")?.nodes ?? []).map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        host.setStatus("Finding “\(filter.criterion)”…")
        let cache = host.answerCache(root)
        let context = "System: \(current.systemName ?? root.lastPathComponent)" + (current.systemPurpose.map { " — " + $0 } ?? "")
        tasks.store(Task { [self] in
            defer { finishSearch(filterId, statusPrefixes: ["Finding", "Checking"]) }
            do {
                let terms = try await FilterSearch.terms(for: filter, cache: cache, project: host.project)
                let matches = await Task.detached(priority: .userInitiated) {
                    Self.keywordMatches(files: files, sections: sections, names: names, root: root, terms: terms)
                }.value
                // Provisional levels for everything, right away.
                guard var next = host.snapshot else { return }
                next.ratings[filterId] = Self.provisionalRatings(matches)
                host.commit(next, db: db)
                try await confirmCandidates(matches.byFile, of: KeywordSearch(filter: filter, terms: terms, root: root, context: context), db: db)
            } catch is CancellationError {
                // Cancelled by `reset`, a deleted filter or a newer run: nothing of this run is written.
            } catch {
                host.setError("\(filter.name) filter failed: \(error.localizedDescription)")
            }
        }, for: "search:" + filterId)
    }

    /// Frees the filter for the next search and clears the status this search may have left.
    func finishSearch(_ filterId: String, statusPrefixes: [String]) {
        guard !Task.isCancelled else { return }
        rating.remove("search|" + filterId)
        if let status = host.status, statusPrefixes.contains(where: { status.hasPrefix($0) }) { host.setStatus(nil) }
    }

    nonisolated private static func keywordMatches(files: [String], sections: [ArchitectureStore.BookSection],
                                                   names: [String: String], root: URL, terms: [String]) -> KeywordMatches {
        let byFile = FilterSearch.scoreFiles(files, root: root, terms: terms)
        var bySection: [String: FilterSearch.Match] = [:]
        var texts: [String: String] = [:]
        for section in sections {
            let text = texts[section.path] ?? ((try? String(contentsOf: root.appendingPathComponent(section.path), encoding: .utf8)) ?? "")
            texts[section.path] = text
            bySection[section.id] = FilterSearch.score(name: names[section.id] ?? "",
                text: ImportanceRater.sectionText(text, fromLine: section.line, toLine: section.end, limit: 6000), terms: terms)
        }
        return KeywordMatches(byFile: byFile, bySection: bySection)
    }

    private static func provisionalRatings(_ matches: KeywordMatches) -> [String: ImportanceRater.Rating] {
        var table: [String: ImportanceRater.Rating] = [:]
        func reason(_ match: FilterSearch.Match?) -> String {
            guard let hits = match?.hits, !hits.isEmpty else { return "No mention found" }
            return "Mentions " + hits.prefix(4).joined(separator: ", ")
        }
        for (path, level) in FilterSearch.levels(matches.byFile.mapValues(\.score)) {
            table["p:" + path] = .init(level: level, reason: reason(matches.byFile[path]), provisional: true)
        }
        for (id, level) in FilterSearch.levels(matches.bySection.mapValues(\.score)) {
            table[id] = .init(level: level, reason: reason(matches.bySection[id]), provisional: true)
        }
        return table
    }

    /// The AI confirms the strongest candidates (evidence: the lines around the hit).
    private func confirmCandidates(_ matches: [String: FilterSearch.Match], of search: KeywordSearch,
                                   db: SemanticDatabase?) async throws {
        let filter = search.filter, filterId = filter.id, root = search.root, terms = search.terms
        let top = matches.filter { $0.value.score > 0 }.sorted { ($0.value.score, $1.key) > ($1.value.score, $0.key) }.prefix(40)
        guard !top.isEmpty else { return }
        host.setStatus("Checking \(top.count) candidates…")
        let items = await Task.detached { () -> [ImportanceRater.Item] in
            top.map { path, match in
                let text = (try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)) ?? ""
                return ImportanceRater.Item(key: "p:" + path, label: (path as NSString).lastPathComponent,
                                            detail: "File \(path)\nMentions: \(match.hits.prefix(6).joined(separator: ", "))\n"
                                                + FilterSearch.excerpt(of: text, terms: terms))
            }
        }.value
        let request = ImportanceRater.request(.init(context: search.context, items: items), subject: .code, filter: filter,
                                              language: ArchitectureStore.reasonLanguage, project: host.project)
        let keys = Set(items.map(\.key))
        let (ratings, result) = try await ImportanceRater.operation(keys: keys, filter: filter).execute(request, onActivity: { [weak self] activity in
            guard case .answerDelta(let text) = activity else { return }
            Task { @MainActor in self?.receiveRatings(text, filter: filter, keys: keys) }
        })
        result.record(in: db)
        liveRatings[filterId] = nil
        guard var confirmed = host.snapshot else { return }
        for (k, value) in ratings {
            confirmed.ratings[filterId, default: [:]][k] = value
        }
        host.commit(confirmed, db: db)
    }
}
