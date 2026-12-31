import Foundation
import MarkViewCore

/// The type of work of a Cockpit step is one of the usage ledger's (`UsageWork`): a run's breakdown and the usage screen
/// count the same things under the same names. A step nobody stated one for has none.
extension TerminalSessionUsage.Context {
    /// What the usage ledger files the sessions of a step's terminal under: the run, the step, and the type of work stated for
    /// the step, which is then the type of every call the step's agent makes.
    static func cockpitStep(_ stepID: UUID, of plan: CockpitPlan?, run: UUID?, project: String) -> TerminalSessionUsage.Context {
        let step = plan?.steps.first { $0.id == stepID }
        return TerminalSessionUsage.Context(project: project, source: .cockpit,
                                            task: run.map { .cockpit(run: $0.uuidString, step: stepID.uuidString) },
                                            work: step.flatMap(UsageWork.stated(for:)))
    }
}

extension UsageWork {
    /// The type somebody stated for a step: the one its managed kind fixes, the one the planner named, or testing for a
    /// step linked to a QA scenario. Nil for a step nobody stated one for (added by hand, or of a plan saved before the planner
    /// named them): what a step is for is never read from the words of its title.
    static func stated(for step: CockpitStep) -> UsageWork? {
        if let kind = step.kind, let type = type(of: kind) { return type }
        if let stated = step.category { return stated }
        return step.qaScenarioID != nil ? .testing : nil
    }

    /// The type a managed step's kind fixes; nil for implementation work, whose type the planner names.
    private static func type(of kind: CockpitStepKind) -> UsageWork? {
        switch kind {
        case .review: return .review
        case .fix: return .fixing
        case .tests, .reverify: return .testing
        case .branch, .version, .pullRequest, .checks, .merge, .release, .checklist, .final: return .delivery
        case .work: return nil
        }
    }
}

/// What the attempts of one step add up to. `Codable` because a run saved before its attempts were kept (BUG-200) holds one
/// of these per step, which is read once into an attempt (`CockpitRun.settleAttempts`).
struct CockpitStepTelemetry: Codable, Equatable, Sendable {
    var stepID: UUID
    /// Nil for a step nobody stated a category for.
    var category: UsageWork?
    /// Who worked on the step last, with which model.
    var agent: String
    var model: String?
    var durationSeconds: Double
    var requests: Int
    var tokens: Int
    var inputTokens: Int
    var outputTokens: Int
    var cachedTokens: Int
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
