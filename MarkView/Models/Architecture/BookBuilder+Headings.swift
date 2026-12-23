import Foundation

/// A document's headings in each markup, and the anchors made from them.
extension BookBuilder {

    // MARK: - Headings

    struct Heading: Equatable {
        var level: Int
        var title: String
        /// 1-based.
        var line: Int
    }

    /// Headings of a document in reading order, with 1-based lines. Markdown: ATX (`## x`) and
    /// Setext (`===`/`---` underlines) outside fences and front matter. AsciiDoc: `== x`.
    /// reStructuredText: under- and overlined titles, levels by first-seen adornment. Org: `** x`.
    static func headings(of text: String, format: Format) -> [Heading] {
        let lines = text.editorLines.map(String.init)
        switch format {
        case .markdown: return markdownHeadings(lines)
        case .asciidoc: return asciidocHeadings(lines)
        case .rst: return rstHeadings(lines)
        case .org: return orgHeadings(lines)
        case .plain: return []
        }
    }

    private static func markdownHeadings(_ lines: [String]) -> [Heading] {
        var result: [Heading] = []
        var fence = CodeFence()
        var index = frontMatter(lines).end   // YAML front matter is skipped
        var previous = ""   // the line before, for Setext underlines
        while index < lines.count {
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
            defer { previous = trimmed; index += 1 }
            if fence.consume(trimmed) || fence.isOpen { continue }
            if let atx = atxHeading(trimmed) {
                if !atx.title.isEmpty { result.append(Heading(level: atx.level, title: atx.title, line: index + 1)) }
            } else if let level = setextLevel(underline: trimmed, under: previous) {
                result.append(Heading(level: level, title: previous, line: index))
            }
        }
        return result
    }

    /// The level and title of a `## x` line; the title is empty when the line has only closing hashes.
    private static func atxHeading(_ trimmed: String) -> (level: Int, title: String)? {
        let hashes = trimmed.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(hashes), trimmed.count > hashes, trimmed.dropFirst(hashes).first == " " else { return nil }
        let title = trimmed.dropFirst(hashes).trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: #"\s+#+\s*$"#, with: "", options: .regularExpression)
        return (hashes, title)
    }

    /// Setext: a run of = or - under a plain text line makes it a heading of level 1 or 2.
    private static func setextLevel(underline: String, under previous: String) -> Int? {
        guard underline.count >= 3, let marker = underline.first, marker == "=" || marker == "-",
              underline.allSatisfy({ $0 == marker }), !previous.isEmpty, isSetextText(previous) else { return nil }
        return marker == "=" ? 1 : 2
    }


