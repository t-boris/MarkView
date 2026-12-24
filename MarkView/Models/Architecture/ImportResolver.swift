import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Import resolution

/// Resolves import statements to project files, folders or external packages.
struct ImportResolver {
    enum Target { case file(String), directory(String), package(String) }

    let fileSet: Set<String>
    let byBasename: [String: [String]]
    let goModules: [(module: String, dir: String)]

    init(files: [String], goModules: [(module: String, dir: String)]) {
        let fileSet = Set(files)
        var byBasename: [String: [String]] = [:]
        for path in fileSet { byBasename[(path as NSString).lastPathComponent, default: []].append(path) }
        self.fileSet = fileSet
        self.byBasename = byBasename
        self.goModules = goModules
    }

    private static let jsImport = ArchitectureScanner.pattern(
        #"(?:import|export)\s[^'"`;]*?from\s*['"]([^'"]+)['"]|import\s*['"]([^'"]+)['"]|(?:require|import)\(\s*['"]([^'"]+)['"]\s*\)"#)
    private static let pyFrom = ArchitectureScanner.pattern(#"(?m)^\s*from\s+(\.*[\w.]*)\s+import\s"#)
    private static let pyImport = ArchitectureScanner.pattern(#"(?m)^\s*import\s+([\w.]+(?:\s*,\s*[\w.]+)*)"#)
    private static let goImport = ArchitectureScanner.pattern(#"(?m)^\s*(?:import\s+)?(?:[\w.]+\s+)?"([^"]+)"\s*$"#)
    private static let rustUse = ArchitectureScanner.pattern(#"(?m)^\s*(?:pub\s+)?use\s+([\w:]+)"#)
    private static let rustMod = ArchitectureScanner.pattern(#"(?m)^\s*(?:pub\s+)?mod\s+(\w+)\s*;"#)
    private static let cInclude = ArchitectureScanner.pattern(#"(?m)^\s*#\s*(?:include|import)\s*"([^"]+)""#)
    private static let rubyRequire = ArchitectureScanner.pattern(#"(?m)^\s*require(_relative)?\s+['"]([^'"]+)['"]"#)
    private static let swiftImport = ArchitectureScanner.pattern(#"(?m)^\s*(?:@\w+\s+)*import\s+(?:class\s+|struct\s+|enum\s+|func\s+)?(\w+)"#)

    func resolve(path: String, language: String, text: String) -> [Target] {
        let dir = (path as NSString).deletingLastPathComponent
        switch language {
        case "javascript", "typescript", "html":
            return scriptImports(in: text, from: dir)
        case "python":
            return pythonImports(in: text, from: dir)
        case "go":
            return ArchitectureScanner.matches(Self.goImport, in: text).compactMap(goTarget)
        case "rust":
            return rustImports(path: path, text: text)
        case "c", "cpp", "objectivec", "objectivecpp":
            return ArchitectureScanner.matches(Self.cInclude, in: text).compactMap { includeTarget($0, from: dir) }
        case "ruby":
            return rubyImports(in: text, from: dir)
        case "swift":
            return ArchitectureScanner.matches(Self.swiftImport, in: text).map { .package($0) }
        default:
            return []
        }
    }

    /// The other project files the imports in `text` lead to. A package import (Go, Python,
    /// Swift modules) names a folder: it counts as a link to that folder's first file, so it
    /// can be drawn between files.
    func linkedFiles(path: String, language: String, text: String) -> Set<String> {
        Set(resolve(path: path, language: language, text: text).compactMap { target -> String? in
            switch target {
            case .file(let file): return file != path ? file : nil
            case .directory(let dir):
                let first = fileSet.filter { ($0 as NSString).deletingLastPathComponent == dir }.min()
                return first != path ? first : nil
            case .package: return nil
            }
        })
    }

    /// Any one project file directly inside `dir`.
    func file(in dir: String) -> String? {
        fileSet.first { ($0 as NSString).deletingLastPathComponent == dir }
    }

    // MARK: JavaScript

    private func scriptImports(in text: String, from dir: String) -> [Target] {
        ArchitectureScanner.matches(Self.jsImport, in: text, group: 0).compactMap { statement in
            Self.firstQuoted(statement).flatMap { scriptTarget($0, from: dir) }
        }
    }

    private func scriptTarget(_ spec: String, from dir: String) -> Target? {
        if spec.hasPrefix(".") || spec.hasPrefix("/") {
            return resolveJS(ArchitectureScanner.normalize(spec.hasPrefix("/") ? spec : dir + "/" + spec)).map(Target.file)
        }
        if spec.hasPrefix("@/") || spec.hasPrefix("~/") { return aliasTarget(spec) }
        let parts = spec.split(separator: "/")
        let name = spec.hasPrefix("@") && parts.count > 1 ? parts[0] + "/" + parts[1] : parts.first.map(String.init) ?? spec
        return .package(String(name))
    }

    /// `@/x` and `~/x` aliases point into the usual source folders.
    private func aliasTarget(_ spec: String) -> Target? {
        for base in ["src", "app", ""] {
            if let hit = resolveJS(ArchitectureScanner.normalize(base + "/" + spec.dropFirst(2))) { return .file(hit) }
        }
        return nil
    }

    // MARK: Python, Go

    private func pythonImports(in text: String, from dir: String) -> [Target] {
        var modules = ArchitectureScanner.matches(Self.pyFrom, in: text)
        for group in ArchitectureScanner.matches(Self.pyImport, in: text) {
            modules += group.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        }
        return modules.compactMap { resolvePython($0, from: dir) }
    }

    private func goTarget(_ spec: String) -> Target? {
        for (module, moduleDir) in goModules where spec == module || spec.hasPrefix(module + "/") {
            let rel = String(spec.dropFirst(module.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return .directory(ArchitectureScanner.normalize(moduleDir + "/" + rel))
        }
        return spec.contains(".") ? .package(spec.split(separator: "/").prefix(3).joined(separator: "/")) : nil
    }

    // MARK: Rust

    private func rustImports(path: String, text: String) -> [Target] {
        let dir = (path as NSString).deletingLastPathComponent
        let modules: [Target] = ArchitectureScanner.matches(Self.rustMod, in: text).compactMap { name in
            firstExisting([dir + "/" + name + ".rs", dir + "/" + name + "/mod.rs"]).map(Target.file)
        }
        let uses = ArchitectureScanner.matches(Self.rustUse, in: text).compactMap { rustUseTarget($0, path: path) }
        return modules + uses
    }

    private func rustUseTarget(_ use: String, path: String) -> Target? {
        let parts = use.split(separator: ":").filter { !$0.isEmpty }.map(String.init)
        guard let head = parts.first else { return nil }
        guard head == "crate" || head == "super" || head == "self" else { return .package(head) }
        let base = head == "crate" ? crateRoot(for: path) : (path as NSString).deletingLastPathComponent
        // The trailing segments may name items inside a module: drop them until a file matches.
        var segments = Array(parts.dropFirst())
        while !segments.isEmpty {
            let rel = base + "/" + segments.joined(separator: "/")
            if let hit = firstExisting([rel + ".rs", rel + "/mod.rs"]) { return .file(hit) }
            segments.removeLast()
        }
        return nil
    }

    // MARK: C family, Ruby

    private func includeTarget(_ spec: String, from dir: String) -> Target? {
        if let hit = firstExisting([ArchitectureScanner.normalize(dir + "/" + spec), spec]) { return .file(hit) }
        if let candidates = byBasename[(spec as NSString).lastPathComponent], candidates.count == 1 { return .file(candidates[0]) }
        return nil
    }

    private func rubyImports(in text: String, from dir: String) -> [Target] {
        let range = NSRange(text.startIndex..., in: text)
        return Self.rubyRequire.matches(in: text, range: range).compactMap { match in
            guard let specRange = Range(match.range(at: 2), in: text) else { return nil }
            let relative = match.range(at: 1).location != NSNotFound
            return rubyTarget(String(text[specRange]), relativeTo: relative ? dir : nil)
        }
    }

    /// `relativeTo` is the requiring file's folder for `require_relative`, nil for `require`.
    private func rubyTarget(_ spec: String, relativeTo dir: String?) -> Target? {
        let candidate = ArchitectureScanner.normalize((dir.map { $0 + "/" } ?? "") + spec)
        if let hit = firstExisting([candidate + ".rb", candidate, "lib/" + candidate + ".rb"]) { return .file(hit) }
        return dir != nil ? nil : .package(spec.split(separator: "/").first.map(String.init) ?? spec)
    }

    // MARK: Lookup

    private static func firstQuoted(_ statement: String) -> String? {
        guard let open = statement.firstIndex(where: { $0 == "'" || $0 == "\"" }) else { return nil }
        let rest = statement[statement.index(after: open)...]
        guard let close = rest.firstIndex(of: statement[open]) else { return nil }
        return String(rest[..<close])
    }

    private func firstExisting(_ candidates: [String]) -> String? {
        candidates.first { fileSet.contains(ArchitectureScanner.normalize($0)) }.map(ArchitectureScanner.normalize)
    }

    private func resolveJS(_ base: String) -> String? {
        if fileSet.contains(base) { return base }
        let extensions = ["ts", "tsx", "js", "jsx", "mjs", "cjs", "vue", "svelte"]
        for ext in extensions where fileSet.contains(base + "." + ext) { return base + "." + ext }
        for ext in extensions where fileSet.contains(base + "/index." + ext) { return base + "/index." + ext }
        // `./foo.js` written in a TS project that compiles to JS.
        if base.hasSuffix(".js") {
            let stem = String(base.dropLast(3))
            for ext in ["ts", "tsx"] where fileSet.contains(stem + "." + ext) { return stem + "." + ext }
        }
        return nil
    }

    private func resolvePython(_ module: String, from dir: String) -> Target? {
        guard !module.isEmpty else { return nil }
        if module.hasPrefix(".") {
            var base = dir
            let dots = module.prefix(while: { $0 == "." }).count
            for _ in 1..<max(dots, 1) { base = (base as NSString).deletingLastPathComponent }
            let rest = module.dropFirst(dots).replacingOccurrences(of: ".", with: "/")
            let candidate = rest.isEmpty ? base : base + "/" + rest
            return firstExisting([candidate + ".py", candidate + "/__init__.py"]).map(Target.file)
        }
        let rel = module.replacingOccurrences(of: ".", with: "/")
        // Search every folder that could be a source root (the file's ancestors,
        // the project root and common `src` layouts).
        var roots = [""]
        var ancestor = dir
        while !ancestor.isEmpty { roots.append(ancestor); ancestor = (ancestor as NSString).deletingLastPathComponent }
        roots += ["src", "lib", "app"]
        for base in roots {
            let candidate = base.isEmpty ? rel : base + "/" + rel
            if let hit = firstExisting([candidate + ".py", candidate + "/__init__.py"]) { return .file(hit) }
        }
        return .package(module.split(separator: ".").first.map { String($0).lowercased() } ?? module)
    }

    private func crateRoot(for path: String) -> String {
        var dir = (path as NSString).deletingLastPathComponent
        while !dir.isEmpty {
            if (dir as NSString).lastPathComponent == "src" { return dir }
            dir = (dir as NSString).deletingLastPathComponent
        }
        return "src"
    }
}
