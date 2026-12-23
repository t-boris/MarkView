import Foundation

// Project Audit, REQ-005 and REQ-006: what a finding is, how the files the assistant reads are grouped, which of its answers are
// accepted, and how a finding keeps its decision from one pass to the next. No assistant and no file is touched here.

public enum AuditSeverity: String, Codable, CaseIterable, Sendable {
    case critical, high, medium, low

    /// 0 is the worst.
    public var rank: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

public enum AuditEffort: String, Codable, CaseIterable, Sendable {
    case small = "S", medium = "M", large = "L"
}

/// The rubric: the assistant names one of these for every finding, so a finding found again has the same identity.
public enum AuditPrinciple: String, Codable, CaseIterable, Sendable {
    case dependencyRule = "dependency-rule"
    case singleResponsibility = "single-responsibility"
    case hiddenCoupling = "hidden-coupling"
    case duplication
    case errorHandling = "error-handling"
    case boundaryValidation = "boundary-validation"
    case naming
    case deadCode = "dead-code"
    case testability
    case complexity
    case size

    public var title: String {
        switch self {
        case .dependencyRule: return "Dependency rule"
        case .singleResponsibility: return "Single responsibility"
        case .hiddenCoupling: return "Hidden coupling"
        case .duplication: return "Duplication"
        case .errorHandling: return "Error handling"
        case .boundaryValidation: return "Boundary validation"
        case .naming: return "Naming"
        case .deadCode: return "Dead code"
        case .testability: return "Testability"
        case .complexity: return "Complexity"
        case .size: return "Size"
        }
    }

    /// What the assistant is told to look for.
    public var question: String {
        switch self {
        case .dependencyRule: return "an inner layer (domain, model, core) that names an outer one (UI, framework, database, network), or a dependency that points against the project's own layering"
        case .singleResponsibility: return "a type or function that changes for several unrelated reasons"
        case .hiddenCoupling: return "shared mutable state, a global, an order of calls that must be known, or a type reaching through another one's internals"
        case .duplication: return "the same rule or algorithm written in more than one place"
        case .errorHandling: return "an error that is swallowed, turned into a default, or reported with no cause"
        case .boundaryValidation: return "input from outside (file, network, user, another process) that is used without being checked"
        case .naming: return "a name that says something other than what the code does"
        case .deadCode: return "code that nothing calls, or a branch that cannot be reached"
        case .testability: return "logic that cannot be tested without the UI, the network, the clock or the file system"
        case .complexity: return "control flow that is hard to follow where a simpler form exists"
        case .size: return "a file, type or function that grew too large to hold in mind"
        }
    }
}

public struct AuditEvidence: Codable, Equatable, Sendable {
    public let path: String
    public let startLine: Int
    public let endLine: Int

    public init(path: String, startLine: Int, endLine: Int) {
        self.path = path
        self.startLine = startLine
        self.endLine = endLine
    }

    /// `path:12-40`, or `path:12` for one line.
    public var text: String { startLine == endLine ? "\(path):\(startLine)" : "\(path):\(startLine)-\(endLine)" }
}

/// What the second call said about a finding. A finding is never confirmed unless that call said so.
public enum AuditVerdict: String, Codable, Sendable {
    case confirmed, notConfirmed, notChecked
}

public enum AuditRecordKind: String, Codable, Sendable {
    case bug, feature
}

/// What the person decided for a finding (REQ-006).
public enum AuditDecision: Codable, Equatable, Sendable {
    case undecided
    case kept
    /// `path` is the record's file inside the project.
    case recorded(kind: AuditRecordKind, id: String, path: String)
    case sent(assistant: String)
}

public struct AuditFinding: Codable, Equatable, Sendable, Identifiable {
    /// The identity across passes: the principle, the file and the function or type the first evidence lies in.
    public let key: String
    /// The number in `F-012`; kept for as long as the finding is known.
    public var number: Int
    public var title: String
    public var severity: AuditSeverity
    public var effort: AuditEffort
    public var principle: AuditPrinciple
    public var evidence: [AuditEvidence]
    public var recommendation: String
    /// What must reach which number for the finding to be done.
    public var acceptance: String
    /// Made by the person from a measured item; the assistant did not write it and no call checks it.
    public var measured: Bool
    public var verdict: AuditVerdict
    public var verdictReason: String
    public var decision: AuditDecision
    /// The last pass read the file and did not find it again.
    public var gone: Bool
    /// In the audit of a change: the problem was there before the change (REQ-010). Nil outside a change.
    public var preExisting: Bool?

