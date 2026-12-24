import Foundation

/// The AI readiness part of the report (REQ-004): the cards' numbers, what the project gives an assistant, and the
/// hardest files with their reasons.
extension AuditReport {
    static let hardestFileCount = 20

    static func readiness(_ run: AuditRun) -> [String] {
        var out = ["", "## AI readiness", ""]
        guard let readiness = run.readiness else {
            return out + ["Not measured: this run is from before AI readiness was measured. Run the audit again."]
        }
        let totals = readiness.totals()
        let limits = AuditReadinessLimits.tokens
        out.append("What makes the production files expensive for an AI assistant to read and change. Measured; no assistant was called.")
        out += ["", "| | Files |", "|---|---:|",
                "| Production files | \(totals.files.formatted()) |",
                "| Hard for an assistant: at least one reason past its high limit | \(totals.hard.formatted()) |",
                "| Too large to read in one go (over \(limits.high.formatted()) tokens) | \(totals.tooLarge.formatted()) |",
                "| Over \(limits.warning.formatted()) tokens | \(totals.large.formatted()) |",
                "| No stated purpose | \(totals.noPurpose.formatted()) |",
                "| No test names them | \(totals.noTest.formatted()) |",
                "| Type names declared more than once | \(totals.duplicateNames.formatted()) |"]
        out += projectChecks(readiness.project)
        out += hardestFiles(readiness)
        out += duplicates(readiness)
        out += [""] + readiness.method.map { "- \($0)" }
        return out
    }

    private static func projectChecks(_ project: AuditProjectReadiness?) -> [String] {
        var out = ["", "### What the project gives an assistant", ""]
        guard let project else { return out + ["Not checked by this run."] }
        func line(_ title: String, _ check: AuditProjectReadiness.Check) -> String {
            "- \(title): " + (check.found ? "found" + (check.place.map { " (`\($0)`)" } ?? "") : "not found") + ". \(check.detail)"
        }
        out.append("- Instructions file for assistants: " + (project.instructions.isEmpty
            ? "not found (looked for \(project.looked.joined(separator: ", ")))" : "found, " + project.instructions.map { "`\($0)`" }.joined(separator: ", ")))
        out.append(line("It names the folders of the project", project.folders))
        out.append(line("It names a command to build", project.build))
        out.append(line("It names a command to test", project.test))
        if let generated = project.generated {
            let count = generated.reduce(0) { $0 + $1.count }
            out.append("- Generated, minified or vendored files an assistant can open: \(count.formatted())"
                       + (generated.isEmpty ? "" : ": " + generated.prefix(rowCount).map { "\($0.title) (\($0.count.formatted()))" }.joined(separator: ", "))
                       + ". Tracked by git and excluded by " + (project.ignoreFiles.isEmpty ? "no ignore file of an assistant." : "none of \(project.ignoreFiles.joined(separator: ", "))."))
        } else {
            out.append("- Generated files: not checked, the folder is not a git repository.")
        }
        return out
    }

    private static func hardestFiles(_ readiness: AuditReadiness) -> [String] {
        let hardest = readiness.files.filter(\.hasReason).prefix(hardestFileCount)
        guard !hardest.isEmpty else { return ["", "No production file has a reason."] }
        var out = ["", "### The \(hardest.count) hardest files", "", "Worst first: by the number and level of reasons.", "",
                   "| File | Tokens | Files to read | Long functions | Repeated lines | Purpose stated | Test names it | Reasons |",
                   "|---|---:|---:|---:|---:|---|---|---|"]
        for file in hardest {
            let reasons = file.reasons(functionLength: readiness.functionLength).map { "\($0.level == .high ? "**high** " : "")\($0.text)" }
            out.append("| `\(file.path)` | \(file.tokens.formatted()) | \(file.uses.map(String.init) ?? "–") | \(file.longFunctions.map(String.init) ?? "–") "
                       + "| \(file.repeatedLines) | \(file.purposeStated ? "yes" : "no") | \(file.testNamesIt ? "yes" : "no") "
                       + "| \(reasons.joined(separator: "; ").replacingOccurrences(of: "|", with: "\\|")) |")
        }
        return out
    }

    private static func duplicates(_ readiness: AuditReadiness) -> [String] {
        guard !readiness.duplicates.isEmpty else { return [] }
        var out = ["", "### Type names declared more than once", ""]
        for duplicate in readiness.duplicates.prefix(rowCount) {
            out.append("- `\(duplicate.name)`: " + duplicate.places.map { "`\($0.text)`" }.joined(separator: ", "))
        }
        if readiness.duplicates.count > rowCount { out += ["", "The first \(rowCount) of \(readiness.duplicates.count.formatted())."] }
        return out
    }
}
