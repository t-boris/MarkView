import Foundation

/// The stores, guards and models a block's own lines touch, with what in the code says so.
///
/// A database, a cache and a model are read from what the code does, never from a word inside a name: a line uses a
/// name its file brings in from a library of that kind (or a name the file gives to what that library makes), holds
/// an SQL statement, names the address of a model's service, sends a request of an assistant's protocol, or starts an
/// assistant's program. A project may name its own way to one of them (`ContactPoints`): the declaration then stands
/// for the resource in the files the index ties to it, as the name of a library does.
public enum LivingResources {
    public static let database = 0, cache = 1, security = 2, ai = 3
    /// The code writes a file or a folder: what it keeps on the disk of the place it runs on. Reading one is not keeping.
    public static let files = 4

    public typealias Hit = (resource: Int, sign: String, line: Int)

    private static func rule(_ pattern: String) -> NSRegularExpression? { try? NSRegularExpression(pattern: pattern) }

    private static let guards = rule(
        "\\b(\\w*(?:[Aa]uthori[sz]|[Aa]uthenticat|[Pp]assword|[Ss]ecret|[Ee]ncrypt|[Dd]ecrypt|[Ss]aniti[sz]|[Pp]ermission|[Kk]eychain|[Cc]redential)\\w*|(?:access|refresh|auth|bearer|csrf|session|id)_?[Tt]oken(?!ize)\\w*|api_?[Kk]ey\\w*|passwd|login_required|verify_?\\w*(?:[Tt]oken|[Ss]ignature)|escape_?(?:[Hh]tml|HTML)|SecItem\\w+|DOMPurify|bcrypt|hmac|HMAC|jwt|JWT|csrf|CSRF|sandbox\\w*)\\b")
    /// Writing a file or a folder; a line that only reads one keeps nothing.
    private static let written = rule(
        "(AtomicFile\\.\\w+|\\.write\\(to(?:File)?:|FileManager\\.default\\.(?:createFile|createDirectory|copyItem|moveItem|removeItem|replaceItem)\\w*"
            + "|\\bfs(?:\\.promises|Promises)?\\.(?:write|append|mkdir|mkdtemp|rm|unlink|rename|copy|cp|createWriteStream)\\w*"
            + "|\\b(?:writeFile|appendFile|mkdtemp|createWriteStream)(?:Sync)?(?=\\()|\\b(?:os|ioutil)\\.(?:WriteFile|Create|MkdirAll|Mkdir|Rename)\\b"
            + "|\\bopen\\([^)\\n]{0,80}['\"][wax]b?\\+?['\"]|\\.write_(?:text|bytes)(?=\\()|\\bshutil\\.(?:copy|move)\\w*|\\bFiles\\.(?:write|copy|move|createDirector)\\w*)")
    /// A statement of SQL, as the code hands it to a database.
    private static let statement = rule(
        "\\b(?:SELECT\\s[^\"'`]{1,80}?\\sFROM|INSERT\\s+(?:OR\\s+\\w+\\s+)?INTO|UPDATE\\s+\\w+\\s+SET|DELETE\\s+FROM|CREATE\\s+TABLE(?:\\s+IF\\s+NOT\\s+EXISTS)?)\\s*\\w*")
    /// A host written in a string or after the `//` of an address, with its port.
    private static let host = rule("(?<=[\"'`/])((?:[A-Za-z0-9-]+\\.)+[A-Za-z]{2,}|localhost|127\\.0\\.0\\.1)(?::(\\d{2,5}))?(?![\\w.-])")
    private static let literal = rule("[\"'`]([^\"'`\\n]{1,200})")

