import Foundation
import MarkViewCore

@MainActor
final class ProcessGraphStore {
    struct State: Encodable {
        var tracing = false
        var checkedCatalog: String?
        var checkedScan: Date?
        var selectedScenario: String?
        var selectionRevision = 0
        var loading: String?
        var snippets: [String: ProcessSourceSnippet] = [:]
        var errors: [String: String] = [:]
        var levels: [String: ProcessGraph.Level] = [:]
        var qaLinks: [WorkflowQALink]?
        var qaScenarios: [QAScenarioSummary]?
        var qaLinkError: String?
    }

    private weak var host: ArchitectureHost?
    private let tasks = TaskBag()
    private var generation = 0
    private var sourceGeneration = 0
    private var qaGeneration = 0
    private var sourceOrder: [String] = []
    private var levelOrder: [String] = []
    @Published private(set) var revision = 0
    private(set) var state = State()

    init(host: ArchitectureHost) { self.host = host }

    func reset() {
        generation += 1
        sourceGeneration += 1
        qaGeneration += 1
        tasks.cancelAll()
        state = State()
        sourceOrder = []
        levelOrder = []
    }

    func cancel() { tasks.cancel(key: "trace") }

    enum Operation {
        case trace(String)
        case discover
        case translate(String)

        var status: String {
            switch self {
            case .trace: return "Tracing process from source"
            case .discover: return "Finding flows in the selected source"
            case .translate: return "Translating the process diagram and explanations"
            }
        }
    }

    @discardableResult
    func trace(question: String, target: ProcessTarget = .init(), language: String = "document", root: URL, db: SemanticDatabase?) -> Task<Void, Never>? {
        run(.trace(question), target: target, language: language, root: root, db: db)
    }

    /// What one run of an operation works with; `ticket` is stale once a newer run or a reset replaces it.
    private struct Run {
        let target: ProcessTarget
        let language: String
        let root: URL
        let db: SemanticDatabase?
        let host: ArchitectureHost
        let ticket: Int
    }

    @discardableResult
    func run(_ operation: Operation, target: ProcessTarget, language: String,
             root: URL, db: SemanticDatabase?) -> Task<Void, Never>? {
        guard let host, !host.isBusy, host.snapshot != nil else { return nil }
        let hostRun = host.beginRun()
        generation += 1
        let ticket = generation
        state.tracing = true
        host.setStatus(operation.status)
        let task = Task<Void, Never> { [weak self, weak host] in
            guard let self, let host else { return }
            defer {
                if self.generation == ticket { self.state.tracing = false; self.revision += 1 }
                host.endRun(hostRun)
            }
            do {
                try await self.perform(operation, in: Run(target: target, language: language, root: root,
                                                          db: db, host: host, ticket: ticket))
            } catch is CancellationError {
                return
            } catch {
                guard self.generation == ticket, host.rootPath == root.standardizedFileURL.path else { return }
                host.setError(error.localizedDescription)
            }
        }
        tasks.store(task, for: "trace")
        return task
    }

    private func perform(_ operation: Operation, in run: Run) async throws {
        try check(run)
        if case .translate(let id) = operation {
            try await translate(id, in: run)
            return
        }
        let domain = try await ProcessDomain.resolve(run.target, host: run.host)
        try check(run)
        switch operation {
        case .discover: try await discover(domain, in: run)
        case .trace(let question): try await traceGraph(question, domain: domain, in: run)
        case .translate: break
        }
    }

    private func discover(_ domain: ProcessDomain, in run: Run) async throws {
        state.checkedCatalog = nil
        let key = run.target.key, host = run.host
        if host.snapshot?.processCatalogs?.contains(where: {
            $0.scope == key && $0.language == run.language && $0.signature == domain.signature
        }) == true {
            state.checkedCatalog = key + "|" + run.language
            state.checkedScan = host.snapshot?.scannedAt
            return
        }
        let flows = try await domain.discover(language: run.language, root: run.root, db: run.db, host: host)
        try check(run)
        guard var next = host.snapshot else { return }
        var catalogs = next.processCatalogs ?? []
        catalogs.removeAll { $0.scope == key && $0.language == run.language }
        catalogs.append(ProcessCatalog(scope: key, language: run.language, signature: domain.signature,
                                       scannedAt: next.scannedAt, flows: flows))
        next.processCatalogs = Array(catalogs.suffix(80))
        host.commit(next, db: run.db)
    }

