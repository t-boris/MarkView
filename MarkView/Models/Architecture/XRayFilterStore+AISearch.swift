import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The ⚡ quick search ("Search with AI"): the AI reads the project and names the places that matter.
extension XRayFilterStore {
    /// What one ⚡ search works on.
    private struct SearchRun {
        let filter: ImportanceRater.Filter
        /// The architecture as it was when the search started.
        let snapshot: ArchitectureSnapshot
        let root: URL
        let sections: [ArchitectureStore.BookSection]
        /// The code element the search is about, when it is not a free question.
        let symbol: XRaySearch.Symbol?
    }

    /// The ⚡ search: keyword candidates first (dashed red outlines, in seconds), then the AI
    /// reads the project and returns the places that matter; their files turn red and every
    /// other file stays uncoloured. Places stream in as the AI writes them.
    func aiSearch(filter: ImportanceRater.Filter, snapshot current: ArchitectureSnapshot, root: URL, db: SemanticDatabase?) {
        let filterId = filter.id
        // Code files and every chapter of the Book (text documents beyond Markdown included).
        let files = Array(Set((current.view("modules")?.nodes.filter { $0.kind == "file" }.compactMap(\.path) ?? [])
                             + (current.view("docs")?.nodes.filter { $0.kind == "doc" }.compactMap(\.path) ?? [])))
        let search = SearchRun(filter: filter, snapshot: current, root: root,
                               sections: ArchitectureStore.bookSections(in: current),
                               symbol: searchSymbols[filter.criterion])
        if let symbol = search.symbol {
            host.setStatus("Finding everything related to \(symbol.name)…")
        } else {
            host.setStatus("Searching “\(filter.criterion)”…")
        }
        let cache = host.answerCache(root)
        tasks.store(Task {
            defer { finishSearch(filterId, statusPrefixes: ["Search", "Finding", "AI"]) }
            do {
                // 1. Candidates in seconds: keyword hits, or where the element is defined and used.
                var (hints, table) = try await candidates(for: search, files: files, cache: cache)
                hints += ArchitectureStore.bookHints(for: filter.criterion, in: current)
                guard var next = host.snapshot else { return }
                next.ratings[filterId] = table
                host.commit(next, db: db)
                host.setStatus("AI is reading the project for “\(search.symbol?.name ?? filter.criterion)”…")
                // 2. The AI's places: their files (and document sections) are what matters.
                try await ask(search, hints: hints, db: db)
            } catch is CancellationError {
                // Cancelled by `reset`, a deleted filter or a newer search: nothing of this run is written.
            } catch {
                host.setError("Search failed: \(error.localizedDescription)")
            }
        }, for: "ai-search:" + filterId)
    }

    /// The files the AI should look at first, and their provisional marks.
    private func candidates(for search: SearchRun, files: [String], cache: URL) async throws
        -> (hints: [String], table: [String: ImportanceRater.Rating]) {
        let root = search.root
        var table: [String: ImportanceRater.Rating] = [:]
        if let symbol = search.symbol {
            let hints = await Task.detached(priority: .userInitiated) { XRaySearch.symbolHints(symbol, root: root) }.value
            table["p:" + symbol.path] = .init(level: "strong", reason: "Defines \(symbol.name)", provisional: true)
            return (hints, table)
        }
        let terms = try await FilterSearch.terms(for: search.filter, cache: cache, project: host.project)
        let found = await Task.detached(priority: .userInitiated) { FilterSearch.scoreFiles(files, root: root, terms: terms) }.value
        let levels = FilterSearch.levels(found.mapValues(\.score))
        for (path, level) in levels where level == "strong" {
            table["p:" + path] = .init(level: "strong", reason: "Mentions " + (found[path]?.hits.prefix(4).joined(separator: ", ") ?? ""), provisional: true)
        }
        let hints = found.filter { $0.value.score > 0 }
            .sorted { ($0.value.score, $1.key) > ($1.value.score, $0.key) }
            .prefix(30)
            .map { "- \($0.key) (mentions \($0.value.hits.prefix(4).joined(separator: ", ")))" }
        return (hints, table)
    }

