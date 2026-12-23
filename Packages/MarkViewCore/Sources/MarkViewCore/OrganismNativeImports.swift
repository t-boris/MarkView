import Foundation

/// Go, Rust, C family, Ruby and Swift imports.
enum OrganismNativeImports {
    /// The import path of each Go line, following `import ( ... )` blocks.
    private struct GoImportScanner {
        let single: NSRegularExpression
        let blockStart: NSRegularExpression
        let blockLine: NSRegularExpression
        private var inBlock = false

        init?() {
            guard let single = OrganismRegex.compile(#"^\s*import\s+(?:[A-Za-z_.]\w*\s+)?"([^"]+)""#),
                  let blockStart = OrganismRegex.compile(#"^\s*import\s*\("#),
                  let blockLine = OrganismRegex.compile(#"^\s*(?:[A-Za-z_.]\w*\s+)?"([^"]+)""#) else { return nil }
            self.single = single
            self.blockStart = blockStart
            self.blockLine = blockLine
        }

        mutating func importPath(in line: String) -> String? {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if inBlock {
                if trimmed.hasPrefix(")") { inBlock = false; return nil }
                if trimmed.contains(")") { inBlock = false }
                return OrganismRegex.firstGroup(blockLine, in: line)
            }
            if OrganismRegex.matches(blockStart, in: line) {
                if !trimmed.contains(")") { inBlock = true }
                return OrganismRegex.firstGroup(blockLine, in: line)
            }
            return OrganismRegex.firstGroup(single, in: line)
        }
    }

    static func go(lines: [String], index: OrganismImportIndex) -> [OrganismImportHit] {
        guard !index.goModules.isEmpty, var scanner = GoImportScanner() else { return [] }
        var hits: [OrganismImportHit] = []
        for (idx, line) in lines.enumerated() {
            guard let importPath = scanner.importPath(in: line),
                  let target = goTarget(importPath, index: index) else { continue }
            hits.append(OrganismImportHit(targetPath: target, line: idx + 1))
        }
        return hits
    }

    /// The file standing for a package of the first Go module that owns the import path.
    private static func goTarget(_ importPath: String, index: OrganismImportIndex) -> String? {
        guard let owner = index.goModules.first(where: { importPath == $0.module || importPath.hasPrefix($0.module + "/") })
        else { return nil }
        let rel = String(importPath.dropFirst(owner.module.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let targetDir = OrganismModelBuilder.normalizeRelativePath(owner.dir.isEmpty ? rel : (rel.isEmpty ? owner.dir : "\(owner.dir)/\(rel)"))
        return primaryFileInDirectory(targetDir, preferredExtension: "go", filesByDir: index.filesByDir)
    }

    private static func primaryFileInDirectory(_ dir: String, preferredExtension: String, filesByDir: [String: [String]]) -> String? {
        guard let candidates = filesByDir[dir], !candidates.isEmpty else { return nil }
        let matchingExt = candidates.filter { ($0 as NSString).pathExtension.lowercased() == preferredExtension }
        let pool = matchingExt.isEmpty ? candidates : matchingExt
        let nonTests = pool.filter { !$0.hasSuffix("_test.\(preferredExtension)") }
        return (nonTests.isEmpty ? pool : nonTests).sorted().first
    }

    // MARK: - Rust

    static func rust(lines: [String], path: String, index: OrganismImportIndex) -> [OrganismImportHit] {
        guard let modRegex = OrganismRegex.compile(#"^\s*(?:pub(?:\([^)]*\))?\s+)?mod\s+(\w+)\s*;"#),
              let useRegex = OrganismRegex.compile(#"^\s*(?:pub(?:\([^)]*\))?\s+)?use\s+([\w:]+)"#) else { return [] }
        var hits: [OrganismImportHit] = []
        for (idx, line) in lines.enumerated() {
            let targets = [
                OrganismRegex.firstGroup(modRegex, in: line).flatMap { rustModTarget($0, path: path, index: index) },
                OrganismRegex.firstGroup(useRegex, in: line).flatMap { rustUseTarget($0, path: path, index: index) },
            ]
            hits.append(contentsOf: targets.compactMap { $0 }.map { OrganismImportHit(targetPath: $0, line: idx + 1) })
        }
        return hits
    }

    private static func rustModTarget(_ modName: String, path: String, index: OrganismImportIndex) -> String? {
        let dir = (path as NSString).deletingLastPathComponent
        let base = dir.isEmpty ? modName : "\(dir)/\(modName)"
        return index.firstExisting(["\(base).rs", "\(base)/mod.rs"])
    }

    /// Resolves a `crate::`, `super::` or `self::` path to the longest prefix of it that is a module file.
    private static func rustUseTarget(_ usePath: String, path: String, index: OrganismImportIndex) -> String? {
        let parts = usePath.split(separator: ":").filter { !$0.isEmpty }.map(String.init)
        guard let head = parts.first, head == "crate" || head == "super" || head == "self" else { return nil }
        let dir = (path as NSString).deletingLastPathComponent
        let base = head == "crate" ? rustCrateRoot(for: path) : (head == "super" ? (dir as NSString).deletingLastPathComponent : dir)
        var segments = Array(parts.dropFirst())
        while !segments.isEmpty {
            let rel = base.isEmpty ? segments.joined(separator: "/") : "\(base)/\(segments.joined(separator: "/"))"
            if let hit = index.firstExisting(["\(rel).rs", "\(rel)/mod.rs"]) { return hit }
            segments.removeLast()
        }
        return nil
    }

    private static func rustCrateRoot(for path: String) -> String {
        var dir = (path as NSString).deletingLastPathComponent
        while !dir.isEmpty {
            if (dir as NSString).lastPathComponent == "src" { return dir }
            dir = (dir as NSString).deletingLastPathComponent
        }
        return "src"
    }

    // MARK: - C Family, Ruby & Swift

    static func cIncludes(lines: [String], dir: String, index: OrganismImportIndex) -> [OrganismImportHit] {
        guard let incRegex = OrganismRegex.compile(#"^\s*#\s*(?:include|import)\s*"([^"]+)""#) else { return [] }
        var hits: [OrganismImportHit] = []
        for (idx, line) in lines.enumerated() {
            guard let spec = OrganismRegex.firstGroup(incRegex, in: line) else { continue }
            if let hit = index.firstExisting([dir.isEmpty ? spec : "\(dir)/\(spec)", spec]) {
                hits.append(OrganismImportHit(targetPath: hit, line: idx + 1))
            } else if let candidates = index.byBasename[(spec as NSString).lastPathComponent], candidates.count == 1 {
                hits.append(OrganismImportHit(targetPath: candidates[0], line: idx + 1))
            }
        }
        return hits
    }

    static func ruby(lines: [String], dir: String, index: OrganismImportIndex) -> [OrganismImportHit] {
        guard let reqRegex = OrganismRegex.compile(#"^\s*require(_relative)?\s+['"]([^'"]+)['"]"#) else { return [] }
        var hits: [OrganismImportHit] = []
        for (idx, line) in lines.enumerated() {
            guard let match = reqRegex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let specRange = Range(match.range(at: 2), in: line) else { continue }
            let spec = String(line[specRange])
            let isRelative = match.range(at: 1).location != NSNotFound
            let base = OrganismModelBuilder.normalizeRelativePath((isRelative && !dir.isEmpty) ? "\(dir)/\(spec)" : spec)
            if let hit = index.firstExisting(["\(base).rb", base, "lib/\(base).rb"]) {
                hits.append(OrganismImportHit(targetPath: hit, line: idx + 1))
            }
        }
        return hits
    }

    static func swift(lines: [String], sourceDir: String, index: OrganismImportIndex) -> [OrganismImportHit] {
        guard let importRegex = OrganismRegex.compile(#"^\s*(?:@\w+\s+)*import\s+(?:class\s+|struct\s+|enum\s+|func\s+|protocol\s+)?([A-Za-z_]\w*)"#) else { return [] }
        var hits: [OrganismImportHit] = []
        for (idx, line) in lines.enumerated() {
            guard let modName = OrganismRegex.firstGroup(importRegex, in: line), let candidates = index.swiftModuleDirs[modName] else { continue }
            if let target = candidates.filter({ ($0 as NSString).deletingLastPathComponent != sourceDir }).sorted().first {
                hits.append(OrganismImportHit(targetPath: target, line: idx + 1))
            }
        }
        return hits
    }
}
