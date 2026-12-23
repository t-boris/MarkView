import Foundation

/// The Book X-Ray's skeleton, built from a folder's text documents without any AI: the folders
/// are the book's parts, the documents its chapters, the headings its sections (nested by level,
/// each with the lines it spans), and the links in the text its cross-references, resolved down
/// to the section they point at. `BookAnnotator` later adds what the AI writes (summaries,
/// related sections, the items a large chapter is made of); nothing here depends on it.
///
/// Foundation only: `tools/tests/book-xray-tests.sh` compiles this file on its own.
enum BookBuilder {

    // MARK: - Text documents

    enum Format: String, Sendable {
        case markdown, asciidoc, rst, org, plain
    }

    /// Extensions of the documents that become chapters. Markdown is listed here as well as in
    /// `FileType.markdownExtensions` so this module stays self-contained.
    private static let formats: [String: Format] = [
        "md": .markdown, "markdown": .markdown, "mdown": .markdown, "mkd": .markdown,
        "adoc": .asciidoc, "asciidoc": .asciidoc,
        "rst": .rst,
        "org": .org,
        "txt": .plain, "text": .plain,
    ]

    /// Extensions tried, in this order, when a link names a document without one.
    static let linkExtensions = ["md", "markdown", "mdown", "mkd", "adoc", "asciidoc", "rst", "org", "txt", "text"]

    /// The format of a text document, or nil when `path` is not one. Build and tooling files
    /// that happen to end in `.txt` are not chapters.
    static func format(of path: String) -> Format? {
        let name = (path as NSString).lastPathComponent
        let ext = (name as NSString).pathExtension.lowercased()
        guard let format = formats[ext] else { return nil }
        if format == .plain {
            let lower = name.lowercased()
            if lower == "cmakelists.txt" || lower == "robots.txt" || lower.hasPrefix("requirements")
                || lower.hasPrefix("manifest") || lower.hasPrefix("cname") { return nil }
        }
        return format
    }

    static func isTextDocument(_ path: String) -> Bool { format(of: path) != nil }

    // MARK: - Chapters and sections

    /// Most section nodes a chapter gets; deeper levels are dropped first beyond it.
    static let maxSections = 300

    struct Section: Equatable, Sendable {
        var id: String
        var parent: String
        var title: String
        var slug: String
        var level: Int
        /// 1-based first and last line.
        var start: Int
        var end: Int
        var anchor: String?
        /// The section's first paragraph, as a provisional description until the AI writes one.
        var lead: String?

        var loc: Int { max(1, end - start + 1) }
    }

    struct Chapter: Sendable {
        var id: String
        var path: String
        var title: String
        /// Folder path, "" at the root.
        var part: String
        var format: Format
        var lines: Int
        /// SHA-256 of the text (24 hex): the AI's annotations are keyed by it.
        var signature: String
        /// Depth-first, in document order; `parent` is a section id or the chapter id.
        var sections: [Section]
        /// Every heading slug (kept or dropped by the cap) → the node a link to it lands on.
        var anchors: [String: String]
        var hasHeadings: Bool
        /// The links the text makes, with their lines.
        var links: [Link] = []
        /// The document's first paragraph (or its front matter summary): a provisional description.
        var lead: String?

        /// The innermost section that contains `line`, or nil when none does.
        func section(containing line: Int) -> Section? {
            sections.filter { $0.start <= line && line <= $0.end }.max { a, b in
                a.start != b.start ? a.start < b.start : a.level < b.level
            }
        }
    }

    static func chapterId(_ path: String) -> String { "d:" + path }
    static func partId(_ dir: String) -> String { dir.isEmpty ? "d:" : "d:" + dir + "/" }

    /// A document as a chapter: its title, its sections nested by heading level with the lines
    /// they span, and where each heading slug leads.
    static func chapter(path: String, text: String) -> Chapter {
        let format = Self.format(of: path) ?? .markdown
        let lines = text.editorLines.map(String.init)
        let headings = Self.headings(of: text, format: format)
        let id = chapterId(path)
        let fileTitle = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        var chapter = Chapter(id: id, path: path, title: fileTitle, part: (path as NSString).deletingLastPathComponent,
                              format: format, lines: lines.count, signature: String(ContentHash.of(text).prefix(24)),
                              sections: [], anchors: [:], hasHeadings: !headings.isEmpty)
        let front = format == .markdown ? frontMatter(lines) : (fields: [:], end: 0)
        var outline = HeadingOutline(headings: headings, slugs: uniqueSlugs(headings.map { slug($0.title) }))

        // A single leading H1 is the document's title, not a section; else the front matter's title.
        if let first = headings.first, first.level == 1, headings.filter({ $0.level == 1 }).count == 1 {
            outline.titleIndex = 0
            chapter.title = plainTitle(first.title)
            chapter.anchors[outline.slugs[0]] = id
        } else if let title = front.fields["title"], !title.isEmpty {
            chapter.title = title
        }

        addSections(of: outline, lines: lines, to: &chapter)
        chapter.links = links(in: text, format: format)
        // What the document says, before the AI: its front matter summary, else its first paragraph,
        // else the first paragraph of its first section.
        let firstSection = chapter.sections.first?.start ?? (lines.count + 1)
        chapter.lead = front.fields["summary"] ?? front.fields["description"]
            ?? lead(lines, from: front.end + 1, to: firstSection - 1)
            ?? chapter.sections.first?.lead
        return chapter
    }

