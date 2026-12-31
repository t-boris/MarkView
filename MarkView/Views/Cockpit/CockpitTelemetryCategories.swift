import MarkViewCore
import SwiftUI

/// Where the run's time, tokens and requests went, by category of work.
extension CockpitTelemetryPanel {
    // MARK: Category Breakdown (Design vs Coding vs Testing vs Review vs Fixes vs Delivery)

    func categorySection(_ data: CockpitRunTelemetry, metric: CockpitRunTelemetry.Metric) -> some View {
        let rows = sortedCategories(data.byCategory, by: metric)
        let hasMetricSum = rows.contains { $0.share(for: metric) > 0 }
        let totalSteps = max(1, rows.reduce(0) { $0 + $1.stepCount })
        // With nothing measured for the metric, the planned steps give the share.
        let weight: (CockpitRunTelemetry.CategoryBreakdown) -> Double = { row in
            hasMetricSum ? row.share(for: metric) : (Double(row.stepCount) / Double(totalSteps))
        }

        return VStack(alignment: .leading, spacing: 8) {
            categoryHeading(hasMetricSum ? "Share by \(metric.rawValue.lowercased())" : "Share by planned steps")
            categoryBar(rows, weight: weight)

            // Category detail rows
            VStack(spacing: 5) {
                ForEach(rows) { row in
                    categoryRow(row, weight: weight(row))
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(CockpitGlass.face))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(CockpitGlass.line, lineWidth: 1))
    }

    private func sortedCategories(_ categories: [CockpitRunTelemetry.CategoryBreakdown],
                                  by metric: CockpitRunTelemetry.Metric) -> [CockpitRunTelemetry.CategoryBreakdown] {
        categories.sorted { lhs, rhs in
            let lShare = lhs.share(for: metric)
            let rShare = rhs.share(for: metric)
            if lShare != rShare { return lShare > rShare }
            if lhs.durationSeconds != rhs.durationSeconds { return lhs.durationSeconds > rhs.durationSeconds }
            return lhs.stepCount > rhs.stepCount
        }
    }

    private func categoryHeading(_ basis: String) -> some View {
        HStack {
            Text("WHERE RESOURCES GO")
                .uiFont(size: 9.5, weight: .semibold, design: .monospaced)
                .tracking(1.1)
                .foregroundColor(CockpitGlass.dim)
            Spacer()
            Text(basis)
                .uiFont(size: 10)
                .foregroundColor(CockpitGlass.dim)
        }
    }

    /// Stacked proportional bar.
    private func categoryBar(_ rows: [CockpitRunTelemetry.CategoryBreakdown],
                             weight: @escaping (CockpitRunTelemetry.CategoryBreakdown) -> Double) -> some View {
        GeometryReader { geo in
            HStack(spacing: 2) {
                ForEach(rows) { row in
                    categorySegment(row, weight: weight(row),
                                    available: geo.size.width - CGFloat(max(0, rows.count - 1)) * 2)
                }
            }
        }
        .frame(height: 10)
        .background(RoundedRectangle(cornerRadius: 4).fill(CockpitGlass.face))
    }

    @ViewBuilder private func categorySegment(_ row: CockpitRunTelemetry.CategoryBreakdown, weight: Double, available: CGFloat) -> some View {
        if weight > 0.005 {
            RoundedRectangle(cornerRadius: 3)
                .fill(color(for: row.category))
                .frame(width: max(4, available * CGFloat(weight)))
                .help("\((row.category ?? .notStated).title): \(Int((weight * 100).rounded()))%")
        }
    }

    private func categoryRow(_ row: CockpitRunTelemetry.CategoryBreakdown, weight: Double) -> some View {
        HStack(spacing: 8) {
            categoryName(row)
            Spacer(minLength: 8)
            categoryFigure(CockpitFormat.duration(row.durationSeconds), tint: CockpitGlass.dim, width: 62)
            categoryFigure(row.requests > 0 ? "\(row.requests) req" : "—", tint: CockpitGlass.dim, width: 58)
            categoryFigure(row.tokens > 0 ? CockpitRunTelemetry.formatTokens(row.tokens) : "—", tint: CockpitGlass.text, width: 64)
            Text("\(Int((weight * 100).rounded()))%")
                .uiFont(size: 11, weight: .semibold, design: .monospaced)
                .foregroundColor(color(for: row.category))
                .frame(width: 38, alignment: .trailing)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private func categoryName(_ row: CockpitRunTelemetry.CategoryBreakdown) -> some View {
        Circle().fill(color(for: row.category)).frame(width: 8, height: 8)
        Image(systemName: (row.category ?? .notStated).icon)
            .font(.system(size: 10))
            .foregroundColor(color(for: row.category))
            .frame(width: 14)
        Text((row.category ?? .notStated).title)
            .uiFont(size: 11.5, weight: .medium)
            .foregroundColor(CockpitGlass.text)
        Text("\(row.stepCount) \(row.stepCount == 1 ? "step" : "steps")")
            .uiFont(size: 10.5)
            .foregroundColor(CockpitGlass.dim)
    }

    private func categoryFigure(_ text: String, tint: Color, width: CGFloat) -> some View {
        Text(text)
            .uiFont(size: 11, design: .monospaced)
            .foregroundColor(tint)
            .frame(width: width, alignment: .trailing)
    }
}
