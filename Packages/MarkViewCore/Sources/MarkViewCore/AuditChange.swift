import Foundation

// MARK: - What a change did to a measured item

public enum AuditChangeStatus: String, Codable, Sendable {
    case added, modified, deleted
}

/// Whether the change made a measured item worse, left a problem that was there, or made it better (REQ-010).
public enum AuditChangeOrigin: Int, Sendable, Comparable {
    /// The change took a number past a threshold it was under before.
    case introduced
    /// Over a threshold before the change and still over it.
    case preExisting
    /// Over a threshold before the change and under it, or gone, after it.
    case improved
    /// Under every threshold before and after.
    case unchanged

    public static func < (lhs: AuditChangeOrigin, rhs: AuditChangeOrigin) -> Bool { lhs.rawValue < rhs.rawValue }

    /// Compares the levels of the same measures before and after.
    static func of(before: [AuditLevel], after: [AuditLevel]?) -> AuditChangeOrigin {
        let wasOver = before.contains { $0 > .ok }
        guard let after else { return wasOver ? .improved : .unchanged }
        if zip(before, after).contains(where: { $1 > $0 }) { return .introduced }
        if after.contains(where: { $0 > .ok }) { return .preExisting }
        return wasOver ? .improved : .unchanged
    }
}

/// One source file of a change with its numbers on both sides.
public struct AuditChangedFile: Codable, Equatable, Sendable, Identifiable {
    public let path: String
    public let status: AuditChangeStatus
    public let before: AuditFile?
    public let after: AuditFile?
    public let addedLines: Int
    public let removedLines: Int

    public var id: String { path }

    public var origin: AuditChangeOrigin {
        .of(before: [before.map { AuditThresholds.fileLines.level(of: $0.lines) } ?? .ok],
            after: after.map { [AuditThresholds.fileLines.level(of: $0.lines)] })
    }
}

/// A function the change touched, added, or removed while it was over a threshold.
public struct AuditChangedFunction: Codable, Equatable, Sendable, Identifiable {
    public let before: AuditFunction?
    public let after: AuditFunction?

    public var path: String { after?.path ?? before?.path ?? "" }
    public var name: String { after?.name ?? before?.name ?? "" }
    public var id: String { "\(path)|\(name)|\(after?.line ?? -(before?.line ?? 0))" }

    public var origin: AuditChangeOrigin {
        .of(before: Self.levels(before), after: after.map { Self.levels($0) })
    }

    private static func levels(_ function: AuditFunction?) -> [AuditLevel] {
        guard let function else { return [.ok, .ok, .ok] }
        return [AuditThresholds.complexity.level(of: function.complexity), AuditThresholds.functionLength.level(of: function.length),
                AuditThresholds.parameters.level(of: function.parameters)]
    }
}

/// One finished audit of a change (REQ-010): a pull request, a branch, or this checkout, against the commit it started from.
public struct AuditChangeRun: Codable, Equatable, Sendable {
    public var date: Date
    /// What was audited, as the picker names it.
    public var title: String
    /// The branch the change is compared with ("main").
    public var baseName: String
    /// The short hash of the commit the change starts from.
    public var base: String
    /// The short hash of the change's last commit, or nil when the working copy was read.
    public var head: String?
    public var files: [AuditChangedFile]
    public var functions: [AuditChangedFunction]
    /// The changed files as they are after the change, measured: what a finding's lines are checked against.
    public var after: AuditRun
    /// Line ranges the change added or rewrote, per path, as `[first, last]`.
    public var ranges: [String: [[Int]]]
    /// The dependency-rule violations of the changed files (REQ-004, REQ-010), or nil when the project declares no layers.
    public var violations: [AuditChangedViolation]?
    /// Changed files that are not source code the audit measures.
    public var notMeasured: Int
    /// Changed source files left out because the change has more than `AuditChange.fileLimit` of them.
    public var overLimit: Int

    public init(date: Date, title: String, baseName: String, base: String, head: String?, files: [AuditChangedFile],
                functions: [AuditChangedFunction], after: AuditRun, ranges: [String: [[Int]]], notMeasured: Int, overLimit: Int) {
        self.date = date
        self.title = title
        self.baseName = baseName
        self.base = base
        self.head = head
        self.files = files
        self.functions = functions
        self.after = after
        self.ranges = ranges
        self.notMeasured = notMeasured
        self.overLimit = overLimit
    }

    public func count(_ origin: AuditChangeOrigin) -> (functions: Int, files: Int) {
        (functions.filter { $0.origin == origin }.count, files.filter { $0.origin == origin }.count)
    }

    /// Worst first: what the change introduced, then what was there, then what it improved.
    public var orderedFunctions: [AuditChangedFunction] {
        functions.sorted {
            ($0.origin, -($0.after ?? $0.before)!.complexity, $0.path, $0.after?.line ?? 0)
                < ($1.origin, -($1.after ?? $1.before)!.complexity, $1.path, $1.after?.line ?? 0)
        }
    }

