import SwiftUI

// MARK: - One measure

struct CycleMetricDetail: View {
    @Environment(\.palette) private var palette
    let report: CycleKindReport
    let row: CycleMetricRow
    let go: (CycleRoute) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(row.metric.title).uiFont(size: 13, weight: .semibold)
                Text(row.metric.definition).uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
                distributionSummary
                samples
                leftOut
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var distributionSummary: some View {
        if let d = row.distribution {
            DistributionBar(distribution: d)
            HStack(spacing: 14) {
                stat("fastest", d.lowest); stat("median", d.p50); stat("85 %", d.p85); stat("slowest", d.highest); stat("mean", d.mean)
                Spacer(minLength: 0)
            }
            Text("\(row.used) of \(row.inScope) items have this measure.").uiFont(size: 10).foregroundColor(palette.textDim)
        } else {
            Text("No item has this measure yet.").uiFont(size: 11).foregroundColor(palette.textDim)
        }
    }

    @ViewBuilder
    private var samples: some View {
        if !row.samples.isEmpty {
            cycleSectionTitle("Items behind the number, slowest first", palette: palette)
            let top = max(row.samples.first?.seconds ?? 1, 1)
            ForEach(row.samples) { sampleRow($0, top: top) }
        }
    }

    private func sampleRow(_ sample: CycleSample, top: TimeInterval) -> some View {
        Button(action: { go(.item(sample.key, highlight: row.metric)) }) {
            sampleLabel(sample, top: top)
        }
        .buttonStyle(.plain)
    }

    private func sampleLabel(_ sample: CycleSample, top: TimeInterval) -> some View {
        HStack(spacing: 6) {
            PaceDot(pace: sample.pace)
            Text(report.items[sample.key]?.title ?? sample.key).uiFont(size: 11).foregroundColor(palette.text).lineLimit(1).frame(width: 300, alignment: .leading)
            GeometryReader { geometry in
                Capsule().fill(color(sample.pace)).frame(width: max(CGFloat(sample.seconds / top) * geometry.size.width, 2), height: 4)
                    .frame(maxHeight: .infinity, alignment: .center)
            }
            .frame(height: 12)
            ForEach(Array(report.items[sample.key]?.marks.sorted { $0.rawValue < $1.rawValue } ?? []), id: \.self) { CycleMarkIcon(quality: $0) }
            Text(CycleFormat.duration(sample.seconds)).uiFont(size: 10, design: .monospaced).foregroundColor(palette.textBright)
                .frame(width: 88, alignment: .trailing)
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var leftOut: some View {
        if !row.leftOut.isEmpty {
            cycleSectionTitle("Left out, and why", palette: palette)
            ForEach(row.leftOut, id: \.reason) { leftOutGroup($0) }
        }
    }

    private func leftOutGroup(_ group: CycleLeftOut) -> some View {
        DisclosureGroup {
            ForEach(group.keys, id: \.self) { key in
                Button(action: { go(.item(key, highlight: nil)) }) {
                    Text(report.items[key]?.title ?? key).uiFont(size: 10).foregroundColor(palette.accent).lineLimit(1)
                }.buttonStyle(.plain)
            }
        } label: {
            Text("\(group.keys.count) · \(group.reason.title)").uiFont(size: 11).foregroundColor(palette.text)
        }
    }

    private func stat(_ label: String, _ seconds: TimeInterval) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(CycleFormat.duration(seconds)).uiFont(size: 11, design: .monospaced).foregroundColor(palette.textBright)
            Text(label).uiFont(size: 9).foregroundColor(palette.textDim)
        }
    }

    private func color(_ pace: CyclePace) -> Color {
        switch pace {
        case .bad: return palette.red
        case .slow: return palette.orange
        case .good: return palette.green.opacity(0.7)
        case .unknown, .neutral: return palette.textDim.opacity(0.5)
        }
    }
}

// MARK: - One item

struct CycleItemDetail: View {
    @Environment(\.palette) private var palette
    let item: CycleItem
    let evidence: EvidenceTimeline?
    let highlight: CycleMetric?
    let excluded: CycleExclusion?
    @Binding var reason: String
    let exclude: () -> Void
    let include: () -> Void
    let open: () -> Void

