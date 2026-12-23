import Foundation

/// The run as one Markdown document (Project Audit, REQ-007): how it was measured and what was not covered, the control
/// numbers with their change, the hotspots, the dependency rule, the findings with their evidence and decisions, and the
/// external tools. Always the whole project.
public enum AuditReport {
    public static let hotspotCount = 30
    static let rowCount = 100

    public static func fileName(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return "audit-report-\(formatter.string(from: date)).md"
    }

    public static func markdown(project: String, run: AuditRun, findings: AuditFindingsFile, period: AuditPeriod) -> String {
        var out: [String] = []
        let all = Set(run.files.map(\.path))
        out.append("# Audit report: \(project)")
        out.append("")
        out.append("\(day(run.date)) · " + (run.commit.map { "commit \($0)" } ?? "not a git repository")
                   + (run.uncommittedFiles > 0 ? " · \(counted(run.uncommittedFiles, "uncommitted file"))" : ""))
        out += ["", "## How it was measured", ""]
        let production = run.files.filter { !$0.isTest }
        out.append("- MarkView read \(counted(production.count, "production source file")) and \(counted(run.files.count - production.count, "test file")); "
                   + "the numbers below are for production code.")
        out.append("- Thresholds (warning / high): complexity \(AuditThresholds.complexity.warning) / \(AuditThresholds.complexity.high), "
                   + "function length \(AuditThresholds.functionLength.warning) / \(AuditThresholds.functionLength.high) lines, "
                   + "parameters \(AuditThresholds.parameters.warning) / \(AuditThresholds.parameters.high), "
                   + "file \(AuditThresholds.fileLines.warning) / \(AuditThresholds.fileLines.high) lines, "
                   + "type \(AuditThresholds.typeLines.warning) / \(AuditThresholds.typeLines.high) lines.")
        out.append("- Complexity is counted from the branches of each function; length counts the lines that hold code.")
        out.append("- A hotspot is a file ranked by its commits in the last \(period.title.lowercased()) times its summed complexity.")
        if let layers = run.layers {
            out.append("- The dependency rule was checked against `\(AuditRules.fileName)`: layers, inner first, \(layers.layers.joined(separator: " → ")).")
        }
        if let date = findings.date {
            let read = findings.slices.filter { $0.state == .read }.count
            out.append("- Semantic pass: \(findings.assistant), \(day(date)), \(read) of \(counted(findings.slices.count, "slice")) read. "
                       + "A second call checked every finding against the cited lines.")
        }
        for tool in run.tools ?? [] where tool.state == .ran { out.append("- \(tool.tool.title) (\(tool.tool.adds.lowercased())) ran as the project has it set up.") }

        out += ["", "## What was not covered", ""]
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
        if let layers = run.layers {
            if !layers.notCovered.isEmpty { out.append("- Dependency rule, imports not resolved: \(layers.notCovered.joined(separator: ", ")).") }
            if !layers.unassigned.isEmpty { out.append("- \(counted(layers.unassigned.count, "file")) in no layer.") }
        } else {
            out.append("- The dependency rule was not checked: " + (run.rulesProblem ?? "no layers are declared (`\(AuditRules.fileName)`)."))
        }
        if findings.date == nil { out.append("- No semantic pass was run: the findings are the ones made from measured items.") }
        let notRead = findings.slices.filter { $0.state != .read }.count
        if findings.date != nil, notRead > 0 { out.append("- \(counted(notRead, "slice")) of the semantic pass not read.") }
        if findings.dropped > 0 { out.append("- \(counted(findings.dropped, "finding")) dropped: the cited file or lines do not exist.") }
        for tool in run.tools ?? [] where tool.state != .ran { out.append("- \(tool.tool.title): \(tool.line).") }

        out += ["", "## Summary", ""]
        let now = run.controlNumbers(findings: findings.findings)
        let before = run.previousNumbers()
        if let previous = run.previous {
            out.append("Compared with the run of \(day(previous.date))" + (previous.commit.map { " (commit \($0))" } ?? "") + ".")
            out.append("")
            out.append("| Control number | Now | Before | Change |")
            out.append("|---|---:|---:|---|")
        } else {
            out.append("| Control number | Now |")
            out.append("|---|---:|")
        }
        let beforeLines = before?.lines
        for (index, line) in now.lines.enumerated() {
            let value = line.value.map { $0.formatted() } ?? "not checked"
            guard let beforeLines else { out.append("| \(line.title) | \(value) |"); continue }
            let move = AuditMove(now: line.value, before: beforeLines[index].value)
            let word: String
            switch move {
            case .better: word = "\(move.text ?? "") better"
            case .worse: word = "\(move.text ?? "") worse"
            case .same: word = "no change"
            case .unknown: word = ""
            }
            out.append("| \(line.title) | \(value) | \(beforeLines[index].value.map { $0.formatted() } ?? "not checked") | \(word) |")
        }
        let languages = run.languages(of: all)
        if !languages.isEmpty {
            out += ["", "| Language | Files | Functions | Complexity >\(AuditThresholds.complexity.warning) | Length >\(AuditThresholds.functionLength.warning) | Parameters >\(AuditThresholds.parameters.warning) | Files >\(AuditThresholds.fileLines.warning) |",
                    "|---|---:|---:|---:|---:|---:|---:|"]
            for row in languages {
                let totals = row.totals
                out.append("| \(row.language) | \(totals.files) | \(totals.functions) | \(totals.complexityWarning) | \(totals.lengthWarning) | \(totals.parametersWarning) | \(totals.filesWarning) |")
            }
        }

        let hotspots = run.hotspots(period: period, of: all).filter { $0.score > 0 }
        if !hotspots.isEmpty {
            out += ["", "## Hotspots", "", "The \(min(hotspotCount, hotspots.count)) highest of \(hotspots.count.formatted()), last \(period.title.lowercased()).", "",
                    "| File | Commits | Bug fixes | Complexity | Score |", "|---|---:|---:|---:|---:|"]
            for hotspot in hotspots.prefix(hotspotCount) {
                out.append("| `\(hotspot.file.path)` | \(hotspot.commits) | \(hotspot.bugFixes) | \(hotspot.file.complexity) | \(hotspot.score.formatted()) |")
            }
        }

        if let layers = run.layers {
            out += ["", "## Dependency rule", ""]
            out.append("\(counted(layers.violations.count, "violation")), \(counted(layers.cycles.count, "cycle")) between layers"
                       + (layers.cycles.isEmpty ? "." : ": " + layers.cycles.map { $0.joined(separator: " ↔ ") }.joined(separator: ", ") + "."))
            if !layers.violations.isEmpty {
                out += ["", "| File | Line | Layers | Rule | What |", "|---|---:|---|---|---|"]
                for violation in layers.violations.prefix(rowCount) {
                    out.append("| `\(violation.path)` | \(violation.line) | \(violation.layers) | \(violation.ruleTitle) | \(cell(violation.what)) |")
                }
                if layers.violations.count > rowCount { out += ["", "The first \(rowCount) of \(layers.violations.count.formatted())."] }
            }
        }

        out += ["", "## Findings", ""]
        let ordered = findings.ordered
        if ordered.isEmpty { out.append("No findings.") }
        for finding in ordered {
            out.append("### \(finding.label) \(finding.title)")
            out.append("")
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
        }

        let tools = (run.tools ?? []).filter { $0.state == .ran }
        if !tools.isEmpty {
            out += ["## External tools", ""]
            for tool in tools {
                out += ["### \(tool.tool.title): \(tool.summary)", ""]
                guard !tool.rows.isEmpty else { continue }
                out += ["| File | Line | What |", "|---|---:|---|"]
                for row in tool.rows.prefix(rowCount) { out.append("| `\(row.path)` | \(row.line) | \(cell(row.what)) |") }
                if tool.total > rowCount { out += ["", "The first \(rowCount) of \(tool.total.formatted())."] }
                out.append("")
            }
        }
        return out.joined(separator: "\n").trimmingCharacters(in: .newlines) + "\n"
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
