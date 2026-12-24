import Foundation

/// Pure structure-aware Markdown splitter and skeleton verifier extracted from `WorkspaceManager` (`AR-14`).
enum MarkdownDocumentChunker {
    /// One atomic unit of a Markdown document.
    struct Chunk: Equatable {
        var text: String
        var separator: String
        var isTranslatable: Bool
    }

    /// Structural fingerprint of a Markdown fragment.
    struct Skeleton: Equatable {
        var headingLevels: [Int] = []
        var tableRows: Int = 0
        var listItems: Int = 0
        var fences: Int = 0
        var quoteLines: Int = 0
    }

    /// Strip a wrapping top-level code fence from a translated Markdown chunk.
    static func normalizeTranslation(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = text.components(separatedBy: "\n")
        if lines.count >= 2,
           let first = lines.first?.trimmingCharacters(in: .whitespaces),
           let last = lines.last?.trimmingCharacters(in: .whitespaces),
           first.hasPrefix("```"), last == "```",
           !lines.dropFirst().dropLast().contains(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }) {
            text = lines.dropFirst().dropLast().joined(separator: "\n")
        }
        return text.trimmingCharacters(in: .newlines)
    }

    /// Split Markdown into translation chunks without cutting through tables, lists, block quotes, or code blocks.
    static func splitForTranslation(_ markdown: String, maxChars: Int = 4000) -> (prefix: String, chunks: [Chunk]) {
        let (prefix, blocks) = tokenizeMarkdown(markdown)
        var chunks: [Chunk] = []
        var current: [Chunk] = []

        func flush() {
            guard !current.isEmpty else { return }
            var text = ""
            for (i, block) in current.enumerated() {
                text += block.text
                if i < current.count - 1 { text += block.separator }
            }
            chunks.append(Chunk(text: text, separator: current[current.count - 1].separator, isTranslatable: true))
            current = []
        }

        for block in blocks {
            guard block.isTranslatable else {
                flush()
                chunks.append(block)
                continue
            }
            let currentLength = current.reduce(0) { $0 + $1.text.count + $1.separator.count }
            if !current.isEmpty && currentLength + block.text.count > maxChars {
                flush()
            }
            current.append(block)
        }
        flush()
        return (prefix, chunks)
    }

    /// Break Markdown into atomic blocks; YAML front matter and fenced code blocks are marked non-translatable.
    static func tokenizeMarkdown(_ markdown: String) -> (prefix: String, blocks: [Chunk]) {
        let lines = markdown.components(separatedBy: "\n")
        let ranges = Lines(lines: lines).blockRanges()
        guard let firstRange = ranges.first else {
            return (markdown, [])
        }

        let pieces: [String] = lines.enumerated().map { i, line in
            i < lines.count - 1 ? line + "\n" : line
        }
        return (pieces[0..<firstRange.start].joined(), chunks(of: ranges, in: pieces))
    }

    /// Each block's text, with the line break that ends it and the blank lines up to the next block as its separator.
    private static func chunks(of ranges: [BlockRange], in pieces: [String]) -> [Chunk] {
        ranges.enumerated().map { idx, range in
            var text = pieces[range.start..<range.end].joined()
            var separator = ""
            if text.hasSuffix("\r\n") {
                text.removeLast()
                separator = "\r\n"
            } else if text.hasSuffix("\n") {
                text.removeLast()
                separator = "\n"
            }
            let nextStart = idx + 1 < ranges.count ? ranges[idx + 1].start : pieces.count
            separator += pieces[range.end..<nextStart].joined()
            return Chunk(text: text, separator: separator, isTranslatable: range.translatable)
        }
    }

    /// The lines one block takes, `end` excluded.
    private struct BlockRange {
        let start: Int
        let end: Int
        let translatable: Bool
    }

    /// The lines of a document and what each of them starts or continues.
    private struct Lines {
        let lines: [String]

        private var count: Int { lines.count }

        func blockRanges() -> [BlockRange] {
            var ranges: [BlockRange] = []
            var i = 0
            if let frontMatter = frontMatter() {
                ranges.append(frontMatter)
                i = frontMatter.end
            }
            while i < count {
                if isBlank(i) { i += 1; continue }
                let block = block(at: i)
                ranges.append(block)
                i = block.end
            }
            return ranges
        }

        private func frontMatter() -> BlockRange? {
            guard count > 1, trimmed(0) == "---" else { return nil }
            var closing = 1
            while closing < count, trimmed(closing) != "---" { closing += 1 }
            return closing < count ? BlockRange(start: 0, end: closing + 1, translatable: false) : nil
        }

        /// The block that starts at the non-blank line `start`.
        private func block(at start: Int) -> BlockRange {
            if let fence = fenceMarker(start) {
                return BlockRange(start: start, end: fenceEnd(from: start, opening: fence), translatable: false)
            }
            let end: Int
            if isTableStart(start) {
                end = tableEnd(from: start)
            } else if isListItem(start) || isQuote(start) {
                end = listOrQuoteEnd(from: start)
            } else if isHeading(start) {
                end = start + 1
            } else {
                end = paragraphEnd(from: start)
            }
            return BlockRange(start: start, end: end, translatable: true)
        }

        private func fenceEnd(from start: Int, opening fence: (char: Character, count: Int)) -> Int {
            var i = start + 1
            while i < count {
                if let close = fenceMarker(i), close.char == fence.char, close.count >= fence.count { break }
                i += 1
            }
            return i < count ? i + 1 : i
        }

        private func tableEnd(from start: Int) -> Int {
            var i = start + 2
            while i < count, !isBlank(i), lines[i].contains("|") { i += 1 }
            return i
        }

        private func listOrQuoteEnd(from start: Int) -> Int {
            var i = start + 1
            while i < count {
                if isBlank(i) {
                    guard let next = continuation(afterBlankAt: i) else { break }
                    i = next
                } else if continuesListOrQuote(i) {
                    i += 1
                } else {
                    break
                }
            }
            return i
        }

        /// Where a list or quote goes on after the blank lines at `blank`; nil when it ends there.
        private func continuation(afterBlankAt blank: Int) -> Int? {
            var next = blank
            while next < count, isBlank(next) { next += 1 }
            guard next < count, isListItem(next) || isQuote(next) || isIndented(next) else { return nil }
            return next
        }

        private func continuesListOrQuote(_ i: Int) -> Bool {
            isListItem(i) || isQuote(i) || isIndented(i) || !startsNewBlock(i)
        }

        private func paragraphEnd(from start: Int) -> Int {
            var i = start + 1
            while i < count, !isBlank(i), !startsNewBlock(i) { i += 1 }
            return i
        }

        private func trimmed(_ i: Int) -> String { lines[i].trimmingCharacters(in: .whitespacesAndNewlines) }
        private func isBlank(_ i: Int) -> Bool { trimmed(i).isEmpty }
        private func isHeading(_ i: Int) -> Bool { trimmed(i).range(of: #"^#{1,6}\s"#, options: .regularExpression) != nil }
        private func isListItem(_ i: Int) -> Bool { lines[i].range(of: #"^\s{0,3}([-*+]|\d+[.)])\s"#, options: .regularExpression) != nil }
        private func isQuote(_ i: Int) -> Bool { trimmed(i).hasPrefix(">") }
        private func isIndented(_ i: Int) -> Bool { lines[i].hasPrefix("  ") || lines[i].hasPrefix("\t") }

        private func fenceMarker(_ i: Int) -> (char: Character, count: Int)? {
            let text = trimmed(i)
            guard let first = text.first, first == "`" || first == "~" else { return nil }
            let length = text.prefix(while: { $0 == first }).count
            return length >= 3 ? (first, length) : nil
        }

        private func isTableDelimiter(_ i: Int) -> Bool {
            let text = trimmed(i)
            guard text.contains("-"), text.contains("|") else { return false }
            return text.allSatisfy { $0 == "|" || $0 == "-" || $0 == ":" || $0 == " " }
        }

        private func isTableStart(_ i: Int) -> Bool {
            lines[i].contains("|") && i + 1 < count && isTableDelimiter(i + 1)
        }

        private func startsNewBlock(_ i: Int) -> Bool {
            fenceMarker(i) != nil || isHeading(i) || isListItem(i) || isQuote(i) || isTableStart(i)
        }
    }

    /// Compute the structural skeleton of a Markdown fragment.
    static func skeleton(of text: String) -> Skeleton {
        var result = Skeleton()
        var insideFence = false
        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                result.fences += 1
                insideFence.toggle()
                continue
            }
            if insideFence { continue }
            if line.isEmpty { continue }
            if let match = line.range(of: #"^#{1,6}(?=\s)"#, options: .regularExpression) {
                result.headingLevels.append(line.distance(from: line.startIndex, to: match.upperBound))
            } else if line.hasPrefix(">") {
                result.quoteLines += 1
            } else if line.contains("|") {
                result.tableRows += 1
            } else if rawLine.range(of: #"^\s{0,3}([-*+]|\d+[.)])\s"#, options: .regularExpression) != nil {
                result.listItems += 1
            }
        }
        return result
    }
}
