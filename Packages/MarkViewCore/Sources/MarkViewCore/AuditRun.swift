import Foundation

// MARK: - History

/// The periods hotspots can be ranked for (REQ-003).
public enum AuditPeriod: Int, CaseIterable, Codable, Sendable {
    case threeMonths, sixMonths, twelveMonths, all

    public var title: String {
        switch self {
        case .threeMonths: return "3 months"
        case .sixMonths: return "6 months"
        case .twelveMonths: return "12 months"
        case .all: return "All"
        }
    }

    var days: Int? {
        switch self {
        case .threeMonths: return 91
        case .sixMonths: return 182
        case .twelveMonths: return 365
        case .all: return nil
        }
    }
}

/// Whether the change history could be read.
public enum AuditHistoryState: String, Codable, Sendable {
    case available, notARepository, timedOut, failed
}

/// How often one file changed, per `AuditPeriod` (indexed by its raw value).
public struct AuditChurn: Codable, Equatable, Sendable {
    public var commits: [Int]
    public var bugFixes: [Int]

    /// Counts per period; a file starts with none.
    public init(commits: [Int] = Array(repeating: 0, count: AuditPeriod.allCases.count),
                bugFixes: [Int] = Array(repeating: 0, count: AuditPeriod.allCases.count)) {
        self.commits = commits
        self.bugFixes = bugFixes
    }
}

/// The change history of a project, counted per file and period.
public struct AuditHistory: Equatable, Sendable {
    public var state: AuditHistoryState
    public var churn: [String: AuditChurn]
    /// Commits in each period, indexed by `AuditPeriod.rawValue`.
    public var commits: [Int]

    /// An empty history that says why nothing was counted.
    public static func unavailable(_ state: AuditHistoryState) -> AuditHistory {
        AuditHistory(state: state, churn: [:], commits: Array(repeating: 0, count: AuditPeriod.allCases.count))
    }

    /// The format `parse` reads: a `>` line with the commit time and subject, then the paths it touched.
    public static let logArguments = ["log", "-n", "20000", "--format=>%ct%x1f%s", "--name-only", "--no-renames", "--relative"]

    /// Counts commits and bug-fix commits per path from `git log` output in `logArguments` format.
    public static func parse(log: String, now: Date) -> AuditHistory {
        var tally = LogTally(now: now)
        for line in log.split(separator: "\n", omittingEmptySubsequences: true) {
            if line.hasPrefix(">") {
                tally.startCommit(line.dropFirst())
            } else {
                tally.touch(String(line))
            }
        }
        return AuditHistory(state: .available, churn: tally.churn, commits: tally.commits)
    }

    /// The counts while a log is read, commit by commit.
    private struct LogTally {
        private(set) var churn: [String: AuditChurn] = [:]
        private(set) var commits: [Int]
        /// The oldest commit time each period takes; nil takes every commit.
        private let cutoffs: [TimeInterval?]
        private var inPeriod: [Bool]
        private var isBugFix = false

        init(now: Date) {
            cutoffs = AuditPeriod.allCases.map { period in period.days.map { now.timeIntervalSince1970 - Double($0) * 86_400 } }
            commits = Array(repeating: 0, count: cutoffs.count)
            inPeriod = Array(repeating: false, count: cutoffs.count)
        }

        /// Reads a commit line: its time and its subject.
        mutating func startCommit(_ header: Substring) {
            let parts = header.split(separator: "\u{1f}", maxSplits: 1, omittingEmptySubsequences: false)
            let time = parts.first.flatMap { TimeInterval($0) } ?? 0
            isBugFix = parts.count > 1 && AuditHistory.isBugFixSubject(String(parts[1]))
            inPeriod = cutoffs.map { cutoff in cutoff.map { time >= $0 } ?? true }
            for index in commits.indices where inPeriod[index] { commits[index] += 1 }
        }

        /// Counts the current commit for a path it touched.
        mutating func touch(_ path: String) {
            var entry = churn[path] ?? AuditChurn()
            for index in inPeriod.indices where inPeriod[index] {
                entry.commits[index] += 1
                if isBugFix { entry.bugFixes[index] += 1 }
            }
            churn[path] = entry
        }
    }

    /// A commit whose subject says it fixes something ("Fix ...", "BUG-12: ...", "hotfix").
    static func isBugFixSubject(_ subject: String) -> Bool {
        let words = subject.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        return words.contains { $0 == "fix" || $0 == "fixes" || $0 == "fixed" || $0 == "bug" || $0 == "bugfix" || $0 == "hotfix" }
    }
}

// MARK: - Skipped files

/// Why a file of the project was left out of a run.
public enum AuditSkipReason: String, Codable, CaseIterable, Sendable {
    case dependenciesAndBuild, generatedOrMinified, tooLarge, notSource, unreadable

