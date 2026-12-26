import Foundation

/// Which files of a repository are read as source, and in which language.
public enum OrganismModelBuilder {
    /// Maximum file size read into the program model (512 KB, matching ArchitectureScanner).
    public static let maxFileBytes = 512 * 1024

    /// Directories skipped during Git tree, working-tree, and captured-directory traversal.
    public static let skippedDirectories: Set<String> = [
        "node_modules", "build", "dist", "out", "target", "Pods", "DerivedData", ".build",
        "vendor", "venv", ".venv", "__pycache__", "coverage", ".next", ".nuxt",
        ProjectPaths.localFolderName, ".git", ProjectPaths.insightFolderName,
        ".idea", ".vscode", "bower_components",
    ]

    static let staticSymbolLanguages: Set<String> = [
        "swift", "javascript", "typescript", "python", "go", "rust",
        "java", "kotlin", "csharp", "c", "cpp", "objectivec", "objectivecpp",
    ]

    static let extraFunctionLanguages: Set<String> = [
        "ruby", "php", "lua", "scala", "dart", "shell",
    ]

    /// The language of a file, judged by its name first and its extension second; `"unknown"` when neither is known.
    public static func detectLanguage(for path: String) -> String {
        let url = URL(fileURLWithPath: path)
        let name = url.lastPathComponent
        if let byName = OrganismLanguageTable.codeFileNames[name] { return byName }
        let lowerName = name.lowercased()
        if lowerName == ".env" || lowerName.hasPrefix(".env.") || lowerName.hasSuffix(".env") { return "properties" }
        if [".npmrc", ".yarnrc", ".editorconfig", ".gitconfig", ".gitattributes"].contains(lowerName) { return "properties" }
        return OrganismLanguageTable.codeExtensions[url.pathExtension.lowercased()] ?? "unknown"
    }

    static func staticCodeLanguage(for language: String) -> StaticCodeLanguage {
        switch language {
        case "swift": return .swift
        case "javascript": return .javascript
        case "typescript": return .typescript
        case "python": return .python
        case "go": return .go
        case "rust": return .rust
        case "java", "kotlin", "scala", "csharp", "dart", "c", "cpp", "objectivec", "objectivecpp": return .cFamily
        default: return .other
        }
    }

    static func normalizeRelativePath(_ rawPath: String) -> String {
        var parts: [String] = []
        for segment in rawPath.replacingOccurrences(of: "\\", with: "/").split(separator: "/") {
            let s = String(segment)
            if s.isEmpty || s == "." { continue }
            if s == ".." { if !parts.isEmpty { parts.removeLast() }; continue }
            parts.append(s)
        }
        return parts.joined(separator: "/")
    }

    static func isSafeRelativePath(_ rawPath: String) -> Bool {
        guard !rawPath.isEmpty, !rawPath.hasPrefix("/"), !rawPath.contains("\0") else { return false }
        for segment in rawPath.replacingOccurrences(of: "\\", with: "/").split(separator: "/", omittingEmptySubsequences: false) {
            if segment.isEmpty || segment == "." || segment == ".." { return false }
        }
        return true
    }
}
