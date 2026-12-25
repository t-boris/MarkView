import Foundation

/// What import statements are resolved against: the project's files, and what its configuration files say about packages
/// and path aliases.
public struct SourceImportIndex: Sendable {
    /// The folder a module or a package of the project lives in.
    struct Home: Sendable {
        let name: String
        let folder: String
        let line: Int
    }

    let fileSet: Set<String>
    private(set) var byBasename: [String: [String]] = [:]
    private(set) var filesByDir: [String: [String]] = [:]
    private(set) var swiftModuleDirs: [String: [String]] = [:]
    /// The project's Go modules, the longest name first: a module inside another one owns its imports.
    let goModules: [Home]
    /// The project's Rust crates by the name code uses.
    let crates: [String: String]
    let aliases: ScriptAliases
    let packages: ScriptPackages

    /// `files` are the paths an import may lead to; `configurations` the texts of the files `isConfiguration` names. Other
    /// texts among them are ignored.
    public init(files: some Sequence<String>, configurations: [String: String]) {
        fileSet = Set(files)
        for path in fileSet.sorted() {
            byBasename[(path as NSString).lastPathComponent, default: []].append(path)
            let dir = (path as NSString).deletingLastPathComponent
            filesByDir[dir, default: []].append(path)
            if path.hasSuffix(".swift"), !path.hasSuffix("/Package.swift"), !dir.isEmpty { swiftModuleDirs[(dir as NSString).lastPathComponent, default: []].append(path) }
        }
        func named(_ name: String) -> [(folder: String, text: String)] {
            configurations.filter { ($0.key as NSString).lastPathComponent == name }.sorted { $0.key < $1.key }
                .map { (($0.key as NSString).deletingLastPathComponent, $0.value) }
        }
        goModules = named("go.mod").compactMap { folder, text in Self.goModuleName(text).map { Home(name: $0.name, folder: folder, line: $0.line) } }
            .sorted { $0.name.count > $1.name.count }
        crates = Dictionary(named("Cargo.toml").compactMap { folder, text in
            Self.crateName(text).map { ($0.replacingOccurrences(of: "-", with: "_"), folder) }
        }, uniquingKeysWith: { first, _ in first })
        aliases = ScriptAliases(configurations: configurations)
        packages = ScriptPackages(manifests: named("package.json"), configurations: configurations)
    }

    /// Whether a file says how imports are resolved: a manifest of a package, or a TypeScript configuration.
    public static func isConfiguration(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        return ["package.json", "go.mod", "Cargo.toml", "Package.swift"].contains(name) || ScriptAliases.isConfiguration(name) || ScriptPackages.isBuildConfiguration(name)
    }

    /// The configuration files in the folders of `files` and the folders above them, read from the project folder.
    public static func configurations(root: URL, files: some Sequence<String>) -> [String: String] {
        let canonicalRoot = ProjectPaths.canonical(root)
        var folders: Set<String> = [""]
        for file in files {
            var folder = (file as NSString).deletingLastPathComponent
            while !folder.isEmpty, folders.insert(folder).inserted { folder = (folder as NSString).deletingLastPathComponent }
        }
        var texts: [String: String] = [:]
        for folder in folders {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: canonicalRoot.appendingPathComponent(folder).path)) ?? []
            for name in names where isConfiguration(name) {
                let path = folder.isEmpty ? name : folder + "/" + name
                if case .success(let text) = AuditSource.text(of: path, canonicalRoot: canonicalRoot) { texts[path] = text }
            }
        }
        return texts
    }

    func firstExisting(_ candidates: [String]) -> String? {
        candidates.lazy.map(OrganismModelBuilder.normalizeRelativePath).first { fileSet.contains($0) }
    }

    private static func goModuleName(_ text: String) -> (name: String, line: Int)? {
        for (index, line) in RevisionFileContent.normalizedLines(text).enumerated() {
            let declaration = line.trimmingCharacters(in: .whitespaces)
            guard declaration.hasPrefix("module ") else { continue }
            let name = declaration.dropFirst("module ".count).trimmingCharacters(in: CharacterSet(charactersIn: " \t\""))
            return name.isEmpty ? nil : (name, index + 1)
        }
        return nil
    }

    private static func crateName(_ text: String) -> String? {
        var inPackage = false
        for line in text.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.hasPrefix("[") { inPackage = line == "[package]"; continue }
            guard inPackage, let equals = line.firstIndex(of: "="), line[..<equals].trimmingCharacters(in: .whitespaces) == "name" else { continue }
            return line[line.index(after: equals)...].trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'"))
        }
        return nil
    }
}