    /// What `lines` touch, one finding for each resource: what says so and the line it stands on, counted from 0.
    /// `names` are the names of the file the lines come from.
    public static func read(_ lines: some Sequence<String>, names: Names = Names()) -> [Hit] {
        var found: [Int: Hit] = [:]
        /// The lines after the start of a program in which its name may still follow.
        var starting = 0
        for (number, line) in lines.enumerated() where line.utf8.count < 600 && !line.isEmpty {
            let trimmed = line.drop { $0 == " " || $0 == "\t" }
            if trimmed.hasPrefix("//") || trimmed.hasPrefix("*") || trimmed.hasPrefix("#") { continue }
            func keep(_ resource: Int, _ sign: @autoclosure () -> String?) {
                if found[resource] == nil, let sign = sign() { found[resource] = (resource, String(sign.prefix(60)), number) }
            }
            keep(security, first(guards, in: line))
            keep(files, first(written, in: line))
            keep(database, first(statement, in: line))
            keep(ai, modelService(in: line) ?? assistantRequest(in: line))
            var after = line.startIndex
            for use in names.uses(in: line) {
                if use.resource == ResourceLibraries.program {
                    starting = 4
                    after = max(after, use.end)
                } else {
                    keep(use.resource, use.sign)
                }
            }
            if starting > 0 {
                keep(ai, startedAssistant(in: line[after...]))
                starting -= 1
            }
        }
        return found.values.sorted { $0.resource < $1.resource }
    }

    private static func first(_ rule: NSRegularExpression?, in line: String) -> String? {
        guard let match = rule?.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let span = Range(match.range, in: line) else { return nil }
        return String(line[span])
    }

    /// The host of a model's service the line names, compared whole: `api.openai.com.example.org` is another host.
    static func modelService(in line: String) -> String? {
        // A host stands in a string or after the slashes of an address: most lines have neither.
        guard let host, line.utf8.contains(where: { $0 == UInt8(ascii: "\"") || $0 == UInt8(ascii: "'") || $0 == UInt8(ascii: "`") || $0 == UInt8(ascii: "/") }) else {
            return nil
        }
        for match in host.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
            guard let span = Range(match.range(at: 1), in: line) else { continue }
            let name = line[span].lowercased()
            if ResourceLibraries.modelHosts.contains(name) { return name }
            let labels = name.split(separator: ".").map(String.init)
            if ResourceLibraries.modelHostEndings.contains(where: { labels.count > $0.count && Array(labels.suffix($0.count)) == $0 }) { return name }
            if ResourceLibraries.modelHostHeads.contains(where: { labels.first == $0.head && Array(labels.suffix($0.ending.count)) == $0.ending }) {
                return name
            }
            if name == "localhost" || name == "127.0.0.1", let port = Range(match.range(at: 2), in: line).flatMap({ Int(line[$0]) }),
               ResourceLibraries.localModelPorts.contains(port) {
                return "\(name):\(port)"
            }
        }
        return nil
    }

    /// The request of an assistant's protocol the line sends: the whole string, in its quotes.
    static func assistantRequest(in line: String) -> String? {
        ResourceLibraries.assistantRequests.first { request in
            guard let at = line.range(of: request), at.lowerBound > line.startIndex, at.upperBound < line.endIndex else { return false }
            let quotes: Set<Character> = ["\"", "'", "`"]
            return quotes.contains(line[line.index(before: at.lowerBound)]) && quotes.contains(line[at.upperBound])
        }
    }

    /// The assistant whose program the first string of `text` starts: the program is the first word of the string,
    /// without its folder.
    static func startedAssistant(in text: Substring) -> String? {
        let text = String(text)
        guard let match = literal?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let span = Range(match.range(at: 1), in: text),
              let word = text[span].split(whereSeparator: { $0 == " " || $0 == "\t" }).first,
              let program = word.split(separator: "/").last.map(String.init),
              ResourceLibraries.assistantPrograms.contains(program) else { return nil }
        return program
    }
}

extension LivingResources {
    /// The names of one file that stand for a resource.
    public struct Names: Sendable {
        struct Use: Sendable, Equatable {
            let resource: Int
            let library: String
            /// The project itself says that this declaration of its own reaches the resource.
            var isDeclared = false

            /// What a block that uses it under `name` shows as the reason.
            func sign(as name: String) -> String {
                if isDeclared { return ContactPoints.sign(library, as: name) }
                return name == library ? name : "\(name) (\(library))"
            }
        }

        /// A name of the file that is waited for from another file of the project.
        struct Awaited: Sendable {
            let local: String
            /// The name in the other file; `""` is its default export.
            let exported: String
            let file: String
        }

