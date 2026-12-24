import Foundation

// The software development workflow of one project (feature-3, REQ-001…006): the statuses of features and bugs with their
// lifecycle roles, the transitions between them and who may make each, and the rule variants that say how the start, delivery
// and acceptance conditions of those transitions are met. The workflow is data: the tables that used to be code in
// IssueLifecycle.swift are the `standard` workflow, and every consumer (the policy, completion, the reconciler, the GitHub
// sync, the filters, the agent tools) reads the project's workflow instead of fixed vocabularies. Foundation only (with
// FeatureVocabulary.swift and IssueLifecycle.swift), so tools/tests/project-workflow-tests.sh compiles it on its own.

// MARK: - Roles and statuses

// `LifecycleRole` (what a status means to the code that is not a transition table) lives in IssueListing.swift, with the filters that
// read it.

struct WorkflowStatus: Codable, Equatable, Identifiable, Sendable {
    /// The stored value in the Markdown front matter: lower-case words joined by hyphens.
    var id: String
    var title: String
    var role: LifecycleRole

    init(id: String, title: String? = nil, role: LifecycleRole) {
        self.id = id
        self.title = title ?? FeatureVocabulary.label(id)
        self.role = role
    }
}

// MARK: - Transition rules as data

/// An event after which MarkView makes the step of a rule by itself (feature assistants-confirm-delivery-with-evidence-and-propose-workflow,
/// REQ-004, DEC-006). The name is kept as written: a name this app does not know never fires and is reported by `validate()`, so a
/// workflow written by a newer app cannot make an older one move items wrongly.
struct RuleEvent: RawRepresentable, Codable, Hashable, Sendable {
    let rawValue: String

    init(rawValue: String) { self.rawValue = rawValue }

    init(from decoder: Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    /// The item was started: a hand-off to an agent was accepted, an agent started it, or a person did.
    static let workStarted = RuleEvent(rawValue: "work-started")
    /// The investigation of a bug by the app produced its result.
    static let investigationFinished = RuleEvent(rawValue: "investigation-finished")
    /// A full feature review found no new problems and has no unresolved blocking work.
    static let reviewPassed = RuleEvent(rawValue: "review-passed")
    /// GitHub shows that a pull request of the item has been merged since MarkView last looked while it was running (needs the GitHub
    /// integration). A pull request that was merged before, or while MarkView was closed, is not an event.
    static let pullRequestMerged = RuleEvent(rawValue: "pull-request-merged")

    static let known: [RuleEvent] = [.workStarted, .investigationFinished, .pullRequestMerged, .reviewPassed]

    var isKnown: Bool { Self.known.contains(self) }

    /// For the editor and the diagram: "work is started".
    var title: String {
        switch self {
        case .workStarted: return "work is started"
        case .investigationFinished: return "an investigation finishes"
        case .reviewPassed: return "a feature review passes"
        case .pullRequestMerged: return "a pull request is merged"
        default: return "\u{201C}\(rawValue)\u{201D} happens"
        }
    }

    /// What the event means, for the agent guide.
    var meaning: String {
        switch self {
        case .workStarted: return "The item was started: a hand-off to an agent was accepted, an agent started it, or a person did."
        case .investigationFinished: return "The investigation of a bug report by MarkView produced its result (bugs only)."
        case .reviewPassed: return "A full feature review found no new problems and no blocking questions, serious findings or proposed decisions remain (features only)."
        case .pullRequestMerged: return "GitHub shows that a pull request of the item was merged while MarkView was running (needs the GitHub integration); one merged earlier is not an event."
        default: return "Not known to this app: it never fires."
        }
    }
}

struct LifecycleRule: Codable, Equatable, Sendable {
    var from: Set<String>
    var to: String
    var kind: TransitionKind
    /// Conditions each actor kind must meet. An actor kind that is absent may not make this transition by the rules: a person can
    /// force it, the others cannot.
    var needs: [LifecycleActorKind: [LifecycleCondition]]
    /// The event after which MarkView makes this step itself, as the system actor under its conditions; nil = the step happens
    /// only when somebody asks for it. The rule must have a `system` entry (REQ-004).
    var event: RuleEvent?

    init(from: Set<String>, to: String, kind: TransitionKind, needs: [LifecycleActorKind: [LifecycleCondition]], event: RuleEvent? = nil) {
        self.from = from
        self.to = to
        self.kind = kind
        self.needs = needs
        self.event = event
    }

    /// A stable name for the editor and for messages: "draft+ready>implementing".
    var id: String { from.sorted().joined(separator: "+") + ">" + to }

