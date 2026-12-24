import Foundation

/// Finding the section a comment on a selected passage revises (DEC-017).
extension ResearchDocument {
    // MARK: - Comments (DEC-017)

    /// The smallest heading-bounded section of `text` whose text contains `passage` (compared
    /// without Markdown syntax, case and spacing, since the selection comes from the rendered
    /// view). The range runs from the heading line to the next heading of the same or a higher
    /// level; front matter is never part of it.
    static func enclosingSection(of passage: String, in text: String) -> Range<String.Index>? {
        let needle = plain(passage)
        guard !needle.isEmpty else { return nil }
        let text = text.replacingOccurrences(of: "\r\n", with: "\n")
        return headingSections(of: text)
            .filter { plain(String(text[$0])).contains(needle) }
            .min { text.distance(from: $0.lowerBound, to: $0.upperBound) < text.distance(from: $1.lowerBound, to: $1.upperBound) }
    }

    /// Every heading-bounded section of `text`, in document order; front matter is skipped.
    private static func headingSections(of text: String) -> [Range<String.Index>] {
        var lineStarts = [text.startIndex]
        var index = text.startIndex
        while let newline = text[index...].firstIndex(of: "\n") {
            index = text.index(after: newline)
            lineStarts.append(index)
        }
        func line(_ i: Int) -> Substring {
            let end = i + 1 < lineStarts.count ? text.index(before: lineStarts[i + 1]) : text.endIndex
            return text[lineStarts[i]..<end]
        }
        var headings: [(line: Int, level: Int)] = []
        var inFence = false
        for i in frontMatterLines(count: lineStarts.count, line: line)..<lineStarts.count {
            let l = line(i)
            if l.hasPrefix("```") { inFence.toggle() }
            guard !inFence, l.hasPrefix("#") else { continue }
            let level = l.prefix { $0 == "#" }.count
            if level <= 6, l.dropFirst(level).hasPrefix(" ") { headings.append((i, level)) }
        }
        return headings.enumerated().map { k, heading in
            let endLine = headings[(k + 1)...].first { $0.level <= heading.level }?.line
            let end = endLine.map { lineStarts[$0] } ?? text.endIndex
            return lineStarts[heading.line]..<end
        }
    }

    /// How many lines the front matter takes at the top; 0 when there is none.
    private static func frontMatterLines(count: Int, line: (Int) -> Substring) -> Int {
        guard line(0).trimmingCharacters(in: .whitespaces) == "---" else { return 0 }
        var i = 1
        while i < count, line(i).trimmingCharacters(in: .whitespaces) != "---" { i += 1 }
        return min(i + 1, count)
    }

    /// Text without Markdown link targets, emphasis/heading/list/quote syntax, case and extra spacing.
    static func plain(_ markdown: String) -> String {
        var s = markdown.components(separatedBy: "\n").map { line -> String in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "---" { return "" }
            return itemMarker(trimmed).map { String(trimmed.dropFirst($0.count)) } ?? trimmed
        }.joined(separator: "\n")
        while let open = s.range(of: "]("), let close = s[open.upperBound...].firstIndex(of: ")") {
            s.replaceSubrange(open.lowerBound...close, with: "]")
        }
        // The rendered view shows typographic punctuation for the source's plain one.
        for (fancy, simple) in [("’", "'"), ("‘", "'"), ("“", "\""), ("”", "\""), ("–", "-"), ("—", "-"), ("…", "..."), ("\u{00A0}", " ")] {
            s = s.replacingOccurrences(of: fancy, with: simple)
        }
        // Inline markers vanish ("[app]." stays "app."), block markers separate words.
        let inline = CharacterSet(charactersIn: "*_`[]"), block = CharacterSet(charactersIn: "#>|")
        s = String(String.UnicodeScalarView(s.unicodeScalars.compactMap { inline.contains($0) ? nil : block.contains($0) ? " " : $0 }))
        return s.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}
