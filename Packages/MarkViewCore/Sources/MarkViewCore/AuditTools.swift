import Foundation

/// The analysis tools the Audit can add to a run when they are installed and the person turned them on (Project Audit,
/// REQ-008). MarkView installs none of them and writes no configuration for them: each runs as the project has it set up.
public enum AuditTool: String, Codable, CaseIterable, Sendable {
    case jscpd, periphery, swiftlint, eslint

    public var title: String {
        switch self {
        case .jscpd: return "jscpd"
        case .periphery: return "Periphery"
        case .swiftlint: return "SwiftLint"
        case .eslint: return "ESLint"
        }
    }

    public var adds: String {
        switch self {
        case .jscpd: return "Duplicated code"
        case .periphery: return "Unused Swift code"
        case .swiftlint: return "Swift lint, the project's rules"
        case .eslint: return "JavaScript and TypeScript lint, the project's rules"
        }
    }

    /// The name of the command, also looked for in the project's `node_modules/.bin` for the two npm tools.
    public var command: String { rawValue }
    public var isNodeTool: Bool { self == .jscpd || self == .eslint }

    /// The languages the tool reads; nil reads every language.
    public var languages: Set<String>? {
        switch self {
        case .jscpd: return nil
        case .periphery, .swiftlint: return ["Swift"]
        case .eslint: return ["JavaScript", "TypeScript"]
        }
    }

    /// The languages of the project the tool would read, or an empty list when it does not apply.
    public func applies(to projectLanguages: [String]) -> [String] {
        guard let languages else { return projectLanguages }
        return projectLanguages.filter(languages.contains)
    }

    /// The arguments of a run in the project folder. `output` is a folder outside the project for the tools that write a file.
    public func arguments(output: String) -> [String] {
        switch self {
        case .jscpd:
            return ["--reporters", "json", "--output", output, "--silent", "--gitignore",
                    "--ignore", "**/node_modules/**,**/.git/**,**/.dde/**,**/.build/**,**/build/**,**/dist/**,**/vendor/**", "."]
        case .periphery: return ["scan", "--format", "json", "--quiet", "--disable-update-check"]
        case .swiftlint: return ["lint", "--reporter", "json", "--quiet"]
        case .eslint: return ["--format", "json", "."]
        }
    }

    /// Periphery builds the project before it can look; the others only read.
    public var timeout: TimeInterval { self == .periphery ? 900 : 300 }

    /// The file a tool writes its report to, inside `output`; nil for a tool that prints it.
    public var reportFile: String? { self == .jscpd ? "jscpd-report.json" : nil }
}

/// The tools the person turned on for a project; kept with the project's audit data.
public struct AuditToolChoice: Codable, Equatable, Sendable {
    public var on: [AuditTool]

    /// Nothing is on until the person turns it on.
    public init(on: [AuditTool] = []) { self.on = on }
}

/// One thing a tool reported, at its place in the project.
public struct AuditToolRow: Codable, Equatable, Sendable, Identifiable {
    public let path: String
    public let line: Int
    public let what: String

    public var id: String { "\(path):\(line):\(what)" }

    /// A report at `line` of the project-relative `path`.
    public init(path: String, line: Int, what: String) {
        self.path = path
        self.line = line
        self.what = what
    }
}

/// How the run of a tool ended. A tool that is off has no result.
public enum AuditToolState: String, Codable, Sendable {
    case ran, missing, failed, timedOut
}

/// What one tool gave in a run: how it ended and what it found.
public struct AuditToolResult: Codable, Equatable, Sendable, Identifiable {
    public let tool: AuditTool
    public let state: AuditToolState
    /// The counts of a finished run (`8.3 % duplicated · 4 clones`), or what went wrong.
    public let summary: String
    /// The first `rowLimit` rows; `total` is how many the tool reported.
    public let rows: [AuditToolRow]
    public let total: Int

    public var id: String { tool.rawValue }
    public static let rowLimit = 500

    /// Keeps the first `rowLimit` rows; `total` defaults to the number of rows given.
    public init(tool: AuditTool, state: AuditToolState, summary: String, rows: [AuditToolRow] = [], total: Int? = nil) {
        self.tool = tool
        self.state = state
        self.summary = summary
        self.rows = Array(rows.prefix(Self.rowLimit))
        self.total = total ?? rows.count
    }

    /// The text of the tool's line: the counts, or which of the ways it did not run.
    public var line: String {
        switch state {
        case .ran: return summary
        case .missing: return "not installed"
        case .failed: return "failed: \(summary)"
        case .timedOut: return "timed out after \(Int(tool.timeout / 60)) minutes"
        }
    }
}

/// Reads the output of the external tools into results.
public enum AuditTools {
    /// What the run of a tool gave. `report` is the file a tool wrote, `root` the project folder its paths are made relative to.
    public static func result(of tool: AuditTool, run: SubprocessResult, report: Data? = nil, root: String) -> AuditToolResult {
        if run.timedOut { return AuditToolResult(tool: tool, state: .timedOut, summary: "") }
        if run.truncated { return AuditToolResult(tool: tool, state: .failed, summary: "its output is too large to read") }
        let parsed: AuditToolResult?
        switch tool {
        case .jscpd: parsed = report.flatMap { jscpd($0, root: root) }
        case .periphery: parsed = run.exitCode == 0 ? periphery(run.stdout, root: root) : nil
        case .swiftlint: parsed = lint(tool, run.stdout, root: root)
        case .eslint: parsed = lint(tool, run.stdout, root: root)
        }
        if let parsed { return parsed }
        let said = (run.stderr + "\n" + run.stdout).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let reason = said.prefix(3).joined(separator: " ")
        return AuditToolResult(tool: tool, state: .failed,
                               summary: "exit \(run.exitCode)" + (reason.isEmpty ? "" : ": " + String(reason.prefix(240))))
    }

