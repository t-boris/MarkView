
// MARK: - Checking

/// Finds the problems of a project from what a run measured (REQ-011). Pure: the same input gives the same list.
public enum AuditScan {
    /// What scanning one file needs besides its text.
    public struct FileInput: Sendable {
        public let measurement: AuditFileMeasurement
        public let text: String

        /// The measured file and the text it was measured from.
        public init(measurement: AuditFileMeasurement, text: String) {
            self.measurement = measurement
            self.text = text
        }
    }

    /// The problems that can be told from one file alone. Test files are checked for size and complexity only.
    public static func file(_ input: FileInput, settings: AuditRuleSettings = AuditRuleSettings()) -> [AuditProblem] {
        let file = input.measurement.file
        var found = sizeProblems(input.measurement, settings: settings)
        guard file.hasFunctionReader else { return numbered(found) }
        let source = ScannedSource(input)
        found += nestingProblems(source, settings: settings)
        if !file.isTest { found += textProblems(source, settings: settings) }
        return numbered(found)
    }

    /// The problem a measured number makes: nil when the rule is off or the number is within its limit.
    private static func limited(_ rule: AuditRule, value: Int, at site: AuditProblemSite, settings: AuditRuleSettings) -> AuditProblem? {
        guard settings.isOn(rule), let limit = settings.limit(rule) else { return nil }
        let level = limit.level(of: value)
        guard level > .ok else { return nil }
        let detail = "\(rule.measure ?? "") \(value), limit \(limit.warning)"
        return AuditProblem(rule: rule, at: site, found: AuditReading(level: level, value: value, detail: detail))
    }

    /// Files, types and functions that are over a limit of size or complexity.
    private static func sizeProblems(_ measurement: AuditFileMeasurement, settings: AuditRuleSettings) -> [AuditProblem] {
        let path = measurement.file.path
        var found = [limited(.largeFile, value: measurement.file.lines, at: AuditProblemSite(path: path), settings: settings)]
        found += measurement.types.map { type in
            limited(.largeType, value: type.length, at: AuditProblemSite(path: path, line: type.line, symbol: type.name), settings: settings)
        }
        for function in measurement.functions {
            let site = AuditProblemSite(path: path, line: function.line, symbol: function.name)
            found.append(limited(.complexFunction, value: function.complexity, at: site, settings: settings))
            found.append(limited(.longFunction, value: function.length, at: site, settings: settings))
            found.append(limited(.manyParameters, value: function.parameters, at: site, settings: settings))
        }
        return found.compactMap { $0 }
    }

    private static func nestingProblems(_ source: ScannedSource, settings: AuditRuleSettings) -> [AuditProblem] {
        guard settings.isOn(.deepNesting) else { return [] }
        return source.functions.compactMap { function, last in
            let depth = nesting(source.stripped, from: function.line, to: last, language: source.language)
            let site = AuditProblemSite(path: source.path, line: function.line, symbol: function.name)
            return limited(.deepNesting, value: depth, at: site, settings: settings)
        }
    }

    /// The rules that read the code itself: dropped errors, forced values and public declarations without a comment.
    private static func textProblems(_ source: ScannedSource, settings: AuditRuleSettings) -> [AuditProblem] {
        var found: [AuditProblem] = []
        let joined = Joined(source.stripped)
        if settings.isOn(.swallowedError), AuditRule.swallowedError.reads(source.file) {
            let dropped = swallowedErrors(joined, language: source.language)
                .filter { !isExplained($0.line, raw: source.raw, language: source.language) }
            found += dropped.map { line, what, level in
                AuditProblem(rule: .swallowedError, at: source.site(line: line), found: AuditReading(level: level, detail: what))
            }
        }
        if settings.isOn(.forcedUnwrap) {
            found += forcedUnwraps(joined, lines: source.stripped, language: source.file.language).map { line, what in
                AuditProblem(rule: .forcedUnwrap, at: source.site(line: line), found: AuditReading(level: .warning, detail: what))
            }
        }
        if settings.isOn(.undocumentedPublic), AuditRule.undocumentedPublic.reads(source.file) {
            found += undocumentedPublic(raw: source.raw, stripped: source.stripped).map { line, name in
                AuditProblem(rule: .undocumentedPublic, at: source.site(line: line, symbol: name),
                             found: AuditReading(level: .warning, detail: "no comment says what it is for"))
            }
        }
        return found
    }

    /// One file as the text rules see it.
    private struct ScannedSource {
        let path: String
        let file: AuditFile
        let language: StaticCodeLanguage
        let raw: [String]
        /// The lines without comments and strings.
        let stripped: [String]
        /// Each measured function with its last line.
        let functions: [(AuditFunction, Int)]

        init(_ input: FileInput) {
            file = input.measurement.file
            path = file.path
            language = StaticCodeLanguage.detect(path: path)
            stripped = StaticDependencyTracer.stripCommentsAndStrings(input.text, language: language)
            raw = input.text.components(separatedBy: "\n")
            functions = zip(input.measurement.functions, input.measurement.lastLines).map { ($0.0, $0.1) }
        }

        /// The place of a line: the innermost function around it (or `symbol`) and the code on it.
        func site(line: Int, symbol: String? = nil) -> AuditProblemSite {
            let enclosing = functions.last { $0.0.line <= line && line <= $0.1 }?.0.name ?? ""
            let code = line >= 1 && line <= raw.count ? String(raw[line - 1].trimmingCharacters(in: .whitespaces).prefix(160)) : ""
            return AuditProblemSite(path: path, line: line, symbol: symbol ?? enclosing, snippet: code)
        }
    }

    /// Gives the problems of one rule in one symbol their ordinals, in line order.
    static func numbered(_ problems: [AuditProblem]) -> [AuditProblem] {
        var seen: [String: Int] = [:]
        return problems.sorted { ($0.line, $0.rule.rawValue) < ($1.line, $1.rule.rawValue) }.map { problem in
            let base = "\(problem.rule.rawValue)|\(problem.path)|\(problem.symbol)"
            let ordinal = seen[base, default: 0]
            seen[base] = ordinal + 1
            return problem.numbered(ordinal)
        }
    }

    // MARK: Order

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

    /// Every problem of a run, worst first: by group, level, then place.
    public static func ordered(_ problems: [AuditProblem]) -> [AuditProblem] {
        let groups = AuditRuleGroup.allCases
        return problems.sorted {
            let left = (groups.firstIndex(of: $0.group) ?? 0, -$0.level.rawValue, -($0.value ?? 0), $0.path, $0.line)
            let right = (groups.firstIndex(of: $1.group) ?? 0, -$1.level.rawValue, -($1.value ?? 0), $1.path, $1.line)
            return left < right
        }
    }
}