    public var id: String { key }
    public var label: String { "F-" + String(format: "%03d", number) }

    public init(key: String, number: Int = 0, title: String, severity: AuditSeverity, effort: AuditEffort, principle: AuditPrinciple,
                evidence: [AuditEvidence], recommendation: String, acceptance: String, measured: Bool = false,
                verdict: AuditVerdict = .notChecked, verdictReason: String = "", decision: AuditDecision = .undecided, gone: Bool = false) {
        self.key = key
        self.number = number
        self.title = title
        self.severity = severity
        self.effort = effort
        self.principle = principle
        self.evidence = evidence
        self.recommendation = recommendation
        self.acceptance = acceptance
        self.measured = measured
        self.verdict = verdict
        self.verdictReason = verdictReason
        self.decision = decision
        self.gone = gone
    }

    /// The finding as the text of a record or of a request to fix it: evidence, recommendation and the acceptance count.
    public var reportText: String {
        var lines = ["**Principle:** \(principle.title) · **Severity:** \(severity.rawValue) · **Effort:** \(effort.rawValue)", ""]
        if preExisting == true { lines += ["Was there before the audited change.", ""] }
        if measured {
            lines += ["Measured by the audit; no assistant wrote this finding.", ""]
        } else {
            switch verdict {
            case .confirmed: lines += ["Confirmed against the code by a second pass." + (verdictReason.isEmpty ? "" : " " + verdictReason), ""]
            case .notConfirmed: lines += ["**Not confirmed** by the second pass: \(verdictReason)", ""]
            case .notChecked: lines += ["Not checked by a second pass.", ""]
            }
        }
        lines += ["## Evidence", ""] + evidence.map { "- `\($0.text)`" } + [""]
        lines += ["## Recommendation", "", recommendation, "", "## Acceptance", "", acceptance]
        return lines.joined(separator: "\n")
    }
}

/// A finding as the assistant returns it; nothing in it is trusted before `AuditFindings.accept`.
public struct AuditFindingDraft: Codable, Equatable, Sendable {
    public struct Lines: Codable, Equatable, Sendable {
        public var path: String
        public var startLine: Int
        public var endLine: Int

        enum CodingKeys: String, CodingKey {
            case path, startLine = "start_line", endLine = "end_line"
        }

        public init(path: String, startLine: Int, endLine: Int) {
            self.path = path
            self.startLine = startLine
            self.endLine = endLine
        }
    }

    public var title: String
    public var severity: String
    public var effort: String
    public var principle: String
    public var evidence: [Lines]
    public var recommendation: String
    public var acceptance: String
    /// In the audit of a change: whether the reviewer says the change itself brought the problem.
    public var introduced: Bool?

    public init(title: String, severity: String, effort: String, principle: String, evidence: [Lines], recommendation: String, acceptance: String,
                introduced: Bool? = nil) {
        self.introduced = introduced
        self.title = title
        self.severity = severity
        self.effort = effort
        self.principle = principle
        self.evidence = evidence
        self.recommendation = recommendation
        self.acceptance = acceptance
    }
}

/// The second call's answer for one finding, by its position in the list it was given.
public struct AuditVerdictDraft: Codable, Equatable, Sendable {
    public var index: Int
    public var verdict: String
    public var reason: String

    public init(index: Int, verdict: String, reason: String) {
        self.index = index
        self.verdict = verdict
        self.reason = reason
    }
}

public enum AuditSliceState: String, Codable, Sendable {
    case notRead, read, failed
}

/// A group of files one assistant call reads.
public struct AuditSlice: Codable, Equatable, Sendable, Identifiable {
    public let id: Int
    /// The module the files belong to ("" for the project's root).
    public let folder: String
    public let files: [String]
    public var state: AuditSliceState
    /// Why the slice failed.
    public var problem: String

