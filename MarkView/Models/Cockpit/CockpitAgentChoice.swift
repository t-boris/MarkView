import Foundation

/// An agent that can run a step in this project: its models, and the one "default" means for it here.
struct CockpitAgentChoice: Identifiable, Equatable {
    let tool: CLITool
    let models: [AIModelOption]
    /// The model the agent runs when a step names none: the project's chosen model, or the agent's own configured one; nil when neither is known.
    let defaultModel: String?

    var id: String { tool.displayName }
    var name: String { tool.displayName }
    /// How the agent delegates to subagents of its own within a step; nil when it cannot (REQ-002).
    var delegation: String? { tool.provider.parallelWork?.mechanism }
    /// The arguments its terminal is started with: the permissions every step and delegate of it has (REQ-004 warning).
    var permissions: [String] { tool.fullAccessArgs }

    /// How a step's model reads: its own name, or what the default is right now.
    func label(forModel model: String?) -> String {
        let chosen = model?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !chosen.isEmpty { return models.first { $0.id == chosen }?.name ?? chosen }
        return defaultModel.map { "default (\($0))" } ?? "default model"
    }
}
