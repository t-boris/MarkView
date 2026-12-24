import Foundation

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

    /// The last semantic pass: when it ended, at which commit, and who read.
    public struct Pass: Sendable {
        let date: Date?
        let commit: String?
        let assistant: String

        /// The defaults stand for "there was no pass".
        public init(date: Date? = nil, commit: String? = nil, assistant: String = "") {
            self.date = date
            self.commit = commit
            self.assistant = assistant
        }
    }

    /// Without arguments, the empty file of a project that was never read.
    public init(pass: Pass = Pass(), slices: [AuditSlice] = [], findings: [AuditFinding] = [], dropped: Int = 0) {
        date = pass.date
        commit = pass.commit
        assistant = pass.assistant
        self.slices = slices
        self.findings = findings
        self.dropped = dropped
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
    /// (a function), no longer reported by the dependency rule (a violation), or when the run measures no reason for it
    /// any more (AI readiness).
    public mutating func refreshMeasured(run: AuditRun) {
        let over = Set(run.functions.filter { $0.worstLevel != .ok }.map { "measured|function|\($0.path)|\($0.name)" })
        let violations = Set((run.layers?.violations ?? []).map { "measured|violation|\($0.key)" })
        let readiness = run.readiness?.findingKeys ?? []
        for index in findings.indices where findings[index].measured {
            let key = findings[index].key
            // A violation's finding is judged only by a run that checked the rule, a readiness finding by one that measured it.
            if key.hasPrefix("measured|violation|"), run.layers == nil { continue }
            if key.hasPrefix(AuditFindings.readinessKey), !AuditFindings.judgesReadiness(key, run: run) { continue }
            findings[index].gone = !(over.contains(key) || violations.contains(key) || readiness.contains(key))
        }
    }

    /// Records what the person decided for the findings with these keys.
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
