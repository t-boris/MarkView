import Foundation

/// The files of a project that declare something that is built or run. A system map must place or exclude each of them,
/// so a program cannot drop out of it unnoticed.
public enum SystemDeclarations {
    private static let outside: Set<String> = ["node_modules", "vendor", "testdata", "fixtures", "test", "tests", "testfiles",
                                               "samples", "examples", "dist", "build"]

    /// `paths` are the project's files, relative to its root; `text` reads one of them.
    public static func read(paths: some Sequence<String>, text: (String) -> String?) -> [String] {
        paths.sorted().filter { path in
            guard !path.split(separator: "/").dropLast().contains(where: { outside.contains($0.lowercased()) }) else { return false }
            return declares(path, text: text)
        }
    }

    private static func declares(_ path: String, text: (String) -> String?) -> Bool {
        let name = (path as NSString).lastPathComponent
        let lower = name.lowercased()
        if name == "Dockerfile" || name.hasPrefix("Dockerfile.") { return true }
        if lower.hasPrefix("docker-compose"), lower.hasSuffix(".yml") || lower.hasSuffix(".yaml") { return true }
        if lower == "compose.yml" || lower == "compose.yaml" || lower == "vercel.json" { return true }
        if lower.hasPrefix("wrangler.") || lower.hasPrefix("electron-builder") { return true }
        switch name {
        case "package.json":
            guard let data = text(path)?.data(using: .utf8),
                  let manifest = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
            let scripts = manifest["scripts"] as? [String: Any] ?? [:]
            return ["start", "dev", "deploy"].contains { scripts[$0] != nil } || manifest["bin"] != nil || manifest["main"] != nil
        case "Package.swift":
            return text(path).map { $0.contains(".executableTarget") || $0.contains(".executable(") } ?? false
        case "project.pbxproj":
            return text(path)?.contains("com.apple.product-type.application") ?? false
        case "Cargo.toml":
            return text(path)?.contains("[[bin]]") ?? false
        default:
            guard name.hasSuffix(".go"), !name.hasSuffix("_test.go"), let source = text(path) else { return false }
            let lines = source.split(separator: "\n")
            return lines.contains { $0.hasPrefix("package main") } && lines.contains { $0.hasPrefix("func main(") }
        }
    }
}
