import Foundation

/// The links a document makes, and the node of the book each one lands on.
extension BookBuilder {

    // MARK: - Links

    struct Link: Equatable, Sendable {
        /// 1-based line the link is on.
        var line: Int
        /// Path as written (percent-decoded), "" for a link within the same document.
        var target: String
        /// The `#fragment`, or a wiki-link's heading, without the `#`.
        var fragment: String?
        /// `[[Note]]`: resolved from the book root or by file name, not relative to the document.
        var wiki: Bool
    }

    private static let inlineLink = builtInPattern(#"(!?)\[[^\]]*\]\(\s*<?([^)\s>]*)>?(?:\s+"[^"]*")?\s*\)"#)
    private static let referenceUse = builtInPattern(#"(!?)\[([^\]]+)\]\[([^\]]*)\]"#)
    private static let referenceDefinition = builtInPattern(#"^\s{0,3}\[([^\]]+)\]:\s*<?(\S+?)>?(?:\s|$)"#)
    private static let wikiLink = builtInPattern(#"\[\[([^\]|#]*)(?:#([^\]|]+))?(?:\|[^\]]*)?\]\]"#)
    private static let asciidocLink = builtInPattern(#"(?:xref|link):([^\[\s]+)\["#)
    private static let rstLink = builtInPattern(#"<([^>\s]+)>`_"#)
    private static let rstInlineLiteral = builtInPattern(#"``.+?``"#)
    private static let codeSpan = builtInPattern(#"`[^`]*`"#)


    /// Follows reStructuredText literal blocks line by line. A paragraph ending in `::`, a lone
    /// `::` and the code-like directives (`.. code-block::`) are followed by indented text that
    /// is not markup, so it holds no links.
    private struct RSTLiteralBlocks {
        private static let directive = builtInPattern(
            #"^\.\.\s+(?:code|code-block|sourcecode|parsed-literal|math|raw)::"#, options: .caseInsensitive)
        /// Indentation of the line that opened the block being followed.
        private var opener: Int?

        /// Whether `raw` is inside a literal block; also notes whether this line opens one.
        mutating func contains(_ raw: String) -> Bool {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            let indent = raw.prefix { $0 == " " || $0 == "\t" }.count
            if let opener {
                if trimmed.isEmpty || indent > opener { return true }
                self.opener = nil
            }
            let explicitMarkup = trimmed == ".." || trimmed.hasPrefix(".. ")
            let isDirective = Self.directive.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)) != nil
            if explicitMarkup ? isDirective : trimmed.hasSuffix("::") { opener = indent }
            return false
        }
    }


    private static func builtInPattern(_ pattern: String, options: NSRegularExpression.Options = []) -> NSRegularExpression {
        do {
            return try NSRegularExpression(pattern: pattern, options: options)
        } catch {
            preconditionFailure("A built-in link pattern must compile: \(error)")
        }
    }

    /// The links a document makes, with the line each is on. Images, code spans, fenced blocks
    /// and external targets (`http:`, `mailto:`) are left out. In reStructuredText, where an
    /// embedded hyperlink `` `text <path>`_ `` is itself a backtick span, inline literals
    /// (``text``) and literal blocks are left out instead.
    static func links(in text: String, format: Format) -> [Link] {
        let lines = text.editorLines.map(String.init)
        var scanner = LinkScanner(format: format, definitions: format == .markdown ? referenceDefinitions(lines) : [:])
        return lines.enumerated().flatMap { index, raw in scanner.links(on: raw, number: index + 1) }
    }

    /// Reads a document's lines in order, knowing which of them are inside a block that holds no links.
    private struct LinkScanner {
        let format: Format
        /// Markdown's `[id]: url` lines.
        let definitions: [String: String]
        private var fence = CodeFence()
        private var rstBlocks = RSTLiteralBlocks()

        init(format: Format, definitions: [String: String]) {
            self.format = format
            self.definitions = definitions
        }

        mutating func links(on raw: String, number: Int) -> [Link] {
            if fence.consume(raw.trimmingCharacters(in: .whitespaces)) || fence.isOpen { return [] }
            let inRSTLiteralBlock = format == .rst && rstBlocks.contains(raw)
            let line = BookBuilder.removing(BookBuilder.codeSpan, from: raw)
            let targets = inRSTLiteralBlock ? [] : targets(raw: raw, withoutCodeSpans: line)
            return BookBuilder.wikiLinks(in: line, number: number)
                + targets.compactMap { BookBuilder.parse($0, line: number, wiki: false) }
        }

        /// The targets the format's own link syntax names on a line.
        private func targets(raw: String, withoutCodeSpans line: String) -> [String] {
            switch format {
            case .markdown: return BookBuilder.markdownTargets(in: line, definitions: definitions)
            case .asciidoc: return BookBuilder.captures(of: BookBuilder.asciidocLink, group: 1, in: line)
            // `line` has lost every backtick span, the embedded hyperlink included, so read
            // the raw line with only its inline literals removed.
            case .rst: return BookBuilder.captures(of: BookBuilder.rstLink, group: 1,
                                                   in: BookBuilder.removing(BookBuilder.rstInlineLiteral, from: raw))
            case .org, .plain: return []
            }
        }
    }

    private static func referenceDefinitions(_ lines: [String]) -> [String: String] {
        var definitions: [String: String] = [:]
        for line in lines {
            let range = NSRange(line.startIndex..., in: line)
            if let match = referenceDefinition.firstMatch(in: line, range: range),
               let idRange = Range(match.range(at: 1), in: line), let urlRange = Range(match.range(at: 2), in: line) {
                definitions[line[idRange].lowercased()] = String(line[urlRange])
            }
        }
        return definitions
    }

    private static func removing(_ pattern: NSRegularExpression, from line: String) -> String {
        pattern.stringByReplacingMatches(in: line, range: NSRange(line.startIndex..., in: line), withTemplate: "")
    }

    private static func matches(of pattern: NSRegularExpression, in line: String) -> [NSTextCheckingResult] {
        pattern.matches(in: line, range: NSRange(line.startIndex..., in: line))
    }

    private static func capture(_ group: Int, of match: NSTextCheckingResult, in line: String) -> String? {
        Range(match.range(at: group), in: line).map { String(line[$0]) }
    }

    private static func captures(of pattern: NSRegularExpression, group: Int, in line: String) -> [String] {
        matches(of: pattern, in: line).compactMap { capture(group, of: $0, in: line) }
    }

    private static func wikiLinks(in line: String, number: Int) -> [Link] {
        matches(of: wikiLink, in: line).compactMap { match in
            let note = capture(1, of: match, in: line) ?? ""
            let heading = capture(2, of: match, in: line)
            var target = note.trimmingCharacters(in: .whitespaces)
            if target.hasPrefix("file:") { target.removeFirst(5) }
            guard !target.isEmpty || heading != nil else { return nil }
            return Link(line: number, target: target, fragment: heading?.trimmingCharacters(in: .whitespaces), wiki: true)
        }
    }

    /// The targets of a line's inline links, then of its reference links; images (`!`) are left out.
    private static func markdownTargets(in line: String, definitions: [String: String]) -> [String] {
        let inline = matches(of: inlineLink, in: line)
            .filter { $0.range(at: 1).length == 0 }
            .compactMap { capture(2, of: $0, in: line) }
        let referenced = matches(of: referenceUse, in: line)
            .filter { $0.range(at: 1).length == 0 }
            .compactMap { match -> String? in
                let text = capture(2, of: match, in: line) ?? ""
                let ref = capture(3, of: match, in: line) ?? ""
                return definitions[(ref.isEmpty ? text : ref).lowercased()]
            }
        return inline + referenced
    }

    /// `path#fragment` as written → a link, or nil for external and empty targets.
    private static func parse(_ rawTarget: String, line: Int, wiki: Bool) -> Link? {
        var target = rawTarget.trimmingCharacters(in: .whitespaces)
        guard !target.isEmpty, !target.contains("://"), !target.lowercased().hasPrefix("mailto:") else { return nil }
        var fragment: String?
        if let hash = target.firstIndex(of: "#") {
            fragment = String(target[target.index(after: hash)...])
            target = String(target[..<hash])
        }
        target = target.removingPercentEncoding ?? target
        fragment = fragment?.removingPercentEncoding ?? fragment
        if let f = fragment, f.isEmpty { fragment = nil }
        guard !target.isEmpty || fragment != nil else { return nil }
        return Link(line: line, target: target, fragment: fragment, wiki: wiki)
    }

    /// Resolve `a/./b/../c` without touching the file system.
    static func normalize(_ path: String) -> String {
        var parts: [Substring] = []
        for part in path.split(separator: "/") {
            if part == "." || part.isEmpty { continue }
            if part == ".." { if !parts.isEmpty { parts.removeLast() }; continue }
            parts.append(part)
        }
        return parts.joined(separator: "/")
    }

    /// The chapters of a book by path and by lower-cased file name, for link resolution.
    struct Index {
        var byPath: [String: Chapter] = [:]
        var byName: [String: [String]] = [:]

        init(_ chapters: [Chapter]) {
            for chapter in chapters {
                byPath[chapter.path] = chapter
                byName[(chapter.path as NSString).lastPathComponent.lowercased(), default: []].append(chapter.path)
            }
        }

        /// A chapter path for `target`, tried as written and with each text extension appended.
        func chapterPath(_ target: String) -> String? {
            if byPath[target] != nil { return target }
            for ext in BookBuilder.linkExtensions where byPath[target + "." + ext] != nil { return target + "." + ext }
            return nil
        }
    }

    /// The node a link lands on: the section its fragment names, else the chapter; nil when the
    /// target is not a chapter of this book.
    static func resolve(_ link: Link, from chapter: Chapter, index: Index) -> String? {
        var targetPath: String?
        if link.target.isEmpty {
            targetPath = chapter.path
        } else {
            let written = link.target.hasPrefix("./") ? String(link.target.dropFirst(2)) : link.target
            if link.wiki {
                if written.contains("/") { targetPath = index.chapterPath(normalize(written)) }
            } else {
                let base = (chapter.path as NSString).deletingLastPathComponent
                targetPath = index.chapterPath(normalize(base.isEmpty ? written : base + "/" + written))
                    ?? index.chapterPath(normalize(written))
            }
            if targetPath == nil, !written.contains("/") {
                // By file name, the way wiki-links are found: the document's own folder first.
                let name = (written as NSString).lastPathComponent.lowercased()
                let candidates = linkExtensions.map { name + "." + $0 }.flatMap { index.byName[$0] ?? [] }
                    + (index.byName[name] ?? [])
                targetPath = WikiLinkResolver.choose(candidates: candidates, from: (chapter.path as NSString).deletingLastPathComponent)
            }
        }
        guard let targetPath, let target = index.byPath[targetPath] else { return nil }
        guard let fragment = link.fragment else { return target.id }
        // `#L12` / `#L12-L20`: the section that holds the line.
        if let match = fragment.range(of: #"^L(\d+)"#, options: .regularExpression),
           let line = Int(fragment[match].dropFirst()) {
            return target.section(containing: line)?.id ?? target.id
        }
        let lowered = fragment.lowercased()
        return target.anchors[fragment] ?? target.anchors[lowered] ?? target.anchors[slug(fragment)] ?? target.id
    }
}