    private enum CodingKeys: String, CodingKey { case from, to, kind, human, ai, system, event }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        from = Set(try container.decode([String].self, forKey: .from))
        to = try container.decode(String.self, forKey: .to)
        kind = try container.decode(TransitionKind.self, forKey: .kind)
        var needs: [LifecycleActorKind: [LifecycleCondition]] = [:]
        if let value = try container.decodeIfPresent([LifecycleCondition].self, forKey: .human) { needs[.human] = value }
        if let value = try container.decodeIfPresent([LifecycleCondition].self, forKey: .ai) { needs[.ai] = value }
        if let value = try container.decodeIfPresent([LifecycleCondition].self, forKey: .system) { needs[.system] = value }
        self.needs = needs
        event = try container.decodeIfPresent(RuleEvent.self, forKey: .event)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(from.sorted(), forKey: .from)
        try container.encode(to, forKey: .to)
        try container.encode(kind, forKey: .kind)
        try container.encodeIfPresent(needs[.human], forKey: .human)
        try container.encodeIfPresent(needs[.ai], forKey: .ai)
        try container.encodeIfPresent(needs[.system], forKey: .system)
        try container.encodeIfPresent(event, forKey: .event)
    }
}

/// The statuses and transitions of one work-item type.
struct IssueLifecycleDefinition: Codable, Equatable, Sendable {
    var statuses: [WorkflowStatus]
    var rules: [LifecycleRule]

    var statusIDs: [String] { statuses.map(\.id) }

    func status(_ id: String) -> WorkflowStatus? {
        let value = IssueStatus.normalize(id)
        return statuses.first { $0.id == value }
    }

    func role(of id: String) -> LifecycleRole? { status(id)?.role }

    func isKnown(_ id: String) -> Bool { status(id) != nil }

    /// The status a new item of this type starts in: the first one.
    var initialStatus: String { statuses.first?.id ?? "" }

    func statuses(with role: LifecycleRole) -> [WorkflowStatus] { statuses.filter { $0.role == role } }

    /// The completed status that work in `status` reaches by itself once the delivery evidence is complete (feature
    /// implementing → implemented, bug fixing → fixed): the target of a completion rule the system may make from an active status.
    func completionTarget(from status: String) -> String? {
        let value = IssueStatus.normalize(status)
        guard role(of: value) == .active else { return nil }
        return rules.first { $0.kind == .completion && $0.from.contains(value) && $0.needs[.system] != nil }?.to
    }

    /// Where finished work goes from `status` when a person marks it done: the target of the first completion rule that starts there.
    func finishTarget(from status: String) -> String? {
        let value = IssueStatus.normalize(status)
        return rules.first { $0.kind == .completion && $0.from.contains(value) }?.to
    }
}

// MARK: - The workflow

struct ProjectWorkflow: Codable, Equatable, Sendable {
    static let currentSchema = 1

    var schema: Int
    /// Raised by every saved change; transition records name it, so an old decision can be explained.
    var revision: Int
    var name: String
    var feature: IssueLifecycleDefinition
    var bug: IssueLifecycleDefinition
    var variants: [RuleVariant]
    var defaultFeatureVariant: String
    var defaultBugVariant: String

    func lifecycle(_ kind: IssueKind) -> IssueLifecycleDefinition { kind == .feature ? feature : bug }

    /// The statuses of a type with the transitions of the process an item follows: the process's own when it has them, else the
    /// type's. `assigned` is the item's variant id (nil = the default of its type).
    func lifecycle(_ kind: IssueKind, variant assigned: String?) -> IssueLifecycleDefinition {
        var definition = lifecycle(kind)
        if let own = resolvedVariant(kind, assigned: assigned)?.rules { definition.rules = own }
        return definition
    }

    mutating func setLifecycle(_ kind: IssueKind, _ definition: IssueLifecycleDefinition) {
        if kind == .feature { feature = definition } else { bug = definition }
    }

    func variants(for kind: IssueKind) -> [RuleVariant] { variants.filter { $0.kind == kind } }

    func variant(_ id: String?) -> RuleVariant? {
        guard let id else { return nil }
        return variants.first { $0.id == id }
    }

    func defaultVariantID(_ kind: IssueKind) -> String { kind == .feature ? defaultFeatureVariant : defaultBugVariant }

    /// The variant of an item: its assignment when that still exists for its type, else the default of the type.
    func resolvedVariant(_ kind: IssueKind, assigned: String?) -> RuleVariant? {
        if let found = variant(assigned), found.kind == kind { return found }
        return variant(defaultVariantID(kind)) ?? variants(for: kind).first
    }

    // MARK: Roles

    func role(_ kind: IssueKind, _ status: String) -> LifecycleRole? { lifecycle(kind).role(of: status) }

    func isCompleted(_ kind: IssueKind, _ status: String) -> Bool { role(kind, status) == .completed }

    func isActive(_ kind: IssueKind, _ status: String) -> Bool { role(kind, status) == .active }

    /// Completed or cancelled: the work is over (a feature archived, a bug closed).
    func isFinished(_ kind: IssueKind, _ status: String) -> Bool { role(kind, status)?.isFinished == true }
}
