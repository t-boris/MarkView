import SwiftUI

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
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                index += 1
                continue
            }

            // Fenced code block (``` or ~~~)
            if let fence = codeFence(trimmed) {
                let lang = String(trimmed.dropFirst(fence.count)).trimmingCharacters(in: .whitespaces)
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
                blocks.append(.codeBlock(language: lang.isEmpty ? nil : lang, code: codeLines.joined(separator: "\n")))
                continue
            }

            // Horizontal rule (---, ***, ___)
            if isHorizontalRule(trimmed) {
                blocks.append(.divider)
                index += 1
                continue
            }

            // ATX heading (# ... ######)
            if let heading = parseHeading(trimmed) {
                blocks.append(.heading(level: heading.level, text: heading.text))
                index += 1
                continue
            }

            // GFM pipe table: header line + delimiter line (|---|---|) + body rows
            if index + 1 < lines.count,
               let headers = parseTableRow(trimmed),
               isTableSeparator(lines[index + 1].trimmingCharacters(in: .whitespaces), expectedColumns: headers.count) {
                var rows: [[String]] = []
                index += 2
                while index < lines.count {
                    let rowTrimmed = lines[index].trimmingCharacters(in: .whitespaces)
                    if rowTrimmed.isEmpty || !rowTrimmed.contains("|") { break }
                    guard let cells = parseTableRow(rowTrimmed) else { break }
                    rows.append(normalizeRow(cells, columnCount: headers.count))
                    index += 1
                }
                blocks.append(.table(headers: headers, rows: rows))
                continue
            }

            // Blockquote (> ...)
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while index < lines.count {
                    let qTrimmed = lines[index].trimmingCharacters(in: .whitespaces)
                    guard qTrimmed.hasPrefix(">") else { break }
                    var content = String(qTrimmed.dropFirst())
                    if content.hasPrefix(" ") { content.removeFirst() }
                    quoteLines.append(content)
                    index += 1
                }
                blocks.append(.blockquote(quoteLines.joined(separator: "\n")))
                continue
            }

            // Bullet list (-, *, +, •)
            if let firstItem = parseBulletItem(line) {
                var items = [firstItem]
                index += 1
                while index < lines.count {
                    let next = lines[index]
                    let nextTrimmed = next.trimmingCharacters(in: .whitespaces)
                    if nextTrimmed.isEmpty { break }
                    if let item = parseBulletItem(next) {
                        items.append(item)
                        index += 1
                    } else if (next.hasPrefix("  ") || next.hasPrefix("\t")),
                              !isBlockStarter(lines, at: index) {
                        items[items.count - 1] += " " + nextTrimmed
                        index += 1
                    } else {
                        break
                    }
                }
                blocks.append(.bulletList(items))
                continue
            }

            // Ordered list (1. ..., 2) ...)
            if let firstOrdered = parseOrderedItem(line) {
                var items = [firstOrdered]
                index += 1
                while index < lines.count {
                    let next = lines[index]
                    let nextTrimmed = next.trimmingCharacters(in: .whitespaces)
                    if nextTrimmed.isEmpty { break }
                    if let item = parseOrderedItem(next) {
                        items.append(item)
                        index += 1
                    } else if (next.hasPrefix("  ") || next.hasPrefix("\t")),
                              !isBlockStarter(lines, at: index) {
                        let last = items[items.count - 1]
                        items[items.count - 1] = OrderedItem(number: last.number, text: last.text + " " + nextTrimmed)
                        index += 1
                    } else {
                        break
                    }
                }
                blocks.append(.orderedList(items))
                continue
            }

            // Paragraph: collect contiguous non-blank lines until another block starts
            var paragraphLines = [trimmed]
            index += 1
            while index < lines.count {
                let nextTrimmed = lines[index].trimmingCharacters(in: .whitespaces)
                if nextTrimmed.isEmpty || isBlockStarter(lines, at: index) { break }
                paragraphLines.append(nextTrimmed)
                index += 1
            }
            blocks.append(.paragraph(paragraphLines.joined(separator: "\n")))
        }

        return blocks
    }

    // MARK: - Block helpers

    private static func isBlockStarter(_ lines: [String], at index: Int) -> Bool {
        let line = lines[index]
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if codeFence(trimmed) != nil || isHorizontalRule(trimmed) || parseHeading(trimmed) != nil { return true }
        if trimmed.hasPrefix(">") || parseBulletItem(line) != nil || parseOrderedItem(line) != nil { return true }
        if index + 1 < lines.count,
           let headers = parseTableRow(trimmed),
           isTableSeparator(lines[index + 1].trimmingCharacters(in: .whitespaces), expectedColumns: headers.count) {
            return true
        }
        return false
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

        var cells: [String] = []
        var current = ""
        var inCode = false
        var escaped = false
        for ch in body {
            if escaped {
                current.append(ch)
                escaped = false
                continue
            }
            if ch == "\\" {
                escaped = true
                continue
            }
            if ch == "`" {
                inCode.toggle()
                current.append(ch)
                continue
            }
            if ch == "|" && !inCode {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
        }
        if escaped { current.append("\\") }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells.count >= 2 ? cells : nil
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

/// Native SwiftUI renderer for Markdown content in Cockpit (step reports, assignments, and supervisor answers).
struct CockpitMarkdownView: View {
    let text: String
    var fontSize: CGFloat = 12
    var textColor: Color? = nil

    @Environment(\.palette) private var palette

    var body: some View {
        let blocks = CockpitMarkdownBlock.parse(text)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    @ViewBuilder private func blockView(_ block: CockpitMarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let title):
            let size: CGFloat = level <= 1 ? fontSize + 3 : (level == 2 ? fontSize + 1.5 : fontSize + 0.5)
            inlineText(title, size: size, weight: .semibold, color: textColor ?? palette.text)
                .padding(.top, level <= 2 ? 4 : 2)

        case .paragraph(let body):
            inlineText(body, size: fontSize, weight: .regular, color: textColor ?? palette.text)

        case .bulletList(let items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .top, spacing: 7) {
                        Text("•")
                            .uiFont(size: fontSize, weight: .semibold)
                            .foregroundColor(palette.accent)
                            .frame(width: 10, alignment: .center)
                        inlineText(item, size: fontSize, weight: .regular, color: textColor ?? palette.text)
                    }
                }
            }

        case .orderedList(let items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .top, spacing: 6) {
                        Text("\(item.number).")
                            .uiFont(size: fontSize, weight: .semibold, design: .monospaced)
                            .foregroundColor(palette.textDim)
                            .frame(minWidth: 18, alignment: .trailing)
                        inlineText(item.text, size: fontSize, weight: .regular, color: textColor ?? palette.text)
                    }
                }
            }

        case .codeBlock(let language, let code):
            VStack(alignment: .leading, spacing: 4) {
                if let language, !language.isEmpty {
                    Text(language.uppercased())
                        .uiFont(size: 9, weight: .semibold, design: .monospaced)
                        .foregroundColor(palette.textDim)
                }
                ScrollView(.horizontal, showsIndicators: true) {
                    Text(code)
                        .uiFont(size: max(11, fontSize - 0.5), design: .monospaced)
                        .foregroundColor(palette.text)
                        .fixedSize(horizontal: true, vertical: true)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6).fill(palette.bg.opacity(0.75)))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border, lineWidth: 1))

        case .blockquote(let content):
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(palette.accent.opacity(0.7))
                    .frame(width: 3)
                inlineText(content, size: fontSize, weight: .regular, color: palette.textDim)
            }
            .padding(.vertical, 2)

        case .divider:
            Divider().overlay(palette.border)

        case .table(let headers, let rows):
            tableView(headers: headers, rows: rows)
        }
    }

    @ViewBuilder private func tableView(headers: [String], rows: [[String]]) -> some View {
        let compactColumns: Set<Int> = Set(headers.indices.filter { col in
            let headerLen = headers[col].count
            let maxRowLen = rows.map { $0.indices.contains(col) ? $0[col].count : 0 }.max() ?? 0
            return max(headerLen, maxRowLen) <= 14
        })
        let grid = Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow {
                ForEach(Array(headers.enumerated()), id: \.offset) { col, header in
                    tableCell(header, isHeader: true, compact: compactColumns.contains(col))
                }
            }
            .background(palette.accent.opacity(0.10))

            ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                Divider().overlay(palette.border.opacity(0.55))
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { col, cell in
                        tableCell(cell, isHeader: false, compact: compactColumns.contains(col))
                    }
                }
                .background(rowIndex.isMultiple(of: 2) ? Color.clear : palette.text.opacity(0.03))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(palette.bg.opacity(0.45)))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border, lineWidth: 1))

        if headers.count > 6 {
            ScrollView(.horizontal, showsIndicators: true) {
                grid.frame(minWidth: CGFloat(headers.count) * 140)
            }
        } else {
            grid
        }
    }

    @ViewBuilder private func tableCell(_ content: String, isHeader: Bool, compact: Bool) -> some View {
        let view = inlineText(
            content.isEmpty ? "—" : content,
            size: max(11, fontSize - 0.5),
            weight: isHeader ? .semibold : .regular,
            color: isHeader ? palette.text : (textColor ?? palette.text)
        )
        .padding(.horizontal, 8)
        .padding(.vertical, 6)

        if compact {
            view.fixedSize(horizontal: true, vertical: false)
                .frame(alignment: .topLeading)
        } else {
            view.frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private func inlineText(_ raw: String, size: CGFloat, weight: Font.Weight, color: Color) -> some View {
        Text(Self.attributedInline(raw, palette: palette))
            .uiFont(size: size, weight: weight)
            .foregroundColor(color)
            .fixedSize(horizontal: false, vertical: true)
    }

    static func attributedInline(_ raw: String, palette: AppPalette) -> AttributedString {
        guard var attributed = try? AttributedString(
            markdown: raw,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) else {
            return AttributedString(raw)
        }
        for run in attributed.runs {
            if let intent = run[AttributeScopes.FoundationAttributes.InlinePresentationIntentAttribute.self],
               intent.contains(.code) {
                attributed[run.range][AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = palette.cyan
                attributed[run.range][AttributeScopes.SwiftUIAttributes.BackgroundColorAttribute.self] = palette.bg.opacity(0.75)
            }
        }
        return attributed
    }
}
