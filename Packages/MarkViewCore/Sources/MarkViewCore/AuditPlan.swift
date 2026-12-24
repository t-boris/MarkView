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

/// One batch of a plan: the problems of one kind, fixed together and verified once. A kind with many places is one batch
/// a component, so a batch stays small enough to review.
public struct AuditPlanStep: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public var title: String
    public let group: AuditRuleGroup
    /// Empty in a batch; a plan saved before batches kept a file here.
    public let path: String
    public var problemKeys: [String]
    /// What the batch asks for, one line a problem, in the order of `problemKeys`: handed to whoever does the work.
    public var lines: [String]
    /// The feature the batch was saved as, project-relative, or nil.
    public var record: String?
    /// The rule the batch is about, or nil in a plan saved before batches.
    public var rule: String?
    /// The assistant the batch was handed to, or nil.
    public var sent: String?

    public var effort: String { problemKeys.count > 40 ? "L" : problemKeys.count > 10 ? "M" : "S" }
}

/// The ordered work the person chose from the problems.
public struct AuditPlan: Codable, Equatable, Sendable {
    /// A kind with more places than this is one batch a component.
    public static let batchSize = 40
    public var steps: [AuditPlanStep]

    /// The component a file belongs to, for splitting a large kind: its id and name, or nil when no component covers it.
    public typealias ComponentOf = (String) -> (id: String, name: String)?

    /// A plan with the steps already chosen; empty before anything is planned.
    public init(steps: [AuditPlanStep] = []) {
        self.steps = steps
    }

    public var problemKeys: Set<String> { Set(steps.flatMap(\.problemKeys)) }

    /// Whether the plan was saved before batches: one step a file.
    public var needsBatches: Bool { steps.contains { $0.rule == nil } }

    /// Puts problems into the plan: the problems of one kind are one batch (one a component past `batchSize` places), and
    /// a problem already planned is not added twice. Batches are kept in order: safety, architecture, then the largest.
    public mutating func add(_ problems: [AuditProblem], component: ComponentOf = { _ in nil }) {
        let planned = problemKeys
        var entries = steps.flatMap { step in zip(step.problemKeys, step.lines).map { Entry(key: $0.0, line: $0.1) } }
        for problem in AuditScan.ordered(problems) where !planned.contains(problem.key) {
            entries.append(Entry(key: problem.key, line: "\(problem.place): \(problem.rule.title.lowercased()), \(problem.detail)"))
        }
        rebuild(from: entries, component: component)
    }

    /// The same problems as batches: what a plan saved with one step a file becomes.
    public mutating func regroup(component: ComponentOf = { _ in nil }) {
        rebuild(from: steps.flatMap { step in zip(step.problemKeys, step.lines).map { Entry(key: $0.0, line: $0.1) } }, component: component)
    }