    public var orderedFiles: [AuditChangedFile] {
        files.sorted { ($0.origin, $0.path) < ($1.origin, $1.path) }
    }
}

/// A dependency-rule violation in a changed file, and whether the change brought it.
public struct AuditChangedViolation: Codable, Equatable, Sendable, Identifiable {
    public let violation: AuditViolation
    /// False for a violation the file already had before the change.
    public let introduced: Bool

    public var id: String { violation.key }
}

// MARK: - Reading a change

public enum AuditChange {
    /// The most source files of one change that are read and measured.
    public static let fileLimit = 300

    /// One file of a unified diff.
    public struct DiffFile: Equatable, Sendable {
        public var path: String
        public var status: AuditChangeStatus
        /// Lines of the new file the change added or rewrote. A place where lines were only removed is the line before it.
        public var ranges: [ClosedRange<Int>]
        public var added: Int
        public var removed: Int
    }

    /// Reads `git diff -U0 --no-renames` output (paths not quoted). The lines of a hunk are counted, so a removed line
    /// that starts with `-- ` is not taken for a file header.
    public static func parse(diff: String) -> [DiffFile] {
        var files: [DiffFile] = []
        var current: DiffFile?
        var oldPath = ""
        var pendingOld = 0, pendingNew = 0
        func close() {
            if let file = current, !file.path.isEmpty { files.append(file) }
            current = nil
        }
        for line in diff.split(separator: "\n", omittingEmptySubsequences: false) {
            if pendingOld > 0, line.hasPrefix("-") { pendingOld -= 1; continue }
            if pendingNew > 0, line.hasPrefix("+") { pendingNew -= 1; continue }
            if line.hasPrefix("\\") { continue } // "\ No newline at end of file"
            pendingOld = 0
            pendingNew = 0
            if line.hasPrefix("diff --git ") {
                close()
                current = DiffFile(path: "", status: .modified, ranges: [], added: 0, removed: 0)
                oldPath = ""
            } else if line.hasPrefix("new file mode") {
                current?.status = .added
            } else if line.hasPrefix("deleted file mode") {
                current?.status = .deleted
            } else if line.hasPrefix("--- ") {
                oldPath = path(String(line.dropFirst(4)), prefix: "a/")
            } else if line.hasPrefix("+++ ") {
                let new = path(String(line.dropFirst(4)), prefix: "b/")
                current?.path = new.isEmpty ? oldPath : new
            } else if line.hasPrefix("@@ "), let hunk = hunk(line) {
                pendingOld = hunk.oldCount
                pendingNew = hunk.newCount
                current?.added += hunk.newCount
                current?.removed += hunk.oldCount
                let first = max(1, hunk.newStart)
                current?.ranges.append(first...(hunk.newCount > 0 ? hunk.newStart + hunk.newCount - 1 : first))
            }
        }
        close()
        return files
    }

    /// The path of a `---` or `+++` line, or "" for `/dev/null`. git ends a path that holds a space with a tab.
    private static func path(_ text: String, prefix: String) -> String {
        var text = text
        if text.hasSuffix("\t") { text.removeLast() }
        if text == "/dev/null" { return "" }
        return text.hasPrefix(prefix) ? String(text.dropFirst(prefix.count)) : text
    }

    /// `@@ -12,3 +14,5 @@`; a count left out is 1.
    private static func hunk(_ line: Substring) -> (oldCount: Int, newStart: Int, newCount: Int)? {
        let parts = line.split(separator: " ")
        guard parts.count >= 3, parts[1].hasPrefix("-"), parts[2].hasPrefix("+") else { return nil }
        func numbers(_ part: Substring) -> (start: Int, count: Int)? {
            let values = part.dropFirst().split(separator: ",")
            guard let first = values.first, let start = Int(first) else { return nil }
            return (start, values.count > 1 ? Int(values[1]) ?? 1 : 1)
        }
        guard let old = numbers(parts[1]), let new = numbers(parts[2]) else { return nil }
        return (old.count, new.start, new.count)
    }

    /// One changed source file with its text on both sides (nil where it does not exist).
    public struct Input: Sendable {
        public var file: DiffFile
        public var before: String?
        public var after: String?

        public init(file: DiffFile, before: String?, after: String?) {
            self.file = file
            self.before = before
            self.after = after
        }
    }

    public struct Comparison: Sendable {
        public var files: [AuditChangedFile]
        public var functions: [AuditChangedFunction]
        /// The measurement of every file as it is after the change.
        public var after: [AuditFileMeasurement]
    }

