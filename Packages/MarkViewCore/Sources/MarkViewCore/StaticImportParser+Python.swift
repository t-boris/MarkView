import Foundation

// MARK: - Python Imports

extension StaticImportCollector {
    mutating func scanPython(_ lines: [String]) {
        var i = 0
        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("from ") && trimmed.contains(" import ") {
                i = consumeFromImport(lines, at: i)
                continue
            }
            if trimmed.hasPrefix("import ") {
                importLines.insert(i + 1)
                bindPlainImport(String(trimmed.dropFirst("import ".count)))
            }
            i += 1
        }
    }

    /// Reads the `from ... import ...` statement that starts at `start`, across parentheses and backslashes, and returns
    /// the index of the line after it.
    private mutating func consumeFromImport(_ lines: [String], at start: Int) -> Int {
        var statement = lines[start].trimmingCharacters(in: .whitespaces)
        var end = start
        var parenDepth = Self.parenDelta(statement)
        while end + 1 < lines.count && (parenDepth > 0 || statement.hasSuffix("\\")) {
            if statement.hasSuffix("\\") {
                statement = String(statement.dropLast())
            }
            end += 1
            let next = lines[end].trimmingCharacters(in: .whitespaces)
            statement += " " + next
            parenDepth += Self.parenDelta(next)
        }
        markImportLines(start, end)
        bindFromImport(statement)
        return end + 1
    }

    private mutating func bindFromImport(_ statement: String) {
        guard let importRange = statement.range(of: " import ") else { return }
        let moduleStart = statement.index(statement.startIndex, offsetBy: "from ".count)
        let moduleSpec = String(statement[moduleStart..<importRange.lowerBound]).trimmingCharacters(in: .whitespaces)
        let names = String(statement[importRange.upperBound...])
            .replacingOccurrences(of: "(", with: "")
            .replacingOccurrences(of: ")", with: "")
        let resolvedModule = resolveModule(moduleSpec)

        for rawItem in names.split(separator: ",") {
            let item = rawItem.trimmingCharacters(in: .whitespaces)
            guard !item.isEmpty, item != "*" else { continue }
            let (original, local) = Self.splitAlias(item)
            guard StaticImportParser.isValidIdentifier(original), StaticImportParser.isValidIdentifier(local) else { continue }

            // Check if `from pkg import submod` refers to a submodule file `pkg/submod.py`.
            let submodule = moduleSpec.hasSuffix(".") ? "\(moduleSpec)\(original)" : "\(moduleSpec).\(original)"
            if let submodulePath = resolveModule(submodule) {
                namespaceBindings[local] = submodulePath
            } else if let resolvedModule {
                namedBindings[local] = ImportedSymbolBinding(targetPath: resolvedModule, originalName: original, isDefault: false)
            }
        }
    }

    /// The names after a bare `import`.
    private mutating func bindPlainImport(_ names: String) {
        for rawItem in names.split(separator: ",") {
            let item = rawItem.trimmingCharacters(in: .whitespaces)
            guard !item.isEmpty else { continue }
            let (moduleSpec, alias) = Self.splitAlias(item)
            if let resolved = resolveModule(moduleSpec) {
                namespaceBindings[alias] = resolved
            }
        }
    }

    private func resolveModule(_ moduleSpec: String) -> String? {
        StaticImportParser.resolvePythonModule(moduleSpec: moduleSpec, fromPath: fromPath, knownPaths: knownPaths)
    }

    /// `name as alias` as its two parts; without an alias both are the name.
    private static func splitAlias(_ item: String) -> (original: String, local: String) {
        let pieces = item.components(separatedBy: " as ").map { $0.trimmingCharacters(in: .whitespaces) }
        return (pieces[0], pieces.count == 2 ? pieces[1] : pieces[0])
    }

    private static func parenDelta(_ line: String) -> Int {
        var delta = 0
        for ch in line {
            if ch == "(" { delta += 1 } else if ch == ")" { delta -= 1 }
        }
        return delta
    }
}

// MARK: - Python Module Resolution

extension StaticImportParser {
    static func resolvePythonModule(
        moduleSpec: String,
        fromPath: String,
        knownPaths: Set<String>
    ) -> String? {
        let dotCount = moduleSpec.prefix { $0 == "." }.count
        let modulePath = String(moduleSpec.dropFirst(dotCount)).replacingOccurrences(of: ".", with: "/")

        let bases = dotCount > 0
            ? relativeBases(modulePath, levels: dotCount, fromPath: fromPath)
            : absoluteBases(modulePath, fromPath: fromPath)
        for base in bases {
            if knownPaths.contains("\(base).py") { return "\(base).py" }
            if knownPaths.contains("\(base)/__init__.py") { return "\(base)/__init__.py" }
        }

        guard dotCount == 0 && !modulePath.isEmpty else { return nil }
        return uniqueSuffixMatch(modulePath, knownPaths: knownPaths)
    }

    /// The base path of a relative import: one dot is the importing file's folder, each further dot one folder up.
    private static func relativeBases(_ modulePath: String, levels: Int, fromPath: String) -> [String] {
        var folders = directoryName(of: fromPath).split(separator: "/").map(String.init)
        folders.removeLast(min(max(0, levels - 1), folders.count))
        let joined = (folders + [modulePath]).filter { !$0.isEmpty }.joined(separator: "/")
        return joined.isEmpty ? [] : [joined]
    }

    private static func absoluteBases(_ modulePath: String, fromPath: String) -> [String] {
        guard !modulePath.isEmpty else { return [] }
        let dir = directoryName(of: fromPath)
        return dir.isEmpty ? [modulePath] : ["\(dir)/\(modulePath)", modulePath]
    }

    /// Unique path suffix fallback (e.g., `src/utils.py` imported as `from utils import ...`).
    private static func uniqueSuffixMatch(_ modulePath: String, knownPaths: Set<String>) -> String? {
        let fileSuffix = "/\(modulePath).py"
        let initSuffix = "/\(modulePath)/__init__.py"
        let matches = knownPaths.filter { $0.hasSuffix(fileSuffix) || $0.hasSuffix(initSuffix) }
        return matches.count == 1 ? matches.first : nil
    }
}