    public init(id: Int, folder: String, files: [String], state: AuditSliceState = .notRead, problem: String = "") {
        self.id = id
        self.folder = folder
        self.files = files
        self.state = state
        self.problem = problem
    }
}

/// The findings of a project, saved beside its last run.
public struct AuditFindingsFile: Codable, Equatable, Sendable {
    /// When the last semantic pass ended; nil when there was none (the findings were all made by the person).
    public var date: Date?
    public var commit: String?
    /// The assistant and model of the last pass, as shown before it started.
    public var assistant: String
    public var slices: [AuditSlice]
    public var findings: [AuditFinding]
    /// Findings of the last pass whose cited file or lines do not exist.
    public var dropped: Int

    public init(date: Date? = nil, commit: String? = nil, assistant: String = "", slices: [AuditSlice] = [], findings: [AuditFinding] = [], dropped: Int = 0) {
        self.date = date
        self.commit = commit
        self.assistant = assistant
        self.slices = slices
        self.findings = findings
        self.dropped = dropped
    }
}

public enum AuditFindings {
    public static let defaultFileCount = 30
    public static let filesPerSlice = 5

    /// The files a pass reads: the top hotspots of the period, or the most complex files when there is no history.
    public static func targets(run: AuditRun, period: AuditPeriod, paths: Set<String>, limit: Int) -> [String] {
        let hotspots = run.hotspots(period: period, of: paths).filter { $0.score > 0 }
        if !hotspots.isEmpty { return hotspots.prefix(max(0, limit)).map(\.file.path) }
        return run.files.filter { paths.contains($0.path) && !$0.isTest && $0.hasFunctionReader && $0.complexity > 0 }
            .sorted { ($0.complexity, $1.path) > ($1.complexity, $0.path) }
            .prefix(max(0, limit)).map(\.path)
    }

    /// Groups the files by module, the module of the first (worst) file first, in groups of `filesPerSlice` at most.
    public static func slices(files: [String], modules: [String]) -> [AuditSlice] {
        var order: [String] = []
        var groups: [String: [String]] = [:]
        for path in files {
            let module = AuditRun.module(of: path, in: modules)
            if groups[module] == nil { order.append(module) }
            groups[module, default: []].append(path)
        }
        var slices: [AuditSlice] = []
        for module in order {
            let members = groups[module] ?? []
            for start in stride(from: 0, to: members.count, by: filesPerSlice) {
                slices.append(AuditSlice(id: slices.count + 1, folder: module, files: Array(members[start..<min(start + filesPerSlice, members.count)])))
            }
        }
        return slices
    }

    /// The findings of one slice that can be shown: every cited file is a measured file of the run and every cited line exists.
    /// The others are counted as dropped (REQ-005). With `changed` (the lines a change added, per path) every finding says
    /// whether the change brought it: only when the reviewer says so and its evidence touches one of those lines.
    public static func accept(_ drafts: [AuditFindingDraft], run: AuditRun,
                              changed: [String: [ClosedRange<Int>]]? = nil) -> (findings: [AuditFinding], dropped: Int) {
        let lines = Dictionary(run.files.map { ($0.path, $0.lines) }, uniquingKeysWith: { first, _ in first })
        var findings: [AuditFinding] = []
        var dropped = 0
        for draft in drafts {
            let evidence = draft.evidence.map { AuditEvidence(path: normalized($0.path), startLine: $0.startLine, endLine: $0.endLine) }
            let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let severity = AuditSeverity(rawValue: draft.severity.lowercased()),
                  let effort = AuditEffort(rawValue: draft.effort.uppercased()),
                  let principle = AuditPrinciple(rawValue: draft.principle.lowercased()),
                  !title.isEmpty, let first = evidence.first,
                  evidence.allSatisfy({ item in
                      guard let count = lines[item.path] else { return false }
                      return item.startLine >= 1 && item.startLine <= item.endLine && item.endLine <= count
                  })
            else {
                dropped += 1
                continue
            }
            var key = [principle.rawValue, first.path, symbol(at: first, in: run)].joined(separator: "|")
            // Two findings of one principle in one function are two findings.
            var copy = 2
            let base = key
            while findings.contains(where: { $0.key == key }) {
                key = "\(base)#\(copy)"
                copy += 1
            }
            var finding = AuditFinding(key: key, title: title, severity: severity, effort: effort, principle: principle, evidence: evidence,
                                       recommendation: draft.recommendation.trimmingCharacters(in: .whitespacesAndNewlines),
                                       acceptance: draft.acceptance.trimmingCharacters(in: .whitespacesAndNewlines))
            if let changed {
                let touches = evidence.contains { item in
                    (changed[item.path] ?? []).contains { $0.overlaps(item.startLine...item.endLine) }
                }
                finding.preExisting = !(touches && draft.introduced != false)
            }
            findings.append(finding)
        }
        return (findings, dropped)
    }

