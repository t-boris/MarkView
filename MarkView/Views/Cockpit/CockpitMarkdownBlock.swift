import Foundation

/// Block-level GitHub-Flavored Markdown AST for Cockpit step reports, assignments, and supervisor answers.
enum CockpitMarkdownBlock: Equatable, Sendable {
    struct OrderedItem: Equatable, Sendable {
        let number: String
        let text: String
    }

    case heading(level: Int, text: String)
    case paragraph(String)
    case bulletList([String])
    case orderedList([OrderedItem])
    case codeBlock(language: String?, code: String)
    case table(headers: [String], rows: [[String]])
    case blockquote(String)
    case divider

    /// Parses Markdown text into structured blocks (headings, GFM pipe tables, bullet/numbered lists,
    /// fenced code blocks, blockquotes, horizontal rules, and paragraphs).
    static func parse(_ source: String) -> [CockpitMarkdownBlock] {
        let normalized = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var blocks: [CockpitMarkdownBlock] = []
        var index = 0

        while index < lines.count {
            if lines[index].trimmingCharacters(in: .whitespaces).isEmpty {
                index += 1
                continue
            }
            blocks.append(parseBlock(lines, at: &index))
        }

        return blocks
    }

    // MARK: - Blocks

    /// Reads the block that starts at the non-blank line `index` and moves `index` past it.
    private static func parseBlock(_ lines: [String], at index: inout Int) -> CockpitMarkdownBlock {
        let line = lines[index]
        let trimmed = line.trimmingCharacters(in: .whitespaces)

        // Fenced code block (``` or ~~~)
        if let fence = codeFence(trimmed) { return parseCodeBlock(lines, at: &index, fence: fence) }

        // Horizontal rule (---, ***, ___)
        if isHorizontalRule(trimmed) {
            index += 1
            return .divider
        }

        // ATX heading (# ... ######)
        if let heading = parseHeading(trimmed) {
            index += 1
            return .heading(level: heading.level, text: heading.text)
        }

        if let table = parseTable(lines, at: &index) { return table }

        // Blockquote (> ...)
        if trimmed.hasPrefix(">") { return parseBlockquote(lines, at: &index) }

        // Bullet list (-, *, +, •)
        if let firstItem = parseBulletItem(line) {
            return .bulletList(parseList(lines, at: &index, first: firstItem, item: parseBulletItem) { $0 += " " + $1 })
        }

        // Ordered list (1. ..., 2) ...)
        if let firstOrdered = parseOrderedItem(line) {
            return .orderedList(parseList(lines, at: &index, first: firstOrdered, item: parseOrderedItem) { last, more in
                last = OrderedItem(number: last.number, text: last.text + " " + more)
            })
        }

        return parseParagraph(lines, at: &index)
    }

    private static func parseCodeBlock(_ lines: [String], at index: inout Int, fence: String) -> CockpitMarkdownBlock {
        let opening = lines[index].trimmingCharacters(in: .whitespaces)
        let lang = String(opening.dropFirst(fence.count)).trimmingCharacters(in: .whitespaces)
        var codeLines: [String] = []
        index += 1
        while index < lines.count {
            let candidate = lines[index].trimmingCharacters(in: .whitespaces)
            if candidate.hasPrefix(fence) && candidate.dropFirst(fence.count).trimmingCharacters(in: .whitespaces).isEmpty {
                index += 1
                break
            }
            codeLines.append(lines[index])
            index += 1
        }
        return .codeBlock(language: lang.isEmpty ? nil : lang, code: codeLines.joined(separator: "\n"))
    }

    /// GFM pipe table: header line + delimiter line (|---|---|) + body rows.
    private static func parseTable(_ lines: [String], at index: inout Int) -> CockpitMarkdownBlock? {
        guard let headers = tableHeaders(lines, at: index) else { return nil }
        var rows: [[String]] = []
        index += 2
        while index < lines.count {
            let rowTrimmed = lines[index].trimmingCharacters(in: .whitespaces)
            if rowTrimmed.isEmpty || !rowTrimmed.contains("|") { break }
            guard let cells = parseTableRow(rowTrimmed) else { break }
            rows.append(normalizeRow(cells, columnCount: headers.count))
            index += 1
        }
        return .table(headers: headers, rows: rows)
    }

    private static func parseBlockquote(_ lines: [String], at index: inout Int) -> CockpitMarkdownBlock {
        var quoteLines: [String] = []
        while index < lines.count {
            let qTrimmed = lines[index].trimmingCharacters(in: .whitespaces)
            guard qTrimmed.hasPrefix(">") else { break }
            var content = String(qTrimmed.dropFirst())
            if content.hasPrefix(" ") { content.removeFirst() }
            quoteLines.append(content)
            index += 1
        }
        return .blockquote(quoteLines.joined(separator: "\n"))
    }

    /// Collects the items of a list that starts with `first`; an indented line that starts no block continues the item above it.
    private static func parseList<Item>(_ lines: [String], at index: inout Int, first: Item, item parse: (String) -> Item?,
                                        continueItem: (inout Item, String) -> Void) -> [Item] {
        var items = [first]
        index += 1
        while index < lines.count {
            let next = lines[index]
            let nextTrimmed = next.trimmingCharacters(in: .whitespaces)
            if nextTrimmed.isEmpty { break }
            if let item = parse(next) {
                items.append(item)
                index += 1
            } else if (next.hasPrefix("  ") || next.hasPrefix("\t")),
                      !isBlockStarter(lines, at: index) {
                continueItem(&items[items.count - 1], nextTrimmed)
                index += 1
            } else {
                break
            }
        }
        return items
    }