        var language = ""
        /// What the imports bind, and what the file names after what those make (`const db = new Pool()`).
        var plain: [String: Use] = [:]
        /// Fields of Go structures: they are read through any receiver (`s.db`).
        var fields = Set<String>()
        /// Paths that start at a library: a crate (`sqlx::`), the functions of a C library (`sqlite3_`).
        var roots: [(text: String, use: Use)] = []
        var awaited: [Awaited] = []
        /// The name the file exports as its default.
        var exportedDefault: String?

        public init() {}

        var isEmpty: Bool { plain.isEmpty && roots.isEmpty }

        private static func isNamePart(_ character: Character) -> Bool { character.isLetter || character.isNumber || character == "_" || character == "$" }

        /// Where `name` stands in `line` as a whole name of its own, not as a member of something else: after a
        /// dot it counts only on `self`, `Self` and `this`, and for a field of a Go structure on any one receiver.
        func end(of name: String, in line: String, from start: String.Index? = nil) -> String.Index? {
            var search = (start ?? line.startIndex)..<line.endIndex
            while let found = line.range(of: name, range: search) {
                search = found.upperBound..<line.endIndex
                if found.upperBound < line.endIndex, Self.isNamePart(line[found.upperBound]) { continue }
                guard found.lowerBound > line.startIndex else { return found.upperBound }
                let before = line[line.index(before: found.lowerBound)]
                if Self.isNamePart(before) { continue }
                guard before == "." else { return found.upperBound }
                let dot = line.index(before: found.lowerBound)
                var head = dot
                while head > line.startIndex, Self.isNamePart(line[line.index(before: head)]) { head = line.index(before: head) }
                let receiver = line[head..<dot]
                let alone = head == line.startIndex || line[line.index(before: head)] != "."
                if alone, receiver == "self" || receiver == "Self" || receiver == "this" || (fields.contains(name) && !receiver.isEmpty) {
                    return found.upperBound
                }
            }
            return nil
        }

        /// The uses a line makes of the file's names: what each stands for and where it ends.
        func uses(in line: String) -> [(resource: Int, sign: String, end: String.Index)] {
            guard !isEmpty else { return [] }
            var found: [(resource: Int, sign: String, end: String.Index)] = []
            for (name, use) in plain {
                guard let end = end(of: name, in: line) else { continue }
                found.append((use.resource, use.sign(as: name), end))
            }
            for root in roots {
                var search = line.startIndex..<line.endIndex
                while let at = line.range(of: root.text, range: search) {
                    search = at.upperBound..<line.endIndex
                    if at.lowerBound > line.startIndex {
                        let before = line[line.index(before: at.lowerBound)]
                        if Self.isNamePart(before) || before == "." || before == ":" { continue }
                    }
                    found.append((root.use.resource, root.use.library, at.upperBound))
                    break
                }
            }
            // One answer for one line, whatever order the names are kept in.
            return found.sorted { ($0.resource, $0.sign) < ($1.resource, $1.sign) }
        }

        /// The project's declaration that `container`, the type a block is declared in, is: a function of a declared
        /// type is a part of that way to the resource. A type nested in it is one only when its lines name it.
        func declaration(named container: String?) -> Use? {
            guard let container, let use = plain[container], use.isDeclared, use.library == container else { return nil }
            return use
        }

        /// What a name the text uses stands for.
        func use(in text: String) -> Use? {
            if let name = plain.keys.sorted().first(where: { end(of: $0, in: text) != nil }) { return plain[name] }
            return roots.first { root in uses(in: text).contains { $0.sign == root.use.library } }?.use
        }
    }

