import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Declared dependencies

extension ArchitectureScanner {
    /// Package names declared in manifests. Imports of anything else that does not
    /// resolve inside the project (standard libraries, system frameworks) are ignored.
    func declaredDependencies(manifests: Set<String>) -> Set<String> {
        var names: Set<String> = []
        for manifest in manifests {
            names.formUnion(Self.dependencyNames(manifest: (manifest as NSString).lastPathComponent, text: read(manifest)))
        }
        // requirements*.txt next to the manifests or at the root.
        for candidate in ["requirements.txt", "requirements-dev.txt"] {
            names.formUnion(Self.requirementNames(read(candidate)))
        }
        return names
    }

    private static func dependencyNames(manifest: String, text: String) -> [String] {
        switch manifest {
        case "package.json": return packageJSONNames(text)
        case "go.mod": return goModNames(text)
        case "Cargo.toml": return cargoNames(text)
        case "Package.swift": return swiftPackageNames(text)
        case "pyproject.toml", "setup.py": return pythonProjectNames(text)
        default: return []
        }
    }

    private static func packageJSONNames(_ text: String) -> [String] {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        return ["dependencies", "devDependencies", "peerDependencies"].flatMap { key in
            (json[key] as? [String: Any]).map { Array($0.keys) } ?? []
        }
    }

    private static func goModNames(_ text: String) -> [String] {
        var names: [String] = []
        for line in text.split(separator: "\n") {
            let parts = line.trimmingCharacters(in: .whitespaces).split(separator: " ")
            if let first = parts.first, first.contains(".") && first.contains("/") { names.append(String(first)) }
            if parts.count >= 2, parts[0] == "require" { names.append(String(parts[1])) }
        }
        return names
    }

    private static func cargoNames(_ text: String) -> [String] {
        var names: [String] = []
        var inDeps = false
        for line in text.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("[") { inDeps = t.contains("dependencies"); continue }
            if inDeps, let eq = t.firstIndex(of: "=") {
                names.append(t[..<eq].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "-", with: "_"))
            }
        }
        return names
    }

    private static func swiftPackageNames(_ text: String) -> [String] {
        let product = pattern(#"\.product\(\s*name:\s*"([^"]+)""#)
        let package = pattern(#"\.package\([^)]*?url:\s*"[^"]*/([^"/]+?)(?:\.git)?""#)
        return matches(product, in: text) + matches(package, in: text)
    }

    private static func pythonProjectNames(_ text: String) -> [String] {
        let dep = pattern(#"["']([A-Za-z0-9_.\-]+)\s*(?:[<>=~!;\[]|["'])"#)
        return matches(dep, in: text).map(pythonName)
    }

    private static func requirementNames(_ text: String) -> [String] {
        text.split(separator: "\n").compactMap { line in
            let name = line.split(whereSeparator: { "<>=~![; ".contains($0) }).first.map(String.init) ?? ""
            guard !name.isEmpty, !name.hasPrefix("#"), !name.hasPrefix("-") else { return nil }
            return pythonName(name)
        }
    }

    private static func pythonName(_ name: String) -> String {
        name.lowercased().replacingOccurrences(of: "-", with: "_")
    }

    func goModulePaths(manifests: Set<String>) -> [(module: String, dir: String)] {
        manifests.filter { ($0 as NSString).lastPathComponent == "go.mod" }.compactMap { manifest in
            let line = read(manifest).split(separator: "\n").first { $0.hasPrefix("module ") }
            guard let module = line?.dropFirst("module ".count).trimmingCharacters(in: .whitespaces) else { return nil }
            return (module, (manifest as NSString).deletingLastPathComponent)
        }
    }
}

// MARK: - Dependency changes in a diff

extension ArchitectureScanner {
    /// Links between project files that a change adds or removes: imports resolved from
    /// its added and removed lines. `lines` maps a changed file to its (added, removed) text.
    static func dependencyChanges(lines: [String: (added: String, removed: String)],
                                  projectFiles: [String]) -> [(source: String, target: String, added: Bool)] {
        let resolver = ImportResolver(files: projectFiles, goModules: [])
        var out: [(String, String, Bool)] = []
        for (path, text) in lines.sorted(by: { $0.key < $1.key }) {
            guard let language = FileType.codeLanguage(for: URL(fileURLWithPath: path)) else { continue }
            let added = resolver.linkedFiles(path: path, language: language, text: text.added)
            let removed = resolver.linkedFiles(path: path, language: language, text: text.removed)
            for target in added.subtracting(removed).sorted() { out.append((path, target, true)) }
            for target in removed.subtracting(added).sorted() { out.append((path, target, false)) }
        }
        return out
    }
}