    /// A path a tool printed, relative to the project. `/tmp` and `/private/tmp` name the same folder.
    static func relative(_ path: String, root: String) -> String {
        let base = root.hasSuffix("/") ? String(root.dropLast()) : root
        var roots = [base]
        if base.hasPrefix("/private/") { roots.append(String(base.dropFirst("/private".count))) } else { roots.append("/private" + base) }
        for candidate in roots where path.hasPrefix(candidate + "/") { return String(path.dropFirst(candidate.count + 1)) }
        return path.hasPrefix("./") ? String(path.dropFirst(2)) : path
    }

    private static func counted(_ number: Int, _ noun: String) -> String { "\(number.formatted()) \(noun)\(number == 1 ? "" : "s")" }

    private static func jscpd(_ report: Data, root: String) -> AuditToolResult? {
        guard let object = try? JSONSerialization.jsonObject(with: report) as? [String: Any],
              let total = (object["statistics"] as? [String: Any])?["total"] as? [String: Any],
              let duplicates = object["duplicates"] as? [[String: Any]] else { return nil }
        func place(_ value: Any?) -> (path: String, line: Int)? {
            guard let file = value as? [String: Any], let name = file["name"] as? String else { return nil }
            return (relative(name, root: root), file["start"] as? Int ?? 1)
        }
        let rows = duplicates.compactMap { clone -> (lines: Int, row: AuditToolRow)? in
            guard let first = place(clone["firstFile"]), let second = place(clone["secondFile"]) else { return nil }
            let lines = clone["lines"] as? Int ?? 0
            return (lines, AuditToolRow(path: first.path, line: first.line, what: "\(counted(lines, "line")) also in \(second.path):\(second.line)"))
        }
        .sorted { ($1.lines, $0.row.path, $0.row.line) < ($0.lines, $1.row.path, $1.row.line) }
        let percentage = (total["percentage"] as? NSNumber)?.doubleValue ?? 0
        return AuditToolResult(tool: .jscpd, state: .ran,
                               summary: "\(String(format: "%.1f", percentage)) % duplicated · \(counted(rows.count, "clone"))", rows: rows.map(\.row))
    }

    /// Periphery's JSON: one object per unused declaration, its place as `path:line:column`.
    private static func periphery(_ stdout: String, root: String) -> AuditToolResult? {
        guard let start = stdout.firstIndex(of: "["),
              let list = try? JSONSerialization.jsonObject(with: Data(stdout[start...].utf8)) as? [[String: Any]] else { return nil }
        let rows = list.compactMap { item -> AuditToolRow? in
            guard let location = item["location"] as? String else { return nil }
            let parts = location.split(separator: ":")
            guard parts.count >= 3, let line = Int(parts[parts.count - 2]) else { return nil }
            let path = parts.dropLast(2).joined(separator: ":")
            let hints = (item["hints"] as? [String] ?? []).joined(separator: ", ")
            let kind = (item["kind"] as? String ?? "declaration").replacingOccurrences(of: ".", with: " ")
            return AuditToolRow(path: relative(path, root: root), line: line,
                                what: "\(hints.isEmpty ? "unused" : hints): \(kind) \(item["name"] as? String ?? "")".trimmingCharacters(in: .whitespaces))
        }
        .sorted { ($0.path, $0.line) < ($1.path, $1.line) }
        return AuditToolResult(tool: .periphery, state: .ran, summary: counted(rows.count, "unused declaration"), rows: rows)
    }

    /// SwiftLint's and ESLint's JSON. Both end with a non-zero code when they found something, and still print the list.
    private static func lint(_ tool: AuditTool, _ stdout: String, root: String) -> AuditToolResult? {
        guard let start = stdout.firstIndex(of: "["),
              let list = try? JSONSerialization.jsonObject(with: Data(stdout[start...].utf8)) as? [[String: Any]] else { return nil }
        var rows: [(error: Bool, row: AuditToolRow)] = []
        if tool == .swiftlint {
            for item in list {
                guard let file = item["file"] as? String else { continue }
                let rule = item["rule_id"] as? String ?? ""
                rows.append(((item["severity"] as? String)?.lowercased() == "error",
                             AuditToolRow(path: relative(file, root: root), line: item["line"] as? Int ?? 1,
                                          what: "\(item["reason"] as? String ?? "")\(rule.isEmpty ? "" : " (\(rule))")")))
            }
        } else {
            for file in list {
                guard let path = file["filePath"] as? String else { continue }
                for message in file["messages"] as? [[String: Any]] ?? [] {
                    let rule = message["ruleId"] as? String ?? ""
                    rows.append((message["severity"] as? Int == 2,
                                 AuditToolRow(path: relative(path, root: root), line: message["line"] as? Int ?? 1,
                                              what: "\(message["message"] as? String ?? "")\(rule.isEmpty ? "" : " (\(rule))")")))
                }
            }
        }
        rows.sort { ($0.error ? 0 : 1, $0.row.path, $0.row.line) < ($1.error ? 0 : 1, $1.row.path, $1.row.line) }
        let errors = rows.filter(\.error).count
        return AuditToolResult(tool: tool, state: .ran,
                               summary: "\(counted(errors, "error")) · \(counted(rows.count - errors, "warning"))", rows: rows.map(\.row))
    }
}

extension AuditRun {
    /// The languages of the production code, the one with the most files first: what a tool is offered for.
    public var productionLanguages: [String] {
        Dictionary(grouping: files.filter { !$0.isTest }, by: \.language)
            .sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }
            .map(\.key)
    }
}
