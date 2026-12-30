import Foundation

/// High-level work category for Cockpit run telemetry so the owner can see where time, requests, and tokens go
/// (design/planning vs coding vs testing/QA vs review vs fixes vs delivery).
enum CockpitWorkCategory: String, Codable, Equatable, Hashable, CaseIterable, Sendable, Identifiable {
    case design
    case coding
    case testing
    case review
    case fixing
    case delivery

    var id: String { rawValue }

    var label: String {
        switch self {
        case .design: return "Design & Planning"
        case .coding: return "Coding"
        case .testing: return "Testing & QA"
        case .review: return "Review"
        case .fixing: return "Fixes & Recovery"
        case .delivery: return "Delivery & Release"
        }
    }

    var shortLabel: String {
        switch self {
        case .design: return "Design"
        case .coding: return "Coding"
        case .testing: return "Testing"
        case .review: return "Review"
        case .fixing: return "Fixes"
        case .delivery: return "Delivery"
        }
    }

    var icon: String {
        switch self {
        case .design: return "pencil.and.ruler"
        case .coding: return "chevron.left.forwardslash.chevron.right"
        case .testing: return "checkmark.shield"
        case .review: return "eye"
        case .fixing: return "wrench.and.screwdriver"
        case .delivery: return "shippingbox"
        }
    }

    /// The work category somebody stated for a step: the one its managed kind fixes, the one the planner named, or testing for a
    /// step linked to a QA scenario. Nil for a step nobody stated one for (added by hand, or of a plan saved before the planner
    /// named them): what a step is for is never read from the words of its title.
    static func stated(for step: CockpitStep) -> CockpitWorkCategory? {
        if let kind = step.kind, let category = category(of: kind) { return category }
        if let stated = step.category { return stated }
        return step.qaScenarioID != nil ? .testing : nil
    }

    /// The category a managed step's kind fixes; nil for implementation work, whose category the planner names.
    private static func category(of kind: CockpitStepKind) -> CockpitWorkCategory? {
        switch kind {
        case .review: return .review
        case .fix: return .fixing
        case .tests, .reverify: return .testing
        case .branch, .version, .pullRequest, .checks, .merge, .release, .checklist, .final: return .delivery
        case .work: return nil
        }
    }
}

extension Optional where Wrapped == CockpitWorkCategory {
    /// How a category is named where steps are counted by it; a step with none is counted under "Not stated".
    var label: String { self?.label ?? "Not stated" }
    var icon: String { self?.icon ?? "questionmark.circle" }
}

/// What the attempts of one step add up to. `Codable` because a run saved before its attempts were kept (BUG-200) holds one
/// of these per step, which is read once into an attempt (`CockpitRun.settleAttempts`).
struct CockpitStepTelemetry: Codable, Equatable, Sendable {
    var stepID: UUID
    /// Nil for a step nobody stated a category for.
    var category: CockpitWorkCategory?
    /// Who worked on the step last, with which model.
    var agent: String
    var model: String?
    var durationSeconds: Double
    var requests: Int
    var tokens: Int
    var inputTokens: Int
    var outputTokens: Int
    var cachedTokens: Int
    var costUSD: Double?
    var hasTokenLogs: Bool
    var attempts: Int
    var recoveryAttempts: Int
    var supervisorQuestions: Int
    var progressReports: Int
    var refusals: Int
    var bugsFiled: Int
    var fixesConfirmed: Int
}

extension CockpitStepTelemetry {
    /// The sum of a step's attempts, oldest first; nil for a step no agent worked on. `bugs` and `fixes` are those the step
    /// named before any other step did.
    init?(stepID: UUID, attempts: [CockpitRunTelemetry.AttemptFigures], bugs: Int, fixes: Int, logSupportedAgents: Set<String>) {
        guard let last = attempts.last?.attempt else { return nil }
        let usage = attempts.reduce(into: CockpitUsage()) { $0.add($1.usage) }
        func count(_ counter: KeyPath<CockpitAttemptRecord, Int?>) -> Int { attempts.reduce(0) { $0 + ($1.attempt[keyPath: counter] ?? 0) } }
        self.init(
            stepID: stepID,
            category: last.category,
            agent: last.agent,
            model: last.model,
            durationSeconds: attempts.reduce(0) { $0 + $1.seconds },
            requests: usage.requests,
            tokens: usage.tokens,
            inputTokens: usage.input,
            outputTokens: usage.output,
            cachedTokens: usage.cached,
            costUSD: usage.cost,
            hasTokenLogs: logSupportedAgents.contains(last.agent),
            attempts: attempts.filter { $0.attempt.recoveryAttempt == nil }.count,
            recoveryAttempts: attempts.filter { $0.attempt.recoveryAttempt != nil }.count,
            supervisorQuestions: count(\.supervisorQuestions),
            progressReports: count(\.progressReports),
            refusals: count(\.refusals),
            bugsFiled: bugs,
            fixesConfirmed: fixes
        )
    }
}
