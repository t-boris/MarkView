import Foundation

// The processes of a project workflow (rule variants): how the start, delivery and acceptance conditions of the transitions
// are met, and who may confirm delivery. Foundation only, like ProjectWorkflow.swift.

// MARK: - Rule variants

/// How the work of an item reaches the default branch (DEC-025).
enum IntegrationPath: String, Codable, CaseIterable, Sendable {
    /// A commit made straight on the default branch counts, and so does a pull request.
    case directToMain = "direct"
    /// Every unit of work must be a pull request that GitHub confirms merged (presence and merge).
    case pullRequest = "pull-request"

    var title: String { self == .directToMain ? "Direct to the default branch" : "Pull request" }
}

enum StartEvidenceMode: String, Codable, CaseIterable, Sendable {
    /// The issue was handed to an agent, or a session attached itself (the standard).
    case agentSession = "agent"
    /// Or a person's note says that manual work has started (REQ-004).
    case agentOrNote = "agent-or-note"

    var title: String { self == .agentSession ? "An agent session" : "An agent session or a person's note" }
}

enum AcceptanceMode: String, Codable, CaseIterable, Sendable {
    /// An AI may accept with its evidence text and every acceptance criterion ticked (DEC-008); a person always may.
    case aiWithEvidence = "ai-with-evidence"
    case humanOnly = "human-only"

    var title: String { self == .aiWithEvidence ? "A person, or an AI with evidence" : "A person only" }
}

/// Which event counts as delivery (Q-002, DEC-018).
enum DeliveryEvent: Codable, Equatable, Sendable {
    case none
    /// A published GitHub release that contains the merged work, verified automatically.
    case githubRelease
    /// An event outside GitHub that a person confirms ("deployed to production", "installed").
    case humanConfirmed(name: String)

    /// The words `type` can be in a file (the guide for assistants lists them; the workflow suite checks that each one decodes).
    static let typeNames = ["none", "github-release", "human-confirmed"]

    /// Whether the event is one that somebody confirms, not one MarkView reads from GitHub.
    var isConfirmedBySomeone: Bool {
        if case .humanConfirmed = self { return true }
        return false
    }

    var title: String {
        switch self {
        case .none: return "No delivery event"
        case .githubRelease: return "A published GitHub release"
        case .humanConfirmed(let name): return "A person confirms: \(name)"
        }
    }

    private enum CodingKeys: String, CodingKey { case type, name }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(String.self, forKey: .type) {
        case "none": self = .none
        case "github-release": self = .githubRelease
        case "human-confirmed":
            let name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
            self = .humanConfirmed(name: name)
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .type, in: container, debugDescription: "Unknown delivery event \(other)")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .none: try container.encode("none", forKey: .type)
        case .githubRelease: try container.encode("github-release", forKey: .type)
        case .humanConfirmed(let name):
            try container.encode("human-confirmed", forKey: .type)
            try container.encode(name, forKey: .name)
        }
    }
}

/// Who may confirm the delivery event of a process when that event is not a GitHub release (DEC-004 of the feature
/// assistants-confirm-delivery-with-evidence-and-propose-workflow). Absent in a file = a person only.
enum DeliveryConfirmer: String, Codable, CaseIterable, Sendable {
    case person
    case personOrAI = "person-or-ai"

    var title: String { self == .person ? "A person only" : "A person, or an AI with evidence" }
}

/// Whether someone may confirm the delivery event of a process now, and if not, why (feature assistants-confirm-delivery-with-evidence-
/// and-propose-workflow, REQ-001). Pure, so that the refusals are checked without the app.
enum DeliveryConfirmationPolicy {
    /// The work item whose delivery is being confirmed, where it stands now.
    struct Item {
        var issue: String
        var status: String
        var role: LifecycleRole?
    }

    /// The reason a confirmation is refused, written for whoever asked; nil when it may be recorded.
    static func refusal(item: Item, actor: LifecycleActor, process: RuleVariant?, note: String) -> String? {
        let issue = item.issue, status = item.status, role = item.role
        guard let process, let event = process.deliveryRules.confirmedEventName else {
            return "The process of \(issue) has no delivery event that somebody confirms, so there is nothing to confirm."
        }
        guard actor.kind == .human || actor.kind == .ai else { return "Only a person or an AI confirms a delivery event." }
        if actor.kind == .ai, process.confirmer == .person {
            return "The process \u{201C}\(process.name)\u{201D} lets only a person confirm \u{201C}\(event)\u{201D}. Ask the person to confirm it in the "
                + "Lifecycle section of \(issue) in the MarkView window, or to set \u{201C}Who confirms\u{201D} of the process to a person or an AI with evidence "
                + "(Workflow, Processes)."
        }
        guard role == .active || role == .completed else {
            return "\(issue) is in \(status), where the work has not started. \u{201C}\(event)\u{201D} can be confirmed once the work is under way."
        }
        guard !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "Write what was verified and how: the evidence text is required."
        }
        return nil
    }
}

