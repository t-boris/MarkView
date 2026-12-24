
// Project Audit, REQ-005 and REQ-006: what a finding is, how the files the assistant reads are grouped, which of its answers are
// accepted, and how a finding keeps its decision from one pass to the next. No assistant and no file is touched here.

/// How bad a finding is.
public enum AuditSeverity: String, Codable, CaseIterable, Sendable {
    case critical, high, medium, low

    /// 0 is the worst.
    public var rank: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

/// How much work fixing a finding takes.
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

    /// The raw value as words, for example "Dependency rule".
    public var title: String {
        let words = rawValue.replacingOccurrences(of: "-", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// What the assistant is told to look for.
    public var question: String {
        guard let question = Self.questions[self] else { preconditionFailure("every AuditPrinciple has a question") }
        return question
    }

    private static let questions: [AuditPrinciple: String] = [
        .dependencyRule: "an inner layer (domain, model, core) that names an outer one (UI, framework, database, network), or a dependency that points against the project's own layering",
        .singleResponsibility: "a type or function that changes for several unrelated reasons",
        .hiddenCoupling: "shared mutable state, a global, an order of calls that must be known, or a type reaching through another one's internals",
        .duplication: "the same rule or algorithm written in more than one place",
        .errorHandling: "an error that is swallowed, turned into a default, or reported with no cause",
        .boundaryValidation: "input from outside (file, network, user, another process) that is used without being checked",
        .naming: "a name that says something other than what the code does",
        .deadCode: "code that nothing calls, or a branch that cannot be reached",
        .testability: "logic that cannot be tested without the UI, the network, the clock or the file system",
        .complexity: "control flow that is hard to follow where a simpler form exists",
        .size: "a file, type or function that grew too large to hold in mind"
    ]
}

/// The lines of a file that show a finding.
public struct AuditEvidence: Codable, Equatable, Sendable {
    public let path: String
    public let startLine: Int
    public let endLine: Int

    /// Lines are counted from 1 and both ends are included.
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

/// The kind of project record a finding was turned into.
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

/// How a finding is classified.
public struct AuditRating: Sendable {
    let severity: AuditSeverity
    let effort: AuditEffort
    let principle: AuditPrinciple

    /// The values are those of the finding's properties of the same names.
    public init(severity: AuditSeverity, effort: AuditEffort, principle: AuditPrinciple) {
        self.severity = severity
        self.effort = effort
        self.principle = principle
    }
}

/// What a finding says: the problem, what to do about it and when it is done.
public struct AuditAdvice: Sendable {
    let title: String
    let recommendation: String
    let acceptance: String

    /// The values are those of the finding's properties of the same names.
    public init(title: String, recommendation: String, acceptance: String) {
        self.title = title
        self.recommendation = recommendation
        self.acceptance = acceptance
    }
}

/// One problem of the project, found by the assistant or made by the person from a measured item.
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

    /// A finding with no number yet, not checked and not decided on.
    public init(key: String, rating: AuditRating, advice: AuditAdvice, evidence: [AuditEvidence], measured: Bool = false) {
        self.key = key
        number = 0
        title = advice.title
        severity = rating.severity
        effort = rating.effort
        principle = rating.principle
        self.evidence = evidence
        recommendation = advice.recommendation
        acceptance = advice.acceptance
        self.measured = measured
        verdict = .notChecked
        verdictReason = ""
        decision = .undecided
        gone = false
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
    /// The lines a draft cites, with the JSON names the assistant is asked to use.
    public struct Lines: Codable, Equatable, Sendable {
        public var path: String
        public var startLine: Int
        public var endLine: Int

        enum CodingKeys: String, CodingKey {
            case path, startLine = "start_line", endLine = "end_line"
        }

        /// Lines are counted from 1 and both ends are included.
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

    /// The classification as the assistant wrote it, before it is matched against the known values.
    public struct Rating: Sendable {
        let severity: String
        let effort: String
        let principle: String

        /// The values are those of the draft's properties of the same names.
        public init(severity: String, effort: String, principle: String) {
            self.severity = severity
            self.effort = effort
            self.principle = principle
        }
    }

    /// A draft that does not say whether a change introduced the problem.
    public init(rating: Rating, advice: AuditAdvice, evidence: [Lines]) {
        title = advice.title
        severity = rating.severity
        effort = rating.effort
        principle = rating.principle
        self.evidence = evidence
        recommendation = advice.recommendation
        acceptance = advice.acceptance
    }
}

/// The second call's answer for one finding, by its position in the list it was given.
public struct AuditVerdictDraft: Codable, Equatable, Sendable {
    public var index: Int
    public var verdict: String
    public var reason: String

    /// `index` counts from 1.
    public init(index: Int, verdict: String, reason: String) {
        self.index = index
        self.verdict = verdict
        self.reason = reason
    }
}

/// Whether a slice has been read by the assistant.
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
    /// What the assistant assumed when nobody answered its question; nil when it assumed nothing.
    public var assumptions: [String]?

    /// A slice starts unread.
    public init(id: Int, folder: String, files: [String], state: AuditSliceState = .notRead, problem: String = "") {
        self.id = id
        self.folder = folder
        self.files = files
        self.state = state
        self.problem = problem
    }
}

/// The rules of a semantic pass: what it reads, which answers are accepted, and the findings the person makes.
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
            guard let cited = citation(of: draft, lines: lines) else {
                dropped += 1
                continue
            }
            let key = uniqueKey([cited.rating.principle.rawValue, cited.first.path, symbol(at: cited.first, in: run)].joined(separator: "|"),
                                among: findings)
            var finding = AuditFinding(key: key, rating: cited.rating, advice: cited.advice, evidence: cited.evidence)
            if let changed {
                finding.preExisting = !(touches(cited.evidence, changed: changed) && draft.introduced != false)
            }
            findings.append(finding)
        }
        return (findings, dropped)
    }

