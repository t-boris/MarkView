import Foundation

/// The path aliases TypeScript and JavaScript configurations declare (`"@/*": ["./*"]`), each for the folder it is in.
struct ScriptAliases: Sendable {
    /// One declared alias: what an import starts and ends with, and the paths that stand for it.
    private struct Alias: Sendable {
        let prefix: String
        let suffix: String
        let hasWildcard: Bool
        let targets: [String]

        init(pattern: String, targets: [String]) {
            let parts = pattern.components(separatedBy: "*")
            prefix = parts[0]
            suffix = parts.count > 1 ? parts[1] : ""
            hasWildcard = parts.count > 1
            self.targets = targets
        }

        /// The paths an import stands for, or nil when it is not this alias.
        func paths(for spec: String) -> [String]? {
            guard hasWildcard else { return spec == prefix ? targets : nil }
            guard spec.count >= prefix.count + suffix.count, spec.hasPrefix(prefix), spec.hasSuffix(suffix) else { return nil }
            let rest = String(spec.dropFirst(prefix.count).dropLast(suffix.count))
            return targets.map { $0.replacingOccurrences(of: "*", with: rest) }
        }
    }

    /// What one configuration declares, its own or taken over from the one it extends.
    private struct Scope: Sendable {
        var aliases: [Alias]?
        var baseFolder: String?
    }

    private var scopes: [String: [Scope]] = [:]

    static func isConfiguration(_ name: String) -> Bool {
        (name.hasPrefix("tsconfig") || name.hasPrefix("jsconfig")) && name.hasSuffix(".json")
    }

    init(configurations: [String: String]) {
        let parsed = configurations.filter { Self.isConfiguration(($0.key as NSString).lastPathComponent) }.compactMapValues(Self.object)
        for path in parsed.keys.sorted() {
            let scope = Self.scope(of: path, in: parsed, depth: 0)
            guard scope.aliases != nil || scope.baseFolder != nil else { continue }
            scopes[(path as NSString).deletingLastPathComponent, default: []].append(scope)
        }
    }

    private static func object(_ text: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8), options: .json5Allowed)) as? [String: Any]
    }

    private static func scope(of path: String, in parsed: [String: [String: Any]], depth: Int) -> Scope {
        guard depth < 8, let object = parsed[path] else { return Scope() }
        let folder = (path as NSString).deletingLastPathComponent
        var scope = Scope()
        let parents = (object["extends"] as? [String]) ?? (object["extends"] as? String).map { [$0] } ?? []
        for parent in parents where parent.hasPrefix(".") {
            let base = OrganismModelBuilder.normalizeRelativePath(folder + "/" + parent)
            let inherited = Self.scope(of: parsed[base] == nil ? base + ".json" : base, in: parsed, depth: depth + 1)
            scope.aliases = inherited.aliases ?? scope.aliases
            scope.baseFolder = inherited.baseFolder ?? scope.baseFolder
        }
        guard let options = object["compilerOptions"] as? [String: Any] else { return scope }
        if let base = options["baseUrl"] as? String { scope.baseFolder = OrganismModelBuilder.normalizeRelativePath(folder + "/" + base) }
        if let paths = options["paths"] as? [String: [String]] {
            let base = scope.baseFolder ?? folder
            // The most specific alias first, as the compiler takes it.
            scope.aliases = paths.sorted { ($1.key.count, $0.key) < ($0.key.count, $1.key) }.map { pattern, targets in
                Alias(pattern: pattern, targets: targets.map { OrganismModelBuilder.normalizeRelativePath(base + "/" + $0) })
            }
        }
        return scope
    }

    /// The paths an import of a file in `folder` may stand for: by the nearest configuration that declares aliases or a base folder.
    func candidates(for spec: String, in folder: String) -> [String] {
        var folder = folder
        while true {
            if let scopes = scopes[folder] {
                return scopes.flatMap { scope in
                    ((scope.aliases ?? []).lazy.compactMap { $0.paths(for: spec) }.first ?? [])
                        + (scope.baseFolder.map { [OrganismModelBuilder.normalizeRelativePath($0 + "/" + spec)] } ?? [])
                }
            }
            if folder.isEmpty { return [] }
            folder = (folder as NSString).deletingLastPathComponent
        }
    }
}

