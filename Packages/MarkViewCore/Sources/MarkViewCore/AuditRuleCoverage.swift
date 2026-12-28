import Foundation

// MARK: - What a rule reads, and what a project checks (REQ-011)

extension AuditRule {
    /// Whether the rule reads a measured file. A rule finds nothing in a language it cannot read, so the screen names
    /// that language instead of showing it as clean.
    public func reads(_ file: AuditFile) -> Bool {
        switch self {
        case .largeFile: return true
        case .forcedUnwrap: return AuditScan.forcedLanguages.contains(file.language)
        case .undocumentedPublic: return file.language == AuditScan.documentedLanguage
        // Rust has no construct that drops an error silently: a `Result` has to be used.
        case .swallowedError: return file.hasFunctionReader && file.language != "Rust"
        case .dependsOutward, .pureLayer, .layerCycle: return SourceLinks.covers(file.path)
        case .hotspot, .complexFunction, .longFunction, .deepNesting, .manyParameters, .largeType, .repeatedBlock:
            return file.hasFunctionReader
        case .toolDuplicate, .toolUnused, .toolSwiftLint, .toolESLint:
            return tool?.languages.map { $0.contains(file.language) } ?? true
        }
    }
}

extension AuditRun {
    /// The languages of the project's production code each rule does not read, by name. A rule that reads all of them
    /// has no entry.
    public func languagesNotRead() -> [AuditRule: [String]] {
        // One file a language is enough: a rule reads a language or it does not.
        var sample: [String: AuditFile] = [:]
        for file in files where !file.isTest && sample[file.language] == nil { sample[file.language] = file }
        var result: [AuditRule: [String]] = [:]
        for rule in AuditRule.allCases {
            let unread = sample.values.filter { !rule.reads($0) }.map(\.language).sorted()
            if !unread.isEmpty { result[rule] = unread }
        }
        return result
    }
}

extension AuditRuleSettings {
    /// The rules the project turned off, in the catalogue's order.
    public var rulesOff: [AuditRule] { AuditRule.allCases.filter { !isOn($0) } }

    /// The run as the project checks it: what a turned-off rule found is in no count, picture or report. The problems
    /// are narrowed by `shown`; this takes the same rules out of the dependency check and the architecture.
    public func checked(_ run: AuditRun) -> AuditRun {
        let outward = isOn(.dependsOutward), pure = isOn(.pureLayer), cycles = isOn(.layerCycle)
        guard !(outward && pure && cycles) else { return run }
        var run = run
        if var layers = run.layers {
            layers.violations.removeAll { $0.rule == .pure ? !pure : !outward }
            if !cycles { layers.cycles = [] }
            run.layers = layers
        }
        if !outward, var architecture = run.architecture {
            architecture.edges = architecture.edges.map { AuditArchitecture.Edge(from: $0.from, to: $0.to, count: $0.count, forbidden: 0) }
            run.architecture = architecture
        }
        return run
    }

    /// How far the dependencies follow the layers, in percent; nil while it is not judged: no layers, no dependencies,
    /// or the rule against outward dependencies is turned off.
    public func conformance(of run: AuditRun) -> Int? {
        isOn(.dependsOutward) ? run.architecture?.conformance : nil
    }
}

/// One column of the table of languages: what it counts, and the rule whose limits it counts against, so that the
/// column goes when the project turns the rule off. The same columns on the Rules screen and in the report.
public struct AuditLanguageColumn: Sendable {
    public let title: String
    public let rule: AuditRule?
    /// The number over the warning limit and the number over the high one; a plain count is both.
    public let value: @Sendable (AuditTotals) -> (warning: Int, high: Int)

    public static let all: [AuditLanguageColumn] = [
        AuditLanguageColumn(title: "Files", rule: nil) { ($0.files, $0.files) },
        AuditLanguageColumn(title: "Functions", rule: nil) { ($0.functions, $0.functions) },
        AuditLanguageColumn(title: "Complexity >\(AuditThresholds.complexity.warning)", rule: .complexFunction) { ($0.complexityWarning, $0.complexityHigh) },
        AuditLanguageColumn(title: "Length >\(AuditThresholds.functionLength.warning)", rule: .longFunction) { ($0.lengthWarning, $0.lengthHigh) },
        AuditLanguageColumn(title: "Parameters >\(AuditThresholds.parameters.warning)", rule: .manyParameters) { ($0.parametersWarning, $0.parametersHigh) },
        AuditLanguageColumn(title: "Files >\(AuditThresholds.fileLines.warning)", rule: .largeFile) { ($0.filesWarning, $0.filesHigh) },
        AuditLanguageColumn(title: "Types >\(AuditThresholds.typeLines.warning)", rule: .largeType) { ($0.typesWarning, $0.typesHigh) },
    ]
}

extension AuditHistoryState {
    /// Why there is no change history, or nil when it was read: what the hotspot rule and "where to start" say instead
    /// of a silent zero (REQ-003).
    public var missing: String? {
        switch self {
        case .available: return nil
        case .notARepository: return "no git history: the folder is not a git repository"
        case .timedOut: return "reading the git history timed out"
        case .failed: return "git could not read the history"
        }
    }
}

extension AuditRun {
    /// The files that were left out, by reason: "7 files: dependencies and build output". Empty when none was.
    public var skippedLines: [String] {
        AuditSkipReason.allCases.compactMap { reason in
            let count = skippedCount(reason)
            return count > 0 ? "\(count.formatted()) \(count == 1 ? "file" : "files"): \(reason.title)" : nil
        }
    }
}
