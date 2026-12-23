import Foundation

/// The path rules that keep tests, documentation, vendor bundles and build configuration out of the
/// production organism (DEC-013).
enum OrganismNoisePaths {
    enum Category { case test, doc, config }

    private static let testDirectoryNames: Set<String> = [
        "tests", "test", "__tests__", "spec", "specs", "fixtures", "fixture", "testdata", "test_data",
        "__mocks__", "mocks", "stubs", "fakes", "snapshots", "__snapshots__", "testsupport",
        "testhelpers", "testing", "e2e", "integration-tests", "integration_tests", "unit-tests",
        "unit_tests", "uitests", "unittests", "hostedtests", "benchmarks", "bench", "cypress", "playwright",
    ]
    private static let testDirectorySuffixes = ["Tests", "UITests", "UnitTests", "HostedTests"]
    private static let lowercasedTestDirectorySuffixes = ["_tests", "-tests", "_test", "-test"]

    private static let docDirectoryNames: Set<String> = [
        "docs", "doc", "documentation", "handoffs", "examples", "example", "samples", "sample",
        "demo", "demos", "presentations", "presentation", "tasks", "notes", "rfcs", "adr", "adrs",
        "stories", "storybook", ".storybook",
    ]

    private static let toolingDirectoryNames: Set<String> = [
        ".github", ".gitlab", ".circleci", ".buildkite", ".husky", ".vscode", ".idea",
        "vendor", "third_party", "third-party", "node_modules", "pods", "deriveddata", ".build",
        "dist", "coverage", "__pycache__", ".git", ProjectPaths.localFolderName, ProjectPaths.insightFolderName,
    ]
    private static let toolingDirectorySuffixes = [".xcodeproj", ".xcworkspace", ".xcassets", ".lproj", ".bundle"]

    private static let noiseSubpathPrefixes: [String] = [
        "tools/tests/", "tools/lint/", "tools/ci/", "tools/web-vendor/",
        "scripts/ci/", "scripts/lint/", "scripts/tests/",
    ]

    private static let buildOutputSuffixes = [".min.js", ".min.css", ".bundle.js", ".bundled.js", ".chunk.js"]

    private static let testFileInfixes = [".test.", ".spec.", ".stories.", ".mock."]
    private static let lowercasedTestStemSuffixes = ["_test", "_tests", "_spec", "-test", "-tests", "-spec"]
    private static let lowercasedTestStemPrefixes = ["test_", "spec_"]
    private static let testStemSuffixes = ["Test", "Tests", "Spec", "Specs"]
    private static let testStems: Set<String> = ["test", "tests", "conftest"]

    private static let docExtensions: Set<String> = [
        "md", "markdown", "mdown", "mkd", "txt", "rst", "adoc", "asciidoc", "org", "rtf", "pdf", "tex",
    ]
    private static let docFilePrefixes = ["readme", "license", "licence", "changelog", "contributing", "authors", "notice"]
    private static let docFileNames: Set<String> = ["codeowners", "claude.md", "agents.md"]

    private static let configAndAssetExtensions: Set<String> = [
        "pbxproj", "xcconfig", "plist", "entitlements", "xcworkspacedata", "xcscheme",
        "lock", "sum", "resolved", "json", "jsonc", "jsonl", "yaml", "yml", "toml", "xml",
        "ini", "cfg", "conf", "properties", "env", "csv", "tsv",
        "svg", "png", "jpg", "jpeg", "gif", "webp", "ico", "icns", "bmp", "tiff", "tif", "heic",
        "woff", "woff2", "ttf", "otf", "eot", "mp3", "mp4", "wav", "mov", "avi", "webm", "ogg",
        "zip", "tar", "gz", "tgz", "bz2", "xz", "dmg", "pkg", "jar", "war", "whl",
        "pyc", "pyo", "o", "a", "dylib", "so", "dll", "exe", "bin", "diff", "patch", "log", "bak", "tmp", "swp", "map",
    ]

