import Foundation

// MARK: - The feed (REQ-012)

/// One thing a check noticed: a problem that appeared, grew or went away.
public struct AuditFeedEvent: Codable, Equatable, Sendable, Identifiable {
    /// What happened to the problem since the check before.
    public enum Kind: String, Codable, Sendable {
        case appeared, worse, fixed
    }

    public let date: Date
    public let kind: Kind
    public let problem: AuditProblem
    /// The number before, for a problem that got worse.
    public let before: Int?

    /// One event of a check that ran at `date`.
    public init(date: Date, kind: Kind, problem: AuditProblem, before: Int? = nil) {
        self.date = date
        self.kind = kind
        self.problem = problem
        self.before = before
    }

    public var id: String { "\(Int(date.timeIntervalSince1970))|\(kind.rawValue)|\(problem.key)" }

    /// What happened, in a line: "New: ...", "Fixed: ...", "... grew from 38 to 41".
    public var title: String {
        switch kind {
        case .appeared: return "New: \(problem.title)"
        case .fixed: return "Fixed: \(problem.title)"
        case .worse:
            guard let before, let value = problem.value, let measure = problem.rule.measure else { return "Worse: \(problem.title)" }
            let subject = problem.symbol.isEmpty ? (problem.path as NSString).lastPathComponent : problem.symbol
            return "\(subject) grew from \(measure) \(before) to \(value)"
        }
    }
}

/// What the watch noticed, newest first, kept between sessions.
public struct AuditFeed: Codable, Equatable, Sendable {
    public static let capacity = 400
    public var events: [AuditFeedEvent]

    /// A feed with what is already known; empty for a project not watched before.
    public init(events: [AuditFeedEvent] = []) {
        self.events = events
    }

    /// Adds what one check noticed. A problem that appears and goes within one feed is still two events: both happened.
    public mutating func add(_ change: AuditProblemChange, at date: Date) {
        var new: [AuditFeedEvent] = []
        new += change.appeared.map { AuditFeedEvent(date: date, kind: .appeared, problem: $0) }
        new += change.worse.map { AuditFeedEvent(date: date, kind: .worse, problem: $0.after, before: $0.before.value) }
        new += change.fixed.map { AuditFeedEvent(date: date, kind: .fixed, problem: $0) }
        let groups = AuditRuleGroup.allCases
        new.sort { (groups.firstIndex(of: $0.problem.group) ?? 0, $0.problem.path, $0.problem.line) < (groups.firstIndex(of: $1.problem.group) ?? 0, $1.problem.path, $1.problem.line) }
        events = Array((new + events).prefix(Self.capacity))
    }

    /// New and fixed problems since the start of `day`.
    public func counts(since day: Date) -> (appeared: Int, fixed: Int) {
        let today = events.filter { $0.date >= day }
        return (today.filter { $0.kind == .appeared }.count, today.filter { $0.kind == .fixed }.count)
    }
}

// MARK: - The plan (REQ-015)

/// One step of a plan: the problems of one kind in one file (or between two layers), fixed together.
public struct AuditPlanStep: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public var title: String
    public let group: AuditRuleGroup
    /// The file the step works in, or "" for a step between layers.
    public let path: String
    public var problemKeys: [String]
    /// What the step asks for, one line a problem: handed to whoever does the work.
    public var lines: [String]
    /// The feature the step was saved as, project-relative, or nil.
    public var record: String?

    public var effort: String { problemKeys.count > 6 ? "L" : problemKeys.count > 2 ? "M" : "S" }
}

/// The ordered work the person chose from the problems. Nothing here starts an assistant (DEC-004).
public struct AuditPlan: Codable, Equatable, Sendable {
    public var steps: [AuditPlanStep]

    /// A plan with the steps already chosen; empty before anything is planned.
    public init(steps: [AuditPlanStep] = []) {
        self.steps = steps
    }

    public var problemKeys: Set<String> { Set(steps.flatMap(\.problemKeys)) }

    /// Puts problems into the plan: problems of one kind in one file are one step, and a problem already planned is
    /// not added twice. Steps are kept in order: safety, architecture, then the files that change most.
    public mutating func add(_ problems: [AuditProblem], churn: [String: AuditChurn] = [:]) {
        let planned = problemKeys
        for problem in AuditScan.ordered(problems) where !planned.contains(problem.key) {
            // A dependency between two layers is one step for all the files it shows in.
            let isLayers = problem.rule == .dependsOutward || problem.rule == .layerCycle
            let layers = isLayers ? String(problem.symbol.split(separator: "|").first ?? "") : ""
            let id = "\(problem.group.rawValue)|\(isLayers ? layers : problem.path)"
            let line = "\(problem.place): \(problem.rule.title.lowercased()), \(problem.detail)"
            if let index = steps.firstIndex(where: { $0.id == id }) {
                steps[index].problemKeys.append(problem.key)
                steps[index].lines.append(line)
            } else {
                steps.append(AuditPlanStep(id: id, title: "", group: problem.group, path: isLayers ? "" : problem.path,
                                           problemKeys: [problem.key], lines: [line], record: nil))
            }
        }
        for index in steps.indices { steps[index].title = Self.title(of: steps[index]) }
        let groups = AuditRuleGroup.allCases
        func changes(_ step: AuditPlanStep) -> Int { churn[step.path]?.commits[AuditPeriod.twelveMonths.rawValue] ?? 0 }
        steps.sort {
            ((groups.firstIndex(of: $0.group) ?? 0), -changes($0), -$0.problemKeys.count, $0.id)
                < ((groups.firstIndex(of: $1.group) ?? 0), -changes($1), -$1.problemKeys.count, $1.id)
        }
    }

    /// Takes the steps with these ids out of the plan.
    public mutating func remove(_ ids: Set<String>) {
        steps.removeAll { ids.contains($0.id) }
    }

    private static func title(of step: AuditPlanStep) -> String {
        let count = step.problemKeys.count
        let places = count == 1 ? "1 place" : "\(count) places"
        let file = (step.path as NSString).lastPathComponent
        switch step.group {
        case .safety: return "Handle the dropped errors and forced values in \(file) (\(places))"
        case .architecture:
            let layers = step.id.split(separator: "|", maxSplits: 1).last.map(String.init) ?? ""
            return step.path.isEmpty ? "Remove the dependency \(layers) (\(places))" : "Keep \(file) free of frameworks (\(places))"
        case .cleanCode: return "Simplify \(file) (\(count == 1 ? "1 problem" : "\(count) problems"))"
        case .redundancy: return "Extract the code \(file) repeats (\(places))"
        case .documentation: return "Document the public declarations of \(file) (\(count))"
        }
    }

    /// How many of a step's problems a check still finds; 0 is a finished step.
    public func open(_ step: AuditPlanStep, in problems: [AuditProblem]) -> Int {
        let current = Set(problems.map(\.key))
        return step.problemKeys.filter(current.contains).count
    }

    /// The plan as text for whoever carries it out: every step with its places.
    public func text(project: String, problems: [AuditProblem]) -> String {
        var lines = ["Carry out this plan in \(project), one step at a time, in this order. After each step, build and run the tests.", ""]
        for (index, step) in steps.enumerated() where open(step, in: problems) > 0 {
            lines.append("\(index + 1). \(step.title)")
            lines += step.lines.map { "   - \($0)" }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
