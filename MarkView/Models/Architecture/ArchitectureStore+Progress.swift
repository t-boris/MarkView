import Foundation
#if canImport(MarkViewCore)
#endif

// MARK: - Progress of a run

extension ArchitectureStore {
    struct AnalysisProgress: Codable, Equatable {
        struct Stage: Codable, Equatable {
            enum Status: String, Codable, Equatable {
                case completed, active, pending, skipped
            }
            var id: String
            var title: String
            var status: Status
        }

        var step: Int
        var steps: Int
        var title: String
        /// What this step works on, e.g. "80 folders".
        var scope: String?
        var startedAt: Date
        var stepStartedAt: Date
        var filesRead = 0
        var searches = 0
        var answerChars = 0
        /// The assistant's or scanner's latest action ("Reading src/app.ts").
        var current: String?
        /// Countable work of the current step: `done` of `total` `unit` (e.g. 3 of 8 parts).
        var done = 0
        var total = 0
        var unit: String?
        /// Who does the work, e.g. "Claude Code · sonnet"; nil for local deterministic stages.
        var assistant: String?
        /// High-level stages of the active pipeline, distinguishing completed, active, pending, and skipped work.
        var stages: [Stage]?
    }

    private func configuredAssistantSummary() -> String {
        let tool = AIAssistantPreferences.backend(project: project)
        return AIAssistantPreferences.summary(tool: tool, model: AIAssistantPreferences.xrayModel(for: tool, project: project) ?? "")
    }

    /// Initializes a multi-stage progress plan with the first stage active and later stages pending.
    func beginPipeline(stages: [(id: String, title: String)], started: Date = Date(), usesAssistant: Bool = false) {
        guard let first = stages.first else { return }
        let items = stages.enumerated().map { index, item in
            AnalysisProgress.Stage(id: item.id, title: item.title, status: index == 0 ? .active : .pending)
        }
        setStatus(first.title + "…")
        progress = AnalysisProgress(
            step: 1,
            steps: items.count,
            title: first.title,
            scope: nil,
            startedAt: started,
            stepStartedAt: started,
            assistant: usesAssistant ? configuredAssistantSummary() : nil,
            stages: items
        )
    }

    /// Advances an existing pipeline to `stageID`, preserving completed/skipped history and resetting per-stage counters.
    /// Returns false if no pipeline with `stageID` is active.
    @discardableResult
    func advanceStage(_ stageID: String, title: String? = nil, usesAssistant: Bool = false, detail: String? = nil) -> Bool {
        guard var current = progress, var stages = current.stages,
              let index = stages.firstIndex(where: { $0.id == stageID }) else { return false }
        for i in stages.indices {
            if i < index {
                if stages[i].status != .skipped && stages[i].id != stageAlongside { stages[i].status = .completed }
            } else if i == index {
                stages[i].status = .active
            } else if stages[i].status != .skipped {
                stages[i].status = .pending
            }
        }
        let stageTitle = title ?? stages[index].title
        setStatus(stageTitle + "…")
        answerByCall = [:]
        current.step = index + 1
        current.steps = stages.count
        current.title = stageTitle
        current.scope = nil
        current.stepStartedAt = Date()
        current.filesRead = 0
        current.searches = 0
        current.answerChars = 0
        current.done = 0
        current.total = 0
        current.unit = nil
        current.current = detail
        current.assistant = usesAssistant ? configuredAssistantSummary() : nil
        current.stages = stages
        progress = current
        return true
    }

    /// Marks a stage in the active pipeline (e.g. completed or skipped when already up to date).
    func markStage(_ stageID: String, status: AnalysisProgress.Stage.Status) {
        guard var current = progress, var stages = current.stages,
              let index = stages.firstIndex(where: { $0.id == stageID }) else { return }
        stages[index].status = status
        current.stages = stages
        progress = current
    }

    /// Says on the stage itself how far it is, so the stages running beside it cannot hide that.
    func setStageTitle(_ stageID: String, _ title: String) {
        guard let index = progress?.stages?.firstIndex(where: { $0.id == stageID }) else { return }
        progress?.stages?[index].title = title
    }

    /// The stage left running takes the header back once the ones beside it have ended.
    func leadWithStage(_ stageID: String, title: String) {
        guard let index = progress?.stages?.firstIndex(where: { $0.id == stageID }),
              progress?.stages?[index].status == .active else { return }
        stageAlongside = nil
        progress?.step = index + 1
        progress?.title = title
        progress?.done = 0
        progress?.total = 0
        setStatus(title + "…")
    }

    func beginStep(_ step: Int, _ title: String, started: Date, steps: Int = 5) {
        setStatus(title + "…")
        answerByCall = [:]
        progress = AnalysisProgress(step: step, steps: steps, title: title, scope: nil,
                                    startedAt: started, stepStartedAt: Date(),
                                    assistant: configuredAssistantSummary())
    }

    func setProgressScope(_ scope: String) {
        progress?.scope = scope
    }

    /// Forwards the assistant's actions to `progress` (called from the CLI's reader queue).
    func activityHandler(root: URL, call: Int = 0) -> @Sendable (CLICompletion.Activity) -> Void {
        let prefix = root.standardizedFileURL.path + "/"
        return { [weak self] activity in
            Task { @MainActor in
                self?.record(activity, call: call, prefix: prefix)
            }
        }
    }

    private func record(_ activity: CLICompletion.Activity, call: Int, prefix: String) {
        guard progress != nil else { return }
        switch activity {
        case .read(let path):
            progress?.filesRead += 1
            progress?.current = "Reading " + (path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path)
        case .search(let pattern):
            progress?.searches += 1
            progress?.current = "Searching \"\(pattern.prefix(60))\""
        case .run(let command):
            progress?.filesRead += 1
            progress?.current = "Running " + String(command.prefix(80))
        case .answerDelta, .webSearch, .webFetch:
            break
        case .thinking:
            progress?.current = "Thinking"
        case .writing(let chars):
            // Parallel calls each report their own total.
            answerByCall[call] = chars
            progress?.answerChars = answerByCall.values.reduce(0, +)
            progress?.current = "Writing the result"
        }
    }

    /// `progress` as a JSON object literal, or "null".
    func progressJSON() -> String {
        guard let progress else { return "null" }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return (try? encoder.encode(progress)).map { String(decoding: $0, as: UTF8.self) } ?? "null"
    }
}
