import Foundation

// How the AI readiness of a project is measured (REQ-001): what one file's text says by itself (`FileFacts`, kept between
// checks so that a watched change measures only the files that changed), and what needs every file (uses, tests, duplicates).

extension AuditReadiness {
    /// A type a file declares (an extension declares nothing).
    public struct Declared: Equatable, Sendable {
        public let name: String
        public let line: Int
    }

    /// What the text of one file says about its readiness, whatever the other files are.
    public struct FileFacts: Equatable, Sendable {
        public let tokens: Int
        public let repeatedLines: Int
        public let purposeStated: Bool
        public let mainType: String
        public let declared: [Declared]
        /// For a test file: every identifier it names. Empty for a production file.
        public let names: Set<String>
    }

    /// Reads the facts of a measured file from its text.
    public static func facts(of measurement: AuditFileMeasurement, text: String) -> FileFacts {
        let path = measurement.file.path
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        let main = mainType(of: measurement)
        let isSwift = path.hasSuffix(".swift")
        let declared = measurement.types.compactMap { type -> Declared? in
            let line = type.line >= 1 && type.line <= lines.count ? lines[type.line - 1] : ""
            if isSwift, line.split(whereSeparator: { !$0.isLetter }).contains("extension") { return nil }
            return Declared(name: type.name, line: type.line)
        }
        return FileFacts(tokens: AuditReadinessLimits.tokens(in: text), repeatedLines: repeatedLines(lines),
                         purposeStated: AuditPurpose.isStated(path: path, lines: lines, mainLine: main?.line),
                         mainType: main.map { simpleName($0.name) } ?? "", declared: declared,
                         names: measurement.file.isTest ? identifiers(in: text) : [])
    }

    /// The facts of many files, read side by side on the cooperative pool.
    public static func facts(of measurements: [AuditFileMeasurement], texts: [String: String]) async -> [String: FileFacts] {
        let chunkSize = max(8, measurements.count / max(1, ProcessInfo.processInfo.activeProcessorCount * 2) + 1)
        return await withTaskGroup(of: [(String, FileFacts)].self) { group in
            for start in stride(from: 0, to: measurements.count, by: chunkSize) {
                let chunk = Array(measurements[start..<min(start + chunkSize, measurements.count)])
                group.addTask {
                    chunk.compactMap { measurement in
                        Task.isCancelled ? nil : texts[measurement.file.path].map { (measurement.file.path, facts(of: measurement, text: $0)) }
                    }
                }
            }
            var all: [String: FileFacts] = [:]
            for await part in group { for (path, facts) in part { all[path] = facts } }
            return all
        }
    }

    /// The lines of at least `nonTrivialLine` characters whose text is on another line of the file too.
    static func repeatedLines(_ trimmed: [String]) -> Int {
        var counts: [String: Int] = [:]
        for line in trimmed where line.utf8.count >= AuditReadinessLimits.nonTrivialLine { counts[line, default: 0] += 1 }
        return counts.values.reduce(0) { $1 > 1 ? $0 + $1 : $0 }
    }

    /// The type a file is about: the one named like the file, else its longest.
    private static func mainType(of measurement: AuditFileMeasurement) -> AuditType? {
        let stem = ((measurement.file.path as NSString).lastPathComponent as NSString).deletingPathExtension
        let base = String(stem.split(whereSeparator: { $0 == "+" || $0 == "." }).first ?? "")
        return measurement.types.first { simpleName($0.name) == base }
            ?? measurement.types.max { ($0.length, $1.line) < ($1.length, $0.line) }
    }

    static func simpleName(_ qualified: String) -> String {
        let last = qualified.split(separator: ".").last.map(String.init) ?? qualified
        return String(last.prefix { $0.isLetter || $0.isNumber || $0 == "_" })
    }

    /// Every ASCII identifier of a text.
    static func identifiers(in text: String) -> Set<String> {
        var found: Set<String> = []
        var word: [UInt8] = []
        func isPart(_ byte: UInt8) -> Bool {
            (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A) || byte == 0x5F
        }
        for byte in text.utf8 {
            if isPart(byte) {
                word.append(byte)
            } else if !word.isEmpty {
                found.insert(String(decoding: word, as: UTF8.self))
                word.removeAll(keepingCapacity: true)
            }
        }
        if !word.isEmpty { found.insert(String(decoding: word, as: UTF8.self)) }
        return found
    }