    /// A document's headings with their anchors, and which of them is its title.
    private struct HeadingOutline {
        let headings: [Heading]
        let slugs: [String]
        var titleIndex: Int?

        /// The headings that get a section: levels beyond the cap are dropped, deepest first.
        var kept: Set<Int> {
            var kept = Set(headings.indices.filter { $0 != titleIndex })
            var maxLevel = headings.map(\.level).max() ?? 0
            while kept.count > BookBuilder.maxSections, maxLevel > 1 {
                kept = kept.filter { headings[$0].level < maxLevel }
                maxLevel -= 1
            }
            return kept
        }
    }

    /// Nests the headings into sections with the lines they span, and notes where each slug leads.
    private static func addSections(of outline: HeadingOutline, lines: [String], to chapter: inout Chapter) {
        let headings = outline.headings, slugs = outline.slugs
        let kept = outline.kept
        var stack: [(level: Int, id: String)] = []
        for (index, heading) in headings.enumerated() {
            if index == outline.titleIndex { continue }
            let next = headings[(index + 1)...].first { $0.level <= heading.level }
            let end = (next?.line ?? lines.count + 1) - 1
            while let top = stack.last, top.level >= heading.level { stack.removeLast() }
            let parent = stack.last?.id ?? chapter.id
            guard kept.contains(index) else {
                // A dropped heading leads to the nearest kept ancestor.
                chapter.anchors[slugs[index]] = parent
                continue
            }
            let sectionId = chapter.id + "#" + slugs[index]
            chapter.sections.append(Section(id: sectionId, parent: parent, title: plainTitle(heading.title), slug: slugs[index],
                                            level: heading.level, start: heading.line, end: max(heading.line, end),
                                            anchor: anchorText(heading.title), lead: lead(lines, from: heading.line + 1, to: end)))
            chapter.anchors[slugs[index]] = sectionId
            stack.append((heading.level, sectionId))
        }
    }

    /// `key: value` fields of a leading YAML front matter block and the 1-based line of its closing
    /// `---` (0 when there is none). Values keep their text; quotes are dropped.
    static func frontMatter(_ lines: [String]) -> (fields: [String: String], end: Int) {
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let close = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else {
            return ([:], 0)
        }
        var fields: [String: String] = [:]
        for line in lines[1..<close] {
            guard let colon = line.firstIndex(of: ":"), !line.hasPrefix(" "), !line.hasPrefix("\t") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            var value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, let first = value.first, first == "\"" || first == "'", value.last == first {
                value = String(value.dropFirst().dropLast())
            }
            if !key.isEmpty, !value.isEmpty { fields[key] = value }
        }
        return (fields, close + 1)
    }

    /// The first paragraph of prose between `start` and `end` (1-based, inclusive): headings,
    /// fences, tables, images and comments skipped, list markers and markup removed, cut at `limit`.
    static func lead(_ lines: [String], from start: Int, to end: Int, limit: Int = 200) -> String? {
        var paragraph: [String] = []
        var fence = CodeFence()
        var index = max(1, start)
        while index <= min(end, lines.count) {
            let trimmed = lines[index - 1].trimmingCharacters(in: .whitespaces)
            index += 1
            if fence.consume(trimmed) {
                if !paragraph.isEmpty { break }
                continue
            }
            guard !fence.isOpen else { continue }
            if isNotProse(trimmed) { if paragraph.isEmpty { continue } else { break } }
            let text = proseText(trimmed)
            if !text.isEmpty { paragraph.append(text) }
            if paragraph.joined(separator: " ").count >= limit { break }
        }
        let joined = paragraph.joined(separator: " ")
        guard joined.count >= 3 else { return nil }
        return shortened(joined, to: limit)
    }

    /// An empty line, a heading, table row, comment, image, HTML or rule: none is part of a paragraph.
    private static func isNotProse(_ trimmed: String) -> Bool {
        trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix("|") || trimmed.hasPrefix("<!--") || trimmed.hasPrefix("![")
            || trimmed.hasPrefix("<") || trimmed.allSatisfy({ "=-*_".contains($0) })
    }

    /// A line of prose without its list or quote marker and its markup.
    private static func proseText(_ trimmed: String) -> String {
        let text = trimmed.replacingOccurrences(of: #"^(?:[-*+]|\d+[.)]|>)\s+(?:\[[ xX]\]\s+)?"#, with: "", options: .regularExpression)
        return plainTitle(text).trimmingCharacters(in: .whitespaces)
    }

    /// `text` within `limit` characters, cut at a word when one ends in the second half.
    private static func shortened(_ text: String, to limit: Int) -> String {
        if text.count <= limit { return text }
        var cut = String(text.prefix(limit - 1))
        if let space = cut.lastIndex(of: " "), cut.distance(from: cut.startIndex, to: space) > limit / 2 { cut = String(cut[..<space]) }
        return cut + "…"
    }

    /// The heading as rendered, to find it in a preview (`scrollToText`).
    static func anchorText(_ title: String) -> String? {
        let text = plainTitle(title).filter { !"|>".contains($0) }.trimmingCharacters(in: .whitespaces)
        guard text.count >= 3 else { return nil }
        return String(text.prefix(60))
    }
}