    private static func normalized(_ path: String) -> String {
        var path = path.trimmingCharacters(in: .whitespaces)
        while path.hasPrefix("./") { path.removeFirst(2) }
        return path
    }

    /// The function, else the type, that starts last at or before the evidence: a name that survives the lines moving.
    static func symbol(at evidence: AuditEvidence, in run: AuditRun) -> String {
        if let function = run.functions.filter({ $0.path == evidence.path && $0.line <= evidence.startLine }).max(by: { $0.line < $1.line }) {
            return function.name
        }
        return run.types.filter { $0.path == evidence.path && $0.line <= evidence.startLine }.max { $0.line < $1.line }?.name ?? ""
    }

    /// Writes the second call's answers into the findings it was given. A finding the answer does not name stays not checked.
    public static func verified(_ findings: [AuditFinding], by verdicts: [AuditVerdictDraft]) -> [AuditFinding] {
        var findings = findings
        for verdict in verdicts where findings.indices.contains(verdict.index - 1) {
            let reason = verdict.reason.trimmingCharacters(in: .whitespacesAndNewlines)
            switch verdict.verdict.lowercased() {
            case "confirmed": findings[verdict.index - 1].verdict = .confirmed
            case "not_confirmed": findings[verdict.index - 1].verdict = .notConfirmed
            default: continue
            }
            findings[verdict.index - 1].verdictReason = reason
        }
        return findings
    }

    /// A function over a threshold as a finding the person makes (REQ-006).
    public static func finding(for function: AuditFunction) -> AuditFinding {
        let tooComplex = AuditThresholds.complexity.level(of: function.complexity) != .ok
        let tooLong = AuditThresholds.functionLength.level(of: function.length) != .ok
        var goals: [String] = []
        if tooComplex { goals.append("complexity of \(function.name) ≤ \(AuditThresholds.complexity.warning) (now \(function.complexity))") }
        if tooLong { goals.append("length of \(function.name) ≤ \(AuditThresholds.functionLength.warning) lines (now \(function.length))") }
        if AuditThresholds.parameters.level(of: function.parameters) != .ok {
            goals.append("parameters of \(function.name) ≤ \(AuditThresholds.parameters.warning) (now \(function.parameters))")
        }
        return AuditFinding(
            key: "measured|function|\(function.path)|\(function.name)",
            title: "\(function.name): complexity \(function.complexity), \(function.length) lines, \(function.parameters) parameters",
            severity: function.worstLevel == .high ? .high : .medium, effort: .medium,
            principle: tooComplex || !tooLong ? .complexity : .size,
            evidence: [AuditEvidence(path: function.path, startLine: function.line, endLine: function.line)],
            recommendation: "Split \(function.name) into smaller functions with one purpose each, keeping its behaviour.",
            acceptance: goals.isEmpty ? "\(function.name) is under every threshold" : goals.joined(separator: "; "),
            measured: true)
    }