    // MARK: The whole project

    /// What measuring the readiness of a project needs.
    public struct Inputs: Sendable {
        /// Every measured file of the project, production and test.
        public var measurements: [AuditFileMeasurement]
        public var facts: [String: FileFacts]
        /// The uses the dependency rule reads.
        public var dependencies: AuditDependencies
        public var functionLength: Int
        /// The files to rank; nil ranks every production file.
        public var only: Set<String>?

        /// The measured files with their facts and uses.
        public init(measurements: [AuditFileMeasurement], facts: [String: FileFacts], dependencies: AuditDependencies,
                    functionLength: Int = AuditThresholds.functionLength.warning, only: Set<String>? = nil) {
            self.measurements = measurements
            self.facts = facts
            self.dependencies = dependencies
            self.functionLength = functionLength
            self.only = only
        }
    }

    /// The readiness of every production file, with what needs the whole project: the files each one uses and is used by,
    /// whether a test names it, and the type names declared in more than one file. `project` is kept as it is.
    public static func measure(_ inputs: Inputs, project: AuditProjectReadiness? = nil) -> AuditReadiness {
        var targets: [String: Set<String>] = [:]
        var users: [String: Set<String>] = [:]
        for use in inputs.dependencies.uses {
            targets[use.path, default: []].insert(use.target)
            users[use.target, default: []].insert(use.path)
        }
        var tested: Set<String> = []
        for measurement in inputs.measurements where measurement.file.isTest { tested.formUnion(inputs.facts[measurement.file.path]?.names ?? []) }
        let duplicates = duplicateTypes(inputs)
        var duplicateNames: [String: [String]] = [:]
        for duplicate in duplicates { for path in Set(duplicate.files) { duplicateNames[path, default: []].append(duplicate.name) } }

        let files = inputs.measurements.compactMap { measurement -> AuditFileReadiness? in
            let file = measurement.file
            guard !file.isTest, inputs.only?.contains(file.path) != false, let facts = inputs.facts[file.path] else { return nil }
            let covered = AuditLayers.family(of: file.path) != nil
            return AuditFileReadiness(
                path: file.path, tokens: facts.tokens,
                uses: covered ? targets[file.path]?.count ?? 0 : nil, usedBy: covered ? users[file.path]?.count ?? 0 : nil,
                longFunctions: file.hasFunctionReader ? measurement.functions.filter { $0.length > inputs.functionLength }.count : nil,
                repeatedLines: facts.repeatedLines, purposeStated: facts.purposeStated,
                testNamesIt: !testedNames(of: measurement).isDisjoint(with: tested),
                duplicateTypes: (duplicateNames[file.path] ?? []).sorted(), mainType: facts.mainType)
        }
        return AuditReadiness(files: files, duplicates: duplicates, notCovered: inputs.dependencies.notCovered,
                              functionLength: inputs.functionLength, project: project)
    }

    /// Function names every file has, which say nothing about which file a test names.
    private static let genericFunctions: Set<String> = ["init", "deinit", "main", "body", "constructor", "description", "toString"]

    /// The names a test has to contain one of: the file's types, else its functions, else the file itself.
    private static func testedNames(of measurement: AuditFileMeasurement) -> Set<String> {
        let types = Set(measurement.types.map { simpleName($0.name) }.filter { !$0.isEmpty })
        if !types.isEmpty { return types }
        let functions = Set(measurement.functions.map { simpleName($0.name) }.filter { $0.count >= 4 && !genericFunctions.contains($0) })
        if !functions.isEmpty { return functions }
        return [((measurement.file.path as NSString).lastPathComponent as NSString).deletingPathExtension]
    }

    /// The type names more than one production file declares. A header and its implementation are one file.
    private static func duplicateTypes(_ inputs: Inputs) -> [AuditDuplicateType] {
        var places: [String: [AuditEvidence]] = [:]
        for measurement in inputs.measurements where !measurement.file.isTest {
            for declared in inputs.facts[measurement.file.path]?.declared ?? [] {
                places[declared.name, default: []].append(AuditEvidence(path: measurement.file.path, startLine: declared.line, endLine: declared.line))
            }
        }
        return places.compactMap { name, found -> AuditDuplicateType? in
            guard Set(found.map { ($0.path as NSString).deletingPathExtension }).count > 1 else { return nil }
            return AuditDuplicateType(name: name, places: found.sorted { ($0.path, $0.startLine) < ($1.path, $1.startLine) })
        }
        .sorted { ($1.places.count, $0.name) < ($0.places.count, $1.name) }
    }
}

