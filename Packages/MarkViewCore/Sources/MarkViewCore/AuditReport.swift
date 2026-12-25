import Foundation

/// The run as one Markdown document (Project Audit, REQ-007): how it was measured and what was not covered, the control
/// numbers with their change, the hotspots, the dependency rule, the AI readiness of the files, the findings with their
/// evidence and decisions, and the external tools. Always the whole project, and only what the project checks: a rule that
/// is turned off is named once and is in no number of the report.
public enum AuditReport {
    public static let hotspotCount = 30
    static let rowCount = 100

    /// The name the report is saved under, dated so that reports of different days sit side by side.
    public static func fileName(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return "audit-report-\(formatter.string(from: date)).md"
    }

    /// What a report is written from besides the run.
    public struct Source {
        public let findings: AuditFindingsFile
        /// The history the hotspots are ranked by.
        public let period: AuditPeriod
        /// The project's rules: what a turned-off rule found is left out.
        public let settings: AuditRuleSettings

        /// The findings, the period of the hotspots and the project's rule settings.
        public init(findings: AuditFindingsFile, period: AuditPeriod, settings: AuditRuleSettings) {
            self.findings = findings
            self.period = period
            self.settings = settings
        }
    }

    /// The whole report of `run` for the project named `project`.
    public static func markdown(project: String, run: AuditRun, from source: Source) -> String {
        let run = source.settings.checked(run)
        let report = Report(run: run, findings: source.findings, period: source.period, settings: source.settings,
                            all: Set(run.files.map(\.path)))
        var out = report.title(project: project)
        out += report.method()
        out += report.notCovered()
        out += report.summary()
        out += report.languageTable()
        out += report.hotspots()
        out += report.dependencyRule()
        out += readiness(run)
        out += report.findingSections()
        out += report.externalTools()
        return out.joined(separator: "\n").trimmingCharacters(in: .newlines) + "\n"
    }

    /// The sections of one report, each as its lines.
    private struct Report {
        let run: AuditRun
        let findings: AuditFindingsFile
        let period: AuditPeriod
        let settings: AuditRuleSettings
        /// The paths of every measured file.
        let all: Set<String>

        func title(project: String) -> [String] {
            ["# Audit report: \(project)", "",
             "\(day(run.date)) · " + (run.commit.map { "commit \($0)" } ?? "not a git repository")
                + (run.uncommittedFiles > 0 ? " · \(counted(run.uncommittedFiles, "uncommitted file"))" : "")]
        }

        func method() -> [String] {
            var out = ["", "## How it was measured", ""]
            let production = run.files.filter { !$0.isTest }
            out.append("- MarkView read \(counted(production.count, "production source file")) and \(counted(run.files.count - production.count, "test file")); "
                       + "the numbers below are for production code.")
            out.append(thresholds())
            out.append("- Complexity is counted from the branches of each function; length counts the lines that hold code.")
            if settings.isOn(.hotspot) {
                out.append("- A hotspot is a file ranked by its commits in the last \(period.title.lowercased()) times its summed complexity.")
            }
            if let layers = run.layers {
                out.append("- The dependency rule was checked against `\(AuditRules.fileName)`: layers, inner first, \(layers.layers.joined(separator: " → ")).")
            }
            if let date = findings.date {
                let read = findings.slices.filter { $0.state == .read }.count
                out.append("- Semantic pass: \(findings.assistant), \(day(date)), \(read) of \(counted(findings.slices.count, "slice")) read. "
                           + "A second call checked every finding against the cited lines.")
            }
            for tool in run.tools ?? [] where tool.state == .ran { out.append("- \(tool.tool.title) (\(tool.tool.adds.lowercased())) ran as the project has it set up.") }
            return out
        }

        private func thresholds() -> String {
            "- Thresholds (warning / high): complexity \(AuditThresholds.complexity.warning) / \(AuditThresholds.complexity.high), "
                + "function length \(AuditThresholds.functionLength.warning) / \(AuditThresholds.functionLength.high) lines, "
                + "parameters \(AuditThresholds.parameters.warning) / \(AuditThresholds.parameters.high), "
                + "file \(AuditThresholds.fileLines.warning) / \(AuditThresholds.fileLines.high) lines, "
                + "type \(AuditThresholds.typeLines.warning) / \(AuditThresholds.typeLines.high) lines."
        }

        func notCovered() -> [String] {
            var out = ["", "## What was not covered", ""]
            let off = settings.rulesOff
            if !off.isEmpty { out.append("- Turned off for this project, so in no number below: " + off.map(\.title).joined(separator: "; ") + ".") }
            out += unread()
            out += unchecked()
            out += unfinished()
            return out
        }

