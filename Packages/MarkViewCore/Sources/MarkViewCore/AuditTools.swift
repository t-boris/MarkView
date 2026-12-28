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

    /// The command that puts the tool on this Mac. MarkView shows it and never runs it.
    public var install: String {
        switch self {
        case .jscpd: return "npm install -g jscpd"
        case .periphery: return "brew install periphery"
        case .swiftlint: return "brew install swiftlint"
        case .eslint: return "npm install -g eslint"
        }
    }

    /// The rule the tool's findings are problems of.
    public var rule: AuditRule {
        switch self {
        case .jscpd: return .toolDuplicate
        case .periphery: return .toolUnused
        case .swiftlint: return .toolSwiftLint
        case .eslint: return .toolESLint
        }
    }

    /// Where the tool runs in a project that holds the files `paths` (project-relative). A linter is set up where its
    /// configuration lies and Periphery where a Swift package is, which in a repository of several applications is not
    /// the project folder.
    public func plan(in paths: [String]) -> AuditToolPlan {
        func folders(_ wanted: (String) -> Bool) -> [String] {
            Set(paths.filter { wanted(($0 as NSString).lastPathComponent) }.map { ($0 as NSString).deletingLastPathComponent }).sorted()
        }
        switch self {
        case .jscpd:
            return AuditToolPlan(folders: [""])
        case .swiftlint:
            // SwiftLint reads the configuration files of the folders below by itself.
            let configured = paths.contains { ($0 as NSString).lastPathComponent == ".swiftlint.yml" }
            return AuditToolPlan(folders: [""], note: configured ? "" : "SwiftLint's default rules: the project has no .swiftlint.yml")
        case .eslint:
            let configured = folders { $0.hasPrefix("eslint.config.") || $0.hasPrefix(".eslintrc") }
            // A configuration covers the folders below it.
            let outermost = configured.filter { folder in !configured.contains { AuditToolPlan.holds($0, folder) } }
            return AuditToolPlan(folders: outermost, note: outermost.isEmpty ? "no ESLint configuration in this project" : "")
        case .periphery:
            let configured = folders { $0 == ".periphery.yml" }
            let packages = folders { $0 == "Package.swift" }.filter { package in !configured.contains { $0 == package || AuditToolPlan.holds($0, package) } }
            let projects = paths.filter { $0.hasSuffix(".xcodeproj/project.pbxproj") }.map { ($0 as NSString).deletingLastPathComponent }
                .filter { project in !configured.contains(((project as NSString).deletingLastPathComponent)) }
                .map { ($0 as NSString).lastPathComponent }.sorted()
            let found = (configured + packages).sorted()
            let setUp = "an Xcode project needs a .periphery.yml: run `periphery scan --setup` beside it once"
            if found.isEmpty {
                return AuditToolPlan(folders: [], note: projects.isEmpty ? "no Swift package and no .periphery.yml in this project" : setUp)
            }
            return AuditToolPlan(folders: found, note: projects.isEmpty ? "" : "\(projects.joined(separator: ", ")) not read: \(setUp)")
        }
    }

    /// The file a tool writes its report to, inside `output`; nil for a tool that prints it.
    public var reportFile: String? { self == .jscpd ? "jscpd-report.json" : nil }
}

/// Where a tool runs in a project, or why it has nothing to run on.
public struct AuditToolPlan: Equatable, Sendable {
    /// The project-relative folders the tool runs in, "" for the project folder. Empty: the project is not set up for it.
    public let folders: [String]
    /// Why there is no folder, or what a run leaves out; "" when there is nothing to say.
    public let note: String

    /// A run in `folders`, with what the person should know about it.
    public init(folders: [String], note: String = "") {
        self.folders = folders
        self.note = note
    }

    /// Whether the folder `outer` lies above `inner`.
    static func holds(_ outer: String, _ inner: String) -> Bool {
        outer.isEmpty ? !inner.isEmpty : inner.hasPrefix(outer + "/")
    }

    /// The folders by name, for a line of text.
    public var places: String { folders.map { $0.isEmpty ? "the project folder" : $0 }.joined(separator: ", ") }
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
    /// What the tool calls the thing it found (a lint rule, an unused declaration); it tells the findings of one file apart.
    public let name: String?
    /// How serious the tool says it is; nil in a run kept from before the findings became problems.
    public let level: AuditLevel?
    /// The number behind it, when the tool measures one (the lines of a clone).
    public let value: Int?

    public var id: String { "\(path):\(line):\(what)" }

    /// A report at `line` of the project-relative `path`.
    public init(path: String, line: Int, what: String, name: String? = nil, level: AuditLevel? = nil, value: Int? = nil) {
        self.path = path
        self.line = line
        self.what = what
        self.name = name
        self.level = level
        self.value = value
    }
}

/// What a tool gave in one of the folders it ran in.
public struct AuditToolPart: Sendable {
    public let folder: String
    public let result: AuditToolResult

