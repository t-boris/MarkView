import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Sequence traces

extension ArchitectureStore {
    /// One question to trace: what it is about, what to ask and the files to start from.
    private struct TraceSubject {
        let name: String
        let question: String
        let paths: [String]
    }

    /// Trace the answer to the person's question with the project's existing read-only assistant. A failed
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
                keepTrace(CodeSequence(scope: scope, diagram: diagram, modules: modules), root: root, db: db)
            } catch is CancellationError {
                // Previously saved traces stay available.
            } catch {
                self.error = "Could not trace the sequence: \(error.localizedDescription)"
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

    /// Replaces the trace of the same scope and question; the newest traces are kept, a new one last.
    private func keepTrace(_ trace: CodeSequence, root: URL, db: SemanticDatabase?) {
        guard rootPath == root.standardizedFileURL.path, var next = snapshot else { return }
        var sequences = next.codeSequences ?? []
        sequences.removeAll { $0.scope == trace.scope && $0.diagram.question == trace.diagram.question }
        sequences.append(trace)
        next.codeSequences = Array(sequences.suffix(Self.maxSequences))
        commit(next, db: db)
    }

    /// Traces kept per project.
    private static let maxSequences = 30

    private static func tracePrompt(_ subject: TraceSubject, root: URL) -> String {
        DiagramAI.prompt(kind: .sequence, instruction: """
        Trace this in source code: \(subject.question)
        Start in this scope: \(subject.name).
        Candidate source files (follow calls outside this set when needed):
        \(subject.paths.prefix(150).joined(separator: "\n"))
        Use 2-12 participants and at most 24 messages. Return edges in execution order,
        labelled "1. ...", "2. ...", etc. Repeated calls between participants are allowed.
        Every internal participant's source and every message's evidence MUST be a real
        project-relative source file with a valid :line suffix. Read the actual code;
        do not derive execution order from imports. Describe one possible static path,
        not an observed runtime trace. State conditions, uncertainty and omitted branches
        in takeaway/omitted. Never invent an interaction to complete the sequence.
        """, sources: [], root: root)
    }

    /// The trace itself: the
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
            DiagramAI.Order(prompt: prompt, root: root, operation: .codeSequence),
            agent: DiagramAI.Agent(project: project, model: model, subagents: false), observers: observers)
        try await Task.detached(priority: .utility) { try CodeArchitecture.validateSequence(diagram, root: root) }.value
        Self.cache(diagram, at: answerFile)
        return diagram
    }
}
