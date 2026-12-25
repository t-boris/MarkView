import Foundation
#if canImport(MarkViewCore)
#endif

// MARK: - Code analysis

extension ArchitectureStore {
    /// Read the code itself to infer responsibilities, rather than treating the
    /// document/commit clusters as architectural layers.
    func analyzeCode(root: URL, db: SemanticDatabase?) {
        guard !busy, Self.codeFiles(in: snapshot) != nil else { return }
        let token = beginRun()
        tasks.store(Task {
            defer { endRun(token) }
            _ = await performCodeAnalysis(root: root, db: db)
        }, for: "analysis")
    }

    /// Source files of the Modules view, for the code analysis; nil without a scan or code.
    static func codeFiles(in snapshot: ArchitectureSnapshot?) -> (modules: ArchView, files: [String])? {
        guard let modules = snapshot?.view("modules") else { return nil }
        let files = modules.nodes.filter { $0.kind == "file" && $0.language != "markdown" }.compactMap(\.path).sorted()
        return files.isEmpty ? nil : (modules, files)
    }

    /// The Modules signature of the source state the code analysis and traces were made from.
    static func sourceSignature(of modules: ArchView) -> String? {
        modules.nodes.first { $0.id == "m:" }?.signature
    }

    enum CodeAnalysisOutcome: Equatable {
        /// The model was committed; `fromCache` when no CLI call was needed.
        case analyzed(fromCache: Bool)
        case failed
        case cancelled
    }

    /// The code analysis itself, shared by the manual action and the automatic pipeline.
    /// Runs inside the caller's run (flag, progress and task are the caller's).
    func performCodeAnalysis(root: URL, db: SemanticDatabase?) async -> CodeAnalysisOutcome {
        guard let code = Self.codeFiles(in: snapshot) else { return .failed }
        let (modules, files) = code
        if !advanceStage("code", title: "Reading the code architecture", usesAssistant: true, detail: "Preparing source evidence") {
            beginStep(1, "Reading the code architecture", started: Date(), steps: 1)
            progress?.current = "Preparing source evidence"
            progress?.stages = [.init(id: "code", title: "Code architecture", status: .active)]
        }
        setProgressScope("\(files.count) files")
        do {
            let (model, fromCache) = try await codeModel(of: modules, files: files, root: root, db: db)
            try Task.checkCancellation()
            guard await commitCodeModel(model, modules: modules, root: root, db: db) else { return .cancelled }
            return .analyzed(fromCache: fromCache)
        } catch is CancellationError {
            // Keep the previous architecture when stopped.
            return .cancelled
        } catch {
            // A CLI run ended by the cancellation may report its own error: not the user's concern.
            guard !Task.isCancelled else { return .cancelled }
            self.error = "Could not analyze the code: \(error.localizedDescription)"
            return .failed
        }
    }

    /// The request of the code analysis for a prompt (the first one, or a repair).
    private func codeRequestBuilder(root: URL) -> (String) -> CLICompletion.Request {
        let project = project
        let tool = AIAssistantPreferences.backend(project: project)
        let xrayModel = AIAssistantPreferences.xrayModel(for: tool, project: project)
        let systemPrompt = "You explain architecture grounded in source code. Read files, do not modify them. Return only the schema JSON.\n" + Self.graphLanguageLine
        return { attempt in
            var request = CLICompletion.Request(project: project, prompt: attempt, systemPrompt: systemPrompt,
                                                jsonSchema: CodeArchitecture.schema, readableFolder: root)
            request.timeout = 900; request.effort = "medium"; request.label = "code-architecture"
            request.model = xrayModel
            // One model of the whole code: subagents would read the same code again (BUG-135).
            request.subagents = false
            return request
        }
    }

    /// The model of this source: the cached answer to the same prompt when it still validates, else a new one.
    private func codeModel(of modules: ArchView, files: [String], root: URL,
                           db: SemanticDatabase?) async throws -> (model: CodeArchitectureModel, fromCache: Bool) {
        let evidence = await Task.detached(priority: .userInitiated) { CodeArchitecture.sourceEvidence(root: root, modules: modules) }.value
        try Task.checkCancellation()
        progress?.current = "Checking cached code analysis"
        let prompt = CodeArchitecture.prompt(root: root, files: files, evidence: evidence)
        let request = codeRequestBuilder(root: root)
        // The same prompt over the same source was answered before: no CLI call.
        let cacheRequest = request(prompt)
        try cacheRequest.validateSchema()
        let answerFile = Self.answerFile(for: cacheRequest, context: Self.sourceSignature(of: modules) ?? "", in: answerCache(root))
        if let cached = await Self.cachedValue(CodeArchitectureModel.self, at: answerFile),
           (try? await Task.detached { try CodeArchitecture.validateModel(cached, modules: modules, root: root) }.value) != nil {
            return (cached, true)
        }
        try Task.checkCancellation()
        progress?.current = "Analyzing code architecture"
        let parsed = try await askForCodeModel(prompt: prompt, request: request, modules: modules, root: root, db: db)
        Self.cache(parsed, at: answerFile)
        return (parsed, false)
    }

    private func askForCodeModel(prompt: String, request: @escaping (String) -> CLICompletion.Request,
                                 modules: ArchView, root: URL, db: SemanticDatabase?) async throws -> CodeArchitectureModel {
        // Each answer is fixed locally before it is judged (`CodeArchitecture.repairLocally`), so the assistant is asked a
        // second time only for what that cannot fix, and is shown the fixed answer (BUG-135).
        var lastFixed: CodeArchitectureModel?
        let operation = AIOperation<String, CodeArchitectureModel>(
            name: "code-architecture",
            maxRepairAttempts: 1,
            buildRequest: request,
            parse: { _, result, _ in
                let answer = try CodeArchitecture.decode(result)
                let fixed = await Task.detached { CodeArchitecture.repairLocally(answer, modules: modules, root: root) }.value
                lastFixed = fixed
                return fixed
            },
            onResult: { result in await MainActor.run { result.record(in: db) } })
            .validating { _, parsed, _ in
                try await Task.detached { try CodeArchitecture.validateModel(parsed, modules: modules, root: root) }.value
            }
            .repairing { [weak self] context in
                self?.progress?.current = "Refining component ownership and source evidence"
                let shown = lastFixed.flatMap(CodeArchitecture.answerText) ?? context.previousAnswer
                return request(CodeArchitecture.repairPrompt(base: prompt, answer: shown, error: context.error))
            }
        let (parsed, _) = try await operation.execute(prompt, onActivity: activityHandler(root: root))
        return parsed
    }

    /// Commit the model with its coverage; false when the run was cancelled or the store moved to another root.
    private func commitCodeModel(_ answered: CodeArchitectureModel, modules: ArchView, root: URL,
                                 db: SemanticDatabase?) async -> Bool {
        guard rootPath == root.standardizedFileURL.path, var next = snapshot else { return false }
        // Scenarios are filtered, not repaired: a dropped one becomes a coverage reason.
        var model = CodeArchitecture.withAcceptedScenarios(answered, modules: modules)
        model.signature = Self.sourceSignature(of: modules)
        model.projectionVersion = 1
        model.analyzedAt = Date()
        next.codeModel = model
        next.codeCoverage = await codeCoverage(modules: modules, model: model, skipped: next.codeCoverage?.skipped ?? [],
                                               inventory: next, index: sourceIndex)
        guard !Task.isCancelled, rootPath == root.standardizedFileURL.path else { return false }
        commit(next, db: db)
        return true
    }
}
