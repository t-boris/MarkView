import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Scenario traces

extension ArchitectureStore {
    /// One scenario to trace: what it is about, what to ask and the files to start from.
    private struct TraceSubject {
        let name: String
        let question: String
        let paths: [String]
    }

    /// Trace one scenario with the project's existing read-only assistant. A failed
    /// or cancelled attempt keeps the last successful diagram for this scope.
    func traceCode(scope: String, question: String, root: URL, db: SemanticDatabase?) {
        guard !busy, let current = snapshot else { return }
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, question.count <= 4000 else { return }
        let view = CodeArchitecture.view(withContents(current), index: sourceIndex)
        guard let selected = view.nodes.first(where: { $0.id == scope }) else { return }
        let paths = Self.sourcePaths(under: selected, in: view)
        guard !paths.isEmpty, let modules = current.view("modules") else { return }
        let subject = TraceSubject(name: selected.name, question: question, paths: paths)
        let token = beginRun()
        let started = Date()
        beginStep(1, "Tracing " + selected.name, started: started, steps: 1)
        setProgressScope(question)
        tasks.store(Task {
            defer { endRun(token) }
            do {
                let diagram = try await traceSequence(subject, modules: modules, root: root, db: db)
                try Task.checkCancellation()
                keepManualTrace(CodeSequence(scope: scope, diagram: diagram, modules: modules, auto: false), root: root, db: db)
            } catch is CancellationError {
                // Previously saved traces stay available.
            } catch {
                self.error = "Could not trace the scenario: \(error.localizedDescription)"
            }
        }, for: "analysis")
    }

