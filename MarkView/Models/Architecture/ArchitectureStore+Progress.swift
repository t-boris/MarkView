import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Progress of a run

extension ArchitectureStore {
    struct AnalysisProgress: Codable {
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
        /// The assistant's latest action ("Reading src/app.ts").
        var current: String?
        /// Countable work of the current step: `done` of `total` `unit` (e.g. 3 of 8 parts).
        var done = 0
        var total = 0
        var unit: String?
        /// Who does the work, e.g. "Claude Code · sonnet".
        var assistant: String?
    }

    func beginStep(_ step: Int, _ title: String, started: Date, steps: Int = 5) {
        setStatus(title + "…")
        let tool = AIAssistantPreferences.backend(project: project)
        progress = AnalysisProgress(step: step, steps: steps, title: title, scope: nil,
                                    startedAt: started, stepStartedAt: Date(),
                                    assistant: AIAssistantPreferences.summary(tool: tool, model: AIAssistantPreferences.xrayModel(for: tool, project: project) ?? ""))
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
