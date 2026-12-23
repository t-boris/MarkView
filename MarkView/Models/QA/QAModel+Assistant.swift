import Foundation

/// The work the assistant does for the QA tab: discussing a new scenario, summarizing one and generating one.
extension QAModel {
    // MARK: Scenario discussion and readable summary

    func discuss(_ request: QAGenerationRequest) async throws -> QADiscovery.Round {
        guard let root else { throw QADiscovery.Failure.invalidAnswer }
        let assistant = selectedAssistant
        var request = request
        let files = request.attachments
        let staged = try await Task.detached { try QAAttachments.stage(files, root: root, id: QAStore.newRunID(at: Date())) }.value
        defer { QAAttachments.discard(staged) }
        request.attachmentPaths = staged.paths
        let response = try await AIOperation<CLICompletion.Request, CLICompletion.Result>.ask(CLICompletion.Request(project: root, prompt: QADiscovery.prompt(request), systemPrompt: QADiscovery.system,
            jsonSchema: QADiscovery.schema, readableFolder: root).with {
                $0.timeout = nil
                $0.assistantOverride = assistant
                $0.images = staged.images
                $0.label = "qa-discuss"
            }, name: "qa-discuss")
        try Task.checkCancellation()
        guard self.root == root else { throw CancellationError() }
        return try QADiscovery.parse(response.structured)
    }

    func refreshSummary(force: Bool = false) {
        guard let scenario = current, let root, force || QASummary.current(scenario) == nil else { return }
        summaryTask?.cancel()
        let token = UUID()
        summaryToken = token
        let source = QASummary.source(scenario), assistant = selectedAssistant
        summaryBusy = true
        summaryError = nil
        summaryTask = Task { [weak self] in
            defer { if self?.summaryToken == token { self?.summaryBusy = false } }
            do {
                let response = try await AIOperation<CLICompletion.Request, CLICompletion.Result>.ask(CLICompletion.Request(project: root, prompt: QASummary.prompt(scenario),
                    systemPrompt: "You write accurate, concise QA scenario summaries.", jsonSchema: QASummary.schema).with {
                        $0.timeout = 120
                        $0.assistantOverride = assistant
                        $0.label = "qa-summary"
                    }, name: "qa-summary")
                try Task.checkCancellation()
                let text = try QASummary.parse(response.structured)
                guard let self, self.summaryToken == token, self.root == root, let current = self.current,
                      current.id == scenario.id, QASummary.source(current) == source else { return }
                self.edit { $0.summary = text; $0.summarySource = source }
            } catch is CancellationError { }
            catch { if self?.summaryToken == token { self?.summaryError = error.localizedDescription } }
        }
    }

    // MARK: Generation

    func generate(_ request: QAGenerationRequest) {
        guard let root, !isGenerating else { return }
        var request = request
        request.existingIDs = existingIDs
        let assistant = selectedAssistant
        generationAssistant = AIAssistantPreferences.summary(tool: assistant.tool, model: assistant.model ?? "")
        notice = nil
        generationStarted = Date()
        phase = .generating(attempt: 1, activity: request.attachments.isEmpty ? "Starting the assistant" : "Preparing the attached files")
        let inputsID = QAStore.newRunID(at: request.now)
        let progress = generationProgress()
        generation = Task { [weak self] in
            var staged = QAAttachments.Staged()
            defer { QAAttachments.discard(staged) }
            do {
                if !request.attachments.isEmpty {
                    staged = try await Self.stagedOffMain(request.attachments, root: root, id: inputsID)
                    request.attachmentPaths = staged.paths
                }
                let prepare = Self.generationRequest(root: root, appKind: request.appKind, assistant: assistant, images: staged.images)
                let outcome = try await QAGenerator.generate(request, prepare: prepare, progress: progress)
                try Task.checkCancellation()
                guard self?.root == root else { return }
                self?.finishGeneration(outcome)
            } catch is CancellationError {
                self?.phase = .idle
                self?.notice = "Generation was stopped."
            } catch {
                self?.phase = .failed(error.localizedDescription)
            }
        }
    }

    /// Copying files is disk work: not on the main thread.
    private nonisolated static func stagedOffMain(_ files: [URL], root: URL, id: String) async throws -> QAAttachments.Staged {
        try await Task.detached { try QAAttachments.stage(files, root: root, id: id) }.value
    }

    /// Shows each try and what the assistant is doing while this model is still there.
    private func generationProgress() -> QAGenerator.Progress {
        QAGenerator.Progress(
            onAttempt: { [weak self] attempt in Task { @MainActor in self?.setAttempt(attempt) } },
            onActivity: { [weak self] activity in Task { @MainActor in self?.setActivity(activity) } })
    }

    /// The assistant request of one generation prompt.
    private nonisolated static func generationRequest(root: URL, appKind: QAAppKind, assistant: CLICompletion.Assistant,
                                                      images: [URL]) -> @Sendable (String) -> CLICompletion.Request {
        { prompt in
            CLICompletion.Request(project: root, prompt: prompt, systemPrompt: QAGeneration.systemPrompt(appKind),
                                  jsonSchema: QAGeneration.schema(for: appKind), readableFolder: root).with {
                $0.timeout = nil
                $0.assistantOverride = assistant
                $0.images = images
                $0.label = "qa-generate"
            }
        }
    }

    func cancelGeneration() { generation?.cancel() }

    func dismissFailure() { if case .failed = phase { phase = .idle } }

    private func setAttempt(_ attempt: Int) {
        guard case .generating = phase else { return }
        phase = .generating(attempt: attempt, activity: attempt > 1 ? "Correcting the scenario" : "Starting the assistant")
    }

    private func setActivity(_ activity: CLICompletion.Activity) {
        guard case .generating(let attempt, _) = phase, let text = Self.progressText(for: activity) else { return }
        phase = .generating(attempt: attempt, activity: text)
    }

    /// What the person is told the assistant is doing. Every kind of activity has words: Codex reads files by running shell commands, and an
    /// assistant whose commands were dropped here looked stuck on "Starting the assistant" for the whole run.
    nonisolated static func progressText(for activity: CLICompletion.Activity) -> String? {
        switch activity {
        case .read(let path): return "Reading " + (path as NSString).lastPathComponent
        case .search(let pattern): return "Searching for " + shortened(pattern)
        case .run(let command): return commandText(command)
        case .webSearch(let query): return "Searching the web for " + shortened(query)
        case .webFetch(let url): return "Reading " + (URL(string: url)?.host ?? shortened(url))
        case .thinking: return "Thinking it through"
        case .writing(let count): return "Writing the scenario (\(count) characters)"
        case .answerDelta: return nil
        }
    }

    private nonisolated static func commandText(_ command: String) -> String {
        command.isEmpty ? "Working in the project" : "Running " + shortened(command)
    }

    /// The first line of `text`, cut for a one-line status.
    private nonisolated static func shortened(_ text: String, _ limit: Int = 70) -> String {
        let line = text.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? text
        return line.count > limit ? String(line.prefix(limit)) + "…" : line
    }

    private func finishGeneration(_ outcome: QAGenerator.Outcome) {
        phase = .idle
        add(outcome.scenario)
        if outcome.remaining.isEmpty {
            notice = "Scenario written in \(outcome.attempts) \(outcome.attempts == 1 ? "try" : "tries")."
        } else {
            notice = "\(outcome.remaining.count) \(outcome.remaining.count == 1 ? "problem is" : "problems are") left after \(outcome.attempts) tries; fix them in the editor."
        }
    }
}
