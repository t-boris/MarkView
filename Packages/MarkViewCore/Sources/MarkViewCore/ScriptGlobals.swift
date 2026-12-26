import Foundation

/// The links between page scripts that share functions without `import`: through `window`, or through a namespace object
/// on it (`(function (A) { ... })(window.App)`). A name links two files only when the code assigns it in one file and reads
/// it in another; a name assigned in several files links nothing, unless one page includes only one of them with the reader.
enum ScriptGlobals {
    /// What one script assigns to the shared object and what it reads from it, by key: `name`, or `Namespace.name`.
    struct Facts {
        var defines: Set<String> = []
        /// Key -> the first line that reads it.
        var uses: [String: Int] = [:]
        /// Identifiers read bare (`bridge.send(`): a use only when another file puts that name on `window`.
        var bare: [String: Int] = [:]
    }

    private static let windowNames = ["window", "globalThis"]
    private static let member = #"(?:\s*\.\s*([\w$]+)|\s*\[\s*['"]([\w$]+)['"]\s*\])"#

    private static func compile(_ pattern: String) -> NSRegularExpression? { OrganismRegex.compile(pattern) }

    private static let declaredAlias = compile(
        #"\b(?:const|let|var)\s+([\w$]+)\s*=\s*(?:\(\s*window\s*\)|window|globalThis)"# + member + #"(?![\w$]|\s*[.(\[])"#)
    private static let closing = compile(#"(?m)^([ \t]*)\}\s*\)?\s*\(((?:[^()\n]|\([^()\n]*\))*)\)\s*\)?\s*;"#)
    private static let opening = compile(#"(?m)^([ \t]*)[;!]?\(\s*(?:async\s+)?(?:function\s*[\w$]*\s*\(([^()]*)\)|\(([^()]*)\)\s*=>)"#)
    private static let moduleStatement = compile(#"(?m)^\s*(?:import\s*[\w${*'"]|export\s)|\brequire\(\s*['"]|\bmodule\.exports\b"#)
    private static let declaration = compile(#"^\s*(?:async\s+)?(?:function\s*\*?|const|let|var|class)\s+([\w$]+)"#)
    private static let localName = compile(#"\b(?:function\s*\*?|const|let|var|class)\s+([\w$]+)"#)
    /// Parameter lists: `function name(a, b)`, `(a, b) =>`, `a =>`, `catch (error)` and methods `name(a) {`.
    private static let parameterList = compile(#"\(([^()]*)\)\s*(?:=>|\{)|(?<![.\w$])([A-Za-z_$][\w$]*)\s*=>"#)
    /// Names the browser or a test runner already put on `window`: assigning one declares nothing.
    private static let builtIn: Set<String> = ["window", "document", "globalThis", "self", "console", "location", "navigator"]
    private static let bareRead = compile(#"(?<![.\w$'"])([A-Za-z_$][\w$]{3,})\s*(?=[.(])"#)

    static func facts(of text: String) -> Facts {
        let source = StaticDependencyTracer.stripCommentsOnly(text, language: .javascript).joined(separator: "\n")
        var scanner = Scanner(source: source)
        var facts = Facts()
        var aliases = Dictionary(uniqueKeysWithValues: windowNames.map { ($0, "") })
        for match in scanner.matches(declaredAlias) {
            if let name = scanner.group(match, 1), let space = scanner.group(match, 2) ?? scanner.group(match, 3) { aliases[name] = space }
        }
        // Scripts loaded one after another see each other's top-level names; a module keeps its own.
        if scanner.matches(moduleStatement).isEmpty { facts.defines.formUnion(topLevelNames(text)) }
        facts.bare = bareNames(source)
        for (parameter, argument) in wrapperArguments(scanner) {
            aliases[parameter] = argument.space
            if !argument.space.isEmpty { scanner.note(argument.space, at: argument.match, into: &facts.uses) }
        }
        for (alias, space) in aliases { read(alias: alias, space: space, scanner: &scanner, into: &facts) }
        facts.defines.subtract(builtIn)
        facts.uses = facts.uses.filter { !facts.defines.contains($0.key) && !builtIn.contains($0.key) }
        return facts
    }

    /// The names a script declares outside every brace.
    private static func topLevelNames(_ text: String) -> Set<String> {
        var depth = 0
        var names: Set<String> = []
        for line in StaticDependencyTracer.stripCommentsAndStrings(text, language: .javascript) {
            // A one-word name (`section`, `icon`) is too likely to be someone else's local; `mvData` is not.
            if depth == 0, let regex = declaration, let name = OrganismRegex.firstGroup(regex, in: line),
               name.dropFirst().contains(where: { $0.isUppercase || $0 == "_" }) {
                names.insert(name)
            }
            for unit in line.utf8 {
                if unit == UInt8(ascii: "{") { depth += 1 } else if unit == UInt8(ascii: "}") { depth -= 1 }
            }
        }
        return names
    }

    /// What each parameter of a wrapper function stands for: `window`, a namespace on it, or a shared object by name.
    private static func wrapperArguments(_ scanner: Scanner) -> [(String, (space: String, match: NSTextCheckingResult))] {
        let openings = scanner.matches(opening)
        return scanner.matches(closing).flatMap { end -> [(String, (space: String, match: NSTextCheckingResult))] in
            let indent = scanner.group(end, 1) ?? ""
            let start = openings.last { $0.range.location < end.range.location && (scanner.group($0, 1) ?? "") == indent }
            guard let start, let parameters = scanner.group(start, 2) ?? scanner.group(start, 3),
                  let arguments = scanner.group(end, 2) else { return [] }
            return zip(parameters.split(separator: ","), arguments.split(separator: ",")).compactMap { parameter, argument in
                let name = parameter.trimmingCharacters(in: .whitespacesAndNewlines)
                return namespace(of: String(argument)).map { (name, (space: $0, match: end)) }
            }
        }
    }

    /// `window` -> ``, `window.App` / `window['App']` / `window.App = {}` -> `App`, `shared` -> `shared`; else nil.
    private static func namespace(of argument: String) -> String? {
        var text = argument.replacingOccurrences(of: #"/\*.*?\*/"#, with: "", options: .regularExpression)
        if let cut = text.range(of: #"\s(=|\|\|)|=|\|\|"#, options: .regularExpression), !text.hasPrefix("typeof") {
            text = String(text[..<cut.lowerBound])
        }
        text = text.replacingOccurrences(of: #"['"\[\]()\s]+"#, with: ".", options: .regularExpression)
        var parts = text.split(separator: ".").map(String.init)
        if parts.first == "typeof" { return "" }
        if let first = parts.first, windowNames.contains(first) || first == "self" || first == "this" {
            parts.removeFirst()
            return parts.count > 1 ? nil : parts.first ?? ""
        }
        guard parts.count == 1, let name = parts.first, name.count >= 4, name.first?.isLetter == true,
              !["true", "false", "null", "document", "undefined"].contains(name) else { return nil }
        return name
    }

    /// The assignments to and reads from one name that stands for `window` or for the namespace `space` on it.
    private static func read(alias: String, space: String, scanner: inout Scanner, into facts: inout Facts) {
        let name = NSRegularExpression.escapedPattern(for: alias)
        let lead = #"(?<![\w$.])"# + name
        func key(_ member: String, under namespace: String) -> String { namespace.isEmpty ? member : namespace + "." + member }

        // `alias.member =`, but not `alias.member = alias.member || {}`, which only makes sure the object is there.
        for match in scanner.matches(compile(lead + #"(?:\s*\.\s*([\w$]+))(?:\s*\.\s*([\w$]+))?\s*=(?![=>])\s*([^\n]*)"#)) {
            guard let first = scanner.group(match, 1) else { continue }
            if let second = scanner.group(match, 2) {
                if space.isEmpty { facts.defines.insert(first + "." + second) }
                continue
            }
            let value = scanner.group(match, 3) ?? ""
            if value.range(of: #"^[\w$.]*\b"# + NSRegularExpression.escapedPattern(for: first) + #"\s*(\|\||\?\?)"#,
                           options: .regularExpression) == nil {
                facts.defines.insert(key(first, under: space))
            }
        }
        // `Object.assign(alias, { one, two: three })`.
        for match in scanner.matches(compile(#"\bObject\.assign\(\s*"# + name + member + #"?\s*,\s*\{([^{}]*)\}"#)) {
            let inner = scanner.group(match, 1) ?? scanner.group(match, 2)
            let namespace = space.isEmpty ? (inner ?? "") : space
            for item in (scanner.group(match, 3) ?? "").split(separator: ",") {
                let word = item.split(separator: ":").first.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
                let plain = word.prefix { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "$" }
                if !plain.isEmpty { facts.defines.insert(key(String(plain), under: namespace)) }
            }
        }
        // `const { one, two } = alias`.
        for match in scanner.matches(compile(#"\{([^{}=]*)\}\s*=\s*(?<![\w$.])"# + name + member + #"?(?![\w$]|\s*[.(\[])"#)) {
            let inner = scanner.group(match, 2) ?? scanner.group(match, 3)
            let namespace = space.isEmpty ? (inner ?? "") : space
            for item in (scanner.group(match, 1) ?? "").split(separator: ",") {
                let word = item.split(separator: ":").first.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
                if !word.isEmpty, !word.hasPrefix(".") { scanner.note(key(word, under: namespace), at: match, into: &facts.uses) }
            }
        }
        // `alias.member`, and `window.Namespace.member`.
        for match in scanner.matches(compile(lead + #"\s*\??\.\s*([\w$]+)(?:\s*\??\.\s*([\w$]+))?"#)) {
            guard let first = scanner.group(match, 1) else { continue }
            scanner.note(key(first, under: space), at: match, into: &facts.uses)
            if space.isEmpty, let second = scanner.group(match, 2) { scanner.note(first + "." + second, at: match, into: &facts.uses) }
        }
    }

    private static func bareNames(_ source: String) -> [String: Int] {
        var scanner = Scanner(source: source)
        var local = Set(scanner.matches(localName).compactMap { scanner.group($0, 1) })
        for match in scanner.matches(parameterList) {
            let list = scanner.group(match, 1) ?? scanner.group(match, 2) ?? ""
            local.formUnion(list.split { !($0.isLetter || $0.isNumber || $0 == "_" || $0 == "$") }.map(String.init))
        }
        var found: [String: Int] = [:]
        for match in scanner.matches(bareRead) {
            if let name = scanner.group(match, 1), !local.contains(name) { scanner.note(name, at: match, into: &found) }
        }
        return found
    }

    /// The references of each script to the files whose shared names it reads. `pages` maps a script to the pages that include it.
    static func references(_ scripts: [String: Facts], pages: [String: Set<String>]) -> [String: [SourceTypeReference]] {
        var definers: [String: Set<String>] = [:]
        for (path, facts) in scripts { for key in facts.defines { definers[key, default: []].insert(path) } }
        // A file that assigns everything that several other files assign is a copy assembled from them (a bundle):
        // it neither declares these names nor adds a link of its own.
        var covered: [String: Int] = [:]
        for (path, facts) in scripts where facts.defines.count >= 2 {
            let rivals = facts.defines.reduce(into: definers[facts.defines.first ?? ""] ?? []) { $0.formIntersection(definers[$1] ?? []) }
            for other in rivals where other != path && (scripts[other]?.defines.count ?? 0) > facts.defines.count {
                covered[other, default: 0] += 1
            }
        }
        let bundles = Set(covered.filter { $0.value >= 3 }.keys)

        var found: [String: [SourceTypeReference]] = [:]
        for (path, facts) in scripts where !bundles.contains(path) {
            var uses = facts.uses
            for (name, line) in facts.bare where !facts.defines.contains(name) && uses[name] == nil { uses[name] = line }
            var seen: Set<String> = []
            let ordered = uses.sorted { ($0.value, $0.key) < ($1.value, $1.key) }
            let references = ordered.compactMap { key, line -> SourceTypeReference? in
                var candidates = (definers[key] ?? []).subtracting(bundles)
                guard !candidates.contains(path) else { return nil }
                // A file that a page includes shares names with what that page includes, not with another page's scripts.
                if let including = pages[path] {
                    candidates = candidates.filter { pages[$0].map { !$0.isDisjoint(with: including) } ?? (candidates.count == 1) }
                }
                guard candidates.count == 1, let target = candidates.first, seen.insert(key + "\n" + target).inserted else { return nil }
                return SourceTypeReference(line: line, name: key, file: target)
            }
            if !references.isEmpty { found[path] = references }
        }
        return found
    }

    /// Regular expression matches over one source, with the line of each.
    private struct Scanner {
        let source: NSString
        private var lineStarts: [Int] = [0]

        init(source: String) {
            self.source = source as NSString
            var position = 0
            for unit in source.utf16 {
                position += 1
                if unit == 10 { lineStarts.append(position) }
            }
        }

        func matches(_ regex: NSRegularExpression?) -> [NSTextCheckingResult] {
            regex?.matches(in: source as String, range: NSRange(location: 0, length: source.length)) ?? []
        }

        func group(_ match: NSTextCheckingResult, _ index: Int) -> String? {
            guard index < match.numberOfRanges else { return nil }
            let range = match.range(at: index)
            return range.location == NSNotFound || range.length == 0 ? nil : source.substring(with: range)
        }

        func note(_ key: String, at match: NSTextCheckingResult, into found: inout [String: Int]) {
            guard found[key] == nil else { return }
            var low = 0, high = lineStarts.count
            while low + 1 < high {
                let middle = (low + high) / 2
                if lineStarts[middle] <= match.range.location { low = middle } else { high = middle }
            }
            found[key] = low + 1
        }
    }
}
