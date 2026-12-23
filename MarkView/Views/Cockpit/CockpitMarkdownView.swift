import SwiftUI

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

    private var bodyColor: Color { textColor ?? palette.text }

    @ViewBuilder private func blockView(_ block: CockpitMarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let title):
            headingView(level: level, title: title)

        case .paragraph(let body):
            inlineText(body, size: fontSize, weight: .regular, color: bodyColor)

        case .bulletList(let items):
            bulletListView(items)

        case .orderedList(let items):
            orderedListView(items)

        case .codeBlock(let language, let code):
            codeBlockView(language: language, code: code)

        case .blockquote(let content):
            blockquoteView(content)

        case .divider:
            Divider().overlay(palette.border)

        case .table(let headers, let rows):
            tableView(headers: headers, rows: rows)
        }
    }

    private func headingView(level: Int, title: String) -> some View {
        let size: CGFloat = level <= 1 ? fontSize + 3 : (level == 2 ? fontSize + 1.5 : fontSize + 0.5)
        return inlineText(title, size: size, weight: .semibold, color: bodyColor)
            .padding(.top, level <= 2 ? 4 : 2)
    }

    private func bulletListView(_ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in bulletRow(item) }
        }
    }

    private func bulletRow(_ item: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Text("•")
                .uiFont(size: fontSize, weight: .semibold)
                .foregroundColor(palette.accent)
                .frame(width: 10, alignment: .center)
            inlineText(item, size: fontSize, weight: .regular, color: bodyColor)
        }
    }

    private func orderedListView(_ items: [CockpitMarkdownBlock.OrderedItem]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in orderedRow(item) }
        }
    }

    private func orderedRow(_ item: CockpitMarkdownBlock.OrderedItem) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("\(item.number).")
                .uiFont(size: fontSize, weight: .semibold, design: .monospaced)
                .foregroundColor(palette.textDim)
                .frame(minWidth: 18, alignment: .trailing)
            inlineText(item.text, size: fontSize, weight: .regular, color: bodyColor)
        }
    }

    private func codeBlockView(language: String?, code: String) -> some View {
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
    }

    private func blockquoteView(_ content: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(palette.accent.opacity(0.7))
                .frame(width: 3)
            inlineText(content, size: fontSize, weight: .regular, color: palette.textDim)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private func tableView(headers: [String], rows: [[String]]) -> some View {
        let grid = tableGrid(headers: headers, rows: rows, compactColumns: Self.compactColumns(headers: headers, rows: rows))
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

    /// The columns whose header and cells are all short: they take their own width instead of sharing the rest.
    private static func compactColumns(headers: [String], rows: [[String]]) -> Set<Int> {
        Set(headers.indices.filter { col in
            let headerLen = headers[col].count
            let maxRowLen = rows.map { $0.indices.contains(col) ? $0[col].count : 0 }.max() ?? 0
            return max(headerLen, maxRowLen) <= 14
        })
    }

    private func tableGrid(headers: [String], rows: [[String]], compactColumns: Set<Int>) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
            tableRow(headers, isHeader: true, compactColumns: compactColumns)
                .background(palette.accent.opacity(0.10))

            ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                Divider().overlay(palette.border.opacity(0.55))
                tableRow(row, isHeader: false, compactColumns: compactColumns)
                    .background(rowIndex.isMultiple(of: 2) ? Color.clear : palette.text.opacity(0.03))
            }
        }
    }

    private func tableRow(_ cells: [String], isHeader: Bool, compactColumns: Set<Int>) -> some View {
        GridRow {
            ForEach(Array(cells.enumerated()), id: \.offset) { col, cell in
                tableCell(cell, isHeader: isHeader, compact: compactColumns.contains(col))
            }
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
