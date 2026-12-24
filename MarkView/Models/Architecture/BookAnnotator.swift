import Foundation

/// What the AI adds to the Book X-Ray, and how its answers become nodes: per chapter one call
/// (windows for very long chapters) that writes what the chapter and every section say, marks
/// their importance, names related sections of the book, and — for large chapters and documents
/// without headings — lists the items a section is made of. A second small call writes the
/// parts' blurbs and the book's summary. The structure itself comes from `BookBuilder`; the AI
/// only writes texts, so every answer is checked against the ids it was given.
///
/// Foundation only, no app state. The chapter call is in `+Request`, its answer in `+Answer`, the parts in `+Parts`.
enum BookAnnotator {
    /// Part of the chapter's `summarySignature`: bump when the prompt changes what is asked.
    static let promptVersion = "v1"
    /// A chapter this long, or with this many sections, also gets its items listed.
    static let largeLines = 300
    static let largeSections = 12
    /// Longest text sent in one call, in lines; longer chapters are annotated in windows.
    static let windowLines = 2500
    /// Longest book index sent with a chapter, in lines.
    static let indexLines = 400
    static let levels = ["critical", "high", "normal", "low"]

    // MARK: - The book as the view holds it

    struct Section: Sendable {
        var id: String
        var parent: String
        var title: String
        var line: Int
        var end: Int
        /// 0 for a section directly under the chapter.
        var depth: Int
    }

    struct Chapter: Sendable {
        var id: String
        var path: String
        var title: String
        var partId: String
        var partName: String
        var lines: Int
        var signature: String?
        var summarySignature: String?
        var hasSummary: Bool
        var sections: [Section]
        /// The signature the chapter's annotations must carry to count as current.
        var expectedSignature: String

        var isLarge: Bool { lines > BookAnnotator.largeLines || sections.count > BookAnnotator.largeSections }
        var isCurrent: Bool { summarySignature == expectedSignature }
        var isFrontMatter: Bool {
            ["readme", "index"].contains((((path as NSString).lastPathComponent) as NSString).deletingPathExtension.lowercased())
        }
    }

    struct Book: Sendable {
        var title: String
        var chapters: [Chapter]
        var language: String

        init(view: ArchView, language: String) {
            self.language = language
            title = view.nodes.first { $0.kind == "root" }?.name ?? "Book"
            let byId = Dictionary(view.nodes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            var sectionsByPath: [String: [Section]] = [:]
            for node in view.nodes where node.kind == "section" {
                guard let path = node.path, let parent = node.parent, let line = node.line else { continue }
                var depth = 0
                var up = byId[parent]
                while let p = up, p.kind == "section" { depth += 1; up = p.parent.flatMap { byId[$0] } }
                sectionsByPath[path, default: []].append(Section(id: node.id, parent: parent, title: node.name, line: line,
                                                                 end: node.endLine ?? line, depth: depth))
            }
            chapters = view.nodes.filter { $0.kind == "doc" }.compactMap { node in
                guard let path = node.path else { return nil }
                let part = node.parent.flatMap { byId[$0] }
                return Chapter(id: node.id, path: path, title: node.name, partId: part?.id ?? "d:",
                               partName: part?.path ?? "", lines: node.loc, signature: node.signature,
                               summarySignature: node.summarySignature, hasSummary: !(node.summary ?? "").isEmpty,
                               sections: sectionsByPath[path] ?? [],
                               expectedSignature: (node.signature ?? "") + "|" + language + "|" + promptVersion)
            }
        }
    }

    // MARK: - Windows

    struct Window: Sendable {
        var index: Int
        var count: Int
        /// 1-based, inclusive.
        var start: Int
        var end: Int
        var sectionIds: [String]
    }

    struct Job: Sendable {
        var chapter: Chapter
        var window: Window
    }

    /// One window for a chapter that fits; otherwise runs of top-level sections of at most
    /// `windowLines` lines each (a longer single section gets a window of its own and is cut).
    static func windows(for chapter: Chapter) -> [Window] {
        let all = chapter.sections
        func ids(_ start: Int, _ end: Int) -> [String] { all.filter { $0.line >= start && $0.line <= end }.map(\.id) }
        guard chapter.lines > windowLines else {
            return [Window(index: 0, count: 1, start: 1, end: max(1, chapter.lines), sectionIds: all.map(\.id))]
        }
        let top = all.filter { $0.depth == 0 }
        var ranges: [(Int, Int)] = []
        if top.isEmpty {
            var start = 1
            while start <= chapter.lines {
                ranges.append((start, min(start + windowLines - 1, chapter.lines)))
                start += windowLines
            }
        } else {
            var start = 1
            var end = top[0].line - 1
            for section in top {
                let sectionEnd = max(section.end, section.line)
                if end >= start, sectionEnd - start + 1 > windowLines, end >= top[0].line {
                    ranges.append((start, end))
                    start = section.line
                }
                end = sectionEnd
            }
            ranges.append((start, max(end, chapter.lines)))
        }
        return ranges.enumerated().map { index, range in
            Window(index: index, count: ranges.count, start: range.0, end: range.1, sectionIds: ids(range.0, range.1))
        }
    }

    /// An answer's text field, trimmed; empty when missing or not a string.
    static func clean(_ value: Any?) -> String { ((value as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
}
