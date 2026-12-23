import Foundation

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

    public var group: AuditRuleGroup {
        switch self {
        case .swallowedError, .forcedUnwrap: return .safety
        case .dependsOutward, .pureLayer, .layerCycle: return .architecture
        case .hotspot, .complexFunction, .longFunction, .deepNesting, .manyParameters, .largeFile, .largeType: return .cleanCode
        case .repeatedBlock: return .redundancy
        case .undocumentedPublic: return .documentation
        }
    }

    public var title: String {
        switch self {
        case .swallowedError: return "Error swallowed"
        case .forcedUnwrap: return "Forced unwrap, cast or try"
        case .dependsOutward: return "Inner layer depends on an outer one"
        case .pureLayer: return "Pure layer uses a framework"
        case .layerCycle: return "Cycle between layers"
        case .hotspot: return "Complex file that changes often"
        case .complexFunction: return "Function too complex"
        case .longFunction: return "Function too long"
        case .deepNesting: return "Nesting too deep"
        case .manyParameters: return "Too many parameters"
        case .largeFile: return "File too large"
        case .largeType: return "Type too large"
        case .repeatedBlock: return "Repeated block"
        case .undocumentedPublic: return "Public declaration without a comment"
        }
    }

    /// Why a problem of this rule matters, in one sentence the person reads beside it.
    public var why: String {
        switch self {
        case .swallowedError: return "A failure disappears here: nothing is reported and the code goes on as if it had worked."
        case .forcedUnwrap: return "If the value is missing or the call fails, the program stops instead of handling it."
        case .dependsOutward: return "Once an inner layer knows an outer one, neither can change or be tested alone."
        case .pureLayer: return "A layer declared pure must stay free of UI and system frameworks, or it cannot be reused or tested without them."
        case .layerCycle: return "Layers that depend on each other are one layer: no part can be understood or replaced separately."
        case .hotspot: return "Complex code that is edited every week is where the next bug comes from; fix these first."
        case .complexFunction: return "With this many branches a change breaks a case nobody remembered, and a test cannot cover them all."
        case .longFunction: return "A function this long does several jobs; each edit risks the others."
        case .deepNesting: return "Conditions inside conditions hide which case a line belongs to."
        case .manyParameters: return "Callers mix the arguments up; the ones that always travel together are one value."
        case .largeFile: return "A file this size is edited by every task and cannot be read in one go, by a person or an assistant."
        case .largeType: return "A type this size has more than one reason to change."
        case .repeatedBlock: return "A fix made in one copy is missed in the others."
        case .undocumentedPublic: return "A public declaration is a promise to its callers; without a comment they guess what it does."
        }
    }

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

    public init(off: [String] = [], limits: [String: [Int]] = [:], ignored: [String] = [], ignoredPaths: [String] = []) {
        self.off = off
        self.limits = limits
        self.ignored = ignored
        self.ignoredPaths = ignoredPaths
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        off = try container.decodeIfPresent([String].self, forKey: .off) ?? []
        limits = try container.decodeIfPresent([String: [Int]].self, forKey: .limits) ?? [:]
        ignored = try container.decodeIfPresent([String].self, forKey: .ignored) ?? []
        ignoredPaths = try container.decodeIfPresent([String].self, forKey: .ignoredPaths) ?? []
    }

    /// Whether a problem is shown: its rule is on, and neither it nor its folder is ignored.
    public func shows(_ problem: AuditProblem) -> Bool {
        isOn(problem.rule) && !ignored.contains(problem.key)
            && !ignoredPaths.contains { problem.path == $0 || problem.path.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }
    }

    public func isOn(_ rule: AuditRule) -> Bool { !off.contains(rule.rawValue) }

    public func limit(_ rule: AuditRule) -> AuditLimit? {
        guard let base = rule.defaultLimit else { return nil }
        guard let own = limits[rule.rawValue], own.count == 2, own[0] >= 0, own[1] >= own[0] else { return base }
        return AuditLimit(warning: own[0], high: own[1])
    }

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