    /// The result of a run in the project-relative `folder`.
    public init(folder: String, result: AuditToolResult) {
        self.folder = folder
        self.result = result
    }
}

/// How the run of a tool ended. A tool that is off has no result.
public enum AuditToolState: String, Codable, Sendable {
    /// `notSetUp`: the project has nothing the tool could run on (no configuration, no package); that is not a failure.
    case ran, missing, failed, timedOut, notSetUp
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
    public static let rowLimit = 5000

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
        case .notSetUp: return summary
        }
    }

    /// Why the tool gave nothing, without the word "failed"; "" for a run that gave something.
    var reason: String {
        switch state {
        case .ran: return ""
        case .failed, .notSetUp: return summary
        case .missing, .timedOut: return line
        }
    }
}

/// Reads the output of the external tools into results.
public enum AuditTools {
    /// What the run of a tool gave. `report` is the file a tool wrote, `root` the project folder its paths are made relative
    /// to, `folder` the project-relative folder it ran in. With `files`, only what lies in one of the project's files is
    /// kept: a linter also reads the build folders and the packages a project downloads.
    public static func result(of tool: AuditTool, run: SubprocessResult, report: Data? = nil, root: String, folder: String = "",
                              files: Set<String>? = nil) -> AuditToolResult {
        let projectRoot = root
        let root = Place(root: root, folder: folder, files: files)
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
        let reason = failure(said: run.stderr + "\n" + run.stdout, root: projectRoot)
        return AuditToolResult(tool: tool, state: .failed, summary: "exit \(run.exitCode)" + (reason.isEmpty ? "" : ": " + reason))
    }

    /// Where a tool ran: the project folder and, inside it, the folder of the run; `files` are the project's own.
    struct Place {
        let root: String
        let folder: String
        var files: Set<String>?

        /// Whether a finding in the project-relative `path` is one of the project.
        func holds(_ path: String) -> Bool { files?.contains(path) ?? true }
    }

    /// Why a tool failed, from what it printed: its own error lines when it has them, else its first lines. The system's
    /// log lines a command-line tool leaks are left out, and paths are those of the project.
    static func failure(said: String, root: String) -> String {
        let base = root.hasSuffix("/") ? String(root.dropLast()) : root
        let lines = said.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0.range(of: #"^\d{4}-\d{2}-\d{2} [\d:.+-]+ \S+\[\d+:\d+\]"#, options: .regularExpression) == nil }
        let errors = lines.filter { $0.lowercased().hasPrefix("error") }
        var text = (errors.isEmpty ? Array(lines.prefix(3)) : Array(errors.prefix(2))).joined(separator: " ")
        for prefix in [base + "/", "/private" + base + "/"] { text = text.replacingOccurrences(of: prefix, with: "") }
        return String(text.prefix(300))
    }

    /// A path a tool printed, relative to the project. `/tmp` and `/private/tmp` name the same folder; a path that is not
    /// absolute is relative to the folder the tool ran in.
    static func relative(_ path: String, root place: Place) -> String {
        let base = place.root.hasSuffix("/") ? String(place.root.dropLast()) : place.root
        var roots = [base]
        if base.hasPrefix("/private/") { roots.append(String(base.dropFirst("/private".count))) } else { roots.append("/private" + base) }
        for candidate in roots where path.hasPrefix(candidate + "/") { return String(path.dropFirst(candidate.count + 1)) }
        let inside = path.hasPrefix("./") ? String(path.dropFirst(2)) : path
        return place.folder.isEmpty || inside.hasPrefix("/") ? inside : place.folder + "/" + inside
    }

    /// One result for a tool that ran in several folders. What ran is kept even when another folder failed, and the
    /// line says which; `note` is what the plan of the run leaves out.
    public static func merged(_ tool: AuditTool, _ parts: [AuditToolPart], note: String = "") -> AuditToolResult {
        func named(_ part: AuditToolPart, _ text: String) -> String {
            parts.count == 1 && part.folder.isEmpty ? text : "\(part.folder.isEmpty ? "the project folder" : part.folder): \(text)"
        }
        let ran = parts.filter { $0.result.state == .ran }, others = parts.filter { $0.result.state != .ran }
        let reasons = others.map { named($0, $0.result.reason) }
        guard !ran.isEmpty else {
            let states = Set(others.map(\.result.state))
            let state: AuditToolState = states.count == 1 ? states.first ?? .failed : .failed
            return AuditToolResult(tool: tool, state: state, summary: reasons.joined(separator: "; "))
        }
        var summary = ran.map { named($0, $0.result.summary) }.joined(separator: "; ")
        if !reasons.isEmpty { summary += " · not read: " + reasons.joined(separator: "; ") }
        if !note.isEmpty { summary += " · " + note }
        return AuditToolResult(tool: tool, state: .ran, summary: summary, rows: ran.flatMap(\.result.rows), total: ran.reduce(0) { $0 + $1.result.total })
    }

    /// What the tools of a run found, as problems of the audit: they count, are ignored, planned and fixed like the others.
    public static func problems(from results: [AuditToolResult]) -> [AuditProblem] {
        AuditScan.numbered(results.filter { $0.state == .ran }.flatMap { result in
            result.rows.map { row in
                AuditProblem(rule: result.tool.rule, at: AuditProblemSite(path: row.path, line: row.line, symbol: row.name ?? ""),
                             found: AuditReading(level: row.level ?? .warning, value: row.value, detail: row.what))
            }
        })
    }

    /// A clone over this many lines is a problem by any convention, as a repeated block of the audit's own rule is.
    static let longClone = 49

    private static func counted(_ number: Int, _ noun: String) -> String { "\(number.formatted()) \(noun)\(number == 1 ? "" : "s")" }

    private static func jscpd(_ report: Data, root: Place) -> AuditToolResult? {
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
            return (lines, AuditToolRow(path: first.path, line: first.line, what: "\(counted(lines, "line")) also in \(second.path):\(second.line)",
                                        level: lines > AuditTools.longClone ? .high : .warning, value: lines))
        }
        .filter { root.holds($0.row.path) }
        .sorted { ($1.lines, $0.row.path, $0.row.line) < ($0.lines, $1.row.path, $1.row.line) }
        let percentage = (total["percentage"] as? NSNumber)?.doubleValue ?? 0
        return AuditToolResult(tool: .jscpd, state: .ran,
                               summary: "\(String(format: "%.1f", percentage)) % duplicated · \(counted(rows.count, "clone"))", rows: rows.map(\.row))
    }

