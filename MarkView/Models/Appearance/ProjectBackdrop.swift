import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Evidence gathered locally for the welcome screen. No document text is retained or sent to an assistant.
struct ProjectBackdropSignals: Equatable, Sendable {
    enum Platform: String, Sendable { case ios = "iOS", macOS, android = "Android", web = "Web", backend = "Backend", unknown = "Project" }
    var platform: Platform = .unknown
    var sourceFiles = 0
    var modules = 0
    var documentationFiles = 0
    var languages: [String: Int] = [:]
    var sampled = false
    var inspected = false
}

struct ProjectBackdropContext: Equatable, Sendable {
    var identity: String
    var signals: ProjectBackdropSignals
    var openBugs: Int
    var criticalBugs: Int
    var features: Int
    var completedFeatures: Int
    var issuesKnown = true

    /// The same project keeps its composition across launches, unlike a freshly shuffled decoration.
    var seed: UInt64 {
        identity.utf8.reduce(UInt64(0xcbf29ce484222325)) { ($0 ^ UInt64($1)) &* 0x100000001b3 }
    }

    /// The scene By Project draws: the first registered scene whose rule matches this evidence, else the default scene. The rules are
    /// registered with the scenes (`BackdropDescriptor.project`), not listed here.
    var scene: WelcomeBackdrop {
        BackdropRegistry.projectRules.first { $0.descriptor.project?.matches?(self) == true }.map(WelcomeBackdrop.init) ?? Self.defaultScene
    }

    /// What a window without a project (no evidence at all) and a project no rule matches get.
    static var defaultScene: WelcomeBackdrop { BackdropRegistry.projectDefault.map(WelcomeBackdrop.init) ?? .off }

    /// Bounded visual detail: a busy project looks busier without producing an unbounded layer tree.
    var detail: Int { min(4, max(1, (openBugs + features) / 8 + signals.sourceFiles / 120 + 1)) }

    /// Why this scene was chosen, in the words of the scene that was.
    var reason: String {
        let chosen = scene
        return BackdropRegistry.entry(chosen.rawValue)?.descriptor.project?.reason(self) ?? ""
    }

    var summary: String {
        var parts = [scene.title, signals.platform.rawValue]
        if issuesKnown {
            parts.append("\(openBugs) open bugs" + (criticalBugs > 0 ? " (\(criticalBugs) critical)" : ""))
            parts.append("\(completedFeatures)/\(features) features complete")
        }
        if signals.inspected {
            let prefix = signals.sampled ? "≥" : ""
            parts.append("\(prefix)\(signals.sourceFiles) source files")
            if signals.documentationFiles > 0 { parts.append("\(prefix)\(signals.documentationFiles) docs") }
            let top = signals.languages.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(3)
            if !top.isEmpty { parts.append(top.map(\.key).joined(separator: ", ")) }
        }
        if signals.sampled { parts.append("sampled") }
        return parts.joined(separator: " · ")
    }
}

/// A bounded, cancellable scan off the main thread. Dependencies, generated output and symbolic links are excluded.
enum ProjectBackdropScanner {
    static let entryLimit = 2500
    static let ignored: Set<String> = [".git", ProjectPaths.localFolderName, ProjectPaths.legacyFolderName, ".build", "node_modules", "pods", "carthage", "vendor", "build", "dist", "deriveddata", "venv", ".venv", "__pycache__", "target", "tests", "testfiles", "fixtures"]
    static let sourceExtensions: Set<String> = ["swift", "m", "mm", "h", "kt", "java", "ts", "tsx", "js", "jsx", "py", "rs", "go", "c", "cpp", "cs", "rb", "dart"]

