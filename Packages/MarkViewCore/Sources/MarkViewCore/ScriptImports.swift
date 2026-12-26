import Foundation

/// JavaScript, TypeScript, HTML and Python imports.
enum ScriptImports {
    /// The module specifiers of JavaScript lines, following an `import { ... } from` that spans several lines.
    private struct SpecifierScanner {
        let statement: NSRegularExpression
        let fromTail: NSRegularExpression
        let htmlAsset: NSRegularExpression
        let isHTML: Bool
        private var inMultilineImport = false

        init?(isHTML: Bool) {
            guard let statement = OrganismRegex.compile(#"(?:import|export)\s[^'"`;]*?from\s*['"]([^'"]+)['"]|import\s*['"]([^'"]+)['"]|(?:require|import)\(\s*['"]([^'"]+)['"]\s*\)"#),
                  let fromTail = OrganismRegex.compile(#"\bfrom\s*['"]([^'"]+)['"]"#),
                  let htmlAsset = OrganismRegex.compile(#"(?:src|href)\s*=\s*['"]([^'"]+)['"]"#) else { return nil }
            self.statement = statement
            self.fromTail = fromTail
            self.htmlAsset = htmlAsset
            self.isHTML = isHTML
        }

        mutating func specifiers(in line: String) -> [String] {
            var specifiers: [String] = isHTML ? OrganismRegex.allMatches(htmlAsset, in: line, group: 1) : []
            for match in statement.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                if let spec = OrganismRegex.firstNonEmptyGroup(match, in: line) { specifiers.append(spec) }
            }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if inMultilineImport {
                specifiers.append(contentsOf: OrganismRegex.allMatches(fromTail, in: line, group: 1))
                if line.contains(";") || line.contains(" from ") || trimmed.hasPrefix("from ") { inMultilineImport = false }
            } else if Self.startsImportOrExport(trimmed), specifiers.isEmpty, !line.contains(";") {
                inMultilineImport = true
            }
            return specifiers
        }

        private static func startsImportOrExport(_ trimmed: String) -> Bool {
            ["import ", "import{", "export {", "export{"].contains { trimmed.hasPrefix($0) }
        }
    }

    static func javaScript(lines: [String], path: String, isHTML: Bool, index: SourceImportIndex) -> [SourceImport] {
        guard var scanner = SpecifierScanner(isHTML: isHTML) else { return [] }
        let folder = (path as NSString).deletingLastPathComponent
        var targets: [String: SourceImport.Target?] = [:]
        var found: [SourceImport] = []
        for (idx, line) in lines.enumerated() where line.contains("'") || line.contains("\"") || line.contains("import") || line.contains("export") {
            for spec in scanner.specifiers(in: line) {
                let target = targets[spec] ?? scriptTarget(spec, folder: folder, index: index).flatMap { found in
                    // A page names its own scripts without `./`: such a path is a file beside the page, never a package.
                    guard isHTML, case .package = found, !spec.contains(":") else { return found }
                    return scriptFile(OrganismModelBuilder.normalizeRelativePath(folder + "/" + spec), fileSet: index.fileSet)
                        .map(SourceImport.Target.file)
                }
                targets[spec] = target
                if let target { found.append(SourceImport(line: idx + 1, name: spec, target: target)) }
            }
        }
        let names = importedNames(lines)
        for position in found.indices where found[position].file != nil { found[position].names = names[found[position].name] }
        return found
    }

    /// What the `import … from` and destructuring `require` statements bring in, by module specifier.
    private static func importedNames(_ lines: [String]) -> [String: [String: String]] {
        let text = lines.joined(separator: "\n")
        guard let statement = OrganismRegex.compile(#"(?m)^\s*import\s+(?:type\s+)?([^'"`;]*?)\s*from\s*['"]([^'"]+)['"]"#),
              let required = OrganismRegex.compile(#"(?:const|let|var)\s+(\{[^}]*\}|[A-Za-z_$][\w$]*)\s*=\s*(?:await\s+)?(?:require|import)\(\s*['"]([^'"]+)['"]"#)
        else { return [:] }
        var found: [String: [String: String]] = [:]
        for pattern in [statement, required] {
            for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let clauseRange = Range(match.range(at: 1), in: text),
                      let specifierRange = Range(match.range(at: 2), in: text) else { continue }
                var clause = String(text[clauseRange]).replacingOccurrences(of: "\n", with: " ")
                if pattern === required { clause = clause.replacingOccurrences(of: ":", with: " as ") }
                var collector = StaticImportCollector(fromPath: "", knownPaths: [])
                collector.bindESClause(clause, targetPath: "")
                let specifier = String(text[specifierRange])
                for (local, value) in collector.namedBindings {
                    found[specifier, default: [:]][local] = value.isDefault ? "" : value.originalName ?? local
                }
                for local in collector.namespaceBindings.keys { found[specifier, default: [:]][local] = "*" }
            }
        }
        return found
    }

    /// The file a specifier leads to: a relative path, an alias of the nearest configuration, or a package of the
    /// workspace. Anything else that is not a path is a package from outside.
    private static func scriptTarget(_ spec: String, folder: String, index: SourceImportIndex) -> SourceImport.Target? {
        func file(_ paths: [String]) -> SourceImport.Target? {
            paths.lazy.compactMap { scriptFile($0, fileSet: index.fileSet) }.first.map(SourceImport.Target.file)
        }
        if spec == "." || spec == ".." || spec.hasPrefix("./") || spec.hasPrefix("../") {
            return file([OrganismModelBuilder.normalizeRelativePath(folder + "/" + spec)])
        }
        if spec.hasPrefix("/") { return file([OrganismModelBuilder.normalizeRelativePath(spec)]) }
        if let target = file(index.aliases.candidates(for: spec, in: folder) + index.packages.candidates(for: spec)) { return target }
        if spec.hasPrefix("@/") || spec.hasPrefix("~/") {
            // An alias only a bundler's own configuration declares points, by convention, into the source folder above the file.
            return file(sourceFolders(above: folder).map { OrganismModelBuilder.normalizeRelativePath($0 + "/" + spec.dropFirst(2)) })
        }
        let parts = spec.split(separator: "/")
        return .package(parts.prefix(spec.hasPrefix("@") ? 2 : 1).joined(separator: "/"))
    }

    private static func sourceFolders(above folder: String) -> [String] {
        var found: [String] = []
        var folder = folder
        while true {
            found += [folder + "/src", folder + "/app", folder]
            if folder.isEmpty { return found }
            folder = (folder as NSString).deletingLastPathComponent
        }
    }

    private static func scriptFile(_ base: String, fileSet: Set<String>) -> String? {
        if fileSet.contains(base) { return base }
        let extensions = ["ts", "tsx", "js", "jsx", "mjs", "cjs", "mts", "cts", "vue", "svelte"]
        for ext in extensions where fileSet.contains("\(base).\(ext)") { return "\(base).\(ext)" }
        for ext in extensions where fileSet.contains("\(base)/index.\(ext)") { return "\(base)/index.\(ext)" }
        // TypeScript modules write `./helper.js` for `helper.ts`.
        for ending in [".js", ".mjs", ".cjs", ".jsx"] where base.hasSuffix(ending) {
            let stem = String(base.dropLast(ending.count))
            for ext in ["ts", "tsx", "mts", "cts"] where fileSet.contains("\(stem).\(ext)") { return "\(stem).\(ext)" }
        }
        return nil
    }

    // MARK: - Python

    static func python(lines: [String], path: String, index: SourceImportIndex) -> [SourceImport] {
        guard let fromRegex = OrganismRegex.compile(#"^\s*from\s+(\.*[\w.]*)\s+import\s+(.+)$"#),
              let importRegex = OrganismRegex.compile(#"^\s*import\s+(.+)$"#) else { return [] }
        let dir = (path as NSString).deletingLastPathComponent
        var found: [SourceImport] = []
        var idx = 0
        while idx < lines.count {
            let line = lines[idx]
            let lineNum = idx + 1
            if let moduleSpec = OrganismRegex.firstGroup(fromRegex, in: line),
               let namesChunk = OrganismRegex.firstGroup(fromRegex, in: line, group: 2) {
                let (names, lastIndex) = parenthesizedNames(startingWith: namesChunk, at: idx, lines: lines)
                idx = lastIndex
                found += fromImport(moduleSpec, names: importedNames(names), dir: dir, index: index)
                    .map { SourceImport(line: lineNum, name: $0.name, target: $0.target) }
            } else if let list = OrganismRegex.firstGroup(importRegex, in: line) {
                found += list.split(separator: ",").map { withoutAlias(String($0)) }.compactMap { module in
                    pythonTarget(module, dir: dir, index: index).map { SourceImport(line: lineNum, name: module, target: $0) }
                }
            }
            idx += 1
        }
        return found
    }

    /// Joins the lines of a `from x import (` list; returns the text and the index of the last line it took.
    private static func parenthesizedNames(startingWith chunk: String, at index: Int, lines: [String]) -> (String, Int) {
        guard chunk.contains("("), !chunk.contains(")") else { return (chunk, index) }
        var joined = chunk
        var next = index + 1
        while next < lines.count {
            joined += " " + lines[next]
            if lines[next].contains(")") { break }
            next += 1
        }
        return (joined, next)
    }

    private static func importedNames(_ chunk: String) -> [String] {
        let cleaned = chunk.replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: "")
        return cleaned.split(separator: ",").compactMap { item in
            let base = withoutAlias(String(item))
            return base.isEmpty || base == "*" ? nil : base
        }
    }

    /// `name as alias` reduced to `name`.
    private static func withoutAlias(_ item: String) -> String {
        item.trimmingCharacters(in: .whitespaces).components(separatedBy: " as ").first?.trimmingCharacters(in: .whitespaces) ?? ""
    }

    /// The submodules the imported names refer to, or else the module itself.
    private static func fromImport(_ module: String, names: [String], dir: String,
                                   index: SourceImportIndex) -> [(name: String, target: SourceImport.Target)] {
        let submodules = names.compactMap { name -> (name: String, target: SourceImport.Target)? in
            let combined = module.hasSuffix(".") ? module + name : module + "." + name
            return resolvePythonModule(combined, fromDir: dir, index: index).map { (combined, .file($0)) }
        }
        if !submodules.isEmpty { return submodules }
        return pythonTarget(module, dir: dir, index: index).map { [(module, $0)] } ?? []
    }

    private static func pythonTarget(_ module: String, dir: String, index: SourceImportIndex) -> SourceImport.Target? {
        if let file = resolvePythonModule(module, fromDir: dir, index: index) { return .file(file) }
        guard !module.hasPrefix("."), let package = module.split(separator: ".").first else { return nil }
        return .package(String(package))
    }

    private static func resolvePythonModule(_ module: String, fromDir dir: String, index: SourceImportIndex) -> String? {
        guard !module.isEmpty else { return nil }
        if module.hasPrefix(".") { return resolveRelativePythonModule(module, fromDir: dir, index: index) }
        let rel = module.replacingOccurrences(of: ".", with: "/")
        var roots = [""]
        var ancestor = dir
        while !ancestor.isEmpty { roots.append(ancestor); ancestor = (ancestor as NSString).deletingLastPathComponent }
        roots += ["src", "lib", "app"]
        for base in roots {
            let candidate = OrganismModelBuilder.normalizeRelativePath(base.isEmpty ? rel : "\(base)/\(rel)")
            if let hit = index.firstExisting(["\(candidate).py", "\(candidate)/__init__.py"]) { return hit }
        }
        return nil
    }

    private static func resolveRelativePythonModule(_ module: String, fromDir dir: String, index: SourceImportIndex) -> String? {
        var base = dir
        let dots = module.prefix(while: { $0 == "." }).count
        for _ in 1..<max(dots, 1) { base = (base as NSString).deletingLastPathComponent }
        let rest = module.dropFirst(dots).replacingOccurrences(of: ".", with: "/")
        let candidate = OrganismModelBuilder.normalizeRelativePath(rest.isEmpty ? base : (base.isEmpty ? rest : "\(base)/\(rest)"))
        return index.firstExisting(["\(candidate).py", "\(candidate)/__init__.py"])
    }
}
