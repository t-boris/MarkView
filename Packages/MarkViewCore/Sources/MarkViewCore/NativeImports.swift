import Foundation

/// Go, Rust, C family, Ruby and Swift imports.
enum NativeImports {
    /// The import path of each Go line, following `import ( ... )` blocks.
    private struct GoImportScanner {
        let single: NSRegularExpression
        let blockStart: NSRegularExpression
        let blockLine: NSRegularExpression
        private var inBlock = false

        init?() {
            guard let single = OrganismRegex.compile(#"^\s*import\s+(?:([A-Za-z_.]\w*)\s+)?"([^"]+)""#),
                  let blockStart = OrganismRegex.compile(#"^\s*import\s*\("#),
                  let blockLine = OrganismRegex.compile(#"^\s*(?:([A-Za-z_.]\w*)\s+)?"([^"]+)""#) else { return nil }
            self.single = single
            self.blockStart = blockStart
            self.blockLine = blockLine
        }

        mutating func importPath(in line: String) -> (name: String, binding: String?)? {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let pattern: NSRegularExpression
            if inBlock {
                if trimmed.hasPrefix(")") { inBlock = false; return nil }
                if trimmed.contains(")") { inBlock = false }
                pattern = blockLine
            } else if OrganismRegex.matches(blockStart, in: line) {
                if !trimmed.contains(")") { inBlock = true }
                pattern = blockLine
            } else {
                pattern = single
            }
            guard let name = OrganismRegex.firstGroup(pattern, in: line, group: 2) else { return nil }
            return (name, OrganismRegex.firstGroup(pattern, in: line))
        }
    }

    static func go(lines: [String], index: SourceImportIndex) -> [SourceImport] {
        guard var scanner = GoImportScanner() else { return [] }
        return lines.enumerated().compactMap { idx, line in
            guard let imported = scanner.importPath(in: line), let target = goTarget(imported.name, index: index) else { return nil }
            return SourceImport(line: idx + 1, name: imported.name, target: target, binding: imported.binding)
        }
    }

    /// The folder of a package of the project, by the module that owns the import path; a module's host, owner and name
    /// (`github.com/owner/name`) for anything else.
    private static func goTarget(_ name: String, index: SourceImportIndex) -> SourceImport.Target? {
        guard let owner = index.goModules.first(where: { name == $0.name || name.hasPrefix($0.name + "/") }) else {
            return .package(name.split(separator: "/").prefix(3).joined(separator: "/"))
        }
        let folder = OrganismModelBuilder.normalizeRelativePath(owner.folder + "/" + name.dropFirst(owner.name.count))
        return primaryFileInDirectory(folder, preferredExtension: "go", filesByDir: index.filesByDir).map(SourceImport.Target.folder)
    }

    private static func primaryFileInDirectory(_ dir: String, preferredExtension: String, filesByDir: [String: [String]]) -> String? {
        guard let candidates = filesByDir[dir], !candidates.isEmpty else { return nil }
        let matchingExt = candidates.filter { ($0 as NSString).pathExtension.lowercased() == preferredExtension }
        let pool = matchingExt.isEmpty ? candidates : matchingExt
        let nonTests = pool.filter { !$0.hasSuffix("_test.\(preferredExtension)") }
        return (nonTests.isEmpty ? pool : nonTests).sorted().first
    }

    // MARK: - Rust

    static func rust(lines: [String], path: String, index: SourceImportIndex) -> [SourceImport] {
        guard let modRegex = OrganismRegex.compile(#"^\s*(?:pub(?:\([^)]*\))?\s+)?mod\s+(\w+)\s*;"#),
              let useRegex = OrganismRegex.compile(#"^\s*(?:pub(?:\([^)]*\))?\s+)?use\s+([\w:]+)"#) else { return [] }
        var found: [SourceImport] = []
        for (idx, line) in lines.enumerated() {
            if let name = OrganismRegex.firstGroup(modRegex, in: line), let file = rustModTarget(name, path: path, index: index) {
                found.append(SourceImport(line: idx + 1, name: name, target: .file(file)))
            }
            if let name = OrganismRegex.firstGroup(useRegex, in: line), let target = rustUseTarget(name, path: path, index: index) {
                found.append(SourceImport(line: idx + 1, name: name, target: target))
            }
        }
        return found
    }

    private static func rustModTarget(_ modName: String, path: String, index: SourceImportIndex) -> String? {
        let dir = (path as NSString).deletingLastPathComponent
        let base = dir.isEmpty ? modName : "\(dir)/\(modName)"
        return index.firstExisting(["\(base).rs", "\(base)/mod.rs"])
    }

    /// Resolves a path that starts at this crate, this module or another crate of the project to the longest prefix of it
    /// that is a module file.
    private static func rustUseTarget(_ usePath: String, path: String, index: SourceImportIndex) -> SourceImport.Target? {
        let parts = usePath.split(separator: ":").filter { !$0.isEmpty }.map(String.init)
        guard let head = parts.first else { return nil }
        let dir = (path as NSString).deletingLastPathComponent
        let base: String
        switch head {
        case "crate": base = rustCrateRoot(for: path)
        case "super": base = (dir as NSString).deletingLastPathComponent
        case "self": base = dir
        default:
            guard let crate = index.crates[head] else { return .package(head) }
            base = OrganismModelBuilder.normalizeRelativePath(crate + "/src")
        }
        var segments = Array(parts.dropFirst())
        while !segments.isEmpty {
            let rel = base + "/" + segments.joined(separator: "/")
            if let file = index.firstExisting(["\(rel).rs", "\(rel)/mod.rs"]) { return .file(file) }
            segments.removeLast()
        }
        return index.crates[head] == nil ? nil : index.firstExisting([base + "/lib.rs"]).map(SourceImport.Target.file)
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

    static func cIncludes(lines: [String], path: String, index: SourceImportIndex) -> [SourceImport] {
        guard let incRegex = OrganismRegex.compile(#"^\s*#\s*(?:include|import)\s*(["<])([^">]+)[">]"#) else { return [] }
        let dir = (path as NSString).deletingLastPathComponent
        return lines.enumerated().compactMap { idx, line in
            guard line.contains("#"), let opener = OrganismRegex.firstGroup(incRegex, in: line),
                  let name = OrganismRegex.firstGroup(incRegex, in: line, group: 2) else { return nil }
            let target = opener == "<" ? .package(name) : includedFile(name, dir: dir, index: index).map(SourceImport.Target.file)
            return target.map { SourceImport(line: idx + 1, name: name, target: $0) }
        }
    }

    /// The file beside the including one, one from the project's root, else the only file with that path ending.
    private static func includedFile(_ name: String, dir: String, index: SourceImportIndex) -> String? {
        if let file = index.firstExisting([dir + "/" + name, name]) { return file }
        let ending = "/" + OrganismModelBuilder.normalizeRelativePath(name)
        let matches = (index.byBasename[(name as NSString).lastPathComponent] ?? []).filter { ("/" + $0).hasSuffix(ending) }
        return matches.count == 1 ? matches.first : nil
    }

    static func ruby(lines: [String], path: String, index: SourceImportIndex) -> [SourceImport] {
        guard let reqRegex = OrganismRegex.compile(#"^\s*require(_relative)?\s+['"]([^'"]+)['"]"#) else { return [] }
        let dir = (path as NSString).deletingLastPathComponent
        return lines.enumerated().compactMap { idx, line in
            guard let name = OrganismRegex.firstGroup(reqRegex, in: line, group: 2) else { return nil }
            let isRelative = OrganismRegex.firstGroup(reqRegex, in: line) != nil
            let base = OrganismModelBuilder.normalizeRelativePath(isRelative ? dir + "/" + name : name)
            if let file = index.firstExisting(["\(base).rb", base, "lib/\(base).rb"]) {
                return SourceImport(line: idx + 1, name: name, target: .file(file))
            }
            guard !isRelative, let package = name.split(separator: "/").first else { return nil }
            return SourceImport(line: idx + 1, name: name, target: .package(String(package)))
        }
    }

    static func swift(lines: [String], path: String, index: SourceImportIndex) -> [SourceImport] {
        guard let importRegex = OrganismRegex.compile(
            #"^\s*(?:@\w+(?:\([^)]*\))?\s+|public\s+|internal\s+|private\s+)*import\s+(?:(?:class|struct|enum|func|protocol|typealias|var|let)\s+)?([A-Za-z_]\w*)"#)
        else { return [] }
        let dir = (path as NSString).deletingLastPathComponent
        return lines.enumerated().compactMap { idx, line in
            guard line.contains("import"), let name = OrganismRegex.firstGroup(importRegex, in: line) else { return nil }
            let file = (index.swiftModuleDirs[name] ?? []).filter { ($0 as NSString).deletingLastPathComponent != dir }.min()
            return SourceImport(line: idx + 1, name: name, target: file.map(SourceImport.Target.module) ?? .package(name))
        }
    }
}
