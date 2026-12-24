import Foundation

// AI readiness, REQ-003: what the project gives an assistant before it reads any code. An instructions file, the
// repository map and the build and test commands in it, and whether generated files are kept away from the assistant.
// Everything here reads; a missing file is reported, never created.

/// What the project gives an assistant before it reads code.
public struct AuditProjectReadiness: Codable, Equatable, Sendable {
    /// One thing looked for in the instructions files.
    public struct Check: Codable, Equatable, Sendable {
        public let found: Bool
        /// The instructions file and the 1-based line it was found on.
        public let file: String?
        public let line: Int?
        /// The line that was found, or what its absence costs.
        public let detail: String

        /// A check with where it was found, if it was.
        public init(found: Bool, file: String? = nil, line: Int? = nil, detail: String) {
            self.found = found
            self.file = file
            self.line = line
            self.detail = detail
        }

        /// "CLAUDE.md:48", or nil when nothing was found.
        public var place: String? { file.map { name in line.map { "\(name):\($0)" } ?? name } }
    }

    /// The files of one folder that are generated, minified or vendored.
    public struct Folder: Codable, Equatable, Sendable, Identifiable {
        /// "" is the project's root.
        public let folder: String
        public let count: Int

        public var id: String { folder }
        public var title: String { folder.isEmpty ? "the project's root" : folder }
    }

    /// The things a finding can be made of.
    public enum Item: String, CaseIterable, Sendable {
        case instructions, folders, build, test
    }

    /// The names that were looked for, in the order they are read.
    public var looked: [String]
    /// The instructions files found, in that order.
    public var instructions: [String]
    public var folders: Check
    public var build: Check
    public var test: Check
    /// Generated, minified or vendored files git tracks and no assistant ignore file excludes, the largest folder first;
    /// nil when the folder is not a git repository.
    public var generated: [Folder]?
    /// The assistant ignore files the project has.
    public var ignoreFiles: [String]

    public var generatedCount: Int? { generated.map { $0.reduce(0) { $0 + $1.count } } }

    /// Whether `item` was found.
    public func isFound(_ item: Item) -> Bool {
        switch item {
        case .instructions: return !instructions.isEmpty
        case .folders: return folders.found
        case .build: return build.found
        case .test: return test.found
        }
    }
}

/// The checks of a project's instructions files, from their text alone.
public enum AuditInstructions {
    /// The instructions files every assistant is given: Claude Code's and the shared one.
    public static let commonFiles = ["CLAUDE.md", "AGENTS.md"]
    /// The ignore files assistants read, in the syntax of `.gitignore`.
    public static let ignoreFiles = [".claudeignore", ".cursorignore", ".cursorindexingignore", ".aiignore", ".aiexclude", ".geminiignore",
                                     ".codeiumignore", ".copilotignore", ".codexignore", ".clineignore", ".rooignore", ".continueignore",
                                     ".aiderignore"]

    /// An instructions file as it was read.
    public struct File: Equatable, Sendable {
        public let name: String
        public let text: String

        /// A file of the project by its project-relative name.
        public init(name: String, text: String) {
            self.name = name
            self.text = text
        }
    }

    /// Whether the files name the folders that hold the project's source, a command to build and a command to test.
    /// `sourcePaths` are the production source files; a check is found in the first file that has it.
    public static func check(_ files: [File], looked: [String], sourcePaths: [String]) -> AuditProjectReadiness {
        var commands: [(file: String, line: Int, text: String)] = []
        for file in files { commands += code(in: file.text).map { (file.name, $0.line, $0.text) } }
        func command(_ expression: NSRegularExpression?, missing: String) -> AuditProjectReadiness.Check {
            guard !files.isEmpty else { return AuditProjectReadiness.Check(found: false, detail: "there is no instructions file") }
            let match = commands.first { item in
                expression?.firstMatch(in: item.text, range: NSRange(location: 0, length: (item.text as NSString).length)) != nil
            }
            guard let match else { return AuditProjectReadiness.Check(found: false, detail: missing) }
            return AuditProjectReadiness.Check(found: true, file: match.file, line: match.line, detail: String(match.text.prefix(100)))
        }
        return AuditProjectReadiness(
            looked: looked, instructions: files.map(\.name), folders: folders(files, sourcePaths: sourcePaths),
            build: command(build, missing: "an assistant has to guess how to build the project"),
            test: command(test, missing: "an assistant has to guess how to check its work"),
            generated: nil, ignoreFiles: [])
    }

