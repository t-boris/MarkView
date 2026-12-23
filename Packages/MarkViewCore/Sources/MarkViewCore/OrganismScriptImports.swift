import Foundation

/// JavaScript, TypeScript, HTML and Python imports.
enum OrganismScriptImports {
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

    static func javaScript(lines: [String], dir: String, isHTML: Bool, index: OrganismImportIndex) -> [OrganismImportHit] {
        guard var scanner = SpecifierScanner(isHTML: isHTML) else { return [] }
        var hits: [OrganismImportHit] = []
        for (idx, line) in lines.enumerated() {
            for spec in scanner.specifiers(in: line) {
                if let target = resolveJSSpecifier(spec, dir: dir, fileSet: index.fileSet) {
                    hits.append(OrganismImportHit(targetPath: target, line: idx + 1))
                }
            }
        }
        return hits
    }

    private static func resolveJSSpecifier(_ spec: String, dir: String, fileSet: Set<String>) -> String? {
        if spec.hasPrefix("./") || spec.hasPrefix("../") {
            return matchJSPath(OrganismModelBuilder.normalizeRelativePath(dir.isEmpty ? spec : "\(dir)/\(spec)"), fileSet: fileSet)
        }
        if spec.hasPrefix("/") { return matchJSPath(OrganismModelBuilder.normalizeRelativePath(String(spec.dropFirst())), fileSet: fileSet) }
        if spec.hasPrefix("@/") || spec.hasPrefix("~/") {
            let rest = String(spec.dropFirst(2))
            for rootPrefix in ["src", "app", ""] {
                if let hit = matchJSPath(OrganismModelBuilder.normalizeRelativePath(rootPrefix.isEmpty ? rest : "\(rootPrefix)/\(rest)"), fileSet: fileSet) { return hit }
            }
        }
        return nil
    }

    private static func matchJSPath(_ base: String, fileSet: Set<String>) -> String? {
        if fileSet.contains(base) { return base }
        let extensions = ["ts", "tsx", "js", "jsx", "mjs", "cjs", "mts", "cts", "vue", "svelte"]
        for ext in extensions where fileSet.contains("\(base).\(ext)") { return "\(base).\(ext)" }
        for ext in extensions where fileSet.contains("\(base)/index.\(ext)") { return "\(base)/index.\(ext)" }
        if base.hasSuffix(".js") {
            let stem = String(base.dropLast(3))
            for ext in ["ts", "tsx"] where fileSet.contains("\(stem).\(ext)") { return "\(stem).\(ext)" }
        }
        return nil
    }

    // MARK: - Python

    static func python(lines: [String], dir: String, index: OrganismImportIndex) -> [OrganismImportHit] {
        guard let fromRegex = OrganismRegex.compile(#"^\s*from\s+(\.*[\w.]*)\s+import\s+(.+)$"#),
              let importRegex = OrganismRegex.compile(#"^\s*import\s+(.+)$"#) else { return [] }
        var hits: [OrganismImportHit] = []
        var idx = 0
        while idx < lines.count {
            let line = lines[idx]
            let lineNum = idx + 1
            var targets: [String] = []
            if let moduleSpec = OrganismRegex.firstGroup(fromRegex, in: line),
               let namesChunk = OrganismRegex.firstGroup(fromRegex, in: line, group: 2) {
                let (names, lastIndex) = parenthesizedNames(startingWith: namesChunk, at: idx, lines: lines)
                idx = lastIndex
                targets = fromImportTargets(moduleSpec, names: importedNames(names), dir: dir, index: index)
            } else if let list = OrganismRegex.firstGroup(importRegex, in: line) {
                targets = list.split(separator: ",")
                    .compactMap { resolvePythonModule(withoutAlias(String($0)), fromDir: dir, index: index) }
            }
            hits.append(contentsOf: targets.map { OrganismImportHit(targetPath: $0, line: lineNum) })
            idx += 1
        }
        return hits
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
    private static func fromImportTargets(_ moduleSpec: String, names: [String], dir: String, index: OrganismImportIndex) -> [String] {
        let submodules = names.compactMap { name in
            let combined = moduleSpec.hasSuffix(".") ? "\(moduleSpec)\(name)" : "\(moduleSpec).\(name)"
            return resolvePythonModule(combined, fromDir: dir, index: index)
        }
        if !submodules.isEmpty { return submodules }
        return resolvePythonModule(moduleSpec, fromDir: dir, index: index).map { [$0] } ?? []
    }

    private static func resolvePythonModule(_ module: String, fromDir dir: String, index: OrganismImportIndex) -> String? {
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

    private static func resolveRelativePythonModule(_ module: String, fromDir dir: String, index: OrganismImportIndex) -> String? {
        var base = dir
        let dots = module.prefix(while: { $0 == "." }).count
        for _ in 1..<max(dots, 1) { base = (base as NSString).deletingLastPathComponent }
        let rest = module.dropFirst(dots).replacingOccurrences(of: ".", with: "/")
        let candidate = OrganismModelBuilder.normalizeRelativePath(rest.isEmpty ? base : (base.isEmpty ? rest : "\(base)/\(rest)"))
        return index.firstExisting(["\(candidate).py", "\(candidate)/__init__.py"])
    }
}