    /// The logical components of `snapshot`, one "id — name: purpose" line each.
    static func componentLines(in snapshot: ArchitectureSnapshot?) -> [String] {
        (snapshot?.components ?? []).map { "\($0.id) — \($0.name): \($0.purpose)" }
    }

    static func deploymentNodes(in snapshot: ArchitectureSnapshot?) -> [ArchNode] {
        snapshot?.view("deployment")?.nodes.filter { $0.kind != "root" && $0.kind != "moduleRef" } ?? []
    }

    static func deploymentLines(_ nodes: [ArchNode]) -> [String] {
        nodes.map { "\($0.id.dropFirst(2)) — \($0.name): \($0.summary ?? $0.kind)" }
    }

    private func ask(_ search: SearchRun, hints: [String], db: SemanticDatabase?) async throws {
        let filterId = search.filter.id, root = search.root, sections = search.sections
        let inquiry = XRaySearch.Inquiry(query: search.filter.criterion, hints: hints, root: root,
                                         components: Self.componentLines(in: search.snapshot),
                                         deployment: Self.deploymentLines(Self.deploymentNodes(in: search.snapshot)),
                                         project: host.project)
        let request = XRaySearch.request(inquiry, symbol: search.symbol)
        let result = try await AIOperation<CLICompletion.Request, CLICompletion.Result>.ask(request, name: "xray-search", onActivity: { activity in
            Task { @MainActor in self.receiveSearch(activity, filterId: filterId, root: root, sections: sections) }
        })
        result.record(in: db)
        liveSearch[filterId] = nil
        let object = result.structured as? [String: Any]
        let places = await Task.detached {
            XRaySearch.places(from: (result.structured as? [String: Any])?["steps"], root: root)
        }.value
        guard var done = host.snapshot else { return }
        var final = Self.searchTable(places, sections: sections, confirmed: true)
        final.merge(Self.namedParts(object, in: search.snapshot)) { _, named in named }
        done.ratings[filterId] = final
        host.commit(done, db: db)
        keepAnswer(object, of: search)
        host.bump()
    }

    /// Logical components and deployment nodes the AI named (besides those containing its files).
    private static func namedParts(_ object: [String: Any]?, in snapshot: ArchitectureSnapshot) -> [String: ImportanceRater.Rating] {
        var table: [String: ImportanceRater.Rating] = [:]
        let knownComponents = Set(snapshot.components.map(\.id))
        for id in object?["components"] as? [String] ?? [] where knownComponents.contains(id) {
            table["c:" + id] = .init(level: "strong", reason: "Takes part (AI)", provisional: false)
        }
        let knownDeployment = Set((snapshot.view("deployment")?.nodes ?? []).map { String($0.id.dropFirst(2)) })
        for id in object?["deployment"] as? [String] ?? [] where knownDeployment.contains(id) {
            table["dep:" + id] = .init(level: "strong", reason: "Involved (AI)", provisional: false)
        }
        return table
    }

    private func keepAnswer(_ object: [String: Any]?, of search: SearchRun) {
        let filterId = search.filter.id
        if let summary = (object?["summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            searchSummaries[filterId] = summary
        }
        let steps = (object?["steps"] as? [[String: Any]] ?? []).map { step -> SearchAnswer.Step in
            let places = XRaySearch.places(from: [step], root: search.root)
            return SearchAnswer.Step(title: step["title"] as? String ?? "",
                                     places: places.map { .init(path: $0.path, start: $0.start, end: $0.end, title: $0.title, why: $0.why) })
        }
        searchAnswers[filterId] = SearchAnswer(question: search.filter.criterion,
                                               answer: (object?["answer"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                                               steps: steps)
    }
}
