import Foundation

// MARK: - A problem

/// Where a problem is.
public struct AuditProblemSite: Equatable, Sendable {
    /// The file, or "" for a problem of the project as a whole.
    public let path: String
    /// 1-based line, or 0 for the whole file.
    public let line: Int
    /// The function, type or layers, or "".
    public let symbol: String
    /// The line of code, trimmed, or "".
    public let snippet: String

    /// A place in `path`; the defaults mean the file as a whole.
    public init(path: String, line: Int = 0, symbol: String = "", snippet: String = "") {
        self.path = path
        self.line = line
        self.symbol = symbol
        self.snippet = snippet
    }
}

/// What a rule found at a place.
public struct AuditReading: Equatable, Sendable {
    public let level: AuditLevel
    /// The measured number, when the rule has one.
    public let value: Int?
    /// What was found, in words.
    public let detail: String

    /// A finding of `level`, with the number behind it if the rule measures one.
    public init(level: AuditLevel, value: Int? = nil, detail: String) {
        self.level = level
        self.value = value
        self.detail = detail
    }
}

/// One place that breaks one rule: what the feed, the lists, the marks in the code and a plan are made of.
public struct AuditProblem: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let rule: AuditRule
    /// The file, or "" for a problem of the project as a whole (a cycle between layers).
    public let path: String
    /// 1-based line, or 0 for a problem of the whole file.
    public let line: Int
    /// The function, type or layers the problem belongs to, or "".
    public let symbol: String
    public let level: AuditLevel
    /// The measured number, when the rule has one.
    public let value: Int?
    /// What was found, in words: "complexity 41, limit 10".
    public let detail: String
    /// The line of code, trimmed, or "".
    public let snippet: String
    /// Tells apart several problems of one rule in one symbol, in the order of their lines.
    public let ordinal: Int

    /// A problem of `rule` at `site`; `ordinal` is set when the problems of a file are numbered.
    public init(rule: AuditRule, at site: AuditProblemSite, found reading: AuditReading, ordinal: Int = 0) {
        self.rule = rule
        path = site.path
        line = site.line
        symbol = site.symbol
        snippet = site.snippet
        level = reading.level
        value = reading.value
        detail = reading.detail
        self.ordinal = ordinal
    }

    private var site: AuditProblemSite { AuditProblemSite(path: path, line: line, symbol: symbol, snippet: snippet) }
    private var reading: AuditReading { AuditReading(level: level, value: value, detail: detail) }

    /// The same problem with its place among the problems of one rule in one symbol.
    func numbered(_ ordinal: Int) -> AuditProblem {
        AuditProblem(rule: rule, at: site, found: reading, ordinal: ordinal)
    }

    /// The problem as it is drawn once it is gone: at the level "ok", without its line of code.
    public func asFixed() -> AuditProblem {
        AuditProblem(rule: rule, at: AuditProblemSite(path: path, line: line, symbol: symbol),
                     found: AuditReading(level: .ok, value: value, detail: detail), ordinal: ordinal)
    }

    /// Stays the same while lines above the problem are added or removed, so a run can say what is new and what is gone.
    public var key: String { "\(rule.rawValue)|\(path)|\(symbol)|\(ordinal)" }
    public var id: String { key }
    public var group: AuditRuleGroup { rule.group }
    /// "path:line", or the path alone, or the symbol for a problem with no file.
    public var place: String { path.isEmpty ? symbol : line > 0 ? "\(path):\(line)" : path }
    /// What the problem is called in a list.
    public var title: String {
        switch rule {
        case .complexFunction, .longFunction, .deepNesting, .manyParameters, .largeType:
            return symbol.isEmpty ? rule.title : "\(symbol): \(detail)"
        case .largeFile, .hotspot:
            return "\((path as NSString).lastPathComponent): \(detail)"
        case .dependsOutward, .pureLayer, .layerCycle, .toolDuplicate, .toolUnused, .toolSwiftLint, .toolESLint:
            return detail
        default:
            return symbol.isEmpty ? "\(rule.title): \(detail)" : "\(rule.title) in \(symbol)"
        }
    }
}

/// How one check differs from the one before it.
public struct AuditProblemChange: Equatable, Sendable {
    public var appeared: [AuditProblem] = []
    /// Still there, with a higher number than before.
    public var worse: [(before: AuditProblem, after: AuditProblem)] = []
    public var fixed: [AuditProblem] = []

    public var isEmpty: Bool { appeared.isEmpty && worse.isEmpty && fixed.isEmpty }

    /// The tuples of `worse` are compared element by element.
    public static func == (lhs: AuditProblemChange, rhs: AuditProblemChange) -> Bool {
        lhs.appeared == rhs.appeared && lhs.fixed == rhs.fixed
            && lhs.worse.map(\.before) == rhs.worse.map(\.before) && lhs.worse.map(\.after) == rhs.worse.map(\.after)
    }

    /// What appeared, grew and went away between two lists of problems, matched by their keys.
    public static func between(_ before: [AuditProblem], _ after: [AuditProblem]) -> AuditProblemChange {
        let old = Dictionary(before.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let new = Dictionary(after.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        var change = AuditProblemChange()
        for problem in after {
            guard let was = old[problem.key] else { change.appeared.append(problem); continue }
            if let value = problem.value, let earlier = was.value, value > earlier { change.worse.append((was, problem)) }
        }
        change.fixed = before.filter { new[$0.key] == nil }
        return change
    }
}