    /// A line that can carry a Setext underline: not a list item, table row, heading, quote or rule.
    private static func isSetextText(_ line: String) -> Bool {
        guard let first = line.first else { return false }
        if "#>|-*+=`~".contains(first) { return false }
        if line.range(of: #"^\d+[.)]\s"#, options: .regularExpression) != nil { return false }
        return true
    }

    private static func asciidocHeadings(_ lines: [String]) -> [Heading] {
        var result: [Heading] = []
        var block: String?
        for (index, raw) in lines.enumerated() {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            // Listing, literal and fenced blocks: `----`, `....`, ```` ``` ````.
            if trimmed.count >= 3, let marker = trimmed.first, "-.`".contains(marker), trimmed.allSatisfy({ $0 == marker }) {
                if block == nil { block = trimmed } else if block == trimmed { block = nil }
                continue
            }
            guard block == nil else { continue }
            let equals = trimmed.prefix(while: { $0 == "=" }).count
            guard (1...6).contains(equals), trimmed.count > equals, trimmed.dropFirst(equals).first == " " else { continue }
            let title = trimmed.dropFirst(equals).trimmingCharacters(in: .whitespaces)
            if !title.isEmpty { result.append(Heading(level: equals, title: title, line: index + 1)) }
        }
        return result
    }

    private static func rstHeadings(_ lines: [String]) -> [Heading] {
        var result: [Heading] = []
        var levels: [String] = []   // adornment keys in order of first appearance
        let adornment = CharacterSet(charactersIn: "=-`:'\"~^_*+#<>")
        func isAdornment(_ line: String) -> Character? {
            guard line.count >= 3, let first = line.first, first.unicodeScalars.allSatisfy(adornment.contains),
                  line.allSatisfy({ $0 == first }) else { return nil }
            return first
        }
        var index = 0
        while index < lines.count {
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
            // Title with an underline on the next line (optionally an overline on the one before).
            if !trimmed.isEmpty, isAdornment(trimmed) == nil, index + 1 < lines.count,
               let marker = isAdornment(lines[index + 1].trimmingCharacters(in: .whitespaces)),
               lines[index + 1].trimmingCharacters(in: .whitespaces).count >= trimmed.count {
                let over = index > 0 && isAdornment(lines[index - 1].trimmingCharacters(in: .whitespaces)) == marker
                let key = (over ? "over" : "") + String(marker)
                let level: Int
                if let known = levels.firstIndex(of: key) {
                    level = known + 1
                } else {
                    levels.append(key)
                    level = levels.count
                }
                result.append(Heading(level: level, title: trimmed, line: index + 1))
                index += 2
                continue
            }
            index += 1
        }
        return result
    }

    private static func orgHeadings(_ lines: [String]) -> [Heading] {
        var result: [Heading] = []
        var inBlock = false
        for (index, raw) in lines.enumerated() {
            let upper = raw.trimmingCharacters(in: .whitespaces).uppercased()
            if upper.hasPrefix("#+BEGIN_") { inBlock = true; continue }
            if upper.hasPrefix("#+END_") { inBlock = false; continue }
            guard !inBlock else { continue }
            let stars = raw.prefix(while: { $0 == "*" }).count
            guard (1...6).contains(stars), raw.count > stars, raw.dropFirst(stars).first == " " else { continue }
            let title = raw.dropFirst(stars).trimmingCharacters(in: .whitespaces)
            if !title.isEmpty { result.append(Heading(level: stars, title: title, line: index + 1)) }
        }
        return result
    }

    // MARK: - Slugs

    /// A heading as plain text: links keep their text, code spans their code; emphasis, HTML tags
    /// and trailing hashes go.
    static func plainTitle(_ title: String) -> String {
        var text = title
        text = text.replacingOccurrences(of: #"!?\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\[\[([^\]|#]+)(?:#[^\]|]*)?(?:\|([^\]]*))?\]\]"#, with: "$1", options: .regularExpression)
        // HTML tags go; placeholders like `<version>` are text.
        text = text.replacingOccurrences(of: #"</?(?:a|b|i|u|s|q|em|strong|code|kbd|sup|sub|span|div|p|br|hr|img|small|big|del|ins|mark|abbr|cite|dfn|var|samp|tt|font|center|details|summary|table|tr|td|th|thead|tbody|ul|ol|li|dl|dt|dd|h[1-6]|pre|blockquote|section|article|nav|header|footer|figure|figcaption|picture|source|video|audio|iframe|input|button|label|select|option|form)\b[^>]*>|<!--.*?-->"#, with: "", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: #"\s+#+\s*$"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(^|\s)_+|_+(\s|$)"#, with: "$1$2", options: .regularExpression)
        text = text.filter { !"*`~".contains($0) }
        return text.trimmingCharacters(in: .whitespaces)
    }

    /// GitHub's heading anchor: lowercase, letters, digits, `-` and `_` kept from any script
    /// (so "Сборка и релиз" → "сборка-и-релиз"), spaces → `-`, everything else dropped.
    static func slug(_ title: String) -> String {
        var out = ""
        for character in plainTitle(title).lowercased() {
            if character == " " { out.append("-") }
            else if character == "-" || character == "_" || character.isLetter || character.isNumber { out.append(character) }
        }
        return out
    }

    /// Slugs made unique the way GitHub does: the second "setup" is "setup-1", the third "setup-2".
    static func uniqueSlugs(_ slugs: [String]) -> [String] {
        var seen: [String: Int] = [:]
        return slugs.map { slug in
            let count = seen[slug, default: 0]
            seen[slug] = count + 1
            return count == 0 ? slug : "\(slug)-\(count)"
        }
    }

    // MARK: - Fences

    /// Follows Markdown's ``` and ~~~ fenced blocks line by line.
    struct CodeFence {
        private var marker: Character?

        var isOpen: Bool { marker != nil }

        /// Whether `trimmed` is a fence line; a matching one opens or closes the block.
        mutating func consume(_ trimmed: String) -> Bool {
            guard let first = trimmed.first, first == "`" || first == "~",
                  trimmed.count >= 3, trimmed.prefix(3).allSatisfy({ $0 == first }) else { return false }
            if marker == nil { marker = first } else if marker == first { marker = nil }
            return true
        }
    }
}
