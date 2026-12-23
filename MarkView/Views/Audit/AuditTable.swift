import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// A plain table of the Audit tab: a text column that takes the free width, then right-aligned number columns.
struct AuditTable: View {
    enum Column {
        case text(String), number(String)

        var title: String {
            switch self {
            case .text(let title), .number(let title): return title
            }
        }

        var isNumber: Bool {
            if case .number = self { return true }
            return false
        }
    }

    struct Row: Identifiable {
        let id: String
        let cells: [String]
        /// Column index -> how far its number is past the threshold.
        var levels: [Int: AuditLevel] = [:]
    }

    @Environment(\.palette) private var palette
    let columns: [Column]
    let rows: [Row]
    var monospacedFirst = false
    /// "Make a finding" at the end of a row.
    var mark: ((String) -> Void)?
    var open: ((String) -> Void)?

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            line(columns.map(\.title), levels: [:], header: true).padding(.trailing, mark == nil ? 0 : 26)
            ForEach(rows) { row in
                if let open {
                    HStack(spacing: 0) {
                        Button { open(row.id) } label: { line(row.cells, levels: row.levels, header: false) }.buttonStyle(.plain)
                        if let mark {
                            Button { mark(row.id) } label: {
                                Image(systemName: "plus.circle").uiFont(size: 12).foregroundColor(palette.textDim).frame(width: 26, height: 22)
                            }
                            .buttonStyle(.plain).help("Make a finding").accessibilityLabel("Make a finding: \(row.cells.prefix(2).joined(separator: " "))")
                        }
                    }
                } else {
                    line(row.cells, levels: row.levels, header: false)
                }
            }
        }
    }

    private func line(_ cells: [String], levels: [Int: AuditLevel], header: Bool) -> some View {
        HStack(spacing: 12) {
            ForEach(Array(cells.enumerated()), id: \.offset) { index, cell in
                let column = index < columns.count ? columns[index] : .number("")
                Text(cell)
                    .uiFont(size: header ? 11 : 12, weight: levels[index] == .high ? .semibold : .regular,
                            design: !header && index == 0 && monospacedFirst ? .monospaced : .default)
                    .foregroundColor(color(header: header, level: levels[index], first: index == 0))
                    .lineLimit(1).truncationMode(.middle).monospacedDigit()
                    .frame(minWidth: column.isNumber ? width(of: column) : nil, maxWidth: column.isNumber ? width(of: column) : .infinity,
                           alignment: column.isNumber ? .trailing : .leading)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { Rectangle().fill(palette.border.opacity(header ? 1 : 0.5)).frame(height: 1) }
    }

    /// A number column is as wide as its title needs, so "Complexity >10" is not cut.
    private func width(of column: Column) -> CGFloat {
        max(58, CGFloat(column.title.count) * 6.4 + 6)
    }

    private func color(header: Bool, level: AuditLevel?, first: Bool) -> Color {
        if header { return palette.textDim }
        switch level {
        case .high: return palette.red
        case .warning: return palette.yellow
        case .ok, nil: return first && monospacedFirst ? palette.blue : palette.text
        }
    }
}
