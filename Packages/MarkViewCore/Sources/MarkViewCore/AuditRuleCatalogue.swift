
// MARK: - The rule catalogue (REQ-011)

/// The kinds of rules, in the order the Audit shows them and a plan fixes them.
public enum AuditRuleGroup: String, Codable, CaseIterable, Sendable {
    case safety, architecture, cleanCode, redundancy, documentation

    public var title: String {
        switch self {
        case .safety: return "Safety"
        case .architecture: return "Architecture"
        case .cleanCode: return "Clean code"
        case .redundancy: return "Redundancy"
        case .documentation: return "Documentation"
        }
    }
}

/// Every rule the audit measures. A rule is checked from the text and the change history, with no assistant call.
public enum AuditRule: String, Codable, CaseIterable, Sendable {
    case swallowedError, forcedUnwrap
    case dependsOutward, pureLayer, layerCycle
    case hotspot, complexFunction, longFunction, deepNesting, manyParameters, largeFile, largeType
    case repeatedBlock
    case undocumentedPublic
    /// What an external tool the person turned on found (REQ-008): a clone, an unused declaration, a lint message.
    case toolDuplicate, toolUnused, toolSwiftLint, toolESLint

    public var group: AuditRuleGroup {
        switch self {
        case .swallowedError, .forcedUnwrap: return .safety
        case .dependsOutward, .pureLayer, .layerCycle: return .architecture
        case .hotspot, .complexFunction, .longFunction, .deepNesting, .manyParameters, .largeFile, .largeType: return .cleanCode
        case .repeatedBlock, .toolDuplicate, .toolUnused: return .redundancy
        case .undocumentedPublic: return .documentation
        case .toolSwiftLint, .toolESLint: return .cleanCode
        }
    }

    /// The external tool whose findings are the problems of this rule; nil for a rule the audit checks itself.
    public var tool: AuditTool? { AuditTool.allCases.first { $0.rule == self } }

    /// What a person reads about a rule.
    private struct Text {
        let title: String
        /// Why a problem of the rule matters.
        let why: String
    }

    private static let texts: [AuditRule: Text] = [
        .swallowedError: Text(title: "Error swallowed",
              why: "A failure disappears here: nothing is reported and the code goes on as if it had worked."),
        .forcedUnwrap: Text(title: "Forced unwrap, cast or try",
              why: "If the value is missing or the call fails, the program stops instead of handling it."),
        .dependsOutward: Text(title: "Inner layer depends on an outer one",
              why: "Once an inner layer knows an outer one, neither can change or be tested alone."),
        .pureLayer: Text(title: "Pure layer uses a framework",
              why: "A layer declared pure must stay free of UI and system frameworks, or it cannot be reused or tested without them."),
        .layerCycle: Text(title: "Cycle between layers",
              why: "Layers that depend on each other are one layer: no part can be understood or replaced separately."),
        .hotspot: Text(title: "Complex file that changes often",
              why: "Complex code that is edited every week is where the next bug comes from; fix these first."),
        .complexFunction: Text(title: "Function too complex",
              why: "With this many branches a change breaks a case nobody remembered, and a test cannot cover them all."),
        .longFunction: Text(title: "Function too long",
              why: "A function this long does several jobs; each edit risks the others."),
        .deepNesting: Text(title: "Nesting too deep",
              why: "Conditions inside conditions hide which case a line belongs to."),
        .manyParameters: Text(title: "Too many parameters",
              why: "Callers mix the arguments up; the ones that always travel together are one value."),
        .largeFile: Text(title: "File too large",
              why: "A file this size is edited by every task and cannot be read in one go, by a person or an assistant."),
        .largeType: Text(title: "Type too large",
              why: "A type this size has more than one reason to change."),
        .repeatedBlock: Text(title: "Repeated block",
              why: "A fix made in one copy is missed in the others."),
        .undocumentedPublic: Text(title: "Public declaration without a comment",
              why: "A public declaration is a promise to its callers; without a comment they guess what it does."),
        .toolDuplicate: Text(title: "Duplicated code (jscpd)",
              why: "A fix made in one copy is missed in the others."),
        .toolUnused: Text(title: "Unused Swift code (Periphery)",
              why: "Code nothing uses is still read, built and kept working by every change around it."),
        .toolSwiftLint: Text(title: "SwiftLint finding",
              why: "The project's lint rules are its agreed style and safety net; a place that breaks one is a place nobody checked."),
        .toolESLint: Text(title: "ESLint finding",
              why: "The project's lint rules are its agreed style and safety net; a place that breaks one is a place nobody checked."),
    ]

    private var text: Text {
        guard let text = Self.texts[self] else { preconditionFailure("every audit rule has its entry in AuditRule.texts") }
        return text
    }

    /// The rule's name in lists.
    public var title: String { text.title }

    /// Why a problem of this rule matters, in one sentence the person reads beside it.
    public var why: String { text.why }