/// The delivery conditions of a variant: what the collector and the evaluator read (DEC-027).
struct DeliveryRules: Equatable, Sendable {
    var integration: IntegrationPath
    var checksRequired: Bool
    var event: DeliveryEvent
    /// Who may confirm `event` when it is confirmed by someone.
    var confirmedBy: DeliveryConfirmer = .person

    var pullRequestRequired: Bool { integration == .pullRequest }
    var githubReleaseRequired: Bool { event == .githubRelease }
    /// The name of the event a person must confirm; nil when delivery needs no confirmation.
    var confirmedEventName: String? {
        if case .humanConfirmed(let name) = event { return name }
        return nil
    }
    /// Whether GitHub must be readable for these rules to be judged.
    var needsGitHub: Bool { pullRequestRequired || checksRequired || githubReleaseRequired }
}

/// One process of the project for one work-item type: the development and delivery conditions (DEC-019, DEC-025, DEC-027) and,
/// when the process has them, its own transitions (BUG-108). The statuses and their roles belong to the type and are shared by
/// all its processes, so every list, filter and sync keeps reading one vocabulary; a process decides which steps between those
/// statuses exist and what each needs. A process without `rules` follows the transitions of its type.
struct RuleVariant: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    var kind: IssueKind
    var start: StartEvidenceMode = .agentSession
    var integration: IntegrationPath
    var checks: Bool
    var delivery: DeliveryEvent = .none
    /// Who may confirm a delivery event that is confirmed by someone; nil = a person only (the reading of every older file).
    var confirmedBy: DeliveryConfirmer?
    var acceptance: AcceptanceMode = .aiWithEvidence
    var summary: String = ""
    /// The transitions of this process; nil = those of its type.
    var rules: [LifecycleRule]?

    /// Who may confirm the delivery event; a person unless the file says otherwise. Setting a person clears the field, so a file
    /// that never needed it stays as it was.
    var confirmer: DeliveryConfirmer {
        get { confirmedBy ?? .person }
        set { confirmedBy = newValue == .person ? nil : newValue }
    }

    var deliveryRules: DeliveryRules {
        DeliveryRules(integration: integration, checksRequired: checks, event: delivery, confirmedBy: confirmer)
    }

    /// One line for the editor, the history and the agent context.
    var description: String {
        var parts = [integration.title, checks ? "checks required" : "no checks", delivery.title.lowercased()]
        if delivery.isConfirmedBySomeone, confirmer == .personOrAI { parts.append("confirmed by a person or an AI with evidence") }
        parts.append("start: " + (start == .agentSession ? "agent session" : "agent session or note"))
        parts.append("accepted by: " + (acceptance == .humanOnly ? "a person" : "a person or an AI with evidence"))
        if let rules { parts.append("its own \(rules.count) transition\(rules.count == 1 ? "" : "s")") }
        return parts.joined(separator: "; ")
    }
}

enum VariantTemplate: String, CaseIterable, Sendable {
    case pullRequestWithChecks = "pull-request-with-checks"
    case pullRequestChecksRelease = "pull-request-checks-release"
    case directToMain = "direct-to-main"
    case manualWork = "manual-work"

    var title: String {
        switch self {
        case .pullRequestWithChecks: return "Pull request with checks"
        case .pullRequestChecksRelease: return "Pull request, checks and a GitHub release"
        case .directToMain: return "Direct to the default branch"
        case .manualWork: return "Manual work, accepted by a person"
        }
    }

    func variant(kind: IssueKind, id: String) -> RuleVariant {
        switch self {
        case .pullRequestWithChecks:
            return RuleVariant(id: id, name: title, kind: kind, integration: .pullRequest, checks: true,
                               summary: "Every change goes through a merged pull request with passing checks.")
        case .pullRequestChecksRelease:
            return RuleVariant(id: id, name: title, kind: kind, integration: .pullRequest, checks: true, delivery: .githubRelease,
                               summary: "A merged pull request with passing checks, and the work is in a published release.")
        case .directToMain:
            return RuleVariant(id: id, name: title, kind: kind, start: .agentOrNote, integration: .directToMain, checks: false,
                               summary: "Changes are committed straight to the default branch; nothing else is required.")
        case .manualWork:
            return RuleVariant(id: id, name: title, kind: kind, start: .agentOrNote, integration: .directToMain, checks: false,
                               acceptance: .humanOnly, summary: "Work done by hand: a person's note starts it and a person accepts it.")
        }
    }
}
