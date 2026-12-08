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

    @discardableResult
    func run(_ operation: Operation, target: ProcessTarget, language: String,
             root: URL, db: SemanticDatabase?) -> Task<Void, Never>? {
        guard let host, !host.isBusy, host.snapshot != nil else { return nil }
        let run = host.beginRun()
        generation += 1
        let ticket = generation
        state.tracing = true
        host.setStatus(operation.status)
        let task = Task<Void, Never> { [weak self, weak host] in
            guard let self, let host else { return }
            defer {
                if self.generation == ticket { self.state.tracing = false; self.revision += 1 }
                host.endRun(run)
            }
            do {
                try self.check(ticket, root: root, host: host)
                if case .translate(let id) = operation {
                    try await self.translate(id, language: language, target: target, root: root, db: db, ticket: ticket, host: host)
                    return
                }
                let domain = try await ProcessDomain.resolve(target, host: host)
                try self.check(ticket, root: root, host: host)
                switch operation {
                case .discover:
                    self.state.checkedCatalog = nil
                    if host.snapshot?.processCatalogs?.contains(where: {
                        $0.scope == target.key && $0.language == language && $0.signature == domain.signature
                    }) == true {
                        self.state.checkedCatalog = target.key + "|" + language
                        self.state.checkedScan = host.snapshot?.scannedAt
                        return
                    }
                    let flows = try await domain.discover(language: language, root: root, db: db, host: host)
                    try self.check(ticket, root: root, host: host)
                    guard var next = host.snapshot else { return }
                    var catalogs = next.processCatalogs ?? []
                    catalogs.removeAll { $0.scope == target.key && $0.language == language }
                    catalogs.append(ProcessCatalog(scope: target.key, language: language, signature: domain.signature, scannedAt: next.scannedAt, flows: flows))
                    next.processCatalogs = Array(catalogs.suffix(80))
                    host.commit(next, db: db)
                case .trace(let question):
                    if let saved = host.snapshot?.processGraphs?.last(where: {
                        $0.scope == target.key && $0.language == language && $0.scopeSignature == domain.signature && $0.graph.question == question
                    }) { self.select(saved.id); return }
                    let (graph, inspection) = try await self.generate(question: question, domain: domain, language: language,
                                                                     root: root, db: db, host: host)
                    try self.check(ticket, root: root, host: host)
                    var scenario = ProcessScenario(graph: graph, signatures: inspection.signatures, sourceHashes: inspection.hashes)
                    scenario.scope = target.key
                    scenario.scopeSignature = domain.signature
                    scenario.language = language
                    scenario.originalID = scenario.id
                    self.save(scenario, host: host, db: db)
                case .translate: break
                }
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

    private func check(_ ticket: Int, root: URL, host: ArchitectureHost) throws {
        try Task.checkCancellation()
        guard generation == ticket, host.rootPath == root.standardizedFileURL.path else { throw CancellationError() }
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

    private func translate(_ id: String, language: String, target: ProcessTarget, root: URL,
                           db: SemanticDatabase?, ticket: Int, host: ArchitectureHost) async throws {
        guard language != ActionOutputLanguage.documentLanguage,
              var saved = host.snapshot?.processGraphs?.first(where: { $0.id == id && ($0.scope ?? "") == target.key }) else { return }
        let original = saved.originalID ?? saved.id
        if let existing = host.snapshot?.processGraphs?.first(where: { ($0.originalID ?? $0.id) == original && $0.language == language }) {
            select(existing.id)
            return
        }
        saved.graph = try await ProcessTranslation.translate(saved.graph, language: language, root: root, db: db, host: host)
        try check(ticket, root: root, host: host)
        saved.id = UUID().uuidString
        saved.originalID = original
        saved.createdAt = Date()
        saved.language = language
        save(saved, host: host, db: db)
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
        sourceGeneration += 1
        let ticket = sourceGeneration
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
        let task = Task<Void, Never> { [weak self, weak host] in
            guard let self, let host else { return }
            defer {
                if self.sourceGeneration == ticket { self.state.loading = nil; self.revision += 1 }
            }
            do {
                try Task.checkCancellation()
                guard self.sourceGeneration == ticket, host.rootPath == root.standardizedFileURL.path else { return }
                let snippet = try await ProcessGraphSource.offMain {
                    try ProcessGraphSource.snippet(key: key, source: source, root: root,
                                                   allowedPaths: paths, expectedHash: expected)
                }
                try Task.checkCancellation()
                guard self.sourceGeneration == ticket, host.rootPath == root.standardizedFileURL.path else { return }
                self.state.snippets[key] = snippet
            } catch is CancellationError {
                return
            } catch {
                guard self.sourceGeneration == ticket, host.rootPath == root.standardizedFileURL.path else { return }
                self.state.snippets[key] = nil
                self.state.errors[key] = error.localizedDescription
            }
        }
        tasks.store(task, for: "source")
        return task
    }

    @discardableResult
    func refreshQALinks(root: URL) -> Task<Void, Never> {
        qaGeneration += 1
        let ticket = qaGeneration
        let task = Task<Void, Never> { [weak self] in
            guard let self else { return }
            do {
                let (links, scenarios) = try await ProcessGraphSource.offMain {
                    (WorkflowQALinkStore.links(root: root), WorkflowQALinkStore.loadScenarios(root: root))
                }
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

    @discardableResult
    func setStepQALink(workflowID: String, stepID: String, scenarioID: String, root: URL) -> Task<Void, Never> {
        qaGeneration += 1
        let ticket = qaGeneration
        let task = Task<Void, Never> { [weak self] in
            guard let self else { return }
            do {
                let (updated, scenarios) = try await ProcessGraphSource.offMain {
                    let updated = try WorkflowQALinkStore.setLink(
                        workflowID: workflowID,
                        stepID: stepID,
                        scenarioID: scenarioID,
                        root: root
                    )
                    return (updated, WorkflowQALinkStore.loadScenarios(root: root))
                }
                guard !Task.isCancelled, self.qaGeneration == ticket else { return }
                self.state.qaLinks = updated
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

    @discardableResult
    func removeStepQALink(workflowID: String, stepID: String, root: URL) -> Task<Void, Never> {
        qaGeneration += 1
        let ticket = qaGeneration
        let task = Task<Void, Never> { [weak self] in
            guard let self else { return }
            do {
                let (updated, scenarios) = try await ProcessGraphSource.offMain {
                    let updated = try WorkflowQALinkStore.removeLink(
                        workflowID: workflowID,
                        stepID: stepID,
                        root: root
                    )
                    return (updated, WorkflowQALinkStore.loadScenarios(root: root))
                }
                guard !Task.isCancelled, self.qaGeneration == ticket else { return }
                self.state.qaLinks = updated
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

    private func generate(question: String, domain: ProcessDomain, language: String, root: URL, db: SemanticDatabase?,
                          host: ArchitectureHost) async throws -> (ProcessGraph, ProcessGraphSource.Inspection) {
        let paths = domain.paths
        let base = ProcessGraphPrompt.prompt(question: question, inventory: domain.fileInventory, language: ProcessDomain.languageLine(language))
            + "\n" + domain.instructions
        var prompt = base
        for attempt in 0...1 {
            var request = CLICompletion.Request(project: host.project ?? root, prompt: prompt,
                systemPrompt: "Read the source without modifying it. Return only the requested process graph JSON.",
                jsonSchema: ProcessGraphPrompt.schema, readableFolder: root)
            request.label = "process-graph"
            request.subagents = false
            request.timeout = 900
            let object = try await host.assistantCall(request, root: root, db: db, call: 0, fresh: true)
            try Task.checkCancellation()
            do {
                let data = try JSONSerialization.data(withJSONObject: object)
                var graph = try JSONDecoder().decode(ProcessGraph.self, from: data)
                graph.question = question
                let candidate = graph
                let inspection = try await ProcessGraphSource.offMain {
                    guard candidate.nodes.flatMap(\.sources).contains(where: domain.containsEntry) else {
                        throw ProcessGraphSource.Failure(message: "The process has no source evidence inside this block.")
                    }
                    return try ProcessGraphSource.inspect(candidate, root: root, allowedPaths: paths)
                }
                return (graph, inspection)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                guard attempt == 0 else { throw error }
                let previous = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
                prompt = base + "\nRepair the previous answer. Keep supported node ids and relations.\n"
                    + error.localizedDescription + "\nPrevious JSON:\n" + String(String(decoding: previous, as: UTF8.self).prefix(120_000))
            }
        }
        throw ProcessGraphSource.Failure(message: "No usable process graph was returned.")
    }

    private static func sourcePaths(_ modules: ArchView) -> Set<String> {
        Set(modules.nodes.filter { $0.kind == "file" && $0.language != "markdown" }.compactMap(\.path))
    }
}