    /// What the number of a problem counts, for "complexity 41, limit 10"; nil for a rule with no number.
    public var measure: String? {
        switch self {
        case .hotspot: return "changes in 12 months"
        case .complexFunction: return "complexity"
        case .longFunction: return "lines"
        case .deepNesting: return "levels"
        case .manyParameters: return "parameters"
        case .largeFile, .largeType: return "lines"
        case .repeatedBlock: return "repeated lines"
        default: return nil
        }
    }

    /// The conventional limits; nil for a rule that allows none.
    public var defaultLimit: AuditLimit? {
        switch self {
        case .hotspot: return AuditLimit(warning: 11, high: 23)
        case .complexFunction: return AuditThresholds.complexity
        case .longFunction: return AuditThresholds.functionLength
        case .deepNesting: return AuditLimit(warning: 4, high: 6)
        case .manyParameters: return AuditThresholds.parameters
        case .largeFile: return AuditThresholds.fileLines
        case .largeType: return AuditThresholds.typeLines
        case .repeatedBlock: return AuditLimit(warning: 19, high: 49)
        default: return nil
        }
    }

    /// The summed complexity a file needs, besides its changes, to be a hotspot.
    public static let hotspotComplexity = 100
}

/// What the person changed in the catalogue for one project: rules turned off and limits of their own.
public struct AuditRuleSettings: Codable, Equatable, Sendable {
    public var off: [String]
    /// Rule -> [warning, high].
    public var limits: [String: [Int]]
    /// Keys of the problems the person chose to ignore.
    public var ignored: [String]
    /// Folders (or files) the audit reports nothing in, project-relative.
    public var ignoredPaths: [String]
    /// Rule -> folders (or files) that one rule reports nothing in.
    public var exempt: [String: [String]] = [:]

    /// Settings that change nothing, unless a part is given.
    public init(off: [String] = [], limits: [String: [Int]] = [:], ignored: [String] = [], ignoredPaths: [String] = []) {
        self.off = off
        self.limits = limits
        self.ignored = ignored
        self.ignoredPaths = ignoredPaths
    }

    /// Reads saved settings; a key that is missing means nothing was changed there.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        off = try container.decodeIfPresent([String].self, forKey: .off) ?? []
        limits = try container.decodeIfPresent([String: [Int]].self, forKey: .limits) ?? [:]
        ignored = try container.decodeIfPresent([String].self, forKey: .ignored) ?? []
        ignoredPaths = try container.decodeIfPresent([String].self, forKey: .ignoredPaths) ?? []
        exempt = try container.decodeIfPresent([String: [String]].self, forKey: .exempt) ?? [:]
    }

    /// Whether `path` is `folderOrFile` or lies in it.
    public static func path(_ path: String, isIn folderOrFile: String) -> Bool {
        path == folderOrFile || path.hasPrefix(folderOrFile.hasSuffix("/") ? folderOrFile : folderOrFile + "/")
    }

    private func isExempt(_ problem: AuditProblem) -> Bool {
        exempt[problem.rule.rawValue]?.contains { Self.path(problem.path, isIn: $0) } == true
    }

    /// The problems of a list that are shown, in its order: `shows` for each, with the ignored keys looked up once.
    public func shown(_ problems: [AuditProblem]) -> [AuditProblem] {
        let ignored = Set(ignored)
        let off = Set(off)
        let folders = ignoredPaths.map { $0.hasSuffix("/") ? $0 : $0 + "/" }
        return problems.filter { problem in
            !off.contains(problem.rule.rawValue) && !ignored.contains(problem.key) && !isExempt(problem)
                && !ignoredPaths.contains(problem.path) && !folders.contains { problem.path.hasPrefix($0) }
        }
    }

    /// Whether a problem is shown: its rule is on, and neither it nor its folder is ignored.
    public func shows(_ problem: AuditProblem) -> Bool {
        isOn(problem.rule) && !ignored.contains(problem.key) && !isExempt(problem)
            && !ignoredPaths.contains { problem.path == $0 || problem.path.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }
    }

    /// Whether the project checks `rule`.
    public func isOn(_ rule: AuditRule) -> Bool { !off.contains(rule.rawValue) }

    /// The limits in force for `rule`: the project's own when they are usable, else the conventional ones.
    public func limit(_ rule: AuditRule) -> AuditLimit? {
        guard let base = rule.defaultLimit else { return nil }
        guard let own = limits[rule.rawValue], own.count == 2, own[0] >= 0, own[1] >= own[0] else { return base }
        return AuditLimit(warning: own[0], high: own[1])
    }

    /// Turns a rule on or off for the project.
    public mutating func set(_ rule: AuditRule, on: Bool) {
        off.removeAll { $0 == rule.rawValue }
        if !on { off.append(rule.rawValue) }
        off.sort()
    }

    /// Sets a rule's limits; the default limits remove the entry.
    public mutating func set(_ rule: AuditRule, warning: Int, high: Int) {
        guard let base = rule.defaultLimit else { return }
        let warning = max(0, warning), high = max(warning, high)
        limits[rule.rawValue] = warning == base.warning && high == base.high ? nil : [warning, high]
    }
}