    /// Periphery's JSON: one object per unused declaration, its place as `path:line:column`.
    private static func periphery(_ stdout: String, root: Place) -> AuditToolResult? {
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
                                what: "\(hints.isEmpty ? "unused" : hints): \(kind) \(item["name"] as? String ?? "")".trimmingCharacters(in: .whitespaces),
                                name: item["name"] as? String, level: .warning)
        }
        .filter { root.holds($0.path) }
        .sorted { ($0.path, $0.line) < ($1.path, $1.line) }
        return AuditToolResult(tool: .periphery, state: .ran, summary: counted(rows.count, "unused declaration"), rows: rows)
    }

    /// SwiftLint's and ESLint's JSON. Both end with a non-zero code when they found something, and still print the list.
    private static func lint(_ tool: AuditTool, _ stdout: String, root: Place) -> AuditToolResult? {
        guard let start = stdout.firstIndex(of: "["),
              let list = try? JSONSerialization.jsonObject(with: Data(stdout[start...].utf8)) as? [[String: Any]] else { return nil }
        var rows: [(error: Bool, row: AuditToolRow)] = []
        if tool == .swiftlint {
            for item in list {
                guard let file = item["file"] as? String else { continue }
                let rule = item["rule_id"] as? String ?? ""
                let error = (item["severity"] as? String)?.lowercased() == "error"
                rows.append((error, AuditToolRow(path: relative(file, root: root), line: item["line"] as? Int ?? 1,
                                                 what: "\(item["reason"] as? String ?? "")\(rule.isEmpty ? "" : " (\(rule))")",
                                                 name: rule.isEmpty ? nil : rule, level: error ? .high : .warning)))
            }
        } else {
            for file in list {
                guard let path = file["filePath"] as? String else { continue }
                for message in file["messages"] as? [[String: Any]] ?? [] {
                    let rule = message["ruleId"] as? String ?? ""
                    let error = message["severity"] as? Int == 2
                    rows.append((error, AuditToolRow(path: relative(path, root: root), line: message["line"] as? Int ?? 1,
                                                     what: "\(message["message"] as? String ?? "")\(rule.isEmpty ? "" : " (\(rule))")",
                                                     name: rule.isEmpty ? nil : rule, level: error ? .high : .warning)))
                }
            }
        }
        rows = rows.filter { root.holds($0.row.path) }
        rows.sort { ($0.error ? 0 : 1, $0.row.path, $0.row.line) < ($1.error ? 0 : 1, $1.row.path, $1.row.line) }
        let errors = rows.filter(\.error).count
        return AuditToolResult(tool: tool, state: .ran,
                               summary: "\(counted(errors, "error")) · \(counted(rows.count - errors, "warning"))", rows: rows.map(\.row))
    }
}

extension AuditRun {
    /// Puts what the tools of the run found among its problems, in place of what they found before.
    public mutating func takeToolProblems() {
        problems = AuditScan.ordered((problems ?? []).filter { $0.rule.tool == nil } + AuditTools.problems(from: tools ?? []))
    }

    /// The languages of the production code, the one with the most files first: what a tool is offered for.
    public var productionLanguages: [String] {
        Dictionary(grouping: files.filter { !$0.isTest }, by: \.language)
            .sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }
            .map(\.key)
    }
}