    /// The names of every file of the index. A file gets the names its own imports bind first, with the names the
    /// project declared for it, then the names it takes from the files of the project that hold them, as far as
    /// three files away.
    static func names(of index: SourceIndexSnapshot, declared: ContactPoints = .init(), lines: @Sendable (String) -> [String]) -> [String: Names] {
        let paths = index.files.keys.sorted()
        let own = declared.names(in: index)
        var read = [Names](repeating: Names(), count: paths.count)
        read.withUnsafeMutableBufferPointer { buffer in
            // unchecked Sendable: each iteration writes only its own slot of the buffer.
            nonisolated(unsafe) let slots = buffer
            DispatchQueue.concurrentPerform(iterations: paths.count) { number in
                let path = paths[number]
                slots[number] = Names(path: path, lines: lines(path), imports: index.links.imports[path] ?? [],
                                      bodies: bodies(index.files[path]?.symbols ?? []), declared: own[path] ?? [:])
            }
        }
        var found = Dictionary(uniqueKeysWithValues: zip(paths, read))
        for _ in 0..<3 {
            var changed = false
            for path in paths {
                guard var names = found[path], !names.awaited.isEmpty else { continue }
                let before = names.plain.count
                for item in names.awaited where names.plain[item.local] == nil {
                    if let use = exported(item.exported, by: item.file, in: found, passedOn: index.links.imports) { names.plain[item.local] = use }
                }
                guard names.plain.count != before else { continue }
                names.derive(lines(path), bodies: bodies(index.files[path]?.symbols ?? []))
                found[path] = names
                changed = true
            }
            if !changed { break }
        }
        return found
    }

    /// The lines that stand inside a function: what is bound there is not a name of the file.
    static func bodies(_ symbols: [StaticSymbol]) -> [ClosedRange<Int>] {
        symbols.filter { ($0.kind == .function || $0.kind == .method) && $0.endLine >= $0.startLine }.map { $0.startLine...$0.endLine }
    }

    /// What the name a file exports stands for: its own name, or the name of a file it passes on (a barrel).
    private static func exported(_ name: String, by file: String, in found: [String: Names], passedOn: [String: [SourceImport]]) -> Names.Use? {
        func own(_ path: String) -> Names.Use? {
            guard let names = found[path] else { return nil }
            return names.plain[name.isEmpty ? names.exportedDefault ?? "" : name]
        }
        if let use = own(file) { return use }
        guard !name.isEmpty else { return nil }
        return (passedOn[file] ?? []).compactMap(\.file).lazy.compactMap(own).first
    }
}

extension LivingResources.Names {
    typealias Library = ResourceLibraries.Library

    init(path: String, lines: [String], imports: [SourceImport], bodies: [ClosedRange<Int>], declared: [String: Use] = [:]) {
        language = OrganismModelBuilder.detectLanguage(for: path)
        var isRead = true
        switch language {
        case "javascript", "typescript": bindScript(lines, imports)
        case "python": bindPython(lines, imports)
        case "go": bindGo(imports)
        case "rust": bindRust(lines, imports)
        case "swift": bindExports(.swift, imports.map(\.name))
        case "c", "cpp", "objectivec", "objectivecpp": bindExports(.c, imports.map { ($0.name as NSString).lastPathComponent })
        case "ruby": bindExports(.ruby, imports.map(\.name))
        default: isRead = false
        }
        // What the project declares is a name of the file in any language, beside the names its libraries give.
        for (name, use) in declared where plain[name] == nil { plain[name] = use }
        if isRead || !declared.isEmpty { derive(lines, bodies: bodies) }
    }

    private mutating func bind(_ local: String, _ library: Library) {
        guard !local.isEmpty, plain[local] == nil else { return }
        plain[local] = Use(resource: library.resource, library: library.name)
    }

    /// Whether `library` gives `name`: all of a library does, unless only some of its exports say the resource.
    private func gives(_ library: Library, _ name: String) -> Bool { library.only.isEmpty || library.only.contains(name) }

    private mutating func bindScript(_ lines: [String], _ imports: [SourceImport]) {
        let targets = Dictionary(imports.map { ($0.name, $0.target) }, uniquingKeysWith: { first, _ in first })
        for (specifier, names) in ScriptImports.importedNames(lines) {
            switch targets[specifier] {
            case .package:
                for library in ResourceLibraries.find(.script, specifier) {
                    for (local, exported) in names where gives(library, exported) { bind(local, library) }
                }
            case .file(let file):
                for (local, exported) in names where exported != "*" { awaited.append(.init(local: local, exported: exported, file: file)) }
            default: continue
            }
        }
        let text = lines.joined(separator: "\n")
        if let match = Self.defaultExport?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let name = Range(match.range(at: 1), in: text) {
            exportedDefault = String(text[name])
        }
    }