    public var title: String {
        switch self {
        case .dependenciesAndBuild: return "dependencies and build output"
        case .generatedOrMinified: return "generated or minified"
        case .tooLarge: return "over 512 KB"
        case .notSource: return "configuration, data and documents"
        case .unreadable: return "not readable as text"
        }
    }
}

// MARK: - The saved run

/// One finished audit run (REQ-007): everything the tab shows, measured for the whole project. A module is a view over it.
public struct AuditRun: Codable, Equatable, Sendable {
    public var date: Date
    /// The short hash of the measured commit, or nil outside a git repository.
    public var commit: String?
    public var uncommittedFiles: Int
    public var history: AuditHistoryState
    /// Commits in each period, indexed by `AuditPeriod.rawValue`.
    public var commitsInPeriod: [Int]
    public var files: [AuditFile]
    public var functions: [AuditFunction]
    public var types: [AuditType]
    public var churn: [String: AuditChurn]
    public var skipped: [String: Int]
    /// The dependency rule checked against the project's rules file (REQ-004), or nil when it was not checked.
    public var layers: AuditLayerCheck?
    /// The layering proposed while the project has no rules file, and how many files it leaves unassigned.
    public var proposal: AuditRules?
    public var proposalUnassigned: Int?
    /// Why the project's rules file could not be used.
    public var rulesProblem: String?
    /// The control numbers of the run before this one (REQ-007), or nil for a first run.
    public var previous: AuditSnapshot?
    /// What the external tools the person turned on gave (REQ-008), or nil when none was on.
    public var tools: [AuditToolResult]?
    /// Every place that breaks a rule that is on (REQ-011), or nil for a run saved before the rules existed.
    public var problems: [AuditProblem]?
    /// The project's logical components (REQ-013), or nil when they were not worked out.
    public var components: [AuditComponent]?
    /// The limits the problems were found with (rule -> warning, high), or nil in a run from before the rules.
    public var limits: [String: [Int]]?
    /// The components in their layers and what depends on what, or nil when the components are not known.
    public var architecture: AuditArchitecture?

    /// What a run measured in the project's files.
    public struct Contents: Sendable {
        public var files: [AuditFile]
        public var functions: [AuditFunction]
        public var types: [AuditType]
        /// How many files were left out, by reason.
        public var skipped: [AuditSkipReason: Int]

        /// The measured items in any order, with the count of what was left out.
        public init(files: [AuditFile], functions: [AuditFunction], types: [AuditType], skipped: [AuditSkipReason: Int] = [:]) {
            self.files = files
            self.functions = functions
            self.types = types
            self.skipped = skipped
        }
    }

    /// A run of `date` over what was measured at the git state `git`; history of files that were not measured is dropped.
    public init(date: Date, git: AuditSource.GitFacts, contents: Contents) {
        self.date = date
        self.commit = git.commit
        self.uncommittedFiles = git.uncommittedFiles
        self.history = git.history.state
        self.commitsInPeriod = git.history.commits
        self.files = contents.files.sorted { $0.path < $1.path }
        self.functions = contents.functions
        self.types = contents.types
        let measured = Set(contents.files.map(\.path))
        self.churn = git.history.churn.filter { measured.contains($0.key) }
        self.skipped = Dictionary(uniqueKeysWithValues: contents.skipped.map { ($0.key.rawValue, $0.value) })
    }

    /// How many files were left out for one reason.
    public func skippedCount(_ reason: AuditSkipReason) -> Int { skipped[reason.rawValue] ?? 0 }
}

// MARK: - Views over a run

/// The control numbers of a set of files.
public struct AuditTotals: Equatable, Sendable {
    public var files = 0
    public var functions = 0
    public var complexityWarning = 0
    public var complexityHigh = 0
    public var lengthWarning = 0
    public var lengthHigh = 0
    public var parametersWarning = 0
    public var parametersHigh = 0
    public var filesWarning = 0
    public var filesHigh = 0
    public var typesWarning = 0
    public var typesHigh = 0

    fileprivate mutating func count(_ file: AuditFile) {
        files += 1
        functions += file.functions
        let level = AuditThresholds.fileLines.level(of: file.lines)
        if level >= .warning { filesWarning += 1 }
        if level == .high { filesHigh += 1 }
    }

    fileprivate mutating func count(_ function: AuditFunction) {
        if function.complexity > AuditThresholds.complexity.warning { complexityWarning += 1 }
        if function.complexity > AuditThresholds.complexity.high { complexityHigh += 1 }
        if function.length > AuditThresholds.functionLength.warning { lengthWarning += 1 }
        if function.length > AuditThresholds.functionLength.high { lengthHigh += 1 }
        if function.parameters > AuditThresholds.parameters.warning { parametersWarning += 1 }
        if function.parameters > AuditThresholds.parameters.high { parametersHigh += 1 }
    }