    /// Measures both sides of every file. A function is part of the change when the change touched one of its lines, when
    /// it is new, or when it was over a threshold and is gone. Functions are paired by name, in their order in the file.
    public static func compare(_ inputs: [Input]) -> Comparison {
        var result = Comparison(files: [], functions: [], after: [])
        for input in inputs.sorted(by: { $0.file.path < $1.file.path }) {
            let path = input.file.path
            let before = input.before.flatMap { CodeAudit.measure(path: path, text: $0) }
            let after = input.after.flatMap { CodeAudit.measure(path: path, text: $0) }
            guard before != nil || after != nil else { continue }
            result.files.append(AuditChangedFile(path: path, status: input.file.status, before: before?.file, after: after?.file,
                                                 addedLines: input.file.added, removedLines: input.file.removed))
            if let after { result.after.append(after) }

            var earlier: [String: [AuditFunction]] = [:]
            for function in before?.functions ?? [] { earlier[function.name, default: []].append(function) }
            for (index, function) in (after?.functions ?? []).enumerated() {
                let old = earlier[function.name]?.isEmpty == false ? earlier[function.name]?.removeFirst() : nil
                let span = function.line...max(function.line, after?.lastLines[index] ?? function.line)
                if old == nil || input.file.ranges.contains(where: { $0.overlaps(span) }) {
                    result.functions.append(AuditChangedFunction(before: old, after: function))
                }
            }
            for gone in earlier.values.joined() where gone.worstLevel > .ok {
                result.functions.append(AuditChangedFunction(before: gone, after: nil))
            }
        }
        return result
    }

    // MARK: The dependency rule of a change

    /// The violations of the changed files after the change, each marked as brought by the change or there before it.
    /// `project` is the text of the project's files as the folder holds them; each side of the change is laid over it, so
    /// a type is found in the file that declares it on that side.
    public static func violations(rules: AuditRules, project: [String: String], projectTypes: [AuditType], inputs: [Input]) -> [AuditChangedViolation] {
        let changed = Set(inputs.map(\.file.path))
        func check(_ side: KeyPath<Input, String?>) -> [AuditViolation] {
            var texts = project.filter { !changed.contains($0.key) }
            var types = projectTypes.filter { !changed.contains($0.path) }
            var files: [AuditFile] = []
            for input in inputs {
                guard let text = input[keyPath: side] else { continue }
                texts[input.file.path] = text
                if let measured = CodeAudit.measure(path: input.file.path, text: text) {
                    types += measured.types
                    files.append(measured.file)
                }
            }
            // The other files only have to be placed in a layer, as targets.
            let others = project.keys.filter { !changed.contains($0) }.compactMap { path -> AuditFile? in
                AuditLanguage.describe(path: path).map {
                    AuditFile(path: path, language: $0.name, lines: 0, isTest: OrganismAnatomyAnalyzer.isTestPath(path),
                              hasFunctionReader: $0.hasFunctionReader, functions: 0, complexity: 0)
                }
            }
            let dependencies = AuditLayers.read(texts: texts, types: types, only: changed)
            return AuditLayers.check(rules, files: files + others, dependencies: dependencies).violations
        }
        let before = Set(check(\.before).map(\.key))
        return check(\.after).map { AuditChangedViolation(violation: $0, introduced: !before.contains($0.key)) }
            .sorted { ($0.introduced ? 0 : 1, $0.violation.path, $0.violation.line) < ($1.introduced ? 0 : 1, $1.violation.path, $1.violation.line) }
    }

    // MARK: The change as the assistant reads it

    /// The changed parts of a file as it is after the change, every line with its number and a `+` on the lines the change
    /// added or rewrote, with `context` lines around each part. Parts that touch are joined.
    public static func listing(path: String, text: String, ranges: [ClosedRange<Int>], context: Int = 20) -> String {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard !lines.isEmpty else { return "" }
        var parts: [ClosedRange<Int>] = []
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            let part = max(1, range.lowerBound - context)...min(lines.count, max(range.lowerBound, range.upperBound) + context)
            if let last = parts.last, part.lowerBound <= last.upperBound + 1 {
                parts[parts.count - 1] = last.lowerBound...max(last.upperBound, part.upperBound)
            } else if part.lowerBound <= part.upperBound {
                parts.append(part)
            }
        }
        var out = ["=== \(path) (\(lines.count) lines)"]
        for part in parts {
            if part.lowerBound > 1 { out.append("     ...") }
            for number in part where number <= lines.count {
                let changed = ranges.contains { $0.contains(number) }
                out.append("\(changed ? "+" : " ")\(String(repeating: " ", count: max(0, 5 - String(number).count)))\(number)  \(lines[number - 1])")
            }
        }
        return out.joined(separator: "\n")
    }
}

extension AuditChangeRun {
    /// The ranges of a path as closed ranges.
    public func changedRanges(of path: String) -> [ClosedRange<Int>] {
        (ranges[path] ?? []).compactMap { $0.count == 2 && $0[0] <= $0[1] ? $0[0]...$0[1] : nil }
    }

    /// The changed files a semantic pass reads: the ones that still exist, the most complex first.
    public func targets(limit: Int) -> [String] {
        files.compactMap(\.after).filter { $0.hasFunctionReader }
            .sorted { ($0.complexity, $1.path) > ($1.complexity, $0.path) }
            .prefix(max(0, limit)).map(\.path)
    }
}