    private static let defaultExport = OrganismRegex.compile(#"(?m)^\s*export\s+default\s+([A-Za-z_$][\w$]*)\s*;?\s*$"#)
    private static let pythonFrom = OrganismRegex.compile(#"^\s*from\s+(\.*[\w.]*)\s+import\s+(.+)$"#)
    private static let pythonImport = OrganismRegex.compile(#"^\s*import\s+(.+)$"#)

    private mutating func bindPython(_ lines: [String], _ imports: [SourceImport]) {
        let targets = Dictionary(imports.map { ($0.name, $0.target) }, uniquingKeysWith: { first, _ in first })
        for line in Set(imports.map(\.line)).sorted() where line >= 1 && line <= lines.count {
            let text = Self.statement(lines, at: line, until: ")")
            guard let pythonFrom = Self.pythonFrom, let pythonImport = Self.pythonImport else { return }
            if let module = OrganismRegex.firstGroup(pythonFrom, in: text), let list = OrganismRegex.firstGroup(pythonFrom, in: text, group: 2) {
                for (name, alias) in Self.aliased(list) {
                    let local = alias ?? name, whole = module.hasSuffix(".") || module.isEmpty ? module + name : module + "." + name
                    if case .file(let file) = targets[whole] ?? targets[module] {
                        awaited.append(.init(local: local, exported: name, file: file))
                        continue
                    }
                    // `from openai import OpenAI` takes a name of the library; `from google import genai` takes the library.
                    let inside = ResourceLibraries.find(.python, module).filter { gives($0, name) }
                    for library in inside.isEmpty ? ResourceLibraries.find(.python, whole).filter({ $0.only.isEmpty && whole.hasPrefix($0.name) && $0.name.count > module.count }) : inside {
                        bind(local, library)
                    }
                }
            } else if let list = OrganismRegex.firstGroup(pythonImport, in: text) {
                for (module, alias) in Self.aliased(list) {
                    guard case .package = targets[module] else { continue }
                    for library in ResourceLibraries.find(.python, module) {
                        // The whole module is bound: `subprocess.run` names what starts a program, `subprocess` does not.
                        if library.only.isEmpty { bind(alias ?? module, library) }
                        for name in library.only { bind((alias ?? module) + "." + name, library) }
                    }
                }
            }
        }
    }

    /// The statement that starts on `line`, with the lines its open bracket runs over.
    private static func statement(_ lines: [String], at line: Int, until close: Character) -> String {
        var text = lines[line - 1]
        var next = line
        let open: Character = close == ")" ? "(" : "{"
        while next < lines.count, next < line + 30, text.contains(open) || close == ";", !text.contains(close) {
            text += " " + lines[next]
            next += 1
        }
        return text
    }

    /// `a as b, c` as pairs of a name and the name it is used under.
    private static func aliased(_ list: String) -> [(name: String, alias: String?)] {
        list.replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: "").replacingOccurrences(of: "\\", with: "")
            .split(separator: ",").compactMap { item in
                let words = item.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
                guard let name = words.first, name != "*" else { return nil }
                return (name, words.count == 3 && words[1] == "as" ? words[2] : nil)
            }
    }

    private mutating func bindGo(_ imports: [SourceImport]) {
        for item in imports {
            guard case .package = item.target, item.binding != "_", item.binding != "." else { continue }
            for library in ResourceLibraries.find(.go, item.name) {
                // A package is used under its own name: the last part of its path that is not a version.
                let last = item.name.split(separator: "/").map(String.init).last { !($0.hasPrefix("v") && Int($0.dropFirst()) != nil) } ?? ""
                let own = last.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" } ? last : ""
                bind(item.binding ?? (item.name == library.name || own.isEmpty ? library.local ?? own : own), library)
            }
        }
    }

    private mutating func bindRust(_ lines: [String], _ imports: [SourceImport]) {
        var own = Set<String>()
        for item in imports {
            guard case .package = item.target, item.line >= 1, item.line <= lines.count else {
                // A module of the project may carry the name of a crate.
                if let last = item.name.split(separator: ":").last { own.insert(String(last)) }
                continue
            }
            let text = Self.statement(lines, at: item.line, until: ";")
            guard let start = text.range(of: "use "), let end = text[start.upperBound...].firstIndex(of: ";") else { continue }
            for leaf in Self.leaves(String(text[start.upperBound..<end]).filter { !$0.isWhitespace || $0 == " " }) {
                for library in ResourceLibraries.find(.rust, leaf.path) where gives(library, leaf.name) { bind(leaf.local, library) }
            }
        }
        for crate in ResourceLibraries.crates where !own.contains(crate.name) {
            roots.append((crate.name + "::", Use(resource: crate.resource, library: crate.name)))
        }
    }

    /// The names a `use` brings in: `a::b::{C, D as E, f::G}` gives C, E and G with the paths they come from.
    private static func leaves(_ tree: String, under prefix: String = "") -> [(path: String, name: String, local: String)] {
        let tree = tree.trimmingCharacters(in: .whitespaces)
        if let open = tree.firstIndex(of: "{"), let close = tree.lastIndex(of: "}"), open < close {
            let head = prefix + tree[..<open]
            var parts: [String] = [], depth = 0, part = ""
            for character in tree[tree.index(after: open)..<close] {
                if character == "{" { depth += 1 } else if character == "}" { depth -= 1 }
                if character == ",", depth == 0 { parts.append(part); part = "" } else { part.append(character) }
            }
            parts.append(part)
            return parts.flatMap { leaves($0, under: head) }
        }
        let words = tree.components(separatedBy: " as ")
        let path = prefix + words[0].trimmingCharacters(in: .whitespaces)
        var segments = path.components(separatedBy: "::").filter { !$0.isEmpty }
        if segments.last == "self" { segments.removeLast() }
        guard let name = segments.last, name != "*" else { return [] }
        let local = words.count > 1 ? words[1].trimmingCharacters(in: .whitespaces) : name
        return [(segments.joined(separator: "::"), name, local)]
    }

    /// Languages whose import binds no name: the file names what the library is known to hold.
    private mutating func bindExports(_ ecosystem: ResourceLibraries.Ecosystem, _ imported: [String]) {
        for name in imported {
            for library in ResourceLibraries.find(ecosystem, name) {
                for export in library.exports { bind(export, library) }
                if let prefix = library.prefix { roots.append((prefix, Use(resource: library.resource, library: library.name))) }
            }
        }
    }

    private static let modifiers = "(?:(?:export|default|public|private|fileprivate|internal|protected|static|final|lazy|readonly|const|let|var|val"
        + "|declare|override|weak|unowned|nonisolated|pub|mut|ref|global|@\\w+(?:\\([^)]*\\))?)\\s+)"
    private static let named = "((?:self|this)\\.)?#?([A-Za-z_$][\\w$]*)"
    /// `name = value`, `name: Type = value`, `name := value`, `self.name = value`; in Go `name, err := value` too.
    private static let assignment = OrganismRegex.compile(
        "^\\s*\(modifiers)*\(named)(?:\\s*,\\s*[\\w$]+)*\\s*(?::(?!=)\\s*([^=]{1,100}?))?\\s*:?=(?![=>~])\\s*(.+)$")
    /// `let name: Type` with nothing given to it.
    private static let declaration = OrganismRegex.compile("^\\s*(\(modifiers)*)\(named)\\s*[?!]?:\\s*([^=;,{]{1,100}?)\\s*[;,]?\\s*$")
    /// A field of a Go structure or a variable of a package: `db *sql.DB`.
    private static let goField = OrganismRegex.compile(#"^\s*(?:var\s+)?([A-Za-z_]\w*)\s+(?:\*|\[\])*([A-Za-z_]\w*)\.[A-Z]\w*"#)
    /// A parameter of a TypeScript constructor that is a property as well: `private readonly redis: Redis`.
    private static let parameterProperty = OrganismRegex.compile(
        #"\b(?:private|public|protected|readonly)\s+(?:readonly\s+)?([A-Za-z_$][\w$]*)\s*\??:\s*([A-Za-z_$][\w$.<>\[\]]*)"#)

    /// The names the file gives to what its libraries make, read top down so that one name may lead to the next:
    /// `const pool = new Pool()`, then `const db = drizzle(pool)`; and the names it gives to the address of a model's
    /// service (`let endpoint = "https://api.openai.com/v1/embeddings"`). Inside a function only a property of the
    /// object counts (`self.client = OpenAI()`): a local name does not leave its function.
    mutating func derive(_ lines: [String], bodies: [ClosedRange<Int>]) {
        var inside = [Bool](repeating: false, count: lines.count + 1)
        for body in bodies { for line in body where line < inside.count { inside[line] = true } }
        let script = language == "javascript" || language == "typescript"
        /// How many brackets are open: an argument of a call that runs over several lines (`client=OpenAI(),`) is no name.
        var open = 0
        for (number, line) in lines.enumerated() where !line.isEmpty && line.utf8.count < 400 {
            if line.first?.isLetter == true { open = 0 }
            let within = open
            for character in line.utf8 {
                if character == UInt8(ascii: "(") || character == UInt8(ascii: "[") { open += 1 }
                if character == UInt8(ascii: ")") || character == UInt8(ascii: "]") { open = max(0, open - 1) }
            }
            let top = !inside[number + 1] && within == 0
            let service = top ? LivingResources.modelService(in: line).map { Use(resource: LivingResources.ai, library: $0) } : nil
            guard service != nil || mentions(line) else { continue }
            let range = NSRange(line.startIndex..., in: line)
            func group(_ match: NSTextCheckingResult, _ number: Int) -> String? { Range(match.range(at: number), in: line).map { String(line[$0]) } }
            if script, let match = Self.parameterProperty?.firstMatch(in: line, range: range), let name = group(match, 1),
               let type = group(match, 2), let use = use(in: type) {
                keep(name, use)
            }
            if language == "go", top, let match = Self.goField?.firstMatch(in: line, range: range), let name = group(match, 1),
               let package = group(match, 2), let use = plain[package] {
                keep(name, use)
                fields.insert(name)
            }
            if let match = Self.assignment?.firstMatch(in: line, range: range), let name = group(match, 2), let value = group(match, 4) {
                guard top || group(match, 1) != nil else { continue }
                if let use = made(by: value) ?? group(match, 3).flatMap({ self.use(in: $0) }) ?? service { keep(name, use) }
            } else if top, let match = Self.declaration?.firstMatch(in: line, range: range), let name = group(match, 3), let type = group(match, 4),
                      language == "python" || !(group(match, 1) ?? "").isEmpty, let use = use(in: type) {
                keep(name, use)
            }
        }
    }

    /// Whether the line holds one of the file's names at all: most lines hold none and are not read further.
    private func mentions(_ line: String) -> Bool {
        plain.keys.contains { line.contains($0) } || roots.contains { line.contains($0.text) }
    }

    private mutating func keep(_ name: String, _ use: Use) {
        if name.count > 1, plain[name] == nil { plain[name] = use }
    }

    private static let leading = ["await ", "try? ", "try! ", "try ", "yield ", "new ", "&", "("]

    /// What a value is made by: the name it starts with (`OpenAI(…)`, `redis.createClient()`, `sqlx::connect(…)`), or
    /// what it constructs with `new` wherever that stands (`cached ?? new PrismaClient()`).
    private func made(by value: String) -> Use? {
        var head = Substring(value.trimmingCharacters(in: .whitespaces))
        while let word = Self.leading.first(where: { head.hasPrefix($0) }) { head = head.dropFirst(word.count).drop { $0 == " " } }
        let start = String(head)
        for (name, use) in plain.sorted(by: { $0.key < $1.key }) {
            if start.hasPrefix(name), end(of: name, in: start) == start.index(start.startIndex, offsetBy: name.count) { return use }
            if let at = value.range(of: "new " + name), end(of: name, in: value, from: at.lowerBound) != nil { return use }
        }
        return roots.first { start.hasPrefix($0.text) }?.use
    }
}
