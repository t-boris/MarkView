import Foundation

/// Search inside the source files of a Code Organism snapshot: the organism's search finds names by itself, and asks
/// here for the files whose text holds the query.
public enum OrganismContentSearch {
    /// One file that holds the query.
    public struct Hit: Codable, Equatable, Sendable {
        public var filePath: String
        /// The first line that holds the query, 1-based.
        public var line: Int
        /// How many lines of the file hold it.
        public var count: Int
        public var snippet: String

        /// A hit as the search found it.
        public init(filePath: String, line: Int, count: Int, snippet: String) {
            self.filePath = filePath
            self.line = line
            self.count = count
            self.snippet = snippet
        }
    }

    /// The files that answer one query.
    public struct Result: Codable, Equatable, Sendable {
        public var query: String
        public var hits: [Hit]
        /// True when more files matched than `hits` holds.
        public var truncated: Bool

        /// The answer to `query`; `truncated` says the hit list was cut short.
        public init(query: String, hits: [Hit], truncated: Bool) {
            self.query = query
            self.hits = hits
            self.truncated = truncated
        }
    }

    /// A query shorter than this matches too much of a repository to be a search.
    public static let minimumQueryLength = 2
    public static let defaultMaxFiles = 600

    /// The files among `paths` whose text holds `query`, whatever its letter case, in path order.
    public static func search(
        query: String,
        files: [String: String],
        paths: [String],
        maxFiles: Int = defaultMaxFiles
    ) -> Result {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard needle.count >= minimumQueryLength else { return Result(query: needle, hits: [], truncated: false) }

        var hits: [Hit] = []
        var truncated = false
        for path in paths.sorted() {
            guard let text = files[path], text.range(of: needle, options: .caseInsensitive) != nil else { continue }
            if hits.count >= maxFiles {
                truncated = true
                break
            }
            var firstLine = 0
            var firstSnippet = ""
            var count = 0
            for (index, line) in RevisionFileContent.normalizedLines(text).enumerated()
            where line.range(of: needle, options: .caseInsensitive) != nil {
                count += 1
                if firstLine == 0 {
                    firstLine = index + 1
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    firstSnippet = trimmed.count > 160 ? String(trimmed.prefix(157)) + "..." : trimmed
                }
            }
            // A query that spans a line break is in the text but in no single line.
            guard count > 0 else { continue }
            hits.append(Hit(filePath: path, line: firstLine, count: count, snippet: firstSnippet))
        }
        return Result(query: needle, hits: hits, truncated: truncated)
    }

    /// The texts of the files a snapshot was built from: the working tree for a live model, the commit for a
    /// committed one, and the commit with the captured edits over it for a local-edits snapshot.
    public static func loadTexts(for model: OrganismProgramModel, repoRoot: URL) throws -> [String: String] {
        let wanted = Set(model.files.map(\.filePath))
        var texts: [String: String]
        switch model.sourceKind {
        case .liveWorkspace:
            texts = try OrganismAnatomyAnalyzer.readLiveWorkingTreeFiles(repoRoot: repoRoot)
        case .committed:
            texts = try OrganismModelBuilder.readGitRevisionTextFiles(repoRoot: repoRoot, gitRevision: model.gitRevision).files
        case .localEdits:
            texts = try OrganismModelBuilder.readGitRevisionTextFiles(repoRoot: repoRoot, gitRevision: model.gitRevision).files
            for path in wanted {
                guard let captured = OrganismStorage.capturedSourceFileURL(
                    snapshotId: model.snapshotId, relativePath: path, in: repoRoot
                ), let data = try? Data(contentsOf: captured), data.count <= OrganismModelBuilder.maxFileBytes,
                    let text = String(data: data, encoding: .utf8) else { continue }
                texts[path] = text
            }
        }
        return texts.filter { wanted.contains($0.key) }
    }
}
