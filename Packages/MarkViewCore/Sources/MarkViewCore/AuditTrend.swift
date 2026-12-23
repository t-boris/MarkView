import Foundation

/// The control numbers of a run (Project Audit, REQ-007): what the Summary shows as cards, for the whole project or for
/// the chosen modules. Production code only; fewer is better for every one of them.
public struct AuditControlNumbers: Equatable, Sendable {
    public var totals = AuditTotals()
    /// Dependency-rule violations, or nil when the rule was not checked.
    public var violations: Int?
    /// Open findings by severity.
    public var findings: [AuditSeverity: Int] = [:]

    public var openFindings: Int { findings.values.reduce(0, +) }

    /// One number with its name, in the order of the Summary and of the report.
    public struct Line: Equatable, Sendable {
        public let title: String
        public let value: Int?
    }

    public var lines: [Line] {
        [Line(title: "Functions over complexity \(AuditThresholds.complexity.warning)", value: totals.complexityWarning),
         Line(title: "Functions over complexity \(AuditThresholds.complexity.high)", value: totals.complexityHigh),
         Line(title: "Functions over \(AuditThresholds.functionLength.warning) lines", value: totals.lengthWarning),
         Line(title: "Functions over \(AuditThresholds.functionLength.high) lines", value: totals.lengthHigh),
         Line(title: "Functions with over \(AuditThresholds.parameters.warning) parameters", value: totals.parametersWarning),
         Line(title: "Functions with over \(AuditThresholds.parameters.high) parameters", value: totals.parametersHigh),
         Line(title: "Files over \(AuditThresholds.fileLines.warning) lines", value: totals.filesWarning),
         Line(title: "Files over \(AuditThresholds.fileLines.high.formatted()) lines", value: totals.filesHigh),
         Line(title: "Types over \(AuditThresholds.typeLines.warning) lines", value: totals.typesWarning),
         Line(title: "Types over \(AuditThresholds.typeLines.high) lines", value: totals.typesHigh),
         Line(title: "Layer violations", value: violations)]
            + AuditSeverity.allCases.map { Line(title: "Open findings: \($0.rawValue)", value: findings[$0] ?? 0) }
    }
}

/// How one control number moved since the previous run.
public enum AuditMove: Equatable, Sendable {
    case better(Int), worse(Int), same
    /// One of the two runs does not have the number (the first run, or the dependency rule was not checked in one of them).
    case unknown

    /// Compares a number with the one of the previous run; fewer is better.
    public init(now: Int?, before: Int?) {
        guard let now, let before else { self = .unknown; return }
        self = now < before ? .better(before - now) : now > before ? .worse(now - before) : .same
    }

    /// `−12`, `+2`, `no change`, or nil when there is nothing to compare.
    public var text: String? {
        switch self {
        case .better(let by): return "−\(by.formatted())"
        case .worse(let by): return "+\(by.formatted())"
        case .same: return "no change"
        case .unknown: return nil
        }
    }
}

/// What a run keeps of the run before it (REQ-007): enough to give the control numbers of the whole project or of any
/// set of modules, and nothing else. Only the files that are over a threshold are listed.
public struct AuditSnapshot: Codable, Equatable, Sendable {
    public var date: Date
    public var commit: String?
    /// Per production file over a threshold: complexity, length, parameters, file size and type size, each as
    /// "over the warning threshold" then "over the high one".
    public var files: [String: [Int]]
    /// The file each violation is in, or nil when the dependency rule was not checked.
    public var violations: [[String]]?
    /// Severity and first cited file of every open finding.
    public var findings: [[String]]

    /// Takes from a run and its findings what the next run compares with.
    public init(run: AuditRun, findings: [AuditFinding]) {
        date = run.date
        commit = run.commit
        var counts: [String: [Int]] = [:]
        let production = Set(run.files.filter { !$0.isTest }.map(\.path))
        func add(_ path: String, _ index: Int, _ over: Bool) {
            guard over, production.contains(path) else { return }
            counts[path, default: Array(repeating: 0, count: 10)][index] += 1
        }
        for function in run.functions {
            add(function.path, 0, function.complexity > AuditThresholds.complexity.warning)
            add(function.path, 1, function.complexity > AuditThresholds.complexity.high)
            add(function.path, 2, function.length > AuditThresholds.functionLength.warning)
            add(function.path, 3, function.length > AuditThresholds.functionLength.high)
            add(function.path, 4, function.parameters > AuditThresholds.parameters.warning)
            add(function.path, 5, function.parameters > AuditThresholds.parameters.high)
        }
        for file in run.files {
            add(file.path, 6, AuditThresholds.fileLines.level(of: file.lines) != .ok)
            add(file.path, 7, AuditThresholds.fileLines.level(of: file.lines) == .high)
        }
        for type in run.types {
            add(type.path, 8, type.length > AuditThresholds.typeLines.warning)
            add(type.path, 9, type.length > AuditThresholds.typeLines.high)
        }
        files = counts
        violations = run.layers?.violations.map { [$0.path, $0.target ?? ""] }
        self.findings = findings.filter { !$0.gone }.map { [$0.severity.rawValue, $0.evidence.first?.path ?? ""] }
    }

    /// The control numbers of the files `inScope` accepts; nil is the whole project.
    public func numbers(inScope: ((String) -> Bool)? = nil) -> AuditControlNumbers {
        var numbers = AuditControlNumbers()
        for (path, counts) in files where counts.count == 10 && inScope?(path) != false {
            add(counts, to: &numbers.totals)
        }
        numbers.violations = violations.map { violationCount($0, inScope: inScope) }
        for pair in findings where pair.count == 2 && (inScope?(pair[1]) != false || pair[1].isEmpty) {
            if let severity = AuditSeverity(rawValue: pair[0]) { numbers.findings[severity, default: 0] += 1 }
        }
        return numbers
    }

    /// Adds one file's counts, in the order of `files`.
    private func add(_ counts: [Int], to totals: inout AuditTotals) {
        totals.complexityWarning += counts[0]
        totals.complexityHigh += counts[1]
        totals.lengthWarning += counts[2]
        totals.lengthHigh += counts[3]
        totals.parametersWarning += counts[4]
        totals.parametersHigh += counts[5]
        totals.filesWarning += counts[6]
        totals.filesHigh += counts[7]
        totals.typesWarning += counts[8]
        totals.typesHigh += counts[9]
    }

    /// A violation is in scope when its file or its target is.
    private func violationCount(_ list: [[String]], inScope: ((String) -> Bool)?) -> Int {
        guard let accepts = inScope else { return list.count }
        return list.filter { pair in pair.contains { !$0.isEmpty && accepts($0) } }.count
    }
}

extension AuditRun {
    /// The control numbers of the run with the findings as they are now, for the whole project (`modules` empty) or for modules.
    public func controlNumbers(findings: [AuditFinding], modules scope: Set<String> = []) -> AuditControlNumbers {
        AuditSnapshot(run: self, findings: findings).numbers(inScope: accepts(scope))
    }

    /// The same numbers in the run before this one, or nil for a first run. A module is the same folder in both runs.
    public func previousNumbers(modules scope: Set<String> = []) -> AuditControlNumbers? {
        previous?.numbers(inScope: accepts(scope))
    }

    private func accepts(_ scope: Set<String>) -> ((String) -> Bool)? {
        guard !scope.isEmpty else { return nil }
        let all = modules
        return { scope.contains(Self.module(of: $0, in: all)) }
    }
}