    var body: some View {
        let lit = highlighted()
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                itemHeader
                journal(lit)
                excludeControls
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var itemHeader: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).uiFont(size: 13, weight: .semibold).lineLimit(2)
                Text("\(item.kind.rawValue) \(item.issue) · \(FeatureVocabulary.label(item.status))").uiFont(size: 10).foregroundColor(palette.textDim)
            }
            Spacer()
            Button(item.kind == .feature ? "Open feature" : "Open bug report", action: open)
        }
    }

    /// Everything read from the journal and the evidence log about this item.
    @ViewBuilder
    private func journal(_ lit: Set<Int>) -> some View {
        if item.stays.isEmpty {
            Text("The journal has no record of this item yet.").uiFont(size: 11).foregroundColor(palette.textDim)
        } else {
            measures
            marks
            cycleSectionTitle("Stays", palette: palette)
            stays(lit)
            if let evidence { delivery(evidence) }
        }
    }

    // MARK: Measures

    private var measures: some View {
        VStack(alignment: .leading, spacing: 3) {
            cycleSectionTitle("Measures", palette: palette)
            ForEach(CycleMetric.allCases, id: \.self) { metricRow($0) }
            if item.reopens > 0 {
                Text("Reopened \(item.reopens) time\(item.reopens == 1 ? "" : "s"): each reopening starts a new round, and a measure uses its latest round that has a value.")
                    .uiFont(size: 10).foregroundColor(palette.orange).fixedSize(horizontal: false, vertical: true)
            }
            if let blocked = item.blocked, let message = blocked.message {
                Text("The last request to move it was refused: \(message.split(separator: "\n").first.map(String.init) ?? message)")
                    .uiFont(size: 10).foregroundColor(palette.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func metricRow(_ metric: CycleMetric) -> some View {
        switch item.value(metric) {
        case .value(let seconds, _, let round):
            HStack(spacing: 6) {
                Text(metric.title).uiFont(size: 11, weight: metric == highlight ? .semibold : .regular).foregroundColor(palette.text)
                Spacer(minLength: 6)
                Text(CycleFormat.duration(seconds)).uiFont(size: 11, design: .monospaced).foregroundColor(palette.textBright)
                if item.rounds.count > 1 { Text("round \(round + 1)").uiFont(size: 9).foregroundColor(palette.textDim) }
            }
            .help(metric.definition)
        case .missing(let reason):
            if metric != .acceptance || reason != .notAccepted || item.state == .finished {
                HStack(spacing: 6) {
                    Text(metric.title).uiFont(size: 11).foregroundColor(palette.textDim)
                    Spacer(minLength: 6)
                    Text(reason.title).uiFont(size: 10).foregroundColor(palette.textDim)
                }
                .help(metric.definition)
            }
        }
    }

    @ViewBuilder
    private var marks: some View {
        let list = item.marks.sorted { $0.rawValue < $1.rawValue }
        if !list.isEmpty {
            cycleSectionTitle("About the data", palette: palette)
            ForEach(list, id: \.self) { markRow($0) }
        }
    }

    private func markRow(_ quality: CycleQuality) -> some View {
        HStack(alignment: .top, spacing: 5) {
            CycleMarkIcon(quality: quality)
            VStack(alignment: .leading, spacing: 0) {
                Text(quality.title).uiFont(size: 10, weight: .medium).foregroundColor(palette.text)
                Text(quality.explanation).uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Stays

    /// The stays whose entry times formed the chosen duration.
    private func highlighted() -> Set<Int> {
        guard let metric = highlight, case .value(_, _, let roundIndex) = item.value(metric), item.rounds.indices.contains(roundIndex) else { return [] }
        let round = item.rounds[roundIndex]
        func stay(at date: Date?) -> Int? { date.flatMap { date in round.stays.first { item.stays[$0].entered == date } } }
        switch metric {
        case .waiting: return Set([round.stays.lowerBound, stay(at: round.firstActive)].compactMap { $0 })
        case .cycle: return Set([stay(at: round.firstActive), stay(at: round.completed)].compactMap { $0 })
        case .lead: return Set([round.stays.lowerBound, stay(at: round.completed)].compactMap { $0 })
        case .acceptance: return Set([stay(at: round.completed), stay(at: round.accepted)].compactMap { $0 })
        }
    }

    private func stays(_ lit: Set<Int>) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(item.stays.enumerated()), id: \.offset) { index, stay in
                stayBlock(stay, at: index, highlighted: lit.contains(index))
            }
        }
    }

    /// One stay, preceded by the round's title where a reopening began it.
    @ViewBuilder
    private func stayBlock(_ stay: CycleStay, at index: Int, highlighted: Bool) -> some View {
        if let round = item.rounds.first(where: { $0.index > 0 && $0.stays.lowerBound == index }) {
            Text("Round \(round.index + 1): reopened").uiFont(size: 9, weight: .bold).foregroundColor(palette.orange).padding(.top, 5)
        }
        HStack(alignment: .top, spacing: 8) {
            Text(stay.entered.formatted(.dateTime.month(.abbreviated).day().hour().minute())).uiFont(size: 10, design: .monospaced)
                .foregroundColor(palette.textDim).frame(width: 96, alignment: .leading)
            stayDetail(stay)
            Spacer(minLength: 6)
            Text(duration(stay)).uiFont(size: 10, design: .monospaced).foregroundColor(stay.dwellKnown ? palette.textBright : palette.textDim)
        }
        .padding(.vertical, 3).padding(.horizontal, 4)
        .background(highlighted ? palette.selection.opacity(0.6) : Color.clear)
    }

    private func stayDetail(_ stay: CycleStay) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 5) {
                Text(FeatureVocabulary.label(stay.status)).uiFont(size: 11, weight: .semibold).foregroundColor(palette.textBright)
                Text(stay.role.map { $0.title.lowercased() } ?? "unknown role").uiFont(size: 9).foregroundColor(palette.textDim)
                if stay.forced { Text("forced").uiFont(size: 9).foregroundColor(palette.orange) }
            }
            Text(cause(stay)).uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func cause(_ stay: CycleStay) -> String {
        let how: String
        switch stay.cause {
        case .firstSight: how = "first seen by MarkView in this status"
        case .transition(let kind): how = kind.map { "moved here (\($0.rawValue))" } ?? "moved here"
        case .replacement: how = "put here when the flow changed; not a move of the work"
        case .outsideEdit: how = "edited outside MarkView and found at this time"
        }
        return how + " · " + stay.actorText + (stay.reason.map { " · " + $0 } ?? "")
    }

    private func duration(_ stay: CycleStay) -> String {
        let text = CycleFormat.duration(stay.duration(now: Date()))
        if stay.left == nil { return "now · " + text }
        return stay.dwellKnown ? text : "≥ " + text
    }

    // MARK: Delivery evidence

    @ViewBuilder
    private func delivery(_ evidence: EvidenceTimeline) -> some View {
        cycleSectionTitle("Delivery evidence on this Mac", palette: palette)
        if let started = evidence.started {
            Text("Handed to an AI assistant \(started.formatted(date: .abbreviated, time: .shortened))" + (evidence.model.map { " · \($0)" } ?? ""))
                .uiFont(size: 10).foregroundColor(palette.text)
        }
        ForEach(evidence.units) { evidenceUnit($0) }
    }

    private func evidenceUnit(_ unit: EvidenceUnit) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(unit.name).uiFont(size: 10, weight: .semibold).foregroundColor(palette.textBright)
            ForEach(unit.rows) { evidenceRow($0) }
            if unit.queue != nil || unit.ciTime != nil || unit.reruns > 0 {
                Text(["waited for a runner " + (unit.queue.map(CycleFormat.duration) ?? "—"), "CI " + (unit.ciTime.map(CycleFormat.duration) ?? "—"),
                      "\(unit.reruns) re-run\(unit.reruns == 1 ? "" : "s")"].joined(separator: " · "))
                    .uiFont(size: 9).foregroundColor(palette.textDim)
            }
        }
        .padding(.leading, 4)
    }

    private func evidenceRow(_ row: EvidenceRow) -> some View {
        HStack(spacing: 6) {
            Text(row.stage.title).uiFont(size: 10).foregroundColor(palette.text)
            Spacer(minLength: 6)
            Text(row.at.formatted(date: .abbreviated, time: .shortened)).uiFont(size: 9, design: .monospaced).foregroundColor(palette.textDim)
            Text(row.since.map { "+" + CycleFormat.duration($0) } ?? "").uiFont(size: 9, design: .monospaced).foregroundColor(palette.textDim)
                .frame(width: 80, alignment: .trailing)
        }
    }

    // MARK: Exclusion

    @ViewBuilder
    private var excludeControls: some View {
        cycleSectionTitle("Statistics", palette: palette)
        if let excluded {
            HStack {
                Text("Excluded \(excluded.at.formatted(date: .abbreviated, time: .omitted))" + (excluded.reason.isEmpty ? "" : ": " + excluded.reason))
                    .uiFont(size: 10).foregroundColor(palette.textDim)
                Spacer()
                Button("Include again", action: include)
            }
        } else {
            HStack {
                TextField("Reason (for example: imported, test data)", text: $reason).textFieldStyle(.roundedBorder).uiFont(size: 10)
                Button("Exclude from statistics", action: exclude)
            }
            Text("The item stays in the journal and in this list; only the project numbers stop counting it.").uiFont(size: 9).foregroundColor(palette.textDim)
        }
    }
}