        /// Files that were skipped or only sized, and a missing change history.
        private func unread() -> [String] {
            var out: [String] = []
            for reason in AuditSkipReason.allCases where run.skippedCount(reason) > 0 {
                out.append("- Skipped: \(counted(run.skippedCount(reason), "file")), \(reason.title).")
            }
            let sizeOnly = run.sizeOnlyLanguages(of: all)
            if !sizeOnly.isEmpty {
                out.append("- Size only, no function reader: " + sizeOnly.map { "\($0.language) (\(counted($0.files, "file")))" }.joined(separator: ", ") + ".")
            }
            switch run.history {
            case .available: break
            case .notARepository: out.append("- No change history: the folder is not a git repository. Hotspots are not ranked.")
            case .timedOut: out.append("- No change history: reading it took too long. Hotspots are not ranked.")
            case .failed: out.append("- No change history: git could not read it. Hotspots are not ranked.")
            }
            return out
        }

        /// What the dependency rule left out.
        private func unchecked() -> [String] {
            guard let layers = run.layers else {
                return ["- The dependency rule was not checked: " + (run.rulesProblem ?? "no layers are declared (`\(AuditRules.fileName)`).")]
            }
            var out: [String] = []
            if let coverage = layers.coverage, !coverage.isComplete { out.append("- The dependency rule was checked on \(coverage.text).") }
            if !layers.notCovered.isEmpty { out.append("- Dependency rule, links not read: \(layers.notCovered.joined(separator: ", ")).") }
            if !layers.unassigned.isEmpty { out.append("- \(counted(layers.unassigned.count, "file")) in no layer.") }
            return out
        }

        /// What the semantic pass and the external tools did not finish.
        private func unfinished() -> [String] {
            var out: [String] = []
            if findings.date == nil { out.append("- No semantic pass was run: the findings are the ones made from measured items.") }
            let notRead = findings.slices.filter { $0.state != .read }.count
            if findings.date != nil, notRead > 0 { out.append("- \(counted(notRead, "slice")) of the semantic pass not read.") }
            if findings.dropped > 0 { out.append("- \(counted(findings.dropped, "finding")) dropped: the cited file or lines do not exist.") }
            for tool in run.tools ?? [] where tool.state != .ran { out.append("- \(tool.tool.title): \(tool.line).") }
            return out
        }

        /// The control numbers, beside those of the run before when there is one.
        func summary() -> [String] {
            var out = ["", "## Summary", ""]
            if let previous = run.previous {
                out.append("Compared with the run of \(day(previous.date))" + (previous.commit.map { " (commit \($0))" } ?? "") + ".")
                out.append("")
                out.append("| Control number | Now | Before | Change |")
                out.append("|---|---:|---:|---|")
            } else {
                out.append("| Control number | Now |")
                out.append("|---|---:|")
            }
            let beforeLines = run.previousNumbers()?.lines
            for (index, line) in run.controlNumbers(findings: findings.findings).lines.enumerated() where isChecked(line) {
                let value = line.value.map { $0.formatted() } ?? "not checked"
                guard let beforeLines else { out.append("| \(line.title) | \(value) |"); continue }
                let before = beforeLines[index].value
                let word = change(AuditMove(now: line.value, before: before))
                out.append("| \(line.title) | \(value) | \(before.map { $0.formatted() } ?? "not checked") | \(word) |")
            }
            return out
        }

        /// A number of rules that are all turned off is not reported.
        private func isChecked(_ line: AuditControlNumbers.Line) -> Bool {
            line.rules.isEmpty || line.rules.contains(where: settings.isOn)
        }

        private func change(_ move: AuditMove) -> String {
            switch move {
            case .better: return "\(move.text ?? "") better"
            case .worse: return "\(move.text ?? "") worse"
            case .same: return "no change"
            case .unknown: return ""
            }
        }

        func languageTable() -> [String] {
            let languages = run.languages(of: all)
            guard !languages.isEmpty else { return [] }
            let columns = AuditLanguageColumn.all.filter { $0.rule.map(settings.isOn) ?? true }
            var out = ["", "| Language | " + columns.map(\.title).joined(separator: " | ") + " |", "|---|" + columns.map { _ in "---:|" }.joined()]
            for row in languages {
                out.append("| \(row.language) | " + columns.map { $0.value(row.totals).warning.formatted() }.joined(separator: " | ") + " |")
            }
            return out
        }

