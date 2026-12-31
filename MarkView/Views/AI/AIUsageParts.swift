import SwiftUI

/// The colours of the AI Usage screen that are not the theme's: the values of a breakdown are told apart by a fixed set of
/// hues, in a fixed order, which stay the same in the chart, its legend and the table.
struct UsageColours {
    /// The values that have a colour of their own, in the order of the colours.
    let series: [UsageRowKey]
    let dark: Bool

    private static let darkSeries: [UInt32] = [0x338CED, 0xE76624, 0x00A888, 0xD28E05, 0xE24D8B, 0x0AAC23, 0x9887EF]
    private static let lightSeries: [UInt32] = [0x257DE0, 0xF47230, 0x00B894, 0xF2A600, 0xEE7FAC, 0x008A17, 0x6A4CE2]

    private static func colour(_ value: UInt32) -> Color { Color(ThemeColor(value)) }

    func colour(of key: UsageRowKey) -> Color {
        guard let index = series.firstIndex(of: key), index < UsageReport.colours else { return other }
        return Self.colour((dark ? Self.darkSeries : Self.lightSeries)[index])
    }

    /// Every value that has no colour of its own.
    var other: Color { Self.colour(dark ? 0x6F6F73 : 0x9A9AA0) }
    var grid: Color { Self.colour(dark ? 0x303030 : 0xE7E7E7) }
    var axis: Color { Self.colour(dark ? 0x474747 : 0xC2C2C2) }
    /// More was used than before, and less.
    var more: Color { Self.colour(dark ? 0xF18A59 : 0xB3470D) }
    var less: Color { Self.colour(dark ? 0x53C556 : 0x006C10) }
    /// The three parts of the tokens: one hue, three steps.
    var newInput: Color { Self.colour(dark ? 0x338CED : 0x257DE0) }
    var cached: Color { Self.colour(dark ? 0x1757AC : 0x0F4A96) }
    var output: Color { Self.colour(0x84B9F3) }
}

/// A row of choices of which one is taken.
struct UsageSegments<Value: Hashable>: View {
    @Environment(\.palette) private var palette
    let options: [(value: Value, title: String)]
    /// Nil when none of them is taken.
    let current: Value?
    let choose: (Value) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                Button { choose(option.value) } label: {
                    Text(option.title).uiFont(size: 11.5).lineLimit(1)
                        .padding(.horizontal, 9).padding(.vertical, 3)
                        .foregroundColor(option.value == current ? palette.onAccent : palette.text)
                        .background(option.value == current ? palette.accent : palette.bgInput)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(option.value == current ? .isSelected : [])
                if index < options.count - 1 { Rectangle().fill(palette.border).frame(width: 1).frame(maxHeight: .infinity) }
            }
        }
        .fixedSize()
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(palette.border, lineWidth: 1))
    }
}

/// A box of the screen: the chart, the breakdown, the chats.
struct UsagePanel<Content: View>: View {
    @Environment(\.palette) private var palette
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) { content() }
            .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 8)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(palette.bgSidebar)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border, lineWidth: 1))
            .cornerRadius(6)
    }
}

/// Something to press that reads as a link.
struct UsageLink: View {
    @Environment(\.palette) private var palette
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { Text(title).uiFont(size: 12).foregroundColor(palette.accent).lineLimit(1) }
            .buttonStyle(.plain)
    }
}

/// A plain button of the screen's bars.
struct UsageButton: View {
    @Environment(\.palette) private var palette
    let title: String
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).uiFont(size: 11.5).lineLimit(1)
                .padding(.horizontal, 10).padding(.vertical, 3)
                .foregroundColor(prominent ? palette.onAccent : palette.text)
                .background(prominent ? palette.accent : palette.bgInput)
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(palette.border, lineWidth: 1))
                .cornerRadius(5)
        }
        .buttonStyle(.plain)
    }
}

/// Lays its views side by side in widths that keep the given proportions, all as tall as the tallest.
struct UsageWeightedRow: Layout {
    var weights: [CGFloat]
    var spacing: CGFloat = 10

    private func widths(in width: CGFloat, count: Int) -> [CGFloat] {
        let weights = (0..<count).map { $0 < self.weights.count ? self.weights[$0] : 1 }
        let free = max(0, width - spacing * CGFloat(max(0, count - 1)))
        let whole = max(weights.reduce(0, +), 0.001)
        return weights.map { free * $0 / whole }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 900
        let widths = widths(in: width, count: subviews.count)
        let height = zip(subviews, widths).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (subview, width) in zip(subviews, widths(in: bounds.width, count: subviews.count)) {
            subview.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + spacing
        }
    }
}

/// A sentence of the screen, set from its pieces.
struct UsagePhrases: View {
    @Environment(\.palette) private var palette
    let phrases: [UsagePhrase]
    let colours: UsageColours
    var size: CGFloat = 12.5

    var body: some View {
        phrases.reduce(Text("")) { $0 + styled($1) }
            .uiFont(size: size).foregroundColor(palette.text).lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
    }

    private func styled(_ phrase: UsagePhrase) -> Text {
        switch phrase.tone {
        case .plain: return Text(phrase.text)
        case .strong: return Text(phrase.text).fontWeight(.semibold).foregroundColor(palette.textBright)
        case .more: return Text(phrase.text).fontWeight(.semibold).foregroundColor(colours.more)
        case .less: return Text(phrase.text).fontWeight(.semibold).foregroundColor(colours.less)
        case .same: return Text(phrase.text).fontWeight(.semibold).foregroundColor(palette.textDim)
        }
    }
}

/// How a figure stands against the stretch before, as an arrow and a percentage.
struct UsageChangeMark: View {
    @Environment(\.palette) private var palette
    let change: UsageChange
    let colours: UsageColours

    var body: some View {
        switch change {
        case .new: Text("new").foregroundColor(palette.textDim)
        case .same: Text("=").foregroundColor(palette.textDim)
        case .more(let percent): Text("▲ \(percent)%").foregroundColor(colours.more)
        case .less(let percent): Text("▼ \(percent)%").foregroundColor(colours.less)
        }
    }
}
