import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The small pieces every Audit screen is built from: a titled panel, a tag, the colours of levels and rule groups.
struct AuditPanel<Content: View>: View {
    @Environment(\.palette) private var palette
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !title.isEmpty {
                Text(title.uppercased()).uiFont(size: 10, weight: .semibold).foregroundColor(palette.textDim)
            }
            content()
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .topLeading)
        .background(palette.bgSidebar)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.border, lineWidth: 1))
        .cornerRadius(8)
    }
}

struct AuditTag: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text).uiFont(size: 10, weight: .medium).foregroundColor(color).lineLimit(1)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(color.opacity(0.16)).cornerRadius(4)
    }
}

extension AppPalette {
    func color(of group: AuditRuleGroup) -> Color {
        switch group {
        case .safety: return red
        case .architecture: return purple
        case .cleanCode: return yellow
        case .redundancy: return cyan
        case .documentation: return textDim
        }
    }

    func color(of level: AuditLevel) -> Color {
        switch level {
        case .high: return red
        case .warning: return yellow
        case .ok: return green
        }
    }
}

/// One problem as a row: the dot of its level, what it is, where, why, and the line of code.
struct AuditProblemRow<Actions: View>: View {
    @Environment(\.palette) private var palette
    let problem: AuditProblem
    let component: String
    var label: String?
    var showWhy = true
    let open: () -> Void
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(palette.color(of: problem.level)).frame(width: 8, height: 8).padding(.top, 5)
            VStack(alignment: .leading, spacing: 4) {
                Text(label ?? problem.title).uiFont(size: 13).foregroundColor(palette.textBright)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                tags
                if showWhy {
                    Text(problem.rule.why).uiFont(size: 11.5).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
                }
                if !problem.snippet.isEmpty {
                    Text(problem.snippet).uiFont(size: 11.5, design: .monospaced).foregroundColor(palette.text).lineLimit(1)
                        .padding(.horizontal, 8).padding(.vertical, 5).frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.bgInput).cornerRadius(5)
                }
            }
            Spacer(minLength: 8)
            actions()
        }
        .padding(.vertical, 9)
    }

    /// The kind, the component and the place, which opens the code.
    private var tags: some View {
        HStack(spacing: 5) {
            AuditTag(text: problem.group.title, color: palette.color(of: problem.group))
            AuditTag(text: component, color: palette.blue)
            Button(action: open) {
                Text(problem.place).uiFont(size: 11, design: .monospaced).foregroundColor(palette.accent).lineLimit(1).truncationMode(.middle)
            }
            .buttonStyle(.plain).help("Show the place in the code")
        }
    }
}

/// A horizontal bar with its name and number, for "open, by kind".
struct AuditBar: View {
    @Environment(\.palette) private var palette
    let name: String
    let value: Int
    let largest: Int
    let color: Color

    var body: some View {
        HStack(spacing: 8) {
            Text(name).uiFont(size: 12).foregroundColor(palette.text).frame(width: 104, alignment: .leading)
            GeometryReader { area in
                ZStack(alignment: .leading) {
                    Capsule().fill(palette.bgInput)
                    Capsule().fill(color).frame(width: largest > 0 ? max(value > 0 ? 3 : 0, area.size.width * CGFloat(value) / CGFloat(largest)) : 0)
                }
            }
            .frame(height: 6)
            Text(value.formatted()).uiFont(size: 12).foregroundColor(palette.textBright).monospacedDigit().frame(width: 44, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("\(name): \(value)")
    }
}

/// One page of a long list and the controls that move through it: a list of thousands draws fifty rows at a time.
struct AuditPager: View {
    static let size = 50
    @Environment(\.palette) private var palette
    let count: Int
    @Binding var page: Int
    /// Rows a page; a narrow panel shows fewer.
    var size = AuditPager.size

    /// The rows of `items` on `page`; a page past the end is the last one.
    static func rows<Item>(of items: [Item], page: Int, size: Int = AuditPager.size) -> ArraySlice<Item> {
        let first = min(max(0, page), lastPage(of: items.count, size: size)) * size
        return items[first..<min(items.count, first + size)]
    }

    static func lastPage(of count: Int, size: Int = AuditPager.size) -> Int { max(0, (count - 1) / size) }

    var body: some View {
        let last = Self.lastPage(of: count, size: size)
        let current = min(max(0, page), last)
        if count > size {
            HStack(spacing: 8) {
                Text("\((current * size + 1).formatted())–\(min(count, (current + 1) * size).formatted()) of \(count.formatted())")
                    .uiFont(size: 11).foregroundColor(palette.textDim).monospacedDigit()
                Spacer()
                if size >= Self.size { Button("First") { page = 0 }.controlSize(.small).disabled(current == 0) }
                Button("Previous") { page = current - 1 }.controlSize(.small).disabled(current == 0)
                Button("Next") { page = current + 1 }.controlSize(.small).disabled(current == last)
            }
            .padding(.top, 6)
        }
    }
}