    /// A draft whose values are known and whose citations exist.
    private struct Citation {
        let rating: AuditRating
        let advice: AuditAdvice
        let evidence: [AuditEvidence]
        let first: AuditEvidence
    }

    /// Nil when a value is unknown, the title is empty, nothing is cited, or a cited file or line does not exist.
    private static func citation(of draft: AuditFindingDraft, lines: [String: Int]) -> Citation? {
        let evidence = draft.evidence.map { AuditEvidence(path: normalized($0.path), startLine: $0.startLine, endLine: $0.endLine) }
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let rating = rating(of: draft), !title.isEmpty, let first = evidence.first,
              evidence.allSatisfy({ exists($0, lines: lines) })
        else { return nil }
        let advice = AuditAdvice(title: title, recommendation: draft.recommendation.trimmingCharacters(in: .whitespacesAndNewlines),
                                 acceptance: draft.acceptance.trimmingCharacters(in: .whitespacesAndNewlines))
        return Citation(rating: rating, advice: advice, evidence: evidence, first: first)
    }

    private static func rating(of draft: AuditFindingDraft) -> AuditRating? {
        guard let severity = AuditSeverity(rawValue: draft.severity.lowercased()),
              let effort = AuditEffort(rawValue: draft.effort.uppercased()),
              let principle = AuditPrinciple(rawValue: draft.principle.lowercased())
        else { return nil }
        return AuditRating(severity: severity, effort: effort, principle: principle)
    }

    private static func exists(_ item: AuditEvidence, lines: [String: Int]) -> Bool {
        guard let count = lines[item.path] else { return false }
        return item.startLine >= 1 && item.startLine <= item.endLine && item.endLine <= count
    }

    /// Two findings of one principle in one function are two findings.
    private static func uniqueKey(_ base: String, among findings: [AuditFinding]) -> String {
        var key = base
        var copy = 2
        while findings.contains(where: { $0.key == key }) {
            key = "\(base)#\(copy)"
            copy += 1
        }
        return key
    }

    private static func touches(_ evidence: [AuditEvidence], changed: [String: [ClosedRange<Int>]]) -> Bool {
        evidence.contains { item in
            (changed[item.path] ?? []).contains { $0.overlaps(item.startLine...item.endLine) }
        }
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
        let advice = AuditAdvice(
            title: "\(function.name): complexity \(function.complexity), \(function.length) lines, \(function.parameters) parameters",
            recommendation: "Split \(function.name) into smaller functions with one purpose each, keeping its behaviour.",
            acceptance: goals.isEmpty ? "\(function.name) is under every threshold" : goals.joined(separator: "; "))
        return AuditFinding(
            key: "measured|function|\(function.path)|\(function.name)",
            rating: AuditRating(severity: function.worstLevel == .high ? .high : .medium, effort: .medium,
                                principle: tooComplex || !tooLong ? .complexity : .size),
            advice: advice,
            evidence: [AuditEvidence(path: function.path, startLine: function.line, endLine: function.line)],
            measured: true)
    }

    /// A dependency-rule violation as a finding the person makes (REQ-006).
    public static func finding(for violation: AuditViolation) -> AuditFinding {
        let outward = violation.rule == .outward
        let advice = AuditAdvice(
            title: outward ? "\(violation.path) (\(violation.from)) \(violation.what), which is in \(violation.to ?? "")"
                : "\(violation.path), in the pure layer \(violation.from), \(violation.what)",
            recommendation: outward
                ? "Make \(violation.from) depend on a protocol or a value it declares itself, and let \(violation.to ?? "the outer layer") provide it."
                : "Move the framework work behind a protocol that \(violation.from) declares and an outer layer implements.",
            acceptance: outward ? "uses of \(violation.to ?? "the outer layer") in \(violation.path) = 0"
                : "UI, storage, network or process framework uses in \(violation.path) = 0")
        return AuditFinding(
            key: "measured|violation|\(violation.key)",
            rating: AuditRating(severity: outward ? .high : .medium, effort: .medium, principle: .dependencyRule),
            advice: advice,
            evidence: [AuditEvidence(path: violation.path, startLine: violation.line, endLine: violation.line)],
            measured: true)
    }
}
