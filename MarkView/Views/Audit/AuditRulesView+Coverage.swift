import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// What the measurement covers, on the Rules screen (Project Audit, REQ-002, REQ-003, REQ-011): what a rule does not
/// check in this project, the files that were skipped, and the numbers of each language.
extension AuditRulesView {
    /// What each rule does not check here: the project's languages it cannot read, and, for hotspots, a missing history.
    var coverageNotes: [AuditRule: String] {
        var notes = run.languagesNotRead().mapValues { "Not read in \($0.joined(separator: ", "))" }
        if let missing = run.history.missing {
            notes[.hotspot] = ["Not checked: \(missing)", notes[.hotspot]].compactMap { $0 }.joined(separator: ". ")
        }
        // A rule of an external tool finds nothing while its tool is off or did not run: that is not a clean project.
        for tool in AuditTool.allCases {
            let result = run.tools?.first { $0.tool == tool }
            if !host.toolsOn.contains(tool) {
                notes[tool.rule] = "Not checked: \(tool.title) is off (External tools, below)"
            } else if let result, result.state != .ran {
                notes[tool.rule] = "Not checked: \(tool.title) \(result.state == .failed ? "failed" : "did not run") (External tools, below)"
            } else if result == nil {
                notes[tool.rule] = "\(tool.title) runs with the next full check"
            }
        }
        return notes
    }

    /// The files the run left out, and why.
    @ViewBuilder
    var skipped: some View {
        let lines = run.skippedLines
        if !lines.isEmpty {
            Text("Skipped, not measured: " + lines.joined(separator: "; ") + ".")
                .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The numbers of each language: files, functions and how many are over each limit. A column of a rule that is
    /// turned off is left out, as in the report.
    @ViewBuilder
    var languages: some View {
        let all = Set(run.files.map(\.path))
        let rows = run.languages(of: all)
        if !rows.isEmpty {
            let columns = AuditLanguageColumn.all.filter { $0.rule.map(host.settings.isOn) ?? true }
            let tests = run.totals(of: all, tests: true)
            AuditPanel(title: "Measured, by language (production code)") {
                AuditTable(columns: [.text("Language")] + columns.map { .number($0.title) },
                           rows: rows.map { row in languageRow(row, columns: columns) })
                Text(languageNote(tests: tests))
                    .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func languageNote(tests: AuditTotals) -> String {
        let limits = "complexity \(AuditThresholds.complexity.high), length \(AuditThresholds.functionLength.high), "
            + "parameters \(AuditThresholds.parameters.high), file \(AuditThresholds.fileLines.high.formatted()), "
            + "type \(AuditThresholds.typeLines.high) lines"
        let files = "\(tests.files.formatted()) test \(tests.files == 1 ? "file" : "files"), \(tests.functions.formatted()) functions"
        let over = "\(tests.complexityWarning.formatted()) over complexity \(AuditThresholds.complexity.warning), "
            + "\(tests.lengthWarning.formatted()) over \(AuditThresholds.functionLength.warning) lines"
        return "Over the conventional warning limit, then \"· N high\" for those past the high one (\(limits)). "
            + "Test code is counted apart: \(files), \(over)."
    }

    private func languageRow(_ row: AuditLanguageRow, columns: [AuditLanguageColumn]) -> AuditTable.Row {
        var levels: [Int: AuditLevel] = [:]
        var cells = [row.language]
        for (index, column) in columns.enumerated() {
            let value = column.value(row.totals)
            guard column.rule != nil else { cells.append(value.warning.formatted()); continue }
            cells.append(value.high > 0 ? "\(value.warning.formatted()) · \(value.high.formatted()) high" : value.warning.formatted())
            if value.warning > 0 { levels[index + 1] = value.high > 0 ? .high : .warning }
        }
        return AuditTable.Row(id: row.language, cells: cells, levels: levels)
    }
}
