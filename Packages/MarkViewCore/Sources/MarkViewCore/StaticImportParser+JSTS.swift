import Foundation

// MARK: - JS / TS Imports

extension StaticImportCollector {
    mutating func scanJSTS(_ lines: [String]) {
        var i = 0
        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if Self.startsESImport(trimmed) {
                i = consumeESImport(lines, at: i)
            } else if Self.startsRequire(trimmed) {
                i = consumeRequire(lines, at: i)
            } else {
                i += 1
            }
        }
    }

    /// ES import: `import ... from '...'` or side-effect `import '...'`.
    private static func startsESImport(_ line: String) -> Bool {
        ["import ", "import{", "import\"", "import'"].contains { line.hasPrefix($0) }
    }

    /// CommonJS require: `const { a, b: c } = require('./x')` or `const x = require('./x')`.
    private static func startsRequire(_ line: String) -> Bool {
        ["const ", "let ", "var "].contains { line.hasPrefix($0) } && line.contains("require(")
    }

    /// Reads the import statement that starts at `start` and returns the index of the line after it.
    private mutating func consumeESImport(_ lines: [String], at start: Int) -> Int {
        var statement = lines[start].trimmingCharacters(in: .whitespaces)
        var end = start
        let lastAllowed = min(lines.count - 1, start + 30)
        while end < lastAllowed && !Self.containsQuotePair(statement) {
            let next = lines[end + 1].trimmingCharacters(in: .whitespaces)
            if ["function ", "class ", "export "].contains(where: { next.hasPrefix($0) }) { break }
            end += 1
            statement += " " + next
            if statement.contains(";") { break }
        }
        markImportLines(start, end)
        bindESImport(statement)
        return end + 1
    }

    /// Side-effect `import './b.js'` has no `from` clause, so it adds no bindings.
    private mutating func bindESImport(_ statement: String) {
        guard let fromRange = Self.fromKeywordRange(in: statement),
              let specifier = Self.firstQuotedString(in: String(statement[fromRange.upperBound...])),
              let resolved = resolve(specifier) else { return }
        var clause = String(statement[statement.startIndex..<fromRange.lowerBound])
        for keyword in ["import", "type "] where clause.hasPrefix(keyword) {
            clause = String(clause.dropFirst(keyword.count)).trimmingCharacters(in: .whitespaces)
        }
        bindESClause(clause, targetPath: resolved)
    }

    private mutating func bindESClause(_ clause: String, targetPath: String) {
        var remaining = clause.trimmingCharacters(in: .whitespaces)
        guard !remaining.isEmpty else { return }
        let separators = CharacterSet(charactersIn: " \t,")

        // Named block `{ a, b as c }`
        if let openBrace = remaining.firstIndex(of: "{"),
           let closeBrace = remaining.lastIndex(of: "}"),
           openBrace < closeBrace {
            let inner = remaining[remaining.index(after: openBrace)..<closeBrace]
            for part in inner.split(separator: ",") {
                bindNamedItem(String(part), targetPath: targetPath)
            }
            remaining = String(remaining[remaining.startIndex..<openBrace]).trimmingCharacters(in: separators)
        }

        // Namespace import `* as ns`
        if let starRange = remaining.range(of: "* as ") {
            let alias = String(remaining[starRange.upperBound...]).trimmingCharacters(in: separators)
            if StaticImportParser.isValidIdentifier(alias) {
                namespaceBindings[alias] = targetPath
            }
            remaining = String(remaining[remaining.startIndex..<starRange.lowerBound]).trimmingCharacters(in: separators)
        }

        // Default import identifier
        if StaticImportParser.isValidIdentifier(remaining) {
            namedBindings[remaining] = ImportedSymbolBinding(targetPath: targetPath, originalName: nil, isDefault: true)
        }
    }

    /// One entry of a named block: `a`, `a as b`, `type a`.
    private mutating func bindNamedItem(_ part: String, targetPath: String) {
        var item = part.trimmingCharacters(in: .whitespaces)
        if item.hasPrefix("type ") {
            item = String(item.dropFirst("type ".count)).trimmingCharacters(in: .whitespaces)
        }
        guard !item.isEmpty else { return }
        let pieces = item.components(separatedBy: " as ").map { $0.trimmingCharacters(in: .whitespaces) }
        if pieces.count == 2 && pieces.allSatisfy(StaticImportParser.isValidIdentifier) {
            namedBindings[pieces[1]] = ImportedSymbolBinding(
                targetPath: targetPath,
                originalName: pieces[0],
                isDefault: pieces[0] == "default"
            )
        } else if StaticImportParser.isValidIdentifier(item) {
            namedBindings[item] = ImportedSymbolBinding(targetPath: targetPath, originalName: item, isDefault: false)
        }
    }

    /// Reads the `require` declaration that starts at `start` and returns the index of the line after it.
    private mutating func consumeRequire(_ lines: [String], at start: Int) -> Int {
        var statement = lines[start].trimmingCharacters(in: .whitespaces)
        var end = start
        while end + 1 < lines.count && !statement.contains(")") {
            end += 1
            statement += " " + lines[end].trimmingCharacters(in: .whitespaces)
        }
        markImportLines(start, end)
        bindRequire(statement)
        return end + 1
    }

    private mutating func bindRequire(_ statement: String) {
        guard let specifier = Self.requireSpecifier(in: statement),
              let resolved = resolve(specifier),
              let equals = statement.firstIndex(of: "=") else { return }
        let declaration = String(statement[statement.startIndex..<equals]).trimmingCharacters(in: .whitespaces)
        let lhs = Self.stripLeadingKeyword(declaration, keywords: ["const", "let", "var"])
        if lhs.hasPrefix("{"), let closeBrace = lhs.lastIndex(of: "}") {
            let inner = lhs[lhs.index(after: lhs.startIndex)..<closeBrace]
            for part in inner.split(separator: ",") {
                bindDestructuredItem(part.trimmingCharacters(in: .whitespaces), targetPath: resolved)
            }
        } else if StaticImportParser.isValidIdentifier(lhs) {
            namespaceBindings[lhs] = resolved
            namedBindings[lhs] = ImportedSymbolBinding(targetPath: resolved, originalName: nil, isDefault: true)
        }
    }

    /// One entry of a destructured require: `a` or `a: b`.
    private mutating func bindDestructuredItem(_ item: String, targetPath: String) {
        var original = item
        var alias = item
        if let colon = item.firstIndex(of: ":") {
            original = String(item[item.startIndex..<colon]).trimmingCharacters(in: .whitespaces)
            alias = String(item[item.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        }
        guard StaticImportParser.isValidIdentifier(original), StaticImportParser.isValidIdentifier(alias) else { return }
        namedBindings[alias] = ImportedSymbolBinding(targetPath: targetPath, originalName: original, isDefault: false)
    }

    private func resolve(_ specifier: String) -> String? {
        StaticImportParser.resolveJSTSPath(specifier: specifier, fromPath: fromPath, knownPaths: knownPaths)
    }

    private static func containsQuotePair(_ text: String) -> Bool {
        let singleCount = text.filter { $0 == "'" }.count
        let doubleCount = text.filter { $0 == "\"" }.count
        return singleCount >= 2 || doubleCount >= 2
    }

    private static func fromKeywordRange(in statement: String) -> Range<String.Index>? {
        if let range = statement.range(of: " from ") { return range }
        if let range = statement.range(of: "}from ") {
            return statement.index(after: range.lowerBound)..<range.upperBound
        }
        return nil
    }

    private static func requireSpecifier(in statement: String) -> String? {
        guard let require = statement.range(of: "require(") else { return nil }
        return firstQuotedString(in: String(statement[require.upperBound...]))
    }

    private static func firstQuotedString(in text: String) -> String? {
        let chars = Array(text)
        for (open, quote) in chars.enumerated() where quote == "'" || quote == "\"" {
            if let close = chars[(open + 1)...].firstIndex(of: quote) {
                return String(chars[(open + 1)..<close])
            }
        }
        return nil
    }

    private static func stripLeadingKeyword(_ text: String, keywords: [String]) -> String {
        for keyword in keywords where text.hasPrefix(keyword + " ") {
            return String(text.dropFirst(keyword.count + 1)).trimmingCharacters(in: .whitespaces)
        }
        return text
    }
}

// MARK: - JS / TS Module Resolution

extension StaticImportParser {
    private static let jstsExtensions = [".ts", ".tsx", ".js", ".jsx", ".mjs", ".cjs", ".mts", ".cts"]

    static func resolveJSTSPath(
        specifier: String,
        fromPath: String,
        knownPaths: Set<String>
    ) -> String? {
        guard specifier.hasPrefix("./") || specifier.hasPrefix("../") else {
            return knownPaths.contains(specifier) ? specifier : nil
        }
        let dir = directoryName(of: fromPath)
        let base = normalizePOSIXPath(dir.isEmpty ? specifier : "\(dir)/\(specifier)")
        return jstsCandidates(for: base).first { knownPaths.contains($0) }
    }

    /// The files `base` may name, most specific first.
    private static func jstsCandidates(for base: String) -> [String] {
        var candidates = [base]
        // TypeScript ESM imports often write './helper.js' for 'helper.ts'
        for jsExtension in [".js", ".mjs", ".cjs", ".jsx"] where base.hasSuffix(jsExtension) {
            let stem = String(base.dropLast(jsExtension.count))
            candidates += jstsExtensions.map { stem + $0 }
        }
        candidates += jstsExtensions.map { base + $0 }
        candidates += jstsExtensions.map { base + "/index" + $0 }
        return candidates
    }

    private static func normalizePOSIXPath(_ path: String) -> String {
        var stack: [String] = []
        for part in path.split(separator: "/") {
            let component = String(part)
            if component.isEmpty || component == "." { continue }
            if component == ".." {
                if !stack.isEmpty { stack.removeLast() }
            } else {
                stack.append(component)
            }
        }
        return stack.joined(separator: "/")
    }
}