    /// Collects contiguous non-blank lines until another block starts.
    private static func parseParagraph(_ lines: [String], at index: inout Int) -> CockpitMarkdownBlock {
        var paragraphLines = [lines[index].trimmingCharacters(in: .whitespaces)]
        index += 1
        while index < lines.count {
            let nextTrimmed = lines[index].trimmingCharacters(in: .whitespaces)
            if nextTrimmed.isEmpty || isBlockStarter(lines, at: index) { break }
            paragraphLines.append(nextTrimmed)
            index += 1
        }
        return .paragraph(paragraphLines.joined(separator: "\n"))
    }

    // MARK: - Block helpers

    /// The header cells when a table starts at `index`: a row followed by a delimiter row of the same width.
    private static func tableHeaders(_ lines: [String], at index: Int) -> [String]? {
        guard index + 1 < lines.count,
              let headers = parseTableRow(lines[index].trimmingCharacters(in: .whitespaces)),
              isTableSeparator(lines[index + 1].trimmingCharacters(in: .whitespaces), expectedColumns: headers.count) else { return nil }
        return headers
    }

    private static func isBlockStarter(_ lines: [String], at index: Int) -> Bool {
        let line = lines[index]
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if codeFence(trimmed) != nil || isHorizontalRule(trimmed) || parseHeading(trimmed) != nil { return true }
        if trimmed.hasPrefix(">") || parseBulletItem(line) != nil || parseOrderedItem(line) != nil { return true }
        return tableHeaders(lines, at: index) != nil
    }

    private static func codeFence(_ trimmed: String) -> String? {
        if trimmed.hasPrefix("```") { return "```" }
        if trimmed.hasPrefix("~~~") { return "~~~" }
        return nil
    }

    private static func isHorizontalRule(_ trimmed: String) -> Bool {
        let stripped = trimmed.replacingOccurrences(of: " ", with: "")
        guard stripped.count >= 3, let first = stripped.first, first == "-" || first == "*" || first == "_" else { return false }
        return stripped.allSatisfy { $0 == first }
    }

    private static func parseHeading(_ trimmed: String) -> (level: Int, text: String)? {
        var level = 0
        var idx = trimmed.startIndex
        while idx < trimmed.endIndex, trimmed[idx] == "#", level < 6 {
            level += 1
            idx = trimmed.index(after: idx)
        }
        guard level > 0, idx < trimmed.endIndex, trimmed[idx] == " " else { return nil }
        var title = String(trimmed[trimmed.index(after: idx)...]).trimmingCharacters(in: .whitespaces)
        while title.hasSuffix("#") { title.removeLast() }
        title = title.trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? nil : (level, title)
    }

    private static func parseBulletItem(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        for prefix in ["- ", "* ", "+ ", "• "] where trimmed.hasPrefix(prefix) {
            return String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    private static func parseOrderedItem(_ line: String) -> OrderedItem? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        var idx = trimmed.startIndex
        while idx < trimmed.endIndex, trimmed[idx].isNumber {
            idx = trimmed.index(after: idx)
        }
        guard idx > trimmed.startIndex, idx < trimmed.endIndex else { return nil }
        let delimiter = trimmed[idx]
        guard delimiter == "." || delimiter == ")" else { return nil }
        let afterDelimiter = trimmed.index(after: idx)
        guard afterDelimiter < trimmed.endIndex, trimmed[afterDelimiter] == " " else { return nil }
        let number = String(trimmed[..<idx])
        let text = String(trimmed[trimmed.index(after: afterDelimiter)...]).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : OrderedItem(number: number, text: text)
    }

    private static func parseTableRow(_ trimmed: String) -> [String]? {
        guard trimmed.contains("|") else { return nil }
        var body = trimmed
        if body.hasPrefix("|") { body.removeFirst() }
        if body.hasSuffix("|") && !body.hasSuffix("\\|") { body.removeLast() }

        var splitter = TableRowSplitter()
        for character in body { splitter.consume(character) }
        let cells = splitter.finish()
        return cells.count >= 2 ? cells : nil
    }

    /// Cuts one table row at its pipes, leaving those that are escaped or inside a code span in their cell.
    private struct TableRowSplitter {
        private var cells: [String] = []
        private var current = ""
        private var inCode = false
        private var escaped = false

        mutating func consume(_ character: Character) {
            if escaped {
                current.append(character)
                escaped = false
                return
            }
            switch character {
            case "\\":
                escaped = true
            case "`":
                inCode.toggle()
                current.append(character)
            case "|" where !inCode:
                endCell()
            default:
                current.append(character)
            }
        }

        mutating func finish() -> [String] {
            if escaped { current.append("\\") }
            endCell()
            return cells
        }

        private mutating func endCell() {
            cells.append(current.trimmingCharacters(in: .whitespaces))
            current = ""
        }
    }

    private static func isTableSeparator(_ trimmed: String, expectedColumns: Int) -> Bool {
        guard let cells = parseTableRow(trimmed), cells.count == expectedColumns else { return false }
        return cells.allSatisfy { cell in
            let core = cell.trimmingCharacters(in: .whitespaces)
            guard !core.isEmpty else { return false }
            let stripped = core.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            return !stripped.isEmpty && stripped.allSatisfy { $0 == "-" }
        }
    }

    private static func normalizeRow(_ cells: [String], columnCount: Int) -> [String] {
        if cells.count == columnCount { return cells }
        if cells.count < columnCount {
            return cells + Array(repeating: "", count: columnCount - cells.count)
        }
        var result = Array(cells.prefix(columnCount - 1))
        result.append(cells.dropFirst(columnCount - 1).joined(separator: " | "))
        return result
    }
}
