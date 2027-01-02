import Foundation

/// The identity of an assistant CLI: the key that stored selections, terminal profiles and settings are made of. It is the raw
/// value of a provider registered in `AssistantProviders.list`; everything an assistant does differently lives in its
/// `AssistantProvider` (`provider`). A new assistant needs no change here.
struct CLITool: RawRepresentable, Hashable, Codable, CaseIterable, Sendable {
    let rawValue: String

    /// nil for a name no registered provider has (an old or foreign stored value).
    init?(rawValue: String) {
        guard AssistantProviderRegistry.provider(id: rawValue) != nil else { return nil }
        self.rawValue = rawValue
    }

    init(_ provider: some AssistantProvider) { rawValue = provider.id }

    /// Every registered assistant, in the order of `AssistantProviders.list`.
    static var allCases: [CLITool] { AssistantProviderRegistry.all.map { CLITool($0) } }

    var displayName: String { provider.displayName }

    /// Provider descriptor from `AssistantProviderRegistry` (`AR-35`).
    var provider: any AssistantProvider { AssistantProviderRegistry.provider(for: self) }

    /// Driven over the Agent Client Protocol (`ACPAssistant`) rather than a one-shot CLI run.
    var usesACP: Bool { provider.usesACP }

    /// Runs as an agent in a terminal (Claude Code, Codex...). A model server (Ollama) only answers one-shot requests from the text
    /// it is given, so it has no terminal and is no agent of a Cockpit step.
    var isAgent: Bool { provider.server == nil }

    /// The assistants that run as agents, in the order of `AssistantProviders.list`.
    static var agents: [CLITool] { allCases.filter(\.isAgent) }

    /// Capabilities of this assistant's actual MarkView launch profiles (REQ-006).
    var launchCapabilities: AgentLaunchCapabilities { provider.launchCapabilities }

    /// Executable name as installed on disk.
    var binaryName: String { provider.binaryName }

    /// Arguments that print the version without touching the network.
    var versionArgs: [String] { provider.versionArgs }

    /// Arguments that report login state without consuming tokens.
    var authStatusArgs: [String] { provider.authStatusArgs }

    /// Command the user runs in Terminal to authenticate.
    var loginCommand: String { provider.loginCommand }

    /// Arguments that let the interactive CLI in an AI terminal act without approval prompts:
    /// every assistant there always runs with full access (BUG-006).
    var fullAccessArgs: [String] { provider.fullAccessArgs }

    /// Arguments, right after the executable, that continue the most recent session in the
    /// working folder without a picker (BUG-005). Empty when the CLI has no such option:
    /// Cline resumes a session only by its id.
    var continueArgs: [String] { provider.continueArgs }

    /// Arguments that select `model` for one run.
    func modelArgs(_ model: String?) -> [String] { provider.modelArgs(model) }

    /// Arguments that give an interactive session `folders` besides its working directory (Claude only); empty for the others.
    func terminalFolderArgs(_ folders: [URL]) -> [String] { provider.terminalFolderArgs(folders) }
}

extension CLITool: Identifiable {
    var id: String { rawValue }
}