    /// The kind of noise a path is, or nil for production source.
    static func category(for rawPath: String) -> Category? {
        let norm = OrganismModelBuilder.normalizeRelativePath(rawPath)
        guard !norm.isEmpty else { return .config }

        let lowerPath = norm.lowercased()
        if let prefix = noiseSubpathPrefixes.first(where: { lowerPath.hasPrefix($0) }) {
            return prefix.contains("tests") ? .test : .config
        }

        let segments = norm.split(separator: "/").map(String.init)
        guard let fileName = segments.last else { return .config }
        for directory in segments.dropLast() {
            if let category = directoryCategory(directory) { return category }
        }
        return fileCategory(fileName)
    }

    private static func directoryCategory(_ name: String) -> Category? {
        let lower = name.lowercased()
        if isTestDirectory(name, lowercased: lower) { return .test }
        if docDirectoryNames.contains(lower) { return .doc }
        if toolingDirectoryNames.contains(lower) || toolingDirectorySuffixes.contains(where: { lower.hasSuffix($0) }) {
            return .config
        }
        return nil
    }

    private static func isTestDirectory(_ name: String, lowercased lower: String) -> Bool {
        testDirectoryNames.contains(lower)
            || testDirectorySuffixes.contains { name.hasSuffix($0) }
            || lowercasedTestDirectorySuffixes.contains { lower.hasSuffix($0) }
    }

    private static func fileCategory(_ fileName: String) -> Category? {
        let fileLower = fileName.lowercased()
        if buildOutputSuffixes.contains(where: { fileLower.hasSuffix($0) }) || fileLower.hasPrefix(".") {
            return .config
        }

        let ext = (fileName as NSString).pathExtension.lowercased()
        let stem = ext.isEmpty ? fileName : (fileName as NSString).deletingPathExtension
        if isTestFile(lowercasedName: fileLower, stem: stem) { return .test }
        if isDocument(lowercasedName: fileLower, extension: ext) { return .doc }
        if OrganismOrganGrouping.manifestNames.contains(fileName) { return nil }
        return configAndAssetExtensions.contains(ext) ? .config : nil
    }

    private static func isTestFile(lowercasedName: String, stem: String) -> Bool {
        let stemLower = stem.lowercased()
        return testFileInfixes.contains { lowercasedName.contains($0) }
            || lowercasedTestStemSuffixes.contains { stemLower.hasSuffix($0) }
            || lowercasedTestStemPrefixes.contains { stemLower.hasPrefix($0) }
            || testStemSuffixes.contains { stem.hasSuffix($0) }
            || stem.hasPrefix("Mock") || stemLower.contains("fixture")
            || testStems.contains(stemLower)
    }

    private static func isDocument(lowercasedName: String, extension ext: String) -> Bool {
        docExtensions.contains(ext)
            || docFilePrefixes.contains { lowercasedName.hasPrefix($0) }
            || docFileNames.contains(lowercasedName)
    }
}

/// How many files of each noise category were left out of the organism.
struct OrganismNoiseTally {
    private var tests = 0
    private var docs = 0
    private var configs = 0

    mutating func add(_ category: OrganismNoisePaths.Category) {
        switch category {
        case .test: tests += 1
        case .doc: docs += 1
        case .config: configs += 1
        }
    }

    var total: Int { tests + docs + configs }

    /// The sentence that says what was left out; empty when nothing was.
    var summary: String {
        guard total > 0 else { return "" }
        let labels = [(tests, "test"), (docs, "doc"), (configs, "config")].filter { $0.0 > 0 }.map(\.1)
        let leading = labels.dropLast().joined(separator: ", ")
        let last = labels.last ?? ""
        let joined = leading.isEmpty ? last : "\(leading) & \(last)"
        return "Excluded \(total) \(joined) \(total == 1 ? "file" : "files")"
    }
}