    private func traceGraph(_ question: String, domain: ProcessDomain, in run: Run) async throws {
        let key = run.target.key
        if let saved = run.host.snapshot?.processGraphs?.last(where: {
            $0.scope == key && $0.language == run.language && $0.scopeSignature == domain.signature && $0.graph.question == question
        }) { select(saved.id); return }
        let request = ProcessGraphGeneration(question: question, domain: domain, language: run.language,
                                             root: run.root, db: run.db, host: run.host)
        let (graph, inspection) = try await request.produce()
        try check(run)
        var scenario = ProcessScenario(graph: graph, signatures: inspection.signatures, sourceHashes: inspection.hashes)
        scenario.scope = key
        scenario.scopeSignature = domain.signature
        scenario.language = run.language
        scenario.originalID = scenario.id
        save(scenario, host: run.host, db: run.db)
    }

    private func check(_ run: Run) throws {
        try Task.checkCancellation()
        guard generation == run.ticket, run.host.rootPath == run.root.standardizedFileURL.path else { throw CancellationError() }
    }

    private func select(_ id: String) {
        state.selectedScenario = id
        state.selectionRevision += 1
        revision += 1
    }

    private func save(_ scenario: ProcessScenario, host: ArchitectureHost, db: SemanticDatabase?) {
        guard var next = host.snapshot else { return }
        var saved = next.processGraphs ?? []
        saved.removeAll {
            ($0.scope ?? "") == (scenario.scope ?? "") && $0.language == scenario.language
                && $0.graph.question == scenario.graph.question
        }
        saved.append(scenario)
        next.processGraphs = Array(saved.suffix(20))
        host.commit(next, db: db)
        select(scenario.id)
    }

    private func translate(_ id: String, in run: Run) async throws {
        let language = run.language, host = run.host
        guard language != ActionOutputLanguage.documentLanguage,
              var saved = host.snapshot?.processGraphs?.first(where: { $0.id == id && ($0.scope ?? "") == run.target.key }) else { return }
        let original = saved.originalID ?? saved.id
        if let existing = host.snapshot?.processGraphs?.first(where: { ($0.originalID ?? $0.id) == original && $0.language == language }) {
            select(existing.id)
            return
        }
        saved.graph = try await ProcessTranslation.translate(saved.graph, language: language, root: run.root, db: run.db, host: host)
        try check(run)
        saved.id = UUID().uuidString
        saved.originalID = original
        saved.createdAt = Date()
        saved.language = language
        save(saved, host: host, db: run.db)
    }

    func loadLevel(scenario id: String, parent: String?) {
        guard let host, let saved = host.snapshot?.processGraphs?.first(where: { $0.id == id }) else { return }
        if let parent, !saved.graph.nodes.contains(where: { $0.id == parent }) { return }
        let key = id + "|" + (parent ?? "")
        state.levels[key] = saved.graph.level(parent: parent)
        levelOrder.removeAll { $0 == key }
        levelOrder.append(key)
        while levelOrder.count > 24 { state.levels[levelOrder.removeFirst()] = nil }
        revision += 1
    }