    fileprivate mutating func count(_ type: AuditType) {
        if type.length > AuditThresholds.typeLines.warning { typesWarning += 1 }
        if type.length > AuditThresholds.typeLines.high { typesHigh += 1 }
    }
}

/// The totals of the production code of one language.
public struct AuditLanguageRow: Equatable, Sendable, Identifiable {
    public let language: String
    public let totals: AuditTotals
    public var id: String { language }
}

/// A file that is both changed often and complex: where refactoring pays off first.
public struct AuditHotspot: Equatable, Sendable, Identifiable {
    public let file: AuditFile
    public let commits: Int
    public let bugFixes: Int
    public var score: Int { commits * file.complexity }
    public var id: String { file.path }
}

extension AuditRun {
    /// The folders the project falls into (REQ-010): the top-level folders, with a folder that holds more than a quarter
    /// of the production code split into its subfolders, down to four levels. A file belongs to the deepest module above it.
    public var modules: [String] {
        let production = files.filter { !$0.isTest }
        let totalLines = max(1, production.reduce(0) { $0 + $1.lines })
        var modules: Set<String> = []
        func children(of folder: String) -> Set<String> {
            let prefix = folder.isEmpty ? "" : folder + "/"
            var found: Set<String> = []
            for file in production where file.path.hasPrefix(prefix) {
                let rest = file.path.dropFirst(prefix.count).split(separator: "/")
                found.insert(rest.count > 1 ? prefix + rest[0] : folder)
            }
            return found
        }
        func lines(under folder: String) -> Int {
            production.reduce(0) { $1.path.hasPrefix(folder + "/") ? $0 + $1.lines : $0 }
        }
        var pending = Array(children(of: "")).map { ($0, 1) }
        while let (folder, depth) = pending.popLast() {
            let parts = children(of: folder)
            if !folder.isEmpty, depth < 4, parts.count > 2, lines(under: folder) * 4 > totalLines {
                for part in parts where part != folder { pending.append((part, depth + 1)) }
                if parts.contains(folder) { modules.insert(folder) }
            } else {
                modules.insert(folder)
            }
        }
        return modules.sorted()
    }

    /// The module a path belongs to: the deepest of `modules` above it.
    public static func module(of path: String, in modules: [String]) -> String {
        modules.filter { !$0.isEmpty && path.hasPrefix($0 + "/") }.max { $0.count < $1.count } ?? ""
    }

    /// The paths of a scope: every measured file for an empty scope, else the files of the chosen modules.
    public func paths(inModules scope: Set<String>) -> Set<String> {
        guard !scope.isEmpty else { return Set(files.map(\.path)) }
        let all = modules
        return Set(files.map(\.path).filter { scope.contains(Self.module(of: $0, in: all)) })
    }

    /// The control numbers of the production files among `paths`, or of the test files with `tests`.
    public func totals(of paths: Set<String>, tests: Bool) -> AuditTotals {
        totals(files: files.filter { paths.contains($0.path) && $0.isTest == tests })
    }

    private func totals(files chosen: [AuditFile]) -> AuditTotals {
        let paths = Set(chosen.map(\.path))
        var totals = AuditTotals()
        for file in chosen { totals.count(file) }
        for function in functions where paths.contains(function.path) { totals.count(function) }
        for type in types where paths.contains(type.path) { totals.count(type) }
        return totals
    }

    /// Production code per language, largest first. A language with no function reader is not in this table.
    public func languages(of paths: Set<String>) -> [AuditLanguageRow] {
        let chosen = files.filter { paths.contains($0.path) && !$0.isTest && $0.hasFunctionReader }
        return Dictionary(grouping: chosen, by: \.language)
            .map { AuditLanguageRow(language: $0.key, totals: totals(files: $0.value)) }
            .sorted { ($0.totals.functions, $1.language) > ($1.totals.functions, $0.language) }
    }

    /// The languages measured for size only, with their file counts.
    public func sizeOnlyLanguages(of paths: Set<String>) -> [(language: String, files: Int)] {
        Dictionary(grouping: files.filter { paths.contains($0.path) && !$0.hasFunctionReader }, by: \.language)
            .map { (language: $0.key, files: $0.value.count) }
            .sorted { $0.language < $1.language }
    }

    /// Production files ranked by commits in the period times summed complexity (REQ-003). Files with a zero score are left out.
    public func hotspots(period: AuditPeriod, of paths: Set<String>) -> [AuditHotspot] {
        files.compactMap { file -> AuditHotspot? in
            guard paths.contains(file.path), !file.isTest, let entry = churn[file.path] else { return nil }
            let hotspot = AuditHotspot(file: file, commits: entry.commits[period.rawValue], bugFixes: entry.bugFixes[period.rawValue])
            return hotspot.score > 0 ? hotspot : nil
        }
        .sorted { ($0.score, $1.file.path) > ($1.score, $0.file.path) }
    }
}