    static func scan(_ root: URL) -> ProjectBackdropSignals {
        var survey = Survey()
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey]
        guard let entries = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else {
            return survey.signals
        }
        var visited = 0
        while let file = entries.nextObject() as? URL, !Task.isCancelled {
            visited += 1
            if visited > entryLimit {
                survey.signals.sampled = true
                survey.signals.inspected = true
                return survey.finished()
            }
            guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isSymbolicLink != true else { entries.skipDescendants(); continue }
            if ignored.contains(file.lastPathComponent.lowercased()) { entries.skipDescendants(); continue }
            if values.isDirectory == true {
                survey.add(directory: file)
                if entries.level >= 5 { entries.skipDescendants() }
            } else if values.isRegularFile == true {
                survey.add(file: file)
            }
        }
        survey.signals.inspected = !Task.isCancelled
        return survey.finished()
    }

    private static let languageNames = ["swift": "Swift", "m": "Objective-C", "mm": "Objective-C++", "h": "C/C++", "kt": "Kotlin", "java": "Java",
                                        "ts": "TypeScript", "tsx": "TypeScript", "js": "JavaScript", "jsx": "JavaScript", "py": "Python",
                                        "rs": "Rust", "go": "Go", "c": "C", "cpp": "C++", "cs": "C#", "rb": "Ruby", "dart": "Dart"]
    private static let documentationExtensions: Set<String> = ["md", "mdx", "rst", "adoc"]
    private static let manifestNames: Set<String> = ["package.json", "package.swift", "project.yml", "project.pbxproj", "pyproject.toml",
                                                     "requirements.txt", "cargo.toml", "go.mod", "pubspec.yaml"]
    /// The manifests that each stand for one module.
    private static let moduleManifests: Set<String> = ["package.swift", "cargo.toml", "go.mod"]
    private static let manifestReadLimit = 32_768

    /// What the scan has seen so far.
    private struct Survey {
        var signals = ProjectBackdropSignals()
        private var platforms: Set<ProjectBackdropSignals.Platform> = []

        mutating func add(directory: URL) {
            let lower = directory.lastPathComponent.lowercased()
            if directory.pathExtension == "xcodeproj" { platforms.insert(.macOS); signals.modules += 1 }
            if lower == "ios" { platforms.insert(.ios) }
            if lower == "android" { platforms.insert(.android) }
            if ["sources", "packages", "modules"].contains(lower) { signals.modules += 1 }
        }

        mutating func add(file: URL) {
            let ext = file.pathExtension.lowercased()
            if sourceExtensions.contains(ext) {
                signals.sourceFiles += 1
                if let language = languageNames[ext] { signals.languages[language, default: 0] += 1 }
            }
            if documentationExtensions.contains(ext) { signals.documentationFiles += 1 }
            let lower = file.lastPathComponent.lowercased()
            if manifestNames.contains(lower) { read(manifest: file, named: lower) }
        }

        /// A manifest that cannot be opened is left out; one that opens but cannot be read still counts as a module.
        private mutating func read(manifest: URL, named lower: String) {
            guard let text = Self.head(of: manifest) else { return }
            if ["iphoneos", "platform: ios", ".ios(", "react-native"].contains(where: text.contains) { platforms.insert(.ios) }
            if ["platform: macos", ".macos("].contains(where: text.contains) { platforms.insert(.macOS) }
            if ["fastapi", "django", "express", "@nestjs", "axum", "gin-gonic", "spring-boot", "rails"].contains(where: text.contains) { platforms.insert(.backend) }
            if ["\"react\"", "\"vue\"", "\"next\"", "\"svelte\"", "\"@angular/core\""].contains(where: text.contains) { platforms.insert(.web) }
            if moduleManifests.contains(lower) { signals.modules += 1 }
        }

        /// The start of a file in lower case; empty when it cannot be read, nil when it cannot be opened.
        private static func head(of file: URL) -> String? {
            guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
            defer {
                do {
                    try handle.close()
                } catch {
                    AppLog.fileTree.debug("Project scan could not close a manifest: \(error.localizedDescription, privacy: .private)")
                }
            }
            let data = try? handle.read(upToCount: manifestReadLimit)
            return data.map { String(decoding: $0, as: UTF8.self).lowercased() } ?? ""
        }

        func finished() -> ProjectBackdropSignals {
            var result = signals
            let precedence: [ProjectBackdropSignals.Platform] = [.ios, .android, .backend, .web, .macOS]
            result.platform = precedence.first(where: platforms.contains) ?? .unknown
            return result
        }
    }
}