    @discardableResult
    func loadSource(scenario id: String, node nodeID: String, index: Int, root: URL) -> Task<Void, Never>? {
        guard let host, let saved = host.snapshot?.processGraphs?.first(where: { $0.id == id }),
              let node = saved.graph.nodes.first(where: { $0.id == nodeID }), node.sources.indices.contains(index),
              let modules = host.snapshot?.view("modules") else { return nil }
        let key = id + "|" + nodeID + "|" + String(index)
        let source = node.sources[index]
        let paths = Self.sourcePaths(modules)
        let expected = saved.sourceHashes[source.path]
        let ticket = beginSourceLoad(key)
        let task = Task<Void, Never> { [weak self, weak host] in
            guard let self, let host else { return }
            let isCurrent = { self.isCurrentSourceLoad(ticket, root: root, host: host) }
            defer {
                if self.sourceGeneration == ticket { self.state.loading = nil; self.revision += 1 }
            }
            do {
                try Task.checkCancellation()
                guard isCurrent() else { return }
                let snippet = try await ProcessGraphSource.offMain {
                    try ProcessGraphSource.snippet(key: key, source: source, root: root,
                                                   allowedPaths: paths, expectedHash: expected)
                }
                try Task.checkCancellation()
                guard isCurrent() else { return }
                self.state.snippets[key] = snippet
            } catch is CancellationError {
                return
            } catch {
                guard isCurrent() else { return }
                self.state.snippets[key] = nil
                self.state.errors[key] = error.localizedDescription
            }
        }
        tasks.store(task, for: "source")
        return task
    }

    private func isCurrentSourceLoad(_ ticket: Int, root: URL, host: ArchitectureHost) -> Bool {
        sourceGeneration == ticket && host.rootPath == root.standardizedFileURL.path
    }

    /// Marks `key` as the excerpt being read and keeps only the latest excerpts.
    private func beginSourceLoad(_ key: String) -> Int {
        sourceGeneration += 1
        state.loading = key
        state.errors[key] = nil
        sourceOrder.removeAll { $0 == key }
        sourceOrder.append(key)
        while sourceOrder.count > 16 {
            let removed = sourceOrder.removeFirst()
            state.snippets[removed] = nil
            state.errors[removed] = nil
        }
        revision += 1
        return sourceGeneration
    }

    @discardableResult
    func refreshQALinks(root: URL) -> Task<Void, Never> {
        updateQALinks { (WorkflowQALinkStore.links(root: root), WorkflowQALinkStore.loadScenarios(root: root)) }
    }

    @discardableResult
    func setStepQALink(workflowID: String, stepID: String, scenarioID: String, root: URL) -> Task<Void, Never> {
        updateQALinks {
            let updated = try WorkflowQALinkStore.setLink(workflowID: workflowID, stepID: stepID,
                                                          scenarioID: scenarioID, root: root)
            return (updated, WorkflowQALinkStore.loadScenarios(root: root))
        }
    }

    @discardableResult
    func removeStepQALink(workflowID: String, stepID: String, root: URL) -> Task<Void, Never> {
        updateQALinks {
            let updated = try WorkflowQALinkStore.removeLink(workflowID: workflowID, stepID: stepID, root: root)
            return (updated, WorkflowQALinkStore.loadScenarios(root: root))
        }
    }

    /// Runs one QA link read or change off the main thread and shows its result, unless a newer one replaced it.
    private func updateQALinks(
        _ work: @escaping @Sendable () throws -> ([WorkflowQALink], [QAScenarioSummary])
    ) -> Task<Void, Never> {
        qaGeneration += 1
        let ticket = qaGeneration
        let task = Task<Void, Never> { [weak self] in
            guard let self else { return }
            do {
                let (links, scenarios) = try await ProcessGraphSource.offMain(work)
                guard !Task.isCancelled, self.qaGeneration == ticket else { return }
                self.state.qaLinks = links
                self.state.qaScenarios = scenarios
                self.state.qaLinkError = nil
                self.revision += 1
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, self.qaGeneration == ticket else { return }
                self.state.qaLinkError = error.localizedDescription
                self.revision += 1
            }
        }
        tasks.store(task, for: "qa-links")
        return task
    }

    private static func sourcePaths(_ modules: ArchView) -> Set<String> {
        Set(modules.nodes.filter { $0.kind == "file" && $0.language != "markdown" }.compactMap(\.path))
    }
}
