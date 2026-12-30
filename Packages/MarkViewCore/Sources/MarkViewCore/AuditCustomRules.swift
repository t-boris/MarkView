import Foundation

/// A rule the person wrote for one project: a pattern the audit looks for itself, or a sentence the assistant checks.
public struct AuditCustomRule: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        /// A regular expression over the lines of the code; every match breaks the rule.
        case pattern
        /// A rule in words ("errors of the API are always logged"); only the assistant can check it.
        case words
    }

    public var id: String
    public var title: String
    public var kind: Kind
    /// The pattern, or the rule in words.
    public var statement: String
    /// Folders or files the rule is about, project-relative; empty means all of them.
    public var paths: [String]
    public var enabled: Bool

    public init(id: String = UUID().uuidString, title: String, kind: Kind, statement: String, paths: [String] = [], enabled: Bool = true) {
        self.id = id
        self.title = title
        self.kind = kind
        self.statement = statement
        self.paths = paths
        self.enabled = enabled
    }

    /// Whether the rule is about `path`.
    public func covers(_ path: String) -> Bool { paths.isEmpty || paths.contains { AuditRuleSettings.path(path, isIn: $0) } }

    /// What a check of the rule answers for: its kind, what it says and where it looks. The places a check found belong to
    /// the rule only while this is the same; its name and whether it is on do not change what breaks it.
    public var checkedText: String { ([kind.rawValue, statement] + paths).joined(separator: "\n") }
}

/// One place that breaks a rule of the person's own.
public struct AuditCustomViolation: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let rule: String
    public let path: String
    public let line: Int
    /// The line of code, or what the assistant saw there.
    public let note: String

    public init(rule: String, path: String, line: Int, note: String) {
        self.rule = rule
        self.path = path
        self.line = line
        self.note = note
    }

    public var id: String { "\(rule)|\(path)|\(line)" }
}

/// The person's own rules of one project; kept in the project folder and committed with the code.
public struct AuditCustomRules: Codable, Equatable, Sendable {
    public static let fileName = "audit-custom-rules.json"
    /// The most places one rule reports; more says the rule is too wide, not that there is more to read.
    public static let limit = 200

    public var rules: [AuditCustomRule]

    public init(rules: [AuditCustomRule] = []) { self.rules = rules }

    /// The places the pattern rules find in `texts` (path → text). A pattern that does not compile finds nothing.
    public func matches(in texts: [String: String]) -> [AuditCustomViolation] {
        rules.filter { $0.enabled && $0.kind == .pattern }.flatMap { rule -> [AuditCustomViolation] in
            guard let pattern = try? NSRegularExpression(pattern: rule.statement) else { return [] }
            var found: [AuditCustomViolation] = []
            for path in texts.keys.sorted() where rule.covers(path) {
                for (number, line) in (texts[path] ?? "").split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                    let line = String(line)
                    guard pattern.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil else { continue }
                    found.append(.init(rule: rule.id, path: path, line: number + 1,
                                       note: String(line.trimmingCharacters(in: .whitespaces).prefix(160))))
                    if found.count == Self.limit { return found }
                }
            }
            return found
        }
    }
}

/// One thing the assistant proposes to do about the rules; the person takes it or not.
public struct AuditRuleSuggestion: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case missing, contradiction, noise, advice }
    public enum Action: String, Codable, CaseIterable, Sendable {
        case addWords, addPattern, turnOff, turnOn, setLimit, rewrite, none
    }

    public var id: String
    public var kind: Kind
    public var title: String
    public var why: String
    public var action: Action
    /// The built-in rule or the person's rule the action is about.
    public var rule: String
    /// The rule in words or the pattern, for adding and rewriting.
    public var statement: String
    public var warning: Int
    public var high: Int

    public init(id: String = UUID().uuidString, kind: Kind, title: String, why: String, action: Action, rule: String = "",
                statement: String = "", warning: Int = 0, high: Int = 0) {
        self.id = id
        self.kind = kind
        self.title = title
        self.why = why
        self.action = action
        self.rule = rule
        self.statement = statement
        self.warning = warning
        self.high = high
    }

    /// Makes the proposed change. False when it cannot be made: nothing to change, or a rule that is not there.
    public func apply(to settings: inout AuditRuleSettings, custom: inout AuditCustomRules) -> Bool {
        switch action {
        case .addWords, .addPattern:
            guard !statement.isEmpty else { return false }
            custom.rules.append(AuditCustomRule(title: title, kind: action == .addWords ? .words : .pattern, statement: statement))
        case .rewrite:
            guard !statement.isEmpty, let index = custom.rules.firstIndex(where: { $0.id == rule }) else { return false }
            custom.rules[index].statement = statement
        case .turnOff, .turnOn:
            if let builtIn = AuditRule(rawValue: rule) {
                settings.set(builtIn, on: action == .turnOn)
            } else if let index = custom.rules.firstIndex(where: { $0.id == rule }) {
                custom.rules[index].enabled = action == .turnOn
            } else { return false }
        case .setLimit:
            guard let builtIn = AuditRule(rawValue: rule), builtIn.defaultLimit != nil, warning > 0, high >= warning else { return false }
            settings.set(builtIn, warning: warning, high: high)
        case .none:
            return false
        }
        return true
    }
}