/// The packages of a JavaScript or TypeScript workspace: a package of the project that another one imports by its name.
struct ScriptPackages: Sendable {
    private struct Package: Sendable {
        let folder: String
        /// Export path (`.`, `./posthog`) -> the files it names.
        let exports: [String: [String]]
        let entries: [String]
        let buildEntries: [String: Set<OrganismSourceLocation>]
    }

    private var packages: [String: [Package]] = [:]

    private static let buildOption = OrganismRegex.compile(
        #"(?m)(?:^|&&|;)[ \t]*(?:NODE_ENV=[\w-]+[ \t]+)?rspack[ \t]+(?:build|serve)[ \t]+(?:-c[ \t]+|--config[= \t]+)([./\w-]+)(?=[\s;&]|$)"#
    )
    private static let configObject = OrganismRegex.compile(
        #"^\s*(?:export default|(?:const|let) config(?:\s*:\s*Configuration)?\s*=)\s*\{"#
    )
    private static let literalEntry = OrganismRegex.compile(#"^\s*entry\s*:\s*['"]([./\w@-]+)['"]\s*,?\s*$"#)

    static func isBuildConfiguration(_ name: String) -> Bool {
        let configuration = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        return configuration.hasPrefix("rspack.") && configuration.hasSuffix(".config") && ["ts", "js", "mjs", "cjs"].contains(ext)
    }

    init(manifests: [(folder: String, text: String)], configurations: [String: String]) {
        for (folder, text) in manifests {
            guard let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
                  let name = object["name"] as? String, !name.isEmpty else { continue }
            let entries = ["source", "types", "module", "main"].compactMap { object[$0] as? String }
            let scripts = (object["scripts"] as? [String: String]) ?? [:]
            let buildEntries = Self.buildEntries(scripts: scripts.values, folder: folder, configurations: configurations)
            packages[name, default: []].append(Package(folder: folder, exports: Self.exports(object["exports"]),
                                                       entries: entries, buildEntries: buildEntries))
        }
    }

    /// Named packages with source entries declared in their manifests or invoked build configurations.
    func entryPoints(in files: Set<String>) -> [(name: String, manifest: String, entries: Set<String>, evidence: Set<OrganismSourceLocation>)] {
        packages.flatMap { name, declared in
            declared.compactMap { package in
                let sources = package.entries + package.exports.values.flatMap { $0 }
                var entries = Set(sources.filter { !$0.contains("*") }.flatMap { source in
                    let candidates = package.buildEntries.isEmpty ? Self.sources(of: source) : [source]
                    return candidates.compactMap { candidate in
                        let base = OrganismModelBuilder.normalizeRelativePath(package.folder + "/" + candidate)
                        return [base, base + ".ts", base + ".tsx", base + ".js", base + "/index.ts", base + "/index.js"]
                            .first(where: files.contains)
                    }
                })
                let built = package.buildEntries.filter { files.contains($0.key) }
                entries.formUnion(built.keys)
                guard !entries.isEmpty else { return nil }
                let manifest = package.folder.isEmpty ? "package.json" : package.folder + "/package.json"
                var evidence: Set<OrganismSourceLocation> = [.init(filePath: manifest, line: 1)]
                built.values.forEach { evidence.formUnion($0) }
                return (name, manifest, entries, evidence)
            }
        }
    }

    /// Only configurations explicitly invoked by a package script supply roots.
    private static func buildEntries(
        scripts: some Sequence<String>, folder: String, configurations: [String: String]
    ) -> [String: Set<OrganismSourceLocation>] {
        guard let buildOption else { return [:] }
        let referenced = Set(scripts.flatMap { script in
            buildOption.matches(in: script, range: NSRange(script.startIndex..., in: script)).compactMap { match in
                Range(match.range(at: 1), in: script).map { String(script[$0]) }
            }
        })
        var entries: [String: Set<OrganismSourceLocation>] = [:]
        for reference in referenced where !reference.hasPrefix("/") {
            let path = OrganismModelBuilder.normalizeRelativePath(folder + "/" + reference)
            guard let text = configurations[path], let (entry, line) = literalBuildEntry(text), entry.hasPrefix("./") else { continue }
            let source = OrganismModelBuilder.normalizeRelativePath(folder + "/" + entry)
            entries[source, default: []].insert(.init(filePath: path, line: line))
        }
        return entries
    }

    private static func literalBuildEntry(_ text: String) -> (String, Int)? {
        guard let configObject, let literalEntry else { return nil }
        let code = StaticDependencyTracer.stripCommentsOnly(text, language: .typescript)
        let syntax = StaticDependencyTracer.stripCommentsAndStrings(text, language: .typescript)
        let exportsConfig = syntax.contains { line in
            let statement = line.trimmingCharacters(in: .whitespacesAndNewlines)
            return statement == "export default config;" || statement == "export default config"
        }
        guard let start = syntax.firstIndex(where: { line in
            (exportsConfig || line.trimmingCharacters(in: .whitespaces).hasPrefix("export default"))
                && configObject.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
        }) else { return nil }
        var depth = 1
        var entry: (String, Int)?
        for index in (start + 1)..<syntax.count {
            let line = syntax[index]
            if depth == 1 {
                let property = line.trimmingCharacters(in: .whitespaces)
                if property.hasPrefix("...") { return nil }
                if property.hasPrefix("entry") && property.dropFirst(5).trimmingCharacters(in: .whitespaces).hasPrefix(":") {
                    guard entry == nil, let source = OrganismRegex.firstGroup(literalEntry, in: code[index]) else { return nil }
                    entry = (source, index + 1)
                }
            }
            for character in line {
                if "{[(".contains(character) { depth += 1 }
                if "}])".contains(character) { depth -= 1 }
            }
            if depth <= 0 { return entry }
        }
        return nil
    }

    private static func exports(_ value: Any?) -> [String: [String]] {
        guard let object = value as? [String: Any] else { return value.map { [".": paths(in: $0)] } ?? [:] }
        guard object.keys.contains(where: { $0.hasPrefix(".") }) else { return [".": paths(in: object)] }
        return object.mapValues(paths(in:))
    }

    /// Every path of an export, whatever condition (`types`, `import`, `default`) it is for.
    private static func paths(in value: Any) -> [String] {
        if let path = value as? String { return [path] }
        if let list = value as? [Any] { return list.flatMap(paths(in:)) }
        guard let object = value as? [String: Any] else { return [] }
        return object.sorted { $0.key < $1.key }.flatMap { paths(in: $0.value) }
    }

    /// The source files `spec` may stand for when it names a package of the project; empty otherwise.
    func candidates(for spec: String) -> [String] {
        let parts = spec.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        let length = spec.hasPrefix("@") ? 2 : 1
        guard parts.count >= length, let named = packages[parts[..<length].joined(separator: "/")] else { return [] }
        let rest = parts[length...].joined(separator: "/")
        return named.flatMap { package in
            Self.files(of: package, for: rest).flatMap(Self.sources).map {
                OrganismModelBuilder.normalizeRelativePath(package.folder + "/" + $0)
            }
        }
    }

    private static func files(of package: Package, for rest: String) -> [String] {
        if rest.isEmpty { return (package.exports["."] ?? []) + package.entries + ["src/index", "index"] }
        if let exact = package.exports["./" + rest] { return exact }
        let matched = package.exports.filter { $0.key.hasSuffix("*") && ("./" + rest).hasPrefix($0.key.dropLast()) }
            .max { $0.key.count < $1.key.count }
        if let (pattern, paths) = matched {
            let tail = String(("./" + rest).dropFirst(pattern.count - 1))
            return paths.map { $0.replacingOccurrences(of: "*", with: tail) }
        }
        return [rest, "src/" + rest]
    }

    /// The file itself, and the source it is built from: `dist/index.js` and `dist/index.d.ts` come from `src/index`.
    private static func sources(of path: String) -> [String] {
        let path = OrganismModelBuilder.normalizeRelativePath(path)
        var stem = path
        for ending in [".d.ts", ".d.mts", ".d.cts", ".js", ".mjs", ".cjs"] where stem.hasSuffix(ending) {
            stem.removeLast(ending.count)
            break
        }
        guard let first = path.split(separator: "/").first, ["dist", "build", "out", "lib"].contains(String(first)) else { return [path, stem] }
        let inside = String(stem.dropFirst(first.count + 1))
        return [path, stem, "src/" + inside, inside]
    }
}
