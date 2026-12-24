import SwiftUI

// MARK: - Summary

struct CycleSummaryView: View {
    @Environment(\.palette) private var palette
    let report: CycleKindReport
    @ObservedObject var model: CycleTimeModel
    let go: (CycleRoute) -> Void
    @State private var showAllOpen = false

    var body: some View {
        let counts = report.counts
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if counts.total == 0 {
                    Text("This project has no \(report.kind == .feature ? "features" : "bugs") yet.").uiFont(size: 11).foregroundColor(palette.textDim)
                } else if counts.noHistory == counts.total {
                    Text("No lifecycle history has been recorded for these items yet. MarkView records it from the moment it first sees an item, and measures from there.")
                        .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
                } else {
                    scope(counts)
                    attention
                    measures
                    inFlight
                    statuses
                    rework
                    models
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func scope(_ counts: CycleCounts) -> some View {
        var parts = ["\(counts.inScope) of \(counts.total) \(report.kind == .feature ? "features" : "bugs") counted"]
        if counts.excluded > 0 { parts.append("\(counts.excluded) excluded") }
        if counts.outsideWindow > 0 { parts.append("\(counts.outsideWindow) before the Measure since date") }
        var states = ["\(counts.finished) finished", "\(counts.open) in progress", "\(counts.cancelled) dropped"]
        if counts.finishedBeforeSight > 0 { states.append("\(counts.finishedBeforeSight) completed before MarkView watched them") }
        if counts.noHistory > 0 { states.append("\(counts.noHistory) with no history") }
        parts.append(states.joined(separator: " · "))
        return Text(parts.joined(separator: " · ")).uiFont(size: 10).foregroundColor(palette.textDim)
    }

    @ViewBuilder
    private var attention: some View {
        cycleSectionTitle("Needs attention", palette: palette)
        if report.attention.isEmpty {
            Text(report.open.contains { $0.pace == .unknown }
                 ? "Nothing stands out. Some statuses have too little history to judge yet (under \(CyclePace.minimumSamples) finished items), so they are not coloured."
                 : "Nothing needs attention: no item is waiting longer than usual, none was reopened, and no request is refused.")
                .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
        } else {
            ForEach(report.attention.prefix(12)) { attentionRow($0) }
            if report.attention.count > 12 { Text("and \(report.attention.count - 12) more").uiFont(size: 10).foregroundColor(palette.textDim) }
        }
    }

    private func attentionRow(_ entry: CycleAttention) -> some View {
        Button(action: { go(.item(entry.key, highlight: nil)) }) {
            HStack(alignment: .top, spacing: 6) {
                Circle().fill(entry.severity == .red ? palette.red : palette.orange).frame(width: 9, height: 9).padding(.top, 3)
                attentionText(entry)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func attentionText(_ entry: CycleAttention) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(report.items[entry.key]?.title ?? entry.key).uiFont(size: 11, weight: .medium).foregroundColor(palette.textBright).lineLimit(1)
            ForEach(entry.reasons, id: \.self) { reason in
                Text(reason).uiFont(size: 10).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var measures: some View {
        VStack(alignment: .leading, spacing: 4) {
            cycleSectionTitle("Measures", palette: palette)
            measuresGrid
            Text("Calendar time. An item is counted once per measure, from its latest round that has a value; the rest are listed under each measure with the reason.")
                .uiFont(size: 9).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var measuresGrid: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
            GridRow {
                header("Measure"); header("Median"); header("85 %"); header("Mean"); header("Items"); header("Trend")
            }
            Divider().gridCellUnsizedAxes(.horizontal)
            ForEach(report.rows, id: \.metric) { measureRow($0) }
        }
    }

    private func measureRow(_ row: CycleMetricRow) -> some View {
        GridRow {
            measureLink(row.metric)
            number(row.distribution?.p50)
            number(row.distribution?.p85)
            number(row.distribution?.mean, dim: true)
            Text("\(row.used) of \(row.inScope)").uiFont(size: 11, design: .monospaced).foregroundColor(palette.textDim)
            trend(row.trend)
        }
    }

    private func measureLink(_ metric: CycleMetric) -> some View {
        Button(action: { go(.metric(metric)) }) {
            HStack(spacing: 3) { Text(metric.title).uiFont(size: 11, weight: .medium); Image(systemName: "chevron.right").uiFont(size: 8) }
                .foregroundColor(palette.accent)
        }.buttonStyle(.plain)
    }

    @ViewBuilder
    private var inFlight: some View {
        let open = report.open
        if !open.isEmpty {
            cycleSectionTitle("In progress and waiting", palette: palette)
            let shown = showAllOpen ? open : Array(open.prefix(8))
            ForEach(shown) { openRow($0) }
            if open.count > 8 {
                Button(showAllOpen ? "Show fewer" : "Show all \(open.count)") { showAllOpen.toggle() }.buttonStyle(.borderless).uiFont(size: 10)
            }
        }
    }

    private func openRow(_ entry: CycleOpenItem) -> some View {
        Button(action: { go(.item(entry.key, highlight: nil)) }) {
            HStack(spacing: 6) {
                PaceDot(pace: entry.pace)
                Text(report.items[entry.key]?.title ?? entry.key).uiFont(size: 11).foregroundColor(palette.text).lineLimit(1)
                Spacer(minLength: 6)
                Text(FeatureVocabulary.label(entry.status)).uiFont(size: 10).foregroundColor(palette.textDim)
                Text((entry.ageIsLowerBound ? "≥ " : "") + CycleFormat.duration(entry.age)).uiFont(size: 10, design: .monospaced)
                    .foregroundColor(palette.textBright).frame(width: 88, alignment: .trailing)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var statuses: some View {
        let rows = report.statuses.filter { $0.visits != nil || $0.here > 0 }
        if !rows.isEmpty {
            cycleSectionTitle("Time in each status", palette: palette)
            statusGrid(rows)
            Text("Only visits that began and ended with a real move are counted; a status an item was found in, or was moved into when the flow changed, has no known start.")
                .uiFont(size: 9).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func statusGrid(_ rows: [CycleStatusRow]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
            GridRow { header("Status"); header("Typical visit"); header("85 %"); header("Visits"); header("Now") }
            Divider().gridCellUnsizedAxes(.horizontal)
            ForEach(rows, id: \.status) { statusRow($0) }
        }
    }

    private func statusRow(_ row: CycleStatusRow) -> some View {
        GridRow {
            HStack(spacing: 4) {
                Text(FeatureVocabulary.label(row.status)).uiFont(size: 11)
                Text(row.role.map { $0.title.lowercased() } ?? "unknown role").uiFont(size: 9).foregroundColor(palette.textDim)
            }
            number(row.visits?.p50)
            number(row.visits?.p85)
            Text("\(row.visits?.count ?? 0)").uiFont(size: 11, design: .monospaced).foregroundColor(palette.textDim)
            Text("\(row.here)").uiFont(size: 11, design: .monospaced).foregroundColor(palette.textDim)
        }
    }

    @ViewBuilder
    private var rework: some View {
        let work = report.rework
        if work.inScope > 0 {
            cycleSectionTitle("Rework", palette: palette)
            Text("\(work.itemsReopened) of \(work.inScope) reopened (\(work.reopens) reopening\(work.reopens == 1 ? "" : "s")) · \(work.rollbacks) sent back from work under way to waiting")
                .uiFont(size: 11).foregroundColor(palette.text)
        }
    }

    @ViewBuilder
    private var models: some View {
        if !report.models.isEmpty {
            cycleSectionTitle("Cycle time by AI model", palette: palette)
            modelGrid
            Text("Task size is not normalised: a model that was given larger work looks slower. The model is the one on the hand-off that started the feature.")
                .uiFont(size: 9).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var modelGrid: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
            GridRow { header("Model"); header("Median"); header("85 %"); header("Items") }
            Divider().gridCellUnsizedAxes(.horizontal)
            ForEach(report.models, id: \.model) { modelRow($0) }
        }
    }

    private func modelRow(_ row: CycleModelRow) -> some View {
        GridRow {
            Text(row.model).uiFont(size: 11).foregroundColor(row.tooFew ? palette.textDim : palette.text)
            number(row.distribution.p50, dim: row.tooFew)
            number(row.distribution.p85, dim: row.tooFew)
            Text("\(row.distribution.count)" + (row.tooFew ? " · too few to compare" : "")).uiFont(size: 10, design: .monospaced).foregroundColor(palette.textDim)
        }
    }

    // MARK: Cells

    private func header(_ text: String) -> some View { Text(text).uiFont(size: 10, weight: .bold).foregroundColor(palette.textDim) }

    private func number(_ seconds: TimeInterval?, dim: Bool = false) -> some View {
        Text(seconds.map(CycleFormat.duration) ?? "—").uiFont(size: 11, design: .monospaced).foregroundColor(dim ? palette.textDim : palette.textBright)
    }

    @ViewBuilder
    private func trend(_ trend: CycleTrend?) -> some View {
        if let trend {
            let color: Color = trend.direction == .slower ? palette.red : trend.direction == .faster ? palette.green : palette.textDim
            HStack(spacing: 3) {
                Image(systemName: trend.direction == .slower ? "arrow.up.right" : trend.direction == .faster ? "arrow.down.right" : "arrow.right").uiFont(size: 9)
                Text(String(format: "%+.0f%%", trend.change * 100)).uiFont(size: 10, design: .monospaced)
            }
            .foregroundColor(color)
            .help("Median of the last 30 days: \(CycleFormat.duration(trend.recent)) (\(trend.recentCount) items); the 30 days before: \(CycleFormat.duration(trend.previous)) (\(trend.previousCount) items)")
        } else {
            Text("—").uiFont(size: 10).foregroundColor(palette.textDim).help("Needs at least \(CycleTrend.minimumSamples) finished items in each of the last two 30-day windows")
        }
    }
}
