import Foundation
import MarkViewCore

/// Code navigation across the project without a language server: where a symbol is
/// defined and where it is used. One `git grep -w` pass finds every line with the
/// word (a directory walk when the folder is not a git work tree); declaration
/// patterns shared by the common languages tell definitions from usages.
enum CodeNavigator {
    struct Location: Codable, Hashable {
        var path: String
        var line: Int
        var column: Int
        /// The line's text, trimmed and clipped.
        var text: String
        /// definition | extension | usage
        var kind: String
    }

    struct Found {
        var definitions: [Location]
        var usages: [Location]
        /// More lines matched than were read.
        var truncated: Bool
    }

    private static let maxMatches = 4000

    /// Words that are never symbols worth navigating to.
    private static let keywords: Set<String> = [
        "if", "else", "for", "while", "do", "switch", "case", "default", "break", "continue", "return",
        "func", "function", "def", "class", "struct", "enum", "protocol", "interface", "let", "var",
        "const", "val", "import", "from", "export", "public", "private", "fileprivate", "internal",
        "static", "self", "Self", "this", "super", "true", "false", "nil", "null", "None", "True",
        "False", "new", "try", "catch", "throw", "throws", "async", "await", "guard", "in", "is", "as",
        "and", "or", "not", "pass", "with", "yield", "lambda", "type", "extension", "override", "final",
        "void", "int", "string", "bool", "fn", "pub", "mut", "impl", "use", "mod", "package", "go",
    ]