    /// A dependency-rule violation as a finding the person makes (REQ-006).
    public static func finding(for violation: AuditViolation) -> AuditFinding {
        let outward = violation.rule == .outward
        return AuditFinding(
            key: "measured|violation|\(violation.key)",
            title: outward ? "\(violation.path) (\(violation.from)) \(violation.what), which is in \(violation.to ?? "")"
                : "\(violation.path), in the pure layer \(violation.from), \(violation.what)",
            severity: outward ? .high : .medium, effort: .medium, principle: .dependencyRule,
            evidence: [AuditEvidence(path: violation.path, startLine: violation.line, endLine: violation.line)],
            recommendation: outward
                ? "Make \(violation.from) depend on a protocol or a value it declares itself, and let \(violation.to ?? "the outer layer") provide it."
                : "Move the framework work behind a protocol that \(violation.from) declares and an outer layer implements.",
            acceptance: outward ? "uses of \(violation.to ?? "the outer layer") in \(violation.path) = 0"
                : "UI, storage, network or process framework uses in \(violation.path) = 0",
            measured: true)
    }

    /// A hotspot as a finding the person makes (REQ-006).
    public static func finding(for hotspot: AuditHotspot, period: AuditPeriod) -> AuditFinding {
        AuditFinding(
            key: "measured|hotspot|\(hotspot.file.path)",
            title: "\(hotspot.file.path): changed in \(hotspot.commits) commits, summed complexity \(hotspot.file.complexity)",
            severity: .medium, effort: .large, principle: .size,
            evidence: [AuditEvidence(path: hotspot.file.path, startLine: 1, endLine: max(1, hotspot.file.lines))],
            recommendation: "Find what changes together in this file and move each reason to change into a unit of its own.",
            acceptance: "hotspot score of \(hotspot.file.path) below \(hotspot.score) (commits × summed complexity, \(period.title.lowercased()))",
            measured: true)
    }
}

extension AuditFindingsFile {
    /// Adds a finding the person made; one that is already known is left as it is. Returns its key.
    @discardableResult
    public mutating func add(_ finding: AuditFinding) -> String {
        if let index = findings.firstIndex(where: { $0.key == finding.key }) {
            findings[index].gone = false
            return finding.key
        }
        var finding = finding
        finding.number = nextNumber
        findings.append(finding)
        return finding.key
    }

    private var nextNumber: Int { (findings.map(\.number).max() ?? 0) + 1 }

    /// Takes the findings of a pass. A finding found again keeps its number and its decision; one that was known, lies in a file
    /// the pass read and was not found again is shown as gone, and is forgotten by the next pass unless the person decided on it.
    public mutating func take(_ found: [AuditFinding], readFiles: Set<String>) {
        var seen: Set<String> = []
        for var finding in found {
            seen.insert(finding.key)
            if let index = findings.firstIndex(where: { $0.key == finding.key }) {
                finding.number = findings[index].number
                finding.decision = findings[index].decision
                findings[index] = finding
            } else {
                finding.number = nextNumber
                findings.append(finding)
            }
        }
        findings = findings.compactMap { finding in
            guard !finding.measured, !seen.contains(finding.key), let path = finding.evidence.first?.path, readFiles.contains(path) else { return finding }
            if finding.gone, finding.decision == .undecided { return nil }
            var finding = finding
            finding.gone = true
            return finding
        }
    }

    /// After a new measurement: a finding made from a measured item is gone when the item is no longer over a threshold
    /// (a function), no longer in the project (a file), or no longer reported by the dependency rule (a violation).
    public mutating func refreshMeasured(run: AuditRun) {
        let over = Set(run.functions.filter { $0.worstLevel != .ok }.map { "measured|function|\($0.path)|\($0.name)" })
        let files = Set(run.files.map { "measured|hotspot|\($0.path)" })
        let violations = Set((run.layers?.violations ?? []).map { "measured|violation|\($0.key)" })
        for index in findings.indices where findings[index].measured {
            let key = findings[index].key
            // A violation's finding is judged only by a run that checked the rule.
            if key.hasPrefix("measured|violation|"), run.layers == nil { continue }
            findings[index].gone = !(over.contains(key) || files.contains(key) || violations.contains(key))
        }
    }

    public mutating func decide(_ keys: Set<String>, _ decision: AuditDecision) {
        for index in findings.indices where keys.contains(findings[index].key) {
            findings[index].decision = decision
        }
    }

    /// Worst first; gone findings last.
    public var ordered: [AuditFinding] {
        findings.sorted { ($0.gone ? 1 : 0, $0.severity.rank, $0.number) < ($1.gone ? 1 : 0, $1.severity.rank, $1.number) }
    }
}
