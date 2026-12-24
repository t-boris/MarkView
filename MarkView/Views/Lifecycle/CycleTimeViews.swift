import SwiftUI

// Project Cycle Time (feature cycle-time-as-a-view-over-the-workflow): a read-only view over the workflow journal. The summary gives
// the measures by role, what needs attention and where items wait; every number opens into the items behind it, and every item into
// its stays. Pace (green, amber, red) is judged against the project's own history; marks about the quality of the data use a
// different symbol and never colour a number.

// MARK: - Entry point from the panels

/// One line in a feature or bug panel that opens the cycle-time window at that item.
struct CycleTimeLink: View {
    @Environment(\.palette) private var palette
    @EnvironmentObject private var requests: WindowRequests
    let kind: IssueKind
    let issue: String

    var body: some View {
        Button(action: { requests.cycleTimeItem = kind.rawValue + ":" + issue }) {
            HStack(spacing: 4) {
                Image(systemName: "timer").uiFont(size: 9).foregroundColor(palette.textDim)
                Text("Cycle time and timeline").uiFont(size: 10).foregroundColor(palette.textDim)
                Image(systemName: "chevron.right").uiFont(size: 8).foregroundColor(palette.textDim)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open the stays of this \(kind.rawValue) in each status and how its durations were measured")
    }
}

// MARK: - The window

enum CycleRoute: Equatable {
    case summary
    case metric(CycleMetric)
    case item(String, highlight: CycleMetric?)
}

struct CycleTimeSheet: View {
    @Environment(\.palette) private var palette
    @ObservedObject var store: FeatureStore
    @StateObject private var model: CycleTimeModel
    let open: (CycleItem) -> Void
    let close: () -> Void

    @State private var kind: IssueKind = .feature
    @State private var route: CycleRoute = .summary
    @State private var sinceOpen = false
    @State private var sinceDraft = Date()
    @State private var confirmDelete = false
    @State private var excludeReason = ""

    init(store: FeatureStore, focus: String?, open: @escaping (CycleItem) -> Void, close: @escaping () -> Void) {
        self.store = store
        self.open = open
        self.close = close
        _model = StateObject(wrappedValue: CycleTimeModel(store: store))
        if let focus, let split = focus.firstIndex(of: ":"), let kind = IssueKind(rawValue: String(focus[..<split])) {
            _kind = State(initialValue: kind)
            _route = State(initialValue: .item(focus, highlight: nil))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let problem = model.settingsProblem { notice(problem, color: palette.orange) }
            if let failure = model.failure { notice(failure, color: palette.red) }
            if let report = model.report {
                content(report.report(kind))
            } else {
                noReport
            }
            HStack {
                footer
                Spacer()
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 720, height: 640)
        .background(palette.bg)
        .onAppear { model.reload() }
        .confirmationDialog("Delete the cycle-time evidence of this project from this Mac?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete evidence", role: .destructive) { model.deleteMacEvidence() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the pull request, CI and merge times and the AI models recorded on this Mac for this project. The workflow journal is not touched, so every duration is still computed from it.")
        }
    }

    private var noReport: some View {
        HStack(spacing: 8) {
            if model.loading { ProgressView().controlSize(.small) }
            Text(model.loading ? "Reading the lifecycle journal…" : "No cycle-time report yet.").uiFont(size: 11).foregroundColor(palette.textDim)
        }
        .frame(maxWidth: .infinity, minHeight: 160)
    }

    // MARK: Header and footer

    private var header: some View {
        HStack(spacing: 10) {
            if route != .summary {
                Button(action: back) { Label("Summary", systemImage: "chevron.left") }.buttonStyle(.borderless)
            }
            Text("Cycle time — \(store.root?.lastPathComponent ?? "project")").uiFont(size: 13, weight: .semibold)
            Spacer()
            Picker("", selection: $kind) {
                Text("Features").tag(IssueKind.feature)
                Text("Bugs").tag(IssueKind.bug)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 170)
            .onChange(of: kind) { _ in route = .summary }
            Button(action: { model.reload() }) { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless).help("Recompute: read the journal and the workflow again. Nothing is deleted.")
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button(action: { sinceDraft = model.settings.since ?? Date(); sinceOpen = true }) {
                Text(model.settings.since.map { "Measure since \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "Measure since: all time").uiFont(size: 10)
            }
            .buttonStyle(.borderless).disabled(model.settingsProblem != nil)
            .help("Leave out items whose latest round began earlier. Only the numbers change; the journal keeps everything.")
            .popover(isPresented: $sinceOpen) { sincePopover }
            if !model.settings.excluded.isEmpty {
                Text("\(model.settings.excluded.count) excluded").uiFont(size: 10).foregroundColor(palette.textDim)
            }
            Button("Delete evidence…") { confirmDelete = true }
                .buttonStyle(.borderless).uiFont(size: 10).foregroundColor(palette.textDim)
                .help("Remove this project's pull request, CI, merge and model lines from this Mac's evidence log")
        }
    }

    private var sincePopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Measure since").uiFont(size: 11, weight: .semibold)
            Text("Items whose latest round began before this date are left out of every row. Use it after a change of process, so the numbers describe the work you do now.")
                .uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true).frame(width: 260, alignment: .leading)
            DatePicker("", selection: $sinceDraft, in: ...Date(), displayedComponents: .date).labelsHidden()
            HStack {
                Button("All time") { model.setSince(nil); sinceOpen = false }
                Spacer()
                Button("Apply") { model.setSince(Calendar.current.startOfDay(for: sinceDraft)); sinceOpen = false }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(12)
    }

    private func notice(_ text: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 5) {
            Image(systemName: "exclamationmark.triangle.fill").uiFont(size: 10).foregroundColor(color)
            Text(text).uiFont(size: 10).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func back() {
        switch route {
        case .item(_, let highlight?): route = .metric(highlight)
        default: route = .summary
        }
    }

    // MARK: Content

    @ViewBuilder
    private func content(_ report: CycleKindReport) -> some View {
        switch route {
        case .summary: CycleSummaryView(report: report, model: model, go: { route = $0 })
        case .metric(let metric):
            if let row = report.row(metric) { CycleMetricDetail(report: report, row: row, go: { route = $0 }) }
        case .item(let key, let highlight):
            if let item = report.items[key] ?? model.report?.features.items[key] ?? model.report?.bugs.items[key] {
                CycleItemDetail(item: item, evidence: model.evidence(for: item), highlight: highlight, excluded: model.settings.exclusion(item.kind, item.issue),
                                reason: $excludeReason, exclude: { model.exclude(item.kind, item.issue, reason: excludeReason); excludeReason = "" },
                                include: { model.include(item.kind, item.issue) }, open: { open(item) })
            } else {
                Text("This item no longer exists.").uiFont(size: 11).foregroundColor(palette.textDim)
            }
        }
    }
}

// MARK: - Pieces shared by the pages

struct PaceDot: View {
    @Environment(\.palette) private var palette
    let pace: CyclePace

    var body: some View {
        switch pace {
        case .bad: Circle().fill(palette.red).frame(width: 9, height: 9).help("Slower than 85 % of this project's finished items")
        case .slow: Circle().fill(palette.orange).frame(width: 9, height: 9).help("Slower than the median, within the slowest 15 %")
        case .good: Circle().fill(palette.green).frame(width: 5, height: 5).frame(width: 9).help("At or under the project's median")
        case .unknown: Circle().stroke(palette.textDim, lineWidth: 1).frame(width: 5, height: 5).frame(width: 9)
                .help("Fewer than \(CyclePace.minimumSamples) finished items to compare with")
        case .neutral: Color.clear.frame(width: 9, height: 9)
        }
    }
}

/// Minimum, median, P85 and maximum on one line.
struct DistributionBar: View {
    @Environment(\.palette) private var palette
    let distribution: CycleDistribution

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let top = max(distribution.highest, 1)
            let x = { (value: TimeInterval) -> CGFloat in CGFloat(value / top) * width }
            ZStack(alignment: .leading) {
                Capsule().fill(palette.border.opacity(0.4)).frame(height: 5)
                Rectangle().fill(palette.green.opacity(0.7)).frame(width: x(distribution.p50), height: 5)
                Rectangle().fill(palette.orange.opacity(0.7)).frame(width: max(x(distribution.p85) - x(distribution.p50), 0), height: 5)
                    .offset(x: x(distribution.p50))
                Rectangle().fill(palette.red.opacity(0.7)).frame(width: max(width - x(distribution.p85), 0), height: 5).offset(x: x(distribution.p85))
            }
            .clipShape(Capsule())
        }
        .frame(height: 5)
    }
}

struct CycleMarkIcon: View {
    @Environment(\.palette) private var palette
    let quality: CycleQuality
    var body: some View {
        Image(systemName: quality == .excluded ? "eye.slash" : "diamond").uiFont(size: 8).foregroundColor(palette.purple).help(quality.title)
    }
}

@MainActor func cycleSectionTitle(_ text: String, palette: AppPalette) -> some View {
    Text(text.uppercased()).uiFont(size: 9, weight: .bold).foregroundColor(palette.textDim).padding(.top, 6)
}