// MARK: - A problem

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

    public init(rule: AuditRule, path: String, line: Int, symbol: String, level: AuditLevel, value: Int? = nil,
                detail: String, snippet: String = "", ordinal: Int = 0) {
        self.rule = rule
        self.path = path
        self.line = line
        self.symbol = symbol
        self.level = level
        self.value = value
        self.detail = detail
        self.snippet = snippet
        self.ordinal = ordinal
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
        case .dependsOutward, .pureLayer, .layerCycle:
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

    public static func == (lhs: AuditProblemChange, rhs: AuditProblemChange) -> Bool {
        lhs.appeared == rhs.appeared && lhs.fixed == rhs.fixed
            && lhs.worse.map(\.before) == rhs.worse.map(\.before) && lhs.worse.map(\.after) == rhs.worse.map(\.after)
    }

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

// MARK: - Checking

/// Finds the problems of a project from what a run measured (REQ-011). Pure: the same input gives the same list.
public enum AuditScan {
    /// What scanning one file needs besides its text.
    public struct FileInput: Sendable {
        public let measurement: AuditFileMeasurement
        public let text: String

        public init(measurement: AuditFileMeasurement, text: String) {
            self.measurement = measurement
            self.text = text
        }
    }

    /// The problems that can be told from one file alone. Test files are checked for size and complexity only.
    public static func file(_ input: FileInput, settings: AuditRuleSettings = AuditRuleSettings()) -> [AuditProblem] {
        let file = input.measurement.file
        var found: [AuditProblem] = []
        func add(_ rule: AuditRule, line: Int, symbol: String, value: Int, unit: String) {
            guard settings.isOn(rule), let limit = settings.limit(rule) else { return }
            let level = limit.level(of: value)
            guard level > .ok else { return }
            found.append(AuditProblem(rule: rule, path: file.path, line: line, symbol: symbol, level: level, value: value,
                                      detail: "\(unit) \(value), limit \(limit.warning)"))
        }
        add(.largeFile, line: 0, symbol: "", value: file.lines, unit: "lines")
        for type in input.measurement.types { add(.largeType, line: type.line, symbol: type.name, value: type.length, unit: "lines") }
        for function in input.measurement.functions {
            add(.complexFunction, line: function.line, symbol: function.name, value: function.complexity, unit: "complexity")
            add(.longFunction, line: function.line, symbol: function.name, value: function.length, unit: "lines")
            add(.manyParameters, line: function.line, symbol: function.name, value: function.parameters, unit: "parameters")
        }
        guard file.hasFunctionReader else { return numbered(found) }
        let language = StaticCodeLanguage.detect(path: file.path)
        let stripped = StaticDependencyTracer.stripCommentsAndStrings(input.text, language: language)
        let raw = input.text.components(separatedBy: "\n")
        let functions = zip(input.measurement.functions, input.measurement.lastLines).map { ($0.0, $0.1) }
        func symbol(at line: Int) -> String {
            functions.last { $0.0.line <= line && line <= $0.1 }?.0.name ?? ""
        }
        func snippet(_ line: Int) -> String {
            guard line >= 1, line <= raw.count else { return "" }
            return String(raw[line - 1].trimmingCharacters(in: .whitespaces).prefix(160))
        }
        if settings.isOn(.deepNesting), let limit = settings.limit(.deepNesting) {
            for (function, last) in functions {
                let depth = nesting(stripped, from: function.line, to: last, language: language)
                let level = limit.level(of: depth)
                if level > .ok {
                    found.append(AuditProblem(rule: .deepNesting, path: file.path, line: function.line, symbol: function.name,
                                              level: level, value: depth, detail: "levels \(depth), limit \(limit.warning)"))
                }
            }
        }
        guard !file.isTest else { return numbered(found) }
        let joined = Joined(stripped)
        if settings.isOn(.swallowedError) {
            for (line, what, level) in swallowedErrors(joined, language: language) {
                found.append(AuditProblem(rule: .swallowedError, path: file.path, line: line, symbol: symbol(at: line), level: level,
                                          detail: what, snippet: snippet(line)))
            }
        }
        if settings.isOn(.forcedUnwrap) {
            for (line, what) in forcedUnwraps(joined, lines: stripped, language: language) {
                found.append(AuditProblem(rule: .forcedUnwrap, path: file.path, line: line, symbol: symbol(at: line), level: .warning,
                                          detail: what, snippet: snippet(line)))
            }
        }
        if settings.isOn(.undocumentedPublic) {
            for (line, name) in undocumentedPublic(raw: raw, stripped: stripped, language: language) {
                found.append(AuditProblem(rule: .undocumentedPublic, path: file.path, line: line, symbol: name, level: .warning,
                                          detail: "no comment says what it is for", snippet: snippet(line)))
            }
        }
        return numbered(found)
    }

    /// Gives the problems of one rule in one symbol their ordinals, in line order.
    static func numbered(_ problems: [AuditProblem]) -> [AuditProblem] {
        var seen: [String: Int] = [:]
        return problems.sorted { ($0.line, $0.rule.rawValue) < ($1.line, $1.rule.rawValue) }.map { problem in
            let base = "\(problem.rule.rawValue)|\(problem.path)|\(problem.symbol)"
            let ordinal = seen[base, default: 0]
            seen[base] = ordinal + 1
            return AuditProblem(rule: problem.rule, path: problem.path, line: problem.line, symbol: problem.symbol, level: problem.level,
                                value: problem.value, detail: problem.detail, snippet: problem.snippet, ordinal: ordinal)
        }
    }

    // MARK: Text rules

    private static let braceLanguages: Set<StaticCodeLanguage> = {
        var all: Set<StaticCodeLanguage> = [.swift, .javascript, .typescript]
        for name in ["go", "rust", "java", "kotlin", "csharp", "c", "cpp", "objectiveC", "objc"] {
            if let language = StaticCodeLanguage(rawValue: name) { all.insert(language) }
        }
        return all
    }()

    /// The deepest level of blocks inside a function's body: 1 is code directly in the body.
    static func nesting(_ stripped: [String], from start: Int, to end: Int, language: StaticCodeLanguage) -> Int {
        guard start >= 1, end <= stripped.count, start <= end else { return 0 }
        if language.rawValue == "python" {
            func indent(_ line: String) -> Int? {
                guard line.contains(where: { !$0.isWhitespace }) else { return nil }
                return line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            }
            guard let base = indent(stripped[start - 1]) else { return 0 }
            let inner = stripped[start..<end].compactMap(indent).filter { $0 > base }
            guard let unit = inner.min().map({ $0 - base }), unit > 0 else { return 0 }
            return (inner.max() ?? base).advanced(by: -base) / unit
        }
        guard braceLanguages.contains(language) else { return 0 }
        var depth = 0, deepest = 0
        for line in stripped[(start - 1)..<end] {
            for byte in line.utf8 {
                if byte == 0x7B { depth += 1; deepest = max(deepest, depth) } else if byte == 0x7D { depth -= 1 }
            }
        }
        return deepest
    }

    private static func regex(_ pattern: String) -> NSRegularExpression {
        // The patterns are literals of this file; one that does not compile is a programming error found by the tests.
        (try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])) ?? NSRegularExpression()
    }

    /// A catch that names a cancellation is left out: stopping quietly when the work was cancelled is not a lost failure.
    private static let emptyCatch = regex(#"(?<!\.)\bcatch\b(?![^{};]*(?:Cancell?ation|Cancell?ed|Abort))[^{};]*\{\s*\}"#)
    private static let emptyPromiseCatch = regex(#"\.catch\s*\(\s*(?:\(\s*\w*\s*\)|\w+)\s*=>\s*\{\s*\}\s*\)"#)
    private static let discardedTry = regex(#"^\s*(?:_\s*=\s*)?try\?\s(?!\s*await\s+Task\.sleep)"#)
    private static let pythonPass = regex(#"^\s*except\b[^:\n]*:\s*(?:\n\s*)?pass\s*$"#)
    private static let goEmptyCheck = regex(#"\bif\s+err\s*!=\s*nil\s*\{\s*\}"#)
    private static let swiftForced = regex(#"\btry!|\bas!|[A-Za-z0-9_\)\]]!(?![=A-Za-z0-9_])"#)
    /// An implicitly unwrapped type in a declaration (`navigation: WKNavigation!`): the API being implemented asks for it.
    private static let swiftUnwrappedType = regex(#":\s*[A-Za-z_][A-Za-z0-9_.<>\[\]]*!"#)
    private static let kotlinForced = regex(#"!!"#)
    private static let rustForced = regex(#"\.(?:unwrap|expect)\s*\("#)
    private static let swiftPublic = regex(#"^\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:public|open)\s+(?:(?:final|static|class|override|nonisolated|mutating|indirect|convenience|required)\s+)*(?:func|init|struct|class|enum|protocol|actor)\b\s*([A-Za-z_][A-Za-z0-9_]*)?"#)

    /// The comment- and string-free text of a file as one string, with where each line starts in it.
    struct Joined {
        let text: NSString
        let starts: [Int]

        init(_ stripped: [String]) {
            let joined = stripped.joined(separator: "\n")
            var starts: [Int] = [0]
            var offset = 0
            for unit in joined.utf16 {
                offset += 1
                if unit == 0x0A { starts.append(offset) }
            }
            text = joined as NSString
            self.starts = starts
        }
    }

    private static func matches(_ expression: NSRegularExpression, in joined: Joined) -> [Int] {
        let starts = joined.starts
        return expression.matches(in: joined.text as String, range: NSRange(location: 0, length: joined.text.length)).map { match in
            // Binary search for the line that holds the match's first character.
            var low = 0, high = starts.count - 1
            while low < high {
                let middle = (low + high + 1) / 2
                if starts[middle] <= match.range.location { low = middle } else { high = middle - 1 }
            }
            return low + 1
        }
    }

    static func swallowedErrors(_ stripped: Joined, language: StaticCodeLanguage) -> [(line: Int, what: String, level: AuditLevel)] {
        var found: [(Int, String, AuditLevel)] = []
        switch language.rawValue {
        case "python":
            found += matches(pythonPass, in: stripped).map { ($0, "the except block only passes", .high) }
        case "go":
            found += matches(goEmptyCheck, in: stripped).map { ($0, "the error check is empty", .high) }
        case "rust":
            break
        default:
            found += matches(emptyCatch, in: stripped).map { ($0, "the catch block is empty", .high) }
            if language == .javascript || language == .typescript {
                found += matches(emptyPromiseCatch, in: stripped).map { ($0, "the promise's catch does nothing", .high) }
            }
            if language == .swift {
                found += matches(discardedTry, in: stripped).map { ($0, "try? drops the error and the result", .warning) }
            }
        }
        return found.sorted { $0.0 < $1.0 }
    }

    static func forcedUnwraps(_ joined: Joined, lines stripped: [String], language: StaticCodeLanguage) -> [(line: Int, what: String)] {
        let expression: NSRegularExpression
        switch language.rawValue {
        case "swift": expression = swiftForced
        case "kotlin": expression = kotlinForced
        case "rust": expression = rustForced
        default: return []
        }
        var joined = joined
        if language == .swift {
            let text = swiftUnwrappedType.stringByReplacingMatches(in: joined.text as String, range: NSRange(location: 0, length: joined.text.length),
                                                                   withTemplate: "")
            // Only spaces and names are removed, never a newline: the lines keep their numbers.
            joined = Joined(text.components(separatedBy: "\n"))
        }
        var lines: [Int] = []
        // One problem a line: three forced values in one expression are one place to fix.
        for line in matches(expression, in: joined) where lines.last != line { lines.append(line) }
        return lines.map { line in
            let text = line <= stripped.count ? stripped[line - 1] : ""
            let what = text.contains("try!") ? "try! stops the program on an error"
                : text.contains("as!") ? "as! stops the program on another type"
                : language.rawValue == "rust" ? "unwrap stops the program on a missing value"
                : "the value is used as if it could not be missing"
            return (line, what)
        }
    }

    /// Public types and functions of a Swift file with no documentation comment above them.
    static func undocumentedPublic(raw: [String], stripped: [String], language: StaticCodeLanguage) -> [(line: Int, name: String)] {
        guard language == .swift else { return [] }
        var found: [(Int, String)] = []
        for (index, line) in stripped.enumerated() where index < raw.count && (line.contains("public ") || line.contains("open ")) {
            let range = NSRange(location: 0, length: (line as NSString).length)
            guard let match = swiftPublic.firstMatch(in: line, range: range) else { continue }
            // The lines above, past attributes on their own lines.
            var above = index - 1
            while above >= 0, raw[above].trimmingCharacters(in: .whitespaces).hasPrefix("@") { above -= 1 }
            let previous = above >= 0 ? raw[above].trimmingCharacters(in: .whitespaces) : ""
            if previous.hasPrefix("///") || previous.hasSuffix("*/") { continue }
            let nameRange = match.range(at: 1)
            let name = nameRange.location == NSNotFound ? "init" : (line as NSString).substring(with: nameRange)
            found.append((index + 1, name))
        }
        return found
    }

    // MARK: Project rules

    /// The problems that need the whole project: the dependency rule, hotspots and repeated blocks.
    public static func project(run: AuditRun, texts: [String: String], settings: AuditRuleSettings = AuditRuleSettings()) -> [AuditProblem] {
        var found: [AuditProblem] = []
        if let layers = run.layers {
            for violation in layers.violations {
                let rule: AuditRule = violation.rule == .pure ? .pureLayer : .dependsOutward
                guard settings.isOn(rule) else { continue }
                let detail = violation.rule == .pure ? "\(violation.from) \(violation.what)"
                    : "\(violation.layers): \((violation.path as NSString).lastPathComponent) \(violation.what)"
                found.append(AuditProblem(rule: rule, path: violation.path, line: violation.line, symbol: "\(violation.layers)|\(violation.what)",
                                          level: .high, detail: detail))
            }
            if settings.isOn(.layerCycle) {
                for cycle in layers.cycles {
                    let names = cycle.joined(separator: " → ")
                    found.append(AuditProblem(rule: .layerCycle, path: "", line: 0, symbol: names, level: .high,
                                              detail: "The layers depend on each other: \(names)"))
                }
            }
        }
        if settings.isOn(.hotspot), let limit = settings.limit(.hotspot) {
            for file in run.files where !file.isTest && file.complexity >= AuditRule.hotspotComplexity {
                let commits = run.churn[file.path]?.commits[AuditPeriod.twelveMonths.rawValue] ?? 0
                let level = limit.level(of: commits)
                guard level > .ok else { continue }
                found.append(AuditProblem(rule: .hotspot, path: file.path, line: 0, symbol: "", level: level, value: commits,
                                          detail: "\(commits) changes in 12 months, complexity \(file.complexity)"))
            }
        }
        if settings.isOn(.repeatedBlock), let limit = settings.limit(.repeatedBlock) {
            let production = Set(run.files.filter { !$0.isTest && $0.hasFunctionReader }.map(\.path))
            for block in repeatedBlocks(texts.filter { production.contains($0.key) }, minimum: limit.warning + 1) {
                found.append(AuditProblem(rule: .repeatedBlock, path: block.path, line: block.line, symbol: "\(block.otherPath)",
                                          level: limit.level(of: block.lines), value: block.lines,
                                          detail: "\(block.lines) lines also in \(block.otherPath):\(block.otherLine)"))
            }
        }
        return numbered(found)
    }

    public struct RepeatedBlock: Equatable, Sendable {
        public let path: String
        public let line: Int
        public let otherPath: String
        public let otherLine: Int
        /// Lines of code the two places share, blank and punctuation-only lines not counted.
        public let lines: Int
    }

    /// Blocks of at least `minimum` identical code lines that occur in two places. Each pair is reported once, at the
    /// place that sorts first. Lines are compared trimmed; blank, comment and punctuation-only lines are skipped.
    public static func repeatedBlocks(_ texts: [String: String], minimum: Int) -> [RepeatedBlock] {
        guard minimum > 1 else { return [] }
        struct Line { let number: Int; let hash: Int }
        var files: [(path: String, lines: [Line])] = []
        for path in texts.keys.sorted() {
            guard let text = texts[path] else { continue }
            let code = StaticDependencyTracer.stripCommentsOnly(text, language: StaticCodeLanguage.detect(path: path))
            var lines: [Line] = []
            for (index, line) in code.enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
                // An import list repeats in every file and is not a block of logic.
                if trimmed.hasPrefix("import ") || trimmed.hasPrefix("#include") || trimmed.hasPrefix("from ") || trimmed.hasPrefix("using ") { continue }
                lines.append(Line(number: index + 1, hash: trimmed.hashValue))
            }
            if lines.count >= minimum { files.append((path, lines)) }
        }
        struct Place: Hashable { let file: Int; let index: Int }
        var windows: [Int: [Place]] = [:]
        for (fileIndex, file) in files.enumerated() {
            for start in 0...(file.lines.count - minimum) {
                var hasher = Hasher()
                for offset in 0..<minimum { hasher.combine(file.lines[start + offset].hash) }
                windows[hasher.finalize(), default: []].append(Place(file: fileIndex, index: start))
            }
        }
        var found: [RepeatedBlock] = []
        var covered: Set<Place> = []
        for (fileIndex, file) in files.enumerated() {
            var start = 0
            while start <= file.lines.count - minimum {
                let here = Place(file: fileIndex, index: start)
                var hasher = Hasher()
                for offset in 0..<minimum { hasher.combine(file.lines[start + offset].hash) }
                // The first other place after this one: a pair is reported from its first place only.
                let others = (windows[hasher.finalize()] ?? []).filter {
                    ($0.file, $0.index) > (fileIndex, start) && ($0.file != fileIndex || $0.index >= start + minimum)
                }
                guard !covered.contains(here), let other = others.first else { start += 1; continue }
                let otherLines = files[other.file].lines
                var length = 0
                while start + length < file.lines.count, other.index + length < otherLines.count,
                      file.lines[start + length].hash == otherLines[other.index + length].hash,
                      other.file != fileIndex || start + length < other.index { length += 1 }
                guard length >= minimum else { start += 1; continue }
                for offset in 0..<length { covered.insert(Place(file: other.file, index: other.index + offset)) }
                found.append(RepeatedBlock(path: file.path, line: file.lines[start].number, otherPath: files[other.file].path,
                                           otherLine: otherLines[other.index].number, lines: length))
                start += length
            }
        }
        return found
    }

    /// Every problem of a run, worst first: by group, level, then place.
    /// Where to start in a project that has many problems: the serious ones, safety and architecture first, and inside a
    /// kind the files that change most (a problem in code nobody touches can wait).
    public static func startingPoints(_ problems: [AuditProblem], churn: [String: AuditChurn], limit: Int = 8) -> [AuditProblem] {
        let groups = AuditRuleGroup.allCases
        func changes(_ problem: AuditProblem) -> Int { churn[problem.path]?.commits[AuditPeriod.twelveMonths.rawValue] ?? 0 }
        let serious = problems.filter { $0.level == .high }.sorted {
            let left = (groups.firstIndex(of: $0.group) ?? 0, -changes($0), -($0.value ?? 0), $0.path, $0.line)
            let right = (groups.firstIndex(of: $1.group) ?? 0, -changes($1), -($1.value ?? 0), $1.path, $1.line)
            return left < right
        }
        // One file does not fill the list: at most two places of each.
        var perFile: [String: Int] = [:]
        var chosen: [AuditProblem] = []
        for problem in serious where chosen.count < limit {
            guard perFile[problem.path, default: 0] < 2 else { continue }
            perFile[problem.path, default: 0] += 1
            chosen.append(problem)
        }
        return chosen
    }

    public static func ordered(_ problems: [AuditProblem]) -> [AuditProblem] {
        let groups = AuditRuleGroup.allCases
        return problems.sorted {
            let left = (groups.firstIndex(of: $0.group) ?? 0, -$0.level.rawValue, -($0.value ?? 0), $0.path, $0.line)
            let right = (groups.firstIndex(of: $1.group) ?? 0, -$1.level.rawValue, -($1.value ?? 0), $1.path, $1.line)
            return left < right
        }
    }
}

// MARK: - A check that remembers (REQ-012)

/// What a check keeps between two looks at a project, so that the next one measures only the files that changed.
public struct AuditCheckState: Sendable {
    public internal(set) var texts: [String: String] = [:]
    public internal(set) var measurements: [String: AuditFileMeasurement] = [:]
    var fileProblems: [String: [AuditProblem]] = [:]
    /// The limits the kept problems were found with.
    var limits: [String: [Int]] = [:]

    public init() {}

    public var files: [AuditFile] { measurements.values.map(\.file).sorted { $0.path < $1.path } }
}

public enum AuditCheck {
    /// Brings `state` up to `texts`: files that are new or changed are measured and scanned, files that are gone are
    /// dropped. Returns the paths that differ from before. Rules that are off are still found; `AuditRuleSettings.shows`
    /// decides what is shown.
    @discardableResult
    public static func update(_ state: inout AuditCheckState, texts: [String: String], settings: AuditRuleSettings) async -> Set<String> {
        let every = AuditRuleSettings(limits: settings.limits)
        if state.limits != settings.limits {
            state.fileProblems = [:]
            state.limits = settings.limits
        }
        var changed = Set(state.texts.keys).subtracting(texts.keys)
        for path in changed {
            state.measurements[path] = nil
            state.fileProblems[path] = nil
        }
        let stale = texts.keys.filter { state.texts[$0] != texts[$0] || state.measurements[$0] == nil }.sorted()
        let rescan = texts.keys.filter { state.fileProblems[$0] == nil }.sorted()
        changed.formUnion(stale)
        let known = state.measurements
        let staleSet = Set(stale)
        let work = Array(Set(stale).union(rescan)).sorted()
        let chunkSize = max(8, work.count / max(1, ProcessInfo.processInfo.activeProcessorCount * 2) + 1)
        typealias Done = (path: String, measurement: AuditFileMeasurement?, problems: [AuditProblem])
        await withTaskGroup(of: [Done].self) { group in
            for start in stride(from: 0, to: work.count, by: chunkSize) {
                let chunk = Array(work[start..<min(start + chunkSize, work.count)])
                group.addTask {
                    chunk.compactMap { path -> Done? in
                        guard !Task.isCancelled, let text = texts[path] else { return nil }
                        let measurement = staleSet.contains(path) ? CodeAudit.measure(path: path, text: text) : known[path]
                        guard let measurement else { return (path, nil, []) }
                        return (path, measurement, AuditScan.file(AuditScan.FileInput(measurement: measurement, text: text), settings: every))
                    }
                }
            }
            for await part in group {
                for done in part {
                    state.measurements[done.path] = done.measurement
                    state.fileProblems[done.path] = done.problems
                }
            }
        }
        state.texts = texts
        return changed
    }

    /// Puts what `state` holds into `run` (the measured files, the layers, every problem) and leaves the facts a look at
    /// the files cannot give (the commit, the change history) as they are.
    public static func apply(_ state: AuditCheckState, to run: inout AuditRun, rulesFile: Data?, settings: AuditRuleSettings) {
        let measured = state.measurements.values.sorted { $0.file.path < $1.file.path }
        run.files = measured.map(\.file)
        run.functions = measured.flatMap(\.functions)
        run.types = measured.flatMap(\.types)
        run.limits = settings.limits
        let dependencies = AuditLayers.read(texts: state.texts, types: run.types)
        run.checkLayers(rulesFile: rulesFile, dependencies: dependencies)
        if let components = run.components {
            var rules: AuditRules?
            if let rulesFile, case .success(let parsed) = AuditRules.parse(rulesFile) { rules = parsed }
            run.architecture = AuditArchitecture.make(files: run.files, dependencies: dependencies, rules: rules,
                                                      components: AuditComponents.Index(components))
        }
        var every = settings
        every.off = []
        let ofFiles = state.fileProblems.keys.sorted().flatMap { state.fileProblems[$0] ?? [] }
        run.problems = AuditScan.ordered(ofFiles + AuditScan.project(run: run, texts: state.texts, settings: every))
    }
}