    /// One planned problem: its key (`rule|path|symbol|ordinal`) and the line that describes it.
    private struct Entry {
        let key: String
        let line: String
        var parts: [Substring] { key.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false) }
        var rule: String { parts.first.map(String.init) ?? "" }
        var path: String { parts.count > 1 ? String(parts[1]) : "" }
    }

    private mutating func rebuild(from entries: [Entry], component: ComponentOf) {
        let before = Dictionary(steps.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var order: [String] = []
        var byRule: [String: [Entry]] = [:]
        for entry in entries {
            if byRule[entry.rule] == nil { order.append(entry.rule) }
            byRule[entry.rule, default: []].append(entry)
        }
        var rebuilt: [AuditPlanStep] = []
        for name in order {
            guard let rule = AuditRule(rawValue: name), let all = byRule[name] else { continue }
            var parts: [(id: String, place: String, entries: [Entry])] = []
            if all.count > Self.batchSize {
                for entry in all {
                    let owner = entry.path.isEmpty ? nil : component(entry.path)
                    let id = "batch|\(name)|\(owner?.id ?? "")"
                    if let index = parts.firstIndex(where: { $0.id == id }) {
                        parts[index].entries.append(entry)
                    } else {
                        parts.append((id, owner.map { " in \($0.name)" } ?? " outside the components", [entry]))
                    }
                }
            } else {
                parts = [("batch|\(name)", "", all)]
            }
            for part in parts {
                let count = part.entries.count
                rebuilt.append(AuditPlanStep(id: part.id, title: "\(rule.title): \(count == 1 ? "1 place" : "\(count) places")\(part.place)",
                                             group: rule.group, path: "", problemKeys: part.entries.map(\.key), lines: part.entries.map(\.line),
                                             record: before[part.id]?.record, rule: name, sent: before[part.id]?.sent))
            }
        }
        let groups = AuditRuleGroup.allCases
        steps = rebuilt.sorted {
            ((groups.firstIndex(of: $0.group) ?? 0), -$0.problemKeys.count, $0.id) < ((groups.firstIndex(of: $1.group) ?? 0), -$1.problemKeys.count, $1.id)
        }
    }

    /// Takes the steps with these ids out of the plan.
    public mutating func remove(_ ids: Set<String>) {
        steps.removeAll { ids.contains($0.id) }
    }

    /// How many of a step's problems a check still finds; 0 is a finished step. `open` is the keys of the problems found.
    public func open(_ step: AuditPlanStep, in open: Set<String>) -> Int {
        step.problemKeys.reduce(0) { $0 + (open.contains($1) ? 1 : 0) }
    }

    /// The batches as text for whoever carries them out: every unfinished batch with the places still open. A batch is
    /// verified once, not place by place.
    public func text(project: String, open: Set<String>, only ids: Set<String>? = nil) -> String {
        var lines = ["Fix these problems in \(project). They are grouped in batches: a batch is one kind of problem. Work through the batches in this order. "
                     + "Fix every place of a batch first, then build and run the tests once for the whole batch; do not build or test after each place.", ""]
        var number = 0
        for step in steps where ids?.contains(step.id) != false {
            let places = zip(step.problemKeys, step.lines).filter { open.contains($0.0) }
            guard !places.isEmpty else { continue }
            number += 1
            lines.append("\(number). \(step.title)")
            if let rule = step.rule.flatMap(AuditRule.init(rawValue:)) { lines.append("   Why: \(rule.why)") }
            lines += places.count > Self.batchSize ? Self.byFile(places) : places.map { "   - \($0.1)" }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The places of a large batch, a line a file with its line numbers: thousands of places stay a text that can be read.
    private static func byFile(_ places: [(String, String)]) -> [String] {
        var order: [String] = []
        var numbers: [String: [String]] = [:]
        for (key, line) in places {
            let path = Entry(key: key, line: line).path
            if numbers[path] == nil { order.append(path) }
            let number = line.hasPrefix(path + ":") ? String(line.dropFirst(path.count + 1).prefix { $0.isNumber }) : ""
            numbers[path, default: []].append(number)
        }
        return order.map { path in
            let found = numbers[path] ?? []
            let at = found.filter { !$0.isEmpty }
            return "   - \(path): \(found.count) \(found.count == 1 ? "place" : "places")" + (at.isEmpty ? "" : ", at lines \(at.joined(separator: ", "))")
        }
    }
}

// MARK: - The history of the counts

/// How many problems of each kind a check found, for the chart of the open problems over time.
public struct AuditCountPoint: Codable, Equatable, Sendable, Identifiable {
    public let date: Date
    /// Rule group -> open problems.
    public let counts: [String: Int]
    public var id: Date { date }
    public var total: Int { counts.values.reduce(0, +) }
}

/// The counts of the checks of a project, oldest first, kept between sessions.
public struct AuditCountHistory: Codable, Equatable, Sendable {
    public static let capacity = 400
    public var points: [AuditCountPoint]

    /// A history with the points already known; empty for a project not checked before.
    public init(points: [AuditCountPoint] = []) {
        self.points = points
    }

    /// Adds what a check found; a check that found the same counts as the one before adds nothing. True when it added.
    @discardableResult
    public mutating func add(_ problems: [AuditProblem], at date: Date) -> Bool {
        var counts: [String: Int] = [:]
        for problem in problems { counts[problem.group.rawValue, default: 0] += 1 }
        guard points.last?.counts != counts else { return false }
        points = Array((points + [AuditCountPoint(date: date, counts: counts)]).suffix(Self.capacity))
        return true
    }
}

// MARK: - What a rule measures now

/// Where the project stands against a rule that measures a number: the largest value found, and how many items sit just
/// under the limit. Many items just under a limit are code cut to pass it, not code that became simpler.
public struct AuditRuleStanding: Equatable, Sendable {
    public let largest: Int
    /// Items within 5% under the warning limit.
    public let nearLimit: Int
}

extension AuditRun {
    /// The standing of the project against `rule` with the warning limit `warning`, or nil for a rule that measures nothing
    /// the run keeps.
    public func standing(of rule: AuditRule, warning: Int) -> AuditRuleStanding? {
        let values: [Int]
        switch rule {
        case .largeFile: values = files.map(\.lines)
        case .largeType: values = types.map(\.length)
        case .longFunction: values = functions.map(\.length)
        case .complexFunction: values = functions.map(\.complexity)
        case .manyParameters: values = functions.map(\.parameters)
        default: return nil
        }
        guard let largest = values.max() else { return nil }
        let floor = warning - max(1, warning / 20)
        return AuditRuleStanding(largest: largest, nearLimit: values.reduce(0) { $0 + ($1 >= floor && $1 <= warning ? 1 : 0) })
    }
}
