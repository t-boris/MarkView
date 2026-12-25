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
    }

    private var packages: [String: [Package]] = [:]

    init(manifests: [(folder: String, text: String)]) {
        for (folder, text) in manifests {
            guard let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
                  let name = object["name"] as? String, !name.isEmpty else { continue }
            let entries = ["source", "types", "module", "main"].compactMap { object[$0] as? String }
            packages[name, default: []].append(Package(folder: folder, exports: Self.exports(object["exports"]), entries: entries))
        }
    }

    /// Named script package boundaries with entry points explicitly declared in their manifests.
    func entryPoints(in files: Set<String>) -> [(name: String, manifest: String, entries: Set<String>)] {
        packages.flatMap { name, declared in
            declared.compactMap { package in
                let sources = package.entries + package.exports.values.flatMap { $0 }
                let entries = Set(sources.filter { !$0.contains("*") }.flatMap { source in
                    Self.sources(of: source).compactMap { candidate in
                        let base = OrganismModelBuilder.normalizeRelativePath(package.folder + "/" + candidate)
                        return [base, base + ".ts", base + ".tsx", base + ".js", base + "/index.ts", base + "/index.js"]
                            .first(where: files.contains)
                    }
                })
                guard !entries.isEmpty else { return nil }
                let manifest = package.folder.isEmpty ? "package.json" : package.folder + "/package.json"
                return (name, manifest, entries)
            }
        }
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
