import Foundation

/// The normalized, in-memory source set one program model is built from.
struct OrganismSources {
    /// File text by normalized relative path; skipped directories are already left out.
    private(set) var texts: [String: String] = [:]
    let sortedPaths: [String]
    let fileSet: Set<String>
    private(set) var rawLines: [String: [String]] = [:]
    private(set) var languages: [String: String] = [:]
    private(set) var lineCounts: [String: Int] = [:]

    init(files: [String: String]) {
        var normalized: [String: String] = [:]
        normalized.reserveCapacity(files.count)
        for (rawPath, text) in files {
            let path = OrganismModelBuilder.normalizeRelativePath(rawPath)
            guard !path.isEmpty, !OrganismModelBuilder.isInSkippedDirectory(path) else { continue }
            normalized[path] = text
        }
        texts = normalized
        sortedPaths = normalized.keys.sorted()
        fileSet = Set(sortedPaths)
        for path in sortedPaths {
            let text = normalized[path] ?? ""
            let lines = RevisionFileContent.normalizedLines(text)
            rawLines[path] = lines
            lineCounts[path] = Self.lineCount(of: lines, text: text)
            languages[path] = OrganismModelBuilder.detectLanguage(for: path)
        }
    }

    func language(of path: String) -> String { languages[path] ?? "unknown" }

    /// Symbols of the files whose language the static extractor understands.
    func symbolIndex() -> StaticSymbolIndex {
        var contents: [String: RevisionFileContent] = [:]
        for path in sortedPaths where OrganismModelBuilder.staticSymbolLanguages.contains(language(of: path)) {
            contents[path] = RevisionFileContent(path: path, text: texts[path] ?? "")
        }
        return StaticSymbolIndex(files: contents)
    }

    static func lineCount(of lines: [String], text: String) -> Int {
        if text.isEmpty { return 0 }
        return (lines.count > 1 && lines.last?.isEmpty == true) ? lines.count - 1 : lines.count
    }
}
