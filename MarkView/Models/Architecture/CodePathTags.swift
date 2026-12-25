import Foundation

/// Shared path facts for source scanning, Code and Logical views. They are
/// available before any assistant has named components.
enum CodePathTags {
    private static let tagFolders: [String: Set<String>] = [
        "tests": ["test", "tests", "__tests__", "spec", "specs", "testing", "e2e", "uitests", "unittests", "fixtures", "__mocks__", "mocks"],
        "docs": ["docs", "doc", "documentation"],
        "config": ["config", "configs", ".github", ".vscode", ".idea", "settings"],
        "build": ["build", "dist", "out", ".build", "target", "deploy", "docker", "ci"],
        "generated": ["generated", "__generated__", "gen", "vendor", "third_party", "thirdparty"],
        "scripts": ["scripts", "script", "tools", "tooling", "bin"],
        "examples": ["examples", "example", "samples", "sample", "demo", "demos"],
    ]

    /// Kind tags of a folder or file from its path alone — deterministic, so hiding works
    /// the same with or without an AI analysis. A test file next to code counts as a test.
    static func tags(_ path: String, isFile: Bool, language: String?) -> [String] {
        let parts = path.lowercased().split(separator: "/").map(String.init)
        let folders = Set(isFile ? Array(parts.dropLast()) : parts)
        var tags: [String] = []
        for (tag, names) in tagFolders.sorted(by: { $0.key < $1.key }) where !folders.isDisjoint(with: names) { tags.append(tag) }
        guard isFile else { return tags }
        for tag in fileTags(path, name: parts.last ?? "", language: language) where !tags.contains(tag) { tags.append(tag) }
        return tags
    }

    /// The tags a file's own name and language give it; `name` is lowercased.
    private static func fileTags(_ path: String, name: String, language: String?) -> [String] {
        let facts: [(tag: String, holds: Bool)] = [
            ("tests", isTestPath(path)),
            ("docs", language == "markdown"),
            ("generated", isGeneratedName(name)),
            ("config", isConfigName(name)),
            ("build", isBuildName(name)),
        ]
        return facts.filter(\.holds).map(\.tag)
    }

    private static func isGeneratedName(_ name: String) -> Bool {
        name.contains(".generated.") || name.hasSuffix(".g.dart") || name.hasSuffix(".pb.go") || name.hasSuffix(".min.js")
    }

    private static func isConfigName(_ name: String) -> Bool {
        name.hasPrefix(".") || name.contains(".config.") || name.hasSuffix("config.json") || name.hasSuffix("rc")
            || ["package.json", "tsconfig.json", "project.yml", "podfile", "gemfile", "cargo.toml", "go.mod", "pyproject.toml"].contains(name)
    }

    private static func isBuildName(_ name: String) -> Bool {
        ["dockerfile", "makefile", "procfile", "jenkinsfile"].contains(name) || name.hasSuffix(".gradle")
    }

    static func isTestPath(_ path: String) -> Bool {
        let lower = path.lowercased()
        let parts = lower.split(separator: "/").dropLast()
        // A test target's own folder: "AppTests", "AppUITests". Its helpers and fixtures are tests as well.
        if path.split(separator: "/").dropLast().contains(where: { $0.hasSuffix("Tests") }) { return true }
        if parts.contains(where: { ["test", "tests", "__tests__", "spec", "specs", "testing", "e2e", "uitests", "unittests"].contains(String($0)) }) {
            return true
        }
        let name = (path as NSString).lastPathComponent
        let stem = (name as NSString).deletingPathExtension
        let lowerName = name.lowercased()
        return lowerName.hasPrefix("test_") || stem.lowercased().hasSuffix("_test") || lowerName.contains(".test.")
            || lowerName.contains(".spec.") || stem.hasSuffix("Tests") || stem.hasSuffix("Test") || stem.hasSuffix("Spec")
    }

}