        func hotspots() -> [String] {
            guard settings.isOn(.hotspot) else { return [] }
            let hotspots = run.hotspots(period: period, of: all).filter { $0.score > 0 }
            guard !hotspots.isEmpty else { return [] }
            var out = ["", "## Hotspots", "", "The \(min(hotspotCount, hotspots.count)) highest of \(hotspots.count.formatted()), last \(period.title.lowercased()).", "",
                       "| File | Commits | Bug fixes | Complexity | Score |", "|---|---:|---:|---:|---:|"]
            for hotspot in hotspots.prefix(hotspotCount) {
                out.append("| `\(hotspot.file.path)` | \(hotspot.commits) | \(hotspot.bugFixes) | \(hotspot.file.complexity) | \(hotspot.score.formatted()) |")
            }
            return out
        }

        func dependencyRule() -> [String] {
            let violations = settings.isOn(.dependsOutward) || settings.isOn(.pureLayer), cycles = settings.isOn(.layerCycle)
            guard let layers = run.layers, violations || cycles else { return [] }
            var out = ["", "## Dependency rule", ""]
            var counts: [String] = []
            if violations { counts.append(counted(layers.violations.count, "violation")) }
            if cycles {
                counts.append("\(counted(layers.cycles.count, "cycle")) between layers"
                              + (layers.cycles.isEmpty ? "" : ": " + layers.cycles.map { $0.joined(separator: " ↔ ") }.joined(separator: ", ")))
            }
            out.append(counts.joined(separator: ", ") + ".")
            guard !layers.violations.isEmpty else { return out }
            out += ["", "| File | Line | Layers | Rule | What |", "|---|---:|---|---|---|"]
            for violation in layers.violations.prefix(rowCount) {
                out.append("| `\(violation.path)` | \(violation.line) | \(violation.layers) | \(violation.ruleTitle) | \(cell(violation.what)) |")
            }
            if layers.violations.count > rowCount { out += ["", "The first \(rowCount) of \(layers.violations.count.formatted())."] }
            return out
        }

        func findingSections() -> [String] {
            var out = ["", "## Findings", ""]
            let ordered = findings.ordered
            if ordered.isEmpty { out.append("No findings.") }
            for finding in ordered { out += section(finding) }
            return out
        }

        private func section(_ finding: AuditFinding) -> [String] {
            var out = ["### \(finding.label) \(finding.title)", ""]
            out.append("- Severity: \(finding.severity.rawValue) · effort \(finding.effort.rawValue) · \(finding.principle.title)")
            out.append("- Check: " + check(finding))
            out.append("- Decision: " + decision(finding))
            if !finding.evidence.isEmpty {
                out.append("- Evidence: " + finding.evidence.map {
                    "`\($0.path):\($0.startLine)" + ($0.endLine > $0.startLine ? "-\($0.endLine)`" : "`")
                }.joined(separator: ", "))
            }
            if !finding.recommendation.isEmpty { out.append("- Recommendation: \(finding.recommendation)") }
            if !finding.acceptance.isEmpty { out.append("- Done when: \(finding.acceptance)") }
            out.append("")
            return out
        }

        func externalTools() -> [String] {
            let tools = (run.tools ?? []).filter { $0.state == .ran }
            guard !tools.isEmpty else { return [] }
            var out = ["## External tools", ""]
            for tool in tools {
                out += ["### \(tool.tool.title): \(tool.summary)", ""]
                guard !tool.rows.isEmpty else { continue }
                out += ["| File | Line | What |", "|---|---:|---|"]
                for row in tool.rows.prefix(rowCount) { out.append("| `\(row.path)` | \(row.line) | \(cell(row.what)) |") }
                if tool.total > rowCount { out += ["", "The first \(rowCount) of \(tool.total.formatted())."] }
                out.append("")
            }
            return out
        }
    }

    private static func check(_ finding: AuditFinding) -> String {
        if finding.measured { return "made from a measured item; no assistant wrote or checked it" }
        switch finding.verdict {
        case .confirmed: return "confirmed by the second call"
        case .notConfirmed: return "not confirmed" + (finding.verdictReason.isEmpty ? "" : ": \(finding.verdictReason)")
        case .notChecked: return "not checked"
        }
    }

    private static func decision(_ finding: AuditFinding) -> String {
        let gone = finding.gone ? "gone since the last run; " : ""
        switch finding.decision {
        case .undecided: return gone + "undecided"
        case .kept: return gone + "kept in the report"
        case .recorded(let kind, let id, let path): return gone + "recorded as \(kind.rawValue) \(id) (`\(path)`)"
        case .sent(let assistant): return gone + "sent to \(assistant) to fix"
        }
    }

    private static func cell(_ text: String) -> String {
        text.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ")
    }

    private static func counted(_ number: Int, _ noun: String) -> String { "\(number.formatted()) \(noun)\(number == 1 ? "" : "s")" }

    private static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "d MMM yyyy, HH:mm"
        return formatter.string(from: date)
    }
}