    // MARK: The repository map

    /// Found when the files name at least half of the top-level folders that hold source, as `name/` or in backticks.
    private static func folders(_ files: [File], sourcePaths: [String]) -> AuditProjectReadiness.Check {
        let wanted = Set(sourcePaths.compactMap { path -> String? in
            let parts = path.split(separator: "/")
            return parts.count > 1 ? String(parts[0]) : nil
        }).sorted()
        guard !files.isEmpty else { return AuditProjectReadiness.Check(found: false, detail: "there is no instructions file") }
        guard !wanted.isEmpty else { return AuditProjectReadiness.Check(found: true, detail: "the source files are in the project's root: there is no folder to name") }
        var named: Set<String> = []
        var first: (file: String, line: Int)?
        for file in files {
            for (index, line) in file.text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let here = wanted.filter { names($0, in: line) }
                if !here.isEmpty, first == nil { first = (file.name, index + 1) }
                named.formUnion(here)
            }
        }
        let missing = wanted.filter { !named.contains($0) }
        var detail = "names \(named.count) of \(wanted.count) top-level folders that hold source"
        if !missing.isEmpty { detail += "; not named: " + missing.prefix(6).joined(separator: ", ") + (missing.count > 6 ? "…" : "") }
        let found = named.count * 2 >= wanted.count
        return AuditProjectReadiness.Check(found: found, file: found ? first?.file : nil, line: found ? first?.line : nil, detail: detail)
    }

    /// `folder/` not inside a longer name, or `folder` alone in backticks.
    private static func names(_ folder: String, in line: Substring) -> Bool {
        if line.contains("`\(folder)`") { return true }
        var rest = line
        while let range = rest.range(of: folder + "/") {
            let before = range.lowerBound > line.startIndex ? line[line.index(before: range.lowerBound)] : " "
            if !(before.isLetter || before.isNumber || before == "_" || before == "-" || before == ".") { return true }
            rest = rest[range.upperBound...]
        }
        return false
    }

    // MARK: Commands

    /// The code of a Markdown text: every line of a fenced block (a line that ends in `\` is joined with the next), and
    /// every span in backticks of the other lines.
    static func code(in text: String) -> [(line: Int, text: String)] {
        var found: [(Int, String)] = []
        var fenced = false
        var continued: (line: Int, text: String)?
        for (index, raw) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                fenced.toggle()
                continue
            }
            guard fenced else {
                let parts = line.split(separator: "`", omittingEmptySubsequences: false)
                for position in stride(from: 1, to: parts.count - 1, by: 2) {
                    found.append((index + 1, String(parts[position])))
                }
                continue
            }
            let joined = (continued.map { $0.text + " " } ?? "") + (line.hasSuffix("\\") ? String(line.dropLast()).trimmingCharacters(in: .whitespaces) : line)
            let start = continued?.line ?? index + 1
            if line.hasSuffix("\\") {
                continued = (start, joined)
            } else {
                found.append((start, joined))
                continued = nil
            }
        }
        if let continued { found.append((continued.line, continued.text)) }
        return found
    }

    private static let runners = #"(?:npm|pnpm|yarn|bun)(?: run)?"#
    private static let build = try? NSRegularExpression(pattern:
        #"(?:^|[\s;&|(])(?:xcodebuild\b|swift build\b|cargo (?:build|check)\b|go (?:build|install)\b|dotnet build\b|docker build\b|bazel build\b"#
        + #"|cmake --build\b|"# + runners + #" build\b|make(?: (?:build|all|release|install))?\s*$|(?:\./)?gradlew? (?:build|assemble\w*)\b"#
        + #"|mvn (?:package|compile|install|verify)\b|tsc\b|vite build\b|next build\b|python3? -m build\b|msbuild\b|rake build\b|mix compile\b)"#)
    private static let test = try? NSRegularExpression(pattern:
        #"(?:^|[\s;&|(])(?:xcodebuild\b.*\btest\b|swift test\b|cargo test\b|go test\b|dotnet test\b|pytest\b|py\.test\b|tox\b|"# + runners
        + #" test\b|npm t\b|deno test\b|jest\b|vitest\b|mocha\b|rspec\b|phpunit\b|ctest\b|make (?:test|check)\b|(?:\./)?gradlew? (?:test|check)\b"#
        + #"|mvn test\b|python3? -m (?:unittest|pytest)\b|rake test\b|mix test\b|bazel test\b|playwright test\b|\S*tests?\S*\.sh\b)"#)

    // MARK: Generated files

    /// The generated, minified or vendored files among `tracked` that are not `excluded`, counted by folder, the largest first.
    public static func generated(tracked: [String], excluded: Set<String>) -> [AuditProjectReadiness.Folder] {
        var counts: [String: Int] = [:]
        for path in tracked where !excluded.contains(path) {
            if let folder = AuditSource.generatedFolder(of: path) { counts[folder, default: 0] += 1 }
        }
        return counts.map { AuditProjectReadiness.Folder(folder: $0.key, count: $0.value) }
            .sorted { ($1.count, $0.folder) < ($0.count, $1.folder) }
    }
}

extension AuditSource {
    /// Reads what the project gives an assistant: the instructions files among `AuditInstructions.commonFiles` and
    /// `assistantFiles` (the files the project's chosen assistant reads; a folder stands for the files in it), and the
    /// generated files git tracks that no assistant ignore file excludes. Reads only.
    public static func readProjectReadiness(root: URL, assistantFiles: [String], sourcePaths: [String]) async -> AuditProjectReadiness {
        let canonicalRoot = ProjectPaths.canonical(root)
        var looked = AuditInstructions.commonFiles
        for name in assistantFiles where !looked.contains(name) { looked.append(name) }
        var files: [AuditInstructions.File] = []
        for name in looked.flatMap({ instructionPaths($0, canonicalRoot: canonicalRoot) }) {
            if case .success(let text) = text(of: name, canonicalRoot: canonicalRoot) { files.append(AuditInstructions.File(name: name, text: text)) }
        }
        var result = AuditInstructions.check(files, looked: looked, sourcePaths: sourcePaths)
        let fileManager = FileManager.default
        result.ignoreFiles = AuditInstructions.ignoreFiles.filter { fileManager.fileExists(atPath: canonicalRoot.appendingPathComponent($0).path) }
        func listed(_ arguments: [String]) async -> [String]? {
            let result = await Subprocess.run(SubprocessSpec(executable: "git", arguments: ["-C", canonicalRoot.path, "ls-files", "-z"] + arguments,
                                                             timeout: 60, maxOutputBytes: SubprocessSpec.unboundedOutput))
            return result.succeeded ? result.stdout.split(separator: "\0").map(String.init) : nil
        }
        guard let tracked = await listed(["-c"]) else { return result }
        var excluded: Set<String> = []
        for name in result.ignoreFiles {
            // git reads the ignore file with its own rules, so a pattern means here what it means to the assistant.
            excluded.formUnion(await listed(["-c", "-i", "--exclude-from=" + canonicalRoot.appendingPathComponent(name).path]) ?? [])
        }
        result.generated = AuditInstructions.generated(tracked: tracked, excluded: excluded)
        return result
    }

    /// A candidate that is a file, or the files of a candidate that is a folder (`.clinerules/`).
    private static func instructionPaths(_ name: String, canonicalRoot: URL) -> [String] {
        let url = canonicalRoot.appendingPathComponent(name)
        guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { return [name] }
        let inside = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        return inside.sorted().map { name + "/" + $0 }
    }
}