    /// The source files of the selected node and everything below it.
    private static func sourcePaths(under selected: ArchNode, in view: ArchView) -> [String] {
        if let path = selected.path, selected.kind == "entity" || selected.kind == "moduleRef" { return [path] }
        let byID = Dictionary(view.nodes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return view.nodes.filter { node in
            guard node.kind == "file" else { return false }
            var cursor: String? = node.id
            var seen = Set<String>()
            while let id = cursor, seen.insert(id).inserted {
                if id == selected.id { return true }
                cursor = byID[id]?.parent
            }
            return node.path == selected.path && selected.path != nil
        }.compactMap(\.path).sorted()
    }

    /// Replaces the manual trace of the same scope and question.
    private func keepManualTrace(_ trace: CodeSequence, root: URL, db: SemanticDatabase?) {
        guard rootPath == root.standardizedFileURL.path, var next = snapshot else { return }
        var sequences = next.codeSequences ?? []
        sequences.removeAll { !$0.auto && $0.scope == trace.scope && $0.diagram.question == trace.diagram.question }
        sequences.append(trace)
        next.codeSequences = Self.boundedSequences(sequences)
        commit(next, db: db)
    }

    /// Manual traces kept per project; automatic ones are bounded by `CodeArchitecture.maxScenarios`.
    private static let maxManualSequences = 30

    /// Automatic sequences first, then the last `maxManualSequences` manual traces, so
    /// a new manual trace is always the last entry.
    private static func boundedSequences(_ sequences: [CodeSequence]) -> [CodeSequence] {
        sequences.filter(\.auto) + sequences.filter { !$0.auto }.suffix(maxManualSequences)
    }

    private static func tracePrompt(_ subject: TraceSubject, root: URL) -> String {
        DiagramAI.prompt(kind: .sequence, instruction: """
        Trace this scenario in source code: \(subject.question)
        Start in this scope: \(subject.name).
        Candidate source files (follow calls outside this set when needed):
        \(subject.paths.prefix(150).joined(separator: "\n"))
        Use 2-12 participants and at most 24 messages. Return edges in execution order,
        labelled "1. ...", "2. ...", etc. Repeated calls between participants are allowed.
        Every internal participant's source and every message's evidence MUST be a real
        project-relative source file with a valid :line suffix. Read the actual code;
        do not derive execution order from imports. Describe one possible static path,
        not an observed runtime trace. State conditions, uncertainty and omitted branches
        in takeaway/omitted. Never invent an interaction to complete a scenario.
        """, sources: [], root: root)
    }

    /// The trace itself, shared by the manual action and the automatic run: the
    /// cached diagram of this question, candidate files and source state (no CLI
    /// call), or a fresh one from `DiagramAI`. Validated against the project either way.
    private func traceSequence(_ subject: TraceSubject, modules: ArchView,
                               root: URL, db: SemanticDatabase?) async throws -> DiagramSpec {
        let prompt = Self.tracePrompt(subject, root: root)
        let tool = AIAssistantPreferences.backend(project: project)
        let model = AIAssistantPreferences.xrayModel(for: tool, project: project)
        // The request `DiagramAI.generate` sends, mirrored for the cache key.
        var mirror = CLICompletion.Request(project: project ?? root, prompt: prompt, systemPrompt: DiagramAI.system,
                                           jsonSchema: DiagramAI.schema, readableFolder: root)
        try mirror.validateSchema()
        mirror.model = model
        let signature = Self.sourceSignature(of: modules) ?? ""
        let answerFile = Self.answerFile(for: mirror, context: signature, in: answerCache(root))
        if let cached = await Self.cachedValue(DiagramSpec.self, at: answerFile),
           (try? await Task.detached(priority: .utility) { try CodeArchitecture.validateSequence(cached, root: root) }.value) != nil {
            return cached
        }
        let name = subject.name
        let observers = DiagramAI.Observers(onStage: { [weak self] stage in
            Task { @MainActor in
                guard let self, self.rootPath == root.standardizedFileURL.path else { return }
                self.progress?.current = "Tracing \(name): \(stage)"
            }
        }, record: { result in Task { @MainActor in result.record(in: db) } })
        let diagram = try await DiagramAI.generate(
            DiagramAI.Order(prompt: prompt, root: root, label: "code-sequence"),
            agent: DiagramAI.Agent(project: project, model: model, subagents: false), observers: observers)
        try await Task.detached(priority: .utility) { try CodeArchitecture.validateSequence(diagram, root: root) }.value
        Self.cache(diagram, at: answerFile)
        return diagram
    }

    /// The accepted scenarios and the source files they may start from; nil without any.
    static func autoScenarios(in snapshot: ArchitectureSnapshot?)
        -> (modules: ArchView, scenarios: [CodeArchitectureModel.Scenario], files: [String])? {
        guard let current = snapshot, let modules = current.view("modules"),
              let scenarios = current.codeModel?.scenarios, !scenarios.isEmpty else { return nil }
        let files = modules.nodes.filter { $0.kind == "file" && $0.language != "markdown" }.compactMap(\.path)
        return (modules, scenarios, files)
    }

    /// What tracing one automatic scenario gave: its sequence, or why it could not be traced.
    private enum TraceOutcome {
        case traced(CodeSequence)
        case failed(String)
    }

    /// Trace the scenarios the code analysis chose (`codeModel.scenarios`), `CLICompletion.sideBySide`
    /// at a time and kept in their order, through the same path as a manual trace, then replace the
    /// automatic sequences with the result; manual traces are kept (DEC-002). A cancelled run
    /// changes nothing. A run in which every scenario failed keeps the previous automatic
    /// sequences and, like a successful one, records the source signature it traced
    /// (`tracedSignature`) with the failures (`traceNotes`, repeated by the coverage
    /// report), so the traces are not retried at every open but after a source change
    /// or Refresh. Runs inside the caller's run (flag, progress and task are the caller's).
    func performAutoScenarios(root: URL, db: SemanticDatabase?) async {
        guard let auto = Self.autoScenarios(in: snapshot) else { return }
        let (modules, scenarios, files) = auto
        let title = "Tracing \(scenarios.count) scenario\(scenarios.count == 1 ? "" : "s")"
        if !advanceStage("scenarios", title: title, usesAssistant: true, detail: "Tracing execution paths") {
            let started = Date()
            // No scenario's trace depends on another's.
            beginStep(1, title, started: started, steps: 1)
            progress?.stages = [.init(id: "scenarios", title: "Scenarios", status: .active)]
        }
        setProgressScope(scenarios.map(\.title).joined(separator: ", "))
        progress?.total = scenarios.count
        progress?.unit = "scenarios"
        var finished = 0
        let outcomes = try? await SideBySide.map(scenarios, limit: CLICompletion.sideBySide, work: { @MainActor [weak self] scenario -> TraceOutcome in
            guard let self else { throw CancellationError() }
            return try await self.traceScenario(scenario, files: files, modules: modules, root: root, db: db)
        }, done: { [weak self] _, _ in
            finished += 1
            self?.progress?.done = finished
        })
        // A cancelled run changes nothing.
        guard let outcomes else { return }
        await recordAutoTraces(Array(zip(scenarios, outcomes)), modules: modules, root: root, db: db)
    }

    /// One automatic trace; only a cancellation is thrown, so a failed scenario does not stop the others.
    private func traceScenario(_ scenario: CodeArchitectureModel.Scenario, files: [String], modules: ArchView,
                               root: URL, db: SemanticDatabase?) async throws -> TraceOutcome {
        let paths = files.filter { $0 == scenario.scope || $0.hasPrefix(scenario.scope + "/") }.sorted()
        guard !paths.isEmpty else { return .failed("no source files under \(scenario.scope)") }
        do {
            let subject = TraceSubject(name: scenario.scope, question: scenario.question, paths: paths)
            let diagram = try await traceSequence(subject, modules: modules, root: root, db: db)
            // A file scope has a Code-view node of its own; a directory is traced at the root.
            let scope = paths == [scenario.scope] ? "code:f:" + scenario.scope : "code:"
            return .traced(CodeSequence(scope: scope, diagram: diagram, modules: modules, auto: true))
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private func recordAutoTraces(_ results: [(CodeArchitectureModel.Scenario, TraceOutcome)], modules: ArchView,
                                  root: URL, db: SemanticDatabase?) async {
        var traced: [CodeSequence] = []
        var failures: [(title: String, reason: String)] = []
        for (scenario, outcome) in results {
            switch outcome {
            case .traced(let sequence): traced.append(sequence)
            case .failed(let reason): failures.append((scenario.title, reason))
            }
        }
        guard !Task.isCancelled, rootPath == root.standardizedFileURL.path, var next = snapshot, var model = next.codeModel else { return }
        if !traced.isEmpty {
            next.codeSequences = CodeArchitecture.replacingAutoSequences(in: next.codeSequences ?? [], with: traced)
        }
        model.tracedSignature = Self.sourceSignature(of: modules)
        model.traceNotes = failures.isEmpty ? nil : failures.map { "Could not trace the scenario \"\($0.title)\": \($0.reason)" }
        next.codeModel = model
        next.codeCoverage = await codeCoverage(modules: modules, model: model, skipped: next.codeCoverage?.skipped ?? [],
                                               inventory: next, index: sourceIndex)
        guard !Task.isCancelled, rootPath == root.standardizedFileURL.path else { return }
        commit(next, db: db)
    }
}
