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


    /// The work category of a step: what its managed kind fixes, what the planner named for it, its QA link; only a step nobody
    /// stated a category for (added by hand, or of a plan saved before the planner named them) is read from its words.
    static func classify(_ step: CockpitStep) -> CockpitWorkCategory {
        if let kind = step.kind, let category = category(of: kind) { return category }
        if let stated = step.category { return stated }
        if step.qaScenarioID != nil { return .testing }

        let title = step.title.lowercased()
        if let match = titleKeywords.first(where: { matches(title, $0.keywords) }) { return match.category }
        let combined = "\(title)\n\(step.assignment.lowercased())"
        if matches(combined, ["architecture design", "design specification", "ui prototype", "инвентаризация фич", "дизайн-система"]) {
            return .design
        }
        return .coding
    }

    /// The category a managed step's kind fixes; nil for implementation work, which its words classify.
    private static func category(of kind: CockpitStepKind) -> CockpitWorkCategory? {
        switch kind {
        case .review: return .review
        case .fix: return .fixing
        case .tests, .reverify: return .testing
        case .branch, .version, .pullRequest, .checks, .merge, .release, .checklist, .final: return .delivery
        case .work: return nil
        }
    }

    /// What a step's title says it is; the first list with a match wins.
    private static let titleKeywords: [(category: CockpitWorkCategory, keywords: [String])] = [
        (.design, ["design", "architect", "spec", "plan", "prototype", "ux", "ui studio", "inventory", "research", "analysis",
                   "дизайн", "архитектур", "специфик", "планир", "прототип", "инвентариз", "исследован", "анализ", "ревизи"]),
        (.review, ["review", "audit", "ревью", "аудит"]),
        (.fixing, ["fix", "repair", "bugfix", "hotfix", "recover", "исправ", "почин", "баг"]),
        (.testing, ["test", "qa", "verify", "verification", "тест", "проверк", "верификац"]),
        (.delivery, ["deploy", "release", "merge", "pull request", "publish", "bump version", "ci ", "ci is",
                     "деплой", "релиз", "мёрдж", "мердж", "выкат", "верси"]),
    ]

    private static func matches(_ text: String, _ keywords: [String]) -> Bool {
        keywords.contains { text.contains($0) }
    }
}

/// Measured telemetry for one step, persisted on `CockpitRun` when a step completes so historical runs retain
/// their exact requests, token counts, cost, duration, and category even after local CLI logs rotate.
struct CockpitStepTelemetry: Codable, Equatable, Sendable {
    var stepID: UUID
    var category: CockpitWorkCategory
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
