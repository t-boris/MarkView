import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Repository Web Policy & Launch-Profile Capability Resolution (REQ-006, DEC-013)

/// Per-repository web search opt-out stored in local settings (shared across Research, FeatureAI, and ProjectOps
/// from the `AI/` layer so feature domains never introduce cross-domain cycles).
enum RepositoryWebPolicy {
    static func webDisabledKey(_ root: URL) -> SettingsKey<Bool> {
        Setting.researchWebDisabled(project: String(ContentHash.of(root.standardizedFileURL.path).prefix(12)))
    }

    static func isWebDisabled(_ root: URL) -> Bool {
        Settings.standard.value(webDisabledKey(root))
    }
}

/// A task capability checked against an assistant's actual launch profile (REQ-006, DEC-013).
enum AgentTaskCapability: Equatable, Sendable {
    case backgroundWebSearch

    var limitationDescription: String {
        switch self {
        case .backgroundWebSearch: return "web search in background runs"
        }
    }

    func isSupported(by tool: CLITool) -> Bool {
        switch self {
        case .backgroundWebSearch: return tool.launchCapabilities.backgroundWebSearch
        }
    }
}

/// Evaluates whether the explicitly selected assistant's actual launch profile supports a needed capability.
/// When it does not, explains the limitation and offers a compatible configured provider ONLY after explicit user
/// confirmation (DEC-013). Declining (or non-interactive `nil`) never routes task context to another provider.
enum AgentCapabilityResolver {
    enum Resolution: Equatable, Sendable {
        /// Proceed with `tool`. `capabilityAvailable` is false when continuing without the missing capability.
        case proceed(tool: CLITool, capabilityAvailable: Bool, limitationNote: String?)
        /// Cannot proceed without the capability and no confirmed compatible provider is available.
        case blocked(String)
        /// The user cancelled the confirmation prompt before any task context was sent.
        case cancelled
    }

    /// Compatible installed/configured providers (excluding `selected`), in provider registry order.
    static func compatibleProviders(
        for capability: AgentTaskCapability,
        excluding selected: CLITool,
        isAvailable: (CLITool) -> Bool = { CLIToolLocator.resolve($0) != nil }
    ) -> [CLITool] {
        CLITool.allCases.filter { $0 != selected && capability.isSupported(by: $0) && isAvailable($0) }
    }

    /// The task that needs a capability, and what it can do without it.
    struct Need {
        let selected: CLITool
        let capability: AgentTaskCapability
        let taskName: String
        let canProceedWithoutCapability: Bool
        /// What happens when the person stays with `selected`; said in the question.
        let fallbackDescription: String
    }

    @MainActor
    static func resolve(
        _ need: Need,
        prompts: any UserPrompts,
        isAvailable: (CLITool) -> Bool = { CLIToolLocator.resolve($0) != nil }
    ) -> Resolution {
        let (selected, capability) = (need.selected, need.capability)
        if capability.isSupported(by: selected) {
            return .proceed(tool: selected, capabilityAvailable: true, limitationNote: nil)
        }
        let limitation = "\(selected.displayName)'s background launch profile does not support \(capability.limitationDescription)."
        let alternatives = compatibleProviders(for: capability, excluding: selected, isAvailable: isAvailable)
        if let replacement = alternatives.first {
            let choice = prompts.ask(question(need, offering: replacement, limitation: limitation))
            return resolution(of: choice, for: need, replacement: replacement, limitation: limitation)
        }
        if need.canProceedWithoutCapability {
            return .proceed(tool: selected, capabilityAvailable: false, limitationNote: limitation)
        }
        return .blocked("\(limitation) No compatible assistant is configured to run this \(need.taskName) with \(capability.limitationDescription).")
    }

    /// The confirmation asked before any task context goes to `replacement`.
    private static func question(_ need: Need, offering replacement: CLITool, limitation: String) -> UserPrompt {
        let (selected, capability) = (need.selected, need.capability)
        var detail = "\(limitation) \(replacement.displayName) is configured on this Mac and supports \(capability.limitationDescription). "
            + "Task context will be sent to \(replacement.displayName) for this \(need.taskName) run only if you confirm."
        let buttons: [String]
        if need.canProceedWithoutCapability {
            detail += " If you stay with \(selected.displayName), \(need.fallbackDescription)."
            // Safe default first: Return keeps the selected provider rather than sending context elsewhere.
            buttons = ["Continue with \(selected.displayName)", "Use \(replacement.displayName) for This Run", "Cancel"]
        } else {
            buttons = ["Cancel", "Use \(replacement.displayName) for This Run"]
        }
        return UserPrompt(
            title: "\(selected.displayName) lacks \(capability.limitationDescription)",
            detail: detail,
            buttons: buttons
        )
    }

    /// What the pressed button means; only button 1 substitutes the provider.
    private static func resolution(of choice: Int?, for need: Need, replacement: CLITool, limitation: String) -> Resolution {
        if choice == 1 {
            return .proceed(tool: replacement, capabilityAvailable: true, limitationNote: nil)
        }
        guard need.canProceedWithoutCapability else {
            return .blocked("\(limitation) Substitution with \(replacement.displayName) was not confirmed.")
        }
        if choice == 2 { return .cancelled }
        return .proceed(tool: need.selected, capabilityAvailable: false, limitationNote: limitation)
    }
}
