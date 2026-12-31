import SwiftUI

/// The chart of the AI Usage screen: one stacked bar for every day, week or month of the period, in the measure chosen, the
/// values of the breakdown one above the other in their colours. Pointing at a bar says what it holds.
struct AIUsageChart: View {
    @Environment(\.palette) private var palette
    let report: UsageReport
    let colours: UsageColours
    let step: UsageStep
    let name: (UsageRowKey) -> String
    let choose: (UsageStep) -> Void
    @State private var pointed: Int?

    private static let height: CGFloat = 190
    private static let left: CGFloat = 56, right: CGFloat = 6, top: CGFloat = 8, bottom: CGFloat = 20
    private static let tipWidth: CGFloat = 230

    /// One bar as it is drawn: the values that have a colour, in the order of the colours, and the rest together.
    private struct Column {
        var label: String
        var parts: [(key: UsageRowKey, value: Double)]
        var other: Double

        var total: Double { parts.reduce(other) { $0 + $1.value } }
    }

    private var measure: UsageMeasure { report.query.measure }

    private var columns: [Column] {
        let coloured = Set(report.series)
        return report.bars.map { bar in
            var other = 0.0
            for (key, sum) in bar.parts where !coloured.contains(key) { other += measure.value(of: sum) }
            let parts = report.series.compactMap { key in
                bar.parts[key].map { (key: key, value: measure.value(of: $0)) }
            }.filter { $0.value > 0 }
            return Column(label: bar.label, parts: parts, other: other)
        }
    }

    var body: some View {
        let columns = columns
        let shown = report.series.filter { key in columns.contains { $0.parts.contains { $0.key == key } } }
        let hasOther = columns.contains { $0.other > 0 }
        UsagePanel {
            HStack(spacing: 10) {
                Text(title).uiFont(size: 12).foregroundColor(palette.textDim)
                Spacer(minLength: 8)
                UsageSegments(options: UsageStep.allCases.map { ($0, $0.title) }, current: step, choose: choose)
            }
            legend(shown, hasOther: hasOther)
            plot(columns)
        }
    }

    private var title: String {
        let what = measure == .tokens ? "Tokens" : (measure == .requests ? "Requests" : "Assistant time")
        return "\(what) a \(step.rawValue) by \(report.query.by.title.lowercased())"
    }

    private func legend(_ shown: [UsageRowKey], hasOther: Bool) -> some View {
        AIUsageFlow(spacing: 14, lineSpacing: 4) {
            ForEach(shown, id: \.self) { key in legendItem(colours.colour(of: key), name(key)) }
            if hasOther { legendItem(colours.other, "Other") }
        }
    }