/// Whether a file says what it is for: a comment before its first declaration, or on its main type.
enum AuditPurpose {
    private enum Style {
        case slash, hash, dash, markup
    }

    private static func style(of path: String) -> Style {
        switch (path as NSString).pathExtension.lowercased() {
        case "py", "pyi", "rb", "sh", "bash", "zsh", "ex", "exs": return .hash
        case "lua": return .dash
        case "vue", "svelte": return .markup
        default: return .slash
        }
    }

    /// `lines` are the file's lines without the space around them; `mainLine` is the 1-based line of its main type.
    static func isStated(path: String, lines: [String], mainLine: Int?) -> Bool {
        let style = style(of: path)
        let name = (path as NSString).lastPathComponent.lowercased()
        if header(lines, style: style).contains(where: { says($0, fileName: name) }) { return true }
        guard let mainLine, mainLine >= 1, mainLine <= lines.count else { return false }
        return isDocumented(mainLine - 1, in: lines, style: style)
    }

    /// The comment lines before the first declaration: after a shebang, imports and blank lines.
    private static func header(_ lines: [String], style: Style) -> [String] {
        var comments: [String] = []
        var closing: String?
        for line in lines {
            if let end = closing {
                comments.append(line)
                if line.contains(end) { closing = nil }
                continue
            }
            if line.isEmpty || line.hasPrefix("#!") || isImport(line) { continue }
            if let end = blockEnd(line, style: style) {
                comments.append(line)
                closing = line.dropFirst(2).contains(end) ? nil : end
            } else if isLineComment(line, style: style) {
                comments.append(line)
            } else {
                break
            }
        }
        return comments
    }

    /// The text that closes the block comment `line` opens, or nil when it opens none.
    private static func blockEnd(_ line: String, style: Style) -> String? {
        switch style {
        case .slash: return line.hasPrefix("/*") ? "*/" : nil
        case .hash: return line.hasPrefix("\"\"\"") ? "\"\"\"" : line.hasPrefix("'''") ? "'''" : nil
        case .dash: return line.hasPrefix("--[[") ? "]]" : nil
        case .markup: return line.hasPrefix("<!--") ? "-->" : nil
        }
    }

    private static func isLineComment(_ line: String, style: Style) -> Bool {
        switch style {
        case .slash: return line.hasPrefix("//")
        case .hash: return line.hasPrefix("#")
        case .dash: return line.hasPrefix("--")
        case .markup: return false
        }
    }

    private static let importWords: Set<String> = ["import", "from", "package", "using", "require", "#include", "#import", "#pragma", "@testable",
                                                   "@_exported", "@preconcurrency", "use", "\"use", "'use", "module", "namespace"]

    private static func isImport(_ line: String) -> Bool {
        guard let first = line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "(" }).first else { return false }
        return importWords.contains(String(first))
    }

    private static let boilerplate = ["copyright", "license", "licence", "all rights reserved", "spdx", "created by", "@author", "swiftlint:",
                                      "eslint", "@ts-", "pylint", "coding:", "coding=", "prettier", "mark:", "noqa", "@flow"]

    /// A comment line that says something: three words or more, and not a licence, an author or a tool directive.
    private static func says(_ line: String, fileName: String) -> Bool {
        let text = line.trimmingCharacters(in: CharacterSet(charactersIn: "/*#-<>!\"' \t")).lowercased()
        guard text != fileName, !boilerplate.contains(where: { text.contains($0) }) else { return false }
        return text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).count >= 3
    }

    /// A comment ends right above the declaration (past attributes on their own lines), or a docstring starts right below it.
    private static func isDocumented(_ index: Int, in lines: [String], style: Style) -> Bool {
        var above = index - 1
        while above >= 0, lines[above].hasPrefix("@") { above -= 1 }
        let previous = above >= 0 ? lines[above] : ""
        if isLineComment(previous, style: style) || previous.hasSuffix("*/") || previous.hasSuffix("-->") { return true }
        guard style == .hash, let below = lines[(index + 1)...].first(where: { !$0.isEmpty }) else { return false }
        return ["\"\"\"", "'''", "r\"\"\""].contains { below.hasPrefix($0) }
    }
}