    static func isNavigable(_ name: String) -> Bool {
        guard name.count >= 2, name.count <= 120, !keywords.contains(name),
              let first = name.unicodeScalars.first,
              CharacterSet.letters.contains(first) || first == "_" || first == "$" else { return false }
        return name.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "$" }
    }

    /// A line of the project that holds the searched word.
    fileprivate typealias Hit = (path: String, line: Int, text: String)

    /// Every line of the project that contains `name` as a word, split into definitions
    /// and usages. Runs git or reads files: call it off the main thread.
    static func find(_ name: String, root: URL) -> Found {
        guard isNavigable(name) else { return Found(definitions: [], usages: [], truncated: false) }
        let (hits, truncated) = matchingLines(name, root: root)
        let patterns = SymbolPatterns(name)
        var definitions: [Location] = []
        var usages: [Location] = []
        for hit in hits where hit.text.count <= 1000 {   // longer lines are minified code
            let location = patterns.location(of: hit)
            if location.kind == "usage" {
                usages.append(location)
            } else {
                definitions.append(location)
            }
        }
        return Found(definitions: definitions, usages: usages, truncated: truncated)
    }

    /// The lines holding `name`, and whether there were more than were read.
    private static func matchingLines(_ name: String, root: URL) -> ([Hit], Bool) {
        guard let output = gitGrep(name, root: root) else { return walk(name, root: root) }
        var hits: [Hit] = []
        for row in output.split(separator: "\n", omittingEmptySubsequences: true) {
            // path\0line\0text  (-z separates the fields with NUL)
            let fields = row.split(separator: "\0", maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count == 3, let line = Int(fields[1]) else { continue }
            if hits.count >= maxMatches { return (hits, true) }
            hits.append((String(fields[0]), line, String(fields[2])))
        }
        return (hits, false)
    }

    /// The patterns that tell what a line holding one symbol does with it.
    private struct SymbolPatterns {
        let common: NSRegularExpression
        let cStyle: NSRegularExpression
        let cFunctions: NSRegularExpression
        let typeExtension: NSRegularExpression
        let word: NSRegularExpression

        init(_ name: String) {
            common = CodeNavigator.definitionPattern(name, family: .common)
            cStyle = CodeNavigator.definitionPattern(name, family: .cStyle)
            cFunctions = CodeNavigator.definitionPattern(name, family: .c)
            typeExtension = CodeNavigator.extensionPattern(name)
            word = CodeNavigator.wordPattern(name)
        }

        func location(of hit: Hit) -> Location {
            let text = hit.text
            let range = NSRange(text.startIndex..., in: text)
            let column = word.firstMatch(in: text, range: range).map { $0.range.location + 1 } ?? 1
            let clipped = String(text.trimmingCharacters(in: .whitespaces).prefix(200))
            return Location(path: hit.path, line: hit.line, column: column, text: clipped, kind: kind(of: hit, range: range))
        }

        private func kind(of hit: Hit, range: NSRange) -> String {
            if isDefinition(hit, range: range) { return "definition" }
            return typeExtension.firstMatch(in: hit.text, range: range) != nil ? "extension" : "usage"
        }

        private func isDefinition(_ hit: Hit, range: NSRange) -> Bool {
            let ext = (hit.path as NSString).pathExtension.lowercased()
            return common.firstMatch(in: hit.text, range: range) != nil
                || (CodeNavigator.cStyleExtensions.contains(ext) && cStyle.firstMatch(in: hit.text, range: range) != nil)
                || (CodeNavigator.cExtensions.contains(ext) && cFunctions.firstMatch(in: hit.text, range: range) != nil)
        }
    }

    /// Definitions first by kind (a declaration before an extension), then the file
    /// the user is in, the same language, and the nearest folder.
    static func rank(_ locations: [Location], from path: String) -> [Location] {
        let family = languageFamily(path)
        let folder = (path as NSString).deletingLastPathComponent
        func score(_ l: Location) -> (Int, Int, Int, Int, Int) {
            let sameFile = l.path == path ? 0 : 1
            let sameLanguage = languageFamily(l.path) == family ? 0 : 1
            let shared = commonPrefix(folder, (l.path as NSString).deletingLastPathComponent)
            // Test doubles declare the same names; the real definition comes first.
            let isTest = isTestPath(l.path) ? 1 : 0
            return (l.kind == "definition" ? 0 : 1, sameFile, isTest, sameLanguage, -shared)
        }
        return locations.sorted { a, b in
            let (x, y) = (score(a), score(b))
            return x != y ? x < y : (a.path, a.line) < (b.path, b.line)
        }
    }

    /// Usages grouped by file: the file the user is in first, then by path.
    static func sortUsages(_ locations: [Location], from path: String) -> [Location] {
        locations.sorted { a, b in
            if (a.path == path) != (b.path == path) { return a.path == path }
            return (a.path, a.line) < (b.path, b.line)
        }
    }

    /// Tests, specs, mocks and fixtures: they redeclare names as test doubles.
    static func isTestPath(_ path: String) -> Bool {
        path.lowercased().range(of: #"(^|[/._-])(tests?|spec|mocks?|__tests__|__mocks__|fixtures?)([/._-]|$)"#,
                                options: .regularExpression) != nil
    }

    /// JS and TS (and their JSX forms) count as one language; so do C and C++ headers.
    private static func languageFamily(_ path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "js", "jsx", "mjs", "cjs", "ts", "tsx", "mts", "cts": return "js"
        case "c", "h", "cc", "cpp", "cxx", "hpp", "hh", "m", "mm": return "c"
        case "kt", "kts": return "kotlin"
        case let ext: return ext
        }
    }

    private static func commonPrefix(_ a: String, _ b: String) -> Int {
        zip(a.split(separator: "/"), b.split(separator: "/")).prefix { $0 == $1 }.count
    }

    // MARK: - Patterns

    private static func escaped(_ name: String) -> String { NSRegularExpression.escapedPattern(for: name) }

    /// Every pattern here is fixed text around an escaped name, so one that does not compile is an error in this file.
    private static func regex(_ pattern: String) -> NSRegularExpression {
        do {
            return try NSRegularExpression(pattern: pattern)
        } catch {
            preconditionFailure("A symbol pattern built from fixed text and an escaped name must compile: \(error)")
        }
    }

    private static func wordPattern(_ name: String) -> NSRegularExpression {
        regex(#"(?<![\w$])"# + escaped(name) + #"(?![\w$])"#)
    }

    /// Languages whose methods are declared as `name(args) {` (no keyword).
    private static let cStyleExtensions: Set<String> = [
        "js", "jsx", "mjs", "cjs", "ts", "tsx", "java", "kt", "kts", "cs", "dart", "php", "scala", "groovy",
        "c", "h", "cc", "cpp", "cxx", "hpp", "hh", "m", "mm",
    ]
    /// Languages whose functions are declared as `type name(args)`.
    private static let cExtensions: Set<String> = ["c", "h", "cc", "cpp", "cxx", "hpp", "hh", "m", "mm"]

    private enum Family { case common, cStyle, c }

    /// A line that declares `name`: a type, function, method, constant or variable in the
    /// common languages (Swift, TS/JS, Python, Go, Rust, Kotlin, Java, C#, Ruby, PHP, C/C++).
    /// `cStyle` and `c` patterns hold only for those languages (elsewhere they match calls).
    private static func definitionPattern(_ name: String, family: Family) -> NSRegularExpression {
        let n = escaped(name)
        let end = #"(?![\w$])"#
        let notStatement = #"(?!\s*(?:return|await|try|throw|yield|new|else|case|delete|typeof|echo|print)\b)"#
        switch family {
        case .cStyle:
            // Methods: name(args) {  with optional modifiers and return type
            return regex(#"^"# + notStatement + #"\s*(?:(?:public|private|protected|internal|static|async|override|readonly|abstract|final|virtual|get|set|export|default|suspend|open)\s+)*(?:[\w<>\[\],.?]+\s+)?"# + n + #"\s*(?:<[^>]*>)?\s*\([^;]*\)\s*(?::\s*[^={;]+)?\s*(?:throws\s+[\w.,\s]+)?\{"#)
        case .c:
            // Functions: type name(args) {  (at least one type word before the name)
            return regex(#"^"# + notStatement + #"\s*[A-Za-z_][\w:<>,]*(?:[\s\*&]+[A-Za-z_][\w:<>,]*)*[\s\*&]+"# + n + #"\s*\([^;]*\)\s*(?:const\s*)?\{?\s*$"#)
        case .common:
            break
        }
        let patterns = [
            // Keyword declarations: func name, class name, def name, type name…
            #"(?:^|[^\w.$])(?:func|function\*?|def|class|struct|enum|protocol|interface|trait|type|typealias|actor|fn|fun|object|record|module|mod|namespace|macro|associatedtype|union)\s+"# + n + end,
            // Go methods: func (r *Recv) name(
            #"^\s*func\s*\([^)]*\)\s*"# + n + #"\s*[\[(]"#,
            // Variables and constants at declaration: let/var/const/val name
            #"(?:^|[^\w.$])(?:let|var|const|val|static\s+let|static\s+var)\s+(?:mut\s+)?"# + n + end,
            // Swift enum cases: case name
            #"^\s*(?:indirect\s+)?case\s+(?:[\w$]+\s*(?:\([^)]*\))?\s*,\s*)*"# + n + #"(?![\w$])(?!\s*[:.])"#,
            // Object / class property functions: name = (…) =>, name: function
            n + #"\s*[:=]\s*(?:async\s+)?(?:function\b|\([^)]*\)\s*(?::\s*[^=]+)?=>|[\w$]+\s*=>)"#,
            // Python and Ruby module level assignment: name = …
            #"^"# + n + #"\s*(?::\s*[\w\[\], .]+)?\s*=[^=]"#,
            // PHP/Ruby methods
            #"^\s*(?:(?:public|private|protected|static|abstract|final)\s+)*function\s+&?"# + n + end,
        ]
        return regex(patterns.map { "(?:" + $0 + ")" }.joined(separator: "|"))
    }

    /// Extends a type declared elsewhere: `extension Name`, `impl Name`, `impl Trait for Name`.
    private static func extensionPattern(_ name: String) -> NSRegularExpression {
        let n = escaped(name)
        return regex(#"(?:^|[^\w.])(?:extension|impl(?:<[^>]*>)?(?:\s+[\w:<>]+\s+for)?)\s+"# + n + #"(?![\w$])"#)
    }

    // MARK: - Search

    private static func gitGrep(_ name: String, root: URL) -> String? {
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent(".git").path)
                || ArchitectureScanner.runTool("/usr/bin/env", ["git", "-C", root.path, "rev-parse", "--is-inside-work-tree"]) != nil else {
            return nil
        }
        // -I skips binaries; --untracked includes new files; exclude bundled and generated code.
        let excludes = ["node_modules", "build", "dist", "DerivedData", ".build", "Pods", ".next", "coverage",
                        ProjectPaths.localFolderName, ProjectPaths.insightFolderName]
            .map { ":(exclude,glob)**/\($0)/**" } + [":(exclude,glob)**/*.min.js", ":(exclude,glob)**/*.map"]
        let arguments = ["git", "-C", root.path, "grep", "-n", "-I", "-w", "-F", "-z", "--untracked",
                         "--max-count", "400", "-e", name, "--", "."] + excludes
        // No match exits with status 1: an empty result, not a failure.
        return ArchitectureScanner.runTool("/usr/bin/env", arguments) ?? ""
    }

    private static func walk(_ name: String, root: URL) -> ([Hit], Bool) {
        let word = wordPattern(name)
        var hits: [Hit] = []
        for path in ArchitectureScanner.listFiles(root: root) {
            let url = root.appendingPathComponent(path)
            // Dot files (.env, .npmrc…) may hold secrets: never searched or handed to the AI.
            guard !url.lastPathComponent.hasPrefix("."),
                  FileType.codeLanguage(for: url) != nil || url.pathExtension.lowercased() == "md",
                  let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int), size < 1_000_000,
                  let text = try? String(contentsOf: url, encoding: .utf8), text.contains(name) else { continue }
            for (index, line) in text.editorLines.enumerated() where line.contains(name) {
                let string = String(line)
                guard word.firstMatch(in: string, range: NSRange(string.startIndex..., in: string)) != nil else { continue }
                if hits.count >= maxMatches { return (hits, true) }
                hits.append((path, index + 1, string))
            }
        }
        return (hits, false)
    }
}