    private func legendItem(_ colour: Color, _ text: String) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(colour).frame(width: 9, height: 9)
            Text(text).uiFont(size: 11.5).foregroundColor(palette.text).lineLimit(1)
        }
    }

    // MARK: - The plot

    private func plot(_ columns: [Column]) -> some View {
        let marks = Self.ticks(top: columns.map(\.total).max() ?? 0, measure: measure)
        let ceiling = max(marks.last ?? 1, 0.000_001)
        return GeometryReader { geometry in
            let width = geometry.size.width
            let slot = columns.isEmpty ? 0 : (width - Self.left - Self.right) / CGFloat(columns.count)
            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    draw(columns, marks: marks, ceiling: ceiling, in: &context, size: size)
                }
                if let pointed, columns.indices.contains(pointed) {
                    tip(columns[pointed])
                        .offset(x: tipPlace(pointed, slot: slot, width: width), y: Self.top + 6)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    let index = slot > 0 ? Int(((point.x - Self.left) / slot).rounded(.down)) : -1
                    let inside = point.x >= Self.left && point.y >= Self.top && point.y <= Self.height - Self.bottom
                    pointed = inside && columns.indices.contains(index) ? index : nil
                case .ended:
                    pointed = nil
                }
            }
        }
        .frame(height: Self.height)
        .accessibilityElement()
        .accessibilityLabel(title)
        .accessibilityValue("The table below holds the same figures.")
    }

    private func tipPlace(_ index: Int, slot: CGFloat, width: CGFloat) -> CGFloat {
        let after = Self.left + slot * CGFloat(index + 1) + 8
        guard after + Self.tipWidth > width else { return after }
        return max(8, Self.left + slot * CGFloat(index) - Self.tipWidth - 8)
    }

    private func draw(_ columns: [Column], marks: [Double], ceiling: Double, in context: inout GraphicsContext, size: CGSize) {
        let plotWidth = size.width - Self.left - Self.right
        let plotHeight = size.height - Self.top - Self.bottom
        guard plotWidth > 0, plotHeight > 0 else { return }
        let ink = palette.textDim
        for mark in marks {
            let y = Self.top + plotHeight - CGFloat(mark / ceiling) * plotHeight
            var line = Path()
            line.move(to: CGPoint(x: Self.left, y: y))
            line.addLine(to: CGPoint(x: size.width - Self.right, y: y))
            context.stroke(line, with: .color(mark == 0 ? colours.axis : colours.grid), lineWidth: 1)
            let label = mark == 0 ? "0" : Self.tickLabel(mark, measure: measure)
            context.draw(Text(label).font(.system(size: 11)).monospacedDigit().foregroundColor(ink),
                         at: CGPoint(x: Self.left - 6, y: y), anchor: .trailing)
        }
        guard !columns.isEmpty else { return }
        let slot = plotWidth / CGFloat(columns.count)
        let bar = max(3, min(24, slot - 4))
        let every = Int((Double(columns.count) / 12).rounded(.up))
        for (index, column) in columns.enumerated() {
            let x = Self.left + slot * CGFloat(index) + (slot - bar) / 2
            if index == pointed {
                let hit = CGRect(x: Self.left + slot * CGFloat(index), y: Self.top, width: slot, height: plotHeight)
                context.fill(Path(hit), with: .color(palette.text.opacity(0.06)))
            }
            var stack = column.parts.map { (colour: colours.colour(of: $0.key), value: $0.value) }
            if column.other > 0 { stack.append((colours.other, column.other)) }
            var y = Self.top + plotHeight
            for (place, part) in stack.enumerated() {
                let height = CGFloat(part.value / ceiling) * plotHeight
                let last = place == stack.count - 1
                // A gap of the surface between two values; the last one ends rounded.
                let gap: CGFloat = last ? 0 : 2
                let drawn = max(0.5, height - gap)
                let rect = CGRect(x: x, y: y - height + gap, width: bar, height: drawn)
                if last, drawn > 4, bar > 8 {
                    var path = Path()
                    path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
                    path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + 4))
                    path.addQuadCurve(to: CGPoint(x: rect.minX + 4, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
                    path.addLine(to: CGPoint(x: rect.maxX - 4, y: rect.minY))
                    path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + 4), control: CGPoint(x: rect.maxX, y: rect.minY))
                    path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                    path.closeSubpath()
                    context.fill(path, with: .color(part.colour))
                } else {
                    context.fill(Path(rect), with: .color(part.colour))
                }
                y -= height
            }
            if every > 0, index % every == 0 {
                let label = column.label.hasPrefix("Week of ") ? String(column.label.dropFirst(8)) : column.label
                context.draw(Text(label).font(.system(size: 11)).monospacedDigit().foregroundColor(ink),
                             at: CGPoint(x: Self.left + slot * CGFloat(index) + slot / 2, y: size.height - 8), anchor: .center)
            }
        }
    }

    private func tip(_ column: Column) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(column.label + " · " + UsageFormat.amount(column.total, in: measure))
                .uiFont(size: 12, weight: .semibold).foregroundColor(palette.textBright)
            ForEach(Array(column.parts.enumerated()), id: \.offset) { _, part in
                tipRow(colours.colour(of: part.key), name(part.key), part.value)
            }
            if column.other > 0 { tipRow(colours.other, "Other", column.other) }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .frame(width: Self.tipWidth, alignment: .leading)
        .background(palette.bgInput)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border, lineWidth: 1))
        .cornerRadius(6)
        .shadow(color: .black.opacity(0.35), radius: 9, y: 6)
    }

    private func tipRow(_ colour: Color, _ text: String, _ value: Double) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(colour).frame(width: 8, height: 8)
            Text(text).uiFont(size: 12).foregroundColor(palette.text).lineLimit(1)
            Spacer(minLength: 8)
            Text(UsageFormat.amount(value, in: measure)).uiFont(size: 12, weight: .medium).foregroundColor(palette.textBright).monospacedDigit()
        }
    }

    // MARK: - The scale

    /// The lines of the scale: about four round steps from nothing to a little above the tallest bar.
    static func ticks(top: Double, measure: UsageMeasure) -> [Double] {
        guard top > 0 else { return [0, 1] }
        let rough = top / 4
        let power = pow(10, (log10(rough)).rounded(.down))
        var step = [1, 2, 2.5, 5, 10].map { $0 * power }.first { $0 >= rough } ?? rough
        switch measure {
        case .time: step = [60, 300, 600, 1800, 3600, 7200, 14_400, 28_800, 86_400, 172_800].first { $0 >= rough } ?? step
        case .requests: step = max(1, step.rounded(.up))
        case .tokens: break
        }
        var marks: [Double] = []
        var value = 0.0
        while value < top + step * 0.999 {
            marks.append(value)
            value += step
        }
        return marks
    }

    /// "20M" for 20.0M and "1 h" for 1 h 00 m: a line of the scale is a round figure.
    static func tickLabel(_ mark: Double, measure: UsageMeasure) -> String {
        UsageFormat.amount(mark, in: measure).replacingOccurrences(of: ".0", with: "").replacingOccurrences(of: " 00 m", with: "")
    }
}

/// Lays its views in lines, left to right, starting a new line when one is full.
struct AIUsageFlow: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 4

    private func lines(_ subviews: Subviews, width: CGFloat) -> (places: [CGPoint], size: CGSize) {
        var places: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            places.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return (places, CGSize(width: widest, height: y + lineHeight))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        lines(subviews, width: proposal.width ?? .greatestFiniteMagnitude).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let places = lines(subviews, width: bounds.width).places
        for (subview, place) in zip(subviews, places) {
            subview.place(at: CGPoint(x: bounds.minX + place.x, y: bounds.minY + place.y), proposal: .unspecified)
        }
    }
}
