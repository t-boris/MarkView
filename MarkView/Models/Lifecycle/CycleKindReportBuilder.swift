import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Builds the report of one kind of item: the metric rows, the status rows, what is open or needs attention, and the models.
struct CycleKindReportBuilder {
    private let kind: IssueKind
    private let input: CycleInput
    /// All items of the kind, and the ones that are neither excluded nor before the Measure since date.
    private let items: [CycleItem]
    private let scope: [CycleItem]
    private let acceptance: Bool

    init(_ kind: IssueKind, _ all: [CycleItem], _ input: CycleInput) {
        self.kind = kind
        self.input = input
        items = all.filter { $0.kind == kind }
        let settings = input.settings
        scope = items.filter { !settings.isExcluded($0.kind, $0.issue) && !Self.isOutsideWindow($0, settings) }
        acceptance = input.acceptanceStep(kind)
    }

    private static func isOutsideWindow(_ item: CycleItem, _ settings: CycleSettings) -> Bool {
        guard let since = settings.since, let start = item.windowStart else { return false }
        return start < since
    }

    private func isExcluded(_ item: CycleItem) -> Bool { input.settings.isExcluded(item.kind, item.issue) }

    func report() -> CycleKindReport {
        let rows = metricRows()
        let statuses = statusRows()
        var judged = judgeScope(statuses: statuses, acceptanceUsual: rows.first { $0.metric == .acceptance }?.distribution)
        judged.attention.sort { ($0.severity, $0.age) > ($1.severity, $1.age) }
        judged.open.sort { ($0.pace.rank, $0.age) > ($1.pace.rank, $1.age) }
        let order = items.sorted { ($0.current?.entered ?? .distantPast) > ($1.current?.entered ?? .distantPast) }.map(\.key)
        return CycleKindReport(kind: kind, items: Dictionary(items.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first }), order: order, rows: rows,
                               statuses: statuses, open: judged.open, attention: judged.attention, counts: judged.counts, rework: judged.rework,
                               models: modelRows(rows), hasAcceptanceStep: acceptance)
    }

    // MARK: Metric rows

    private static let leftOutOrder: [CycleMissing] = [.notFinished, .neverActive, .skippedActive, .startedBeforeSight, .createdBeforeSight,
                                                       .finishedBeforeSight, .notAccepted, .cancelled, .inconsistent, .noHistory, .excluded,
                                                       .outsideWindow]

    private func metricRows() -> [CycleMetricRow] {
        CycleMetric.allCases.filter { $0 != .acceptance || acceptance }.map(metricRow)
    }

    private func metricRow(_ metric: CycleMetric) -> CycleMetricRow {
        var samples: [(key: String, seconds: TimeInterval, at: Date, round: Int)] = []
        var missing: [CycleMissing: [String]] = [:]
        for item in items {
            switch measure(metric, of: item) {
            case .value(let seconds, let at, let round): samples.append((item.key, seconds, at, round))
            case .missing(let reason): missing[reason, default: []].append(item.key)
            }
        }
        let distribution = CycleDistribution.make(samples.map(\.seconds))
        let judged = samples.sorted { $0.seconds > $1.seconds }.map {
            CycleSample(key: $0.key, seconds: $0.seconds, at: $0.at, round: $0.round, pace: CyclePace.judge($0.seconds, against: distribution))
        }
        let leftOut = Self.leftOutOrder.compactMap { reason in missing[reason].map { CycleLeftOut(reason: reason, keys: $0.sorted()) } }
        let kept = leftOut.filter { $0.reason != .excluded && $0.reason != .outsideWindow }.reduce(0) { $0 + $1.keys.count }
        return CycleMetricRow(metric: metric, distribution: distribution, samples: judged, leftOut: leftOut,
                              inScope: judged.count + kept, trend: CycleTrend.make(judged, now: input.now))
    }

    /// The item's value, or why the statistics leave it out.
    private func measure(_ metric: CycleMetric, of item: CycleItem) -> CycleValue {
        if isExcluded(item) { return .missing(.excluded) }
        if Self.isOutsideWindow(item, input.settings) { return .missing(.outsideWindow) }
        return item.value(metric)
    }

    // MARK: Status rows

    /// How long visits last, from the stays whose entry and exit are both real.
    private func statusRows() -> [CycleStatusRow] {
        var visits: [String: [TimeInterval]] = [:]
        var here: [String: Int] = [:]
        for item in scope {
            for stay in item.stays where stay.dwellKnown { visits[stay.status, default: []].append(stay.duration(now: stay.entered)) }
            if item.state == .open || item.state == .finished, let current = item.current { here[current.status, default: 0] += 1 }
        }
        var statusOrder = input.statusOrder(kind).map(LifecycleVocabulary.normalize)
        for status in (visits.keys.sorted() + here.keys.sorted()) where !statusOrder.contains(status) { statusOrder.append(status) }
        return statusOrder.map { status in
            CycleStatusRow(status: status, role: input.roles.role(kind, status), visits: CycleDistribution.make(visits[status] ?? []), here: here[status] ?? 0)
        }
    }

    // MARK: Open items and the attention list

    private struct Judgement {
        var open: [CycleOpenItem] = []
        var attention: [CycleAttention] = []
        var rework: CycleRework
        var counts: CycleCounts
    }

    private typealias Reason = (severity: CycleSeverity, text: String)

    private func judgeScope(statuses: [CycleStatusRow], acceptanceUsual: CycleDistribution?) -> Judgement {
        let outside = items.filter { !isExcluded($0) && Self.isOutsideWindow($0, input.settings) }.count
        var judged = Judgement(rework: CycleRework(inScope: scope.count),
                               counts: CycleCounts(total: items.count, inScope: scope.count, excluded: items.filter(isExcluded).count,
                                                   outsideWindow: outside))
        let statusDistribution = Dictionary(statuses.map { ($0.status, $0.visits) }, uniquingKeysWith: { first, _ in first })
        for item in scope {
            countRework(of: item, into: &judged.rework)
            countState(of: item, into: &judged.counts)
            var reasons: [Reason] = []
            var age: TimeInterval = 0
            if item.state == .open, let stay = item.current {
                let entry = openItem(item, stay: stay, usual: statusDistribution[stay.status] ?? nil)
                age = entry.age
                judged.open.append(entry)
                countPace(entry.pace, into: &judged.counts)
                if let slow = paceReason(entry) { reasons.append(slow) }
            }
            reasons += troubleReasons(item)
            if let waiting = acceptanceWait(item, usual: acceptanceUsual) {
                if let reason = waiting.reason { reasons.append(reason) }
                age = waiting.age
            }
            if let worst = reasons.map(\.severity).max() {
                judged.attention.append(CycleAttention(key: item.key, severity: worst,
                                                       reasons: reasons.sorted { $0.severity > $1.severity }.map(\.text), age: age))
            }
        }
        return judged
    }

    private func countRework(of item: CycleItem, into rework: inout CycleRework) {
        if item.reopens > 0 { rework.itemsReopened += 1 }
        rework.reopens += item.reopens
        rework.rollbacks += item.rollbacks
    }

    private func countState(of item: CycleItem, into counts: inout CycleCounts) {
        switch item.state {
        case .noHistory: counts.noHistory += 1
        case .cancelled: counts.cancelled += 1
        case .finished:
            if item.rounds.allSatisfy({ $0.completed == nil }) { counts.finishedBeforeSight += 1 } else { counts.finished += 1 }
        case .open: counts.open += 1
        }
    }

    private func countPace(_ pace: CyclePace, into counts: inout CycleCounts) {
        switch pace {
        case .good: counts.good += 1
        case .slow: counts.slow += 1
        case .bad: counts.bad += 1
        case .unknown: counts.unknown += 1
        case .neutral: break
        }
    }

    /// Only work under way is judged; a status where work waits is neutral.
    private func openItem(_ item: CycleItem, stay: CycleStay, usual: CycleDistribution?) -> CycleOpenItem {
        let age = stay.duration(now: input.now)
        let role = stay.effectiveRole
        let pace: CyclePace = role == .active ? CyclePace.judge(age, against: usual) : .neutral
        return CycleOpenItem(key: item.key, status: stay.status, role: role, entered: stay.entered, age: age,
                             ageIsLowerBound: !stay.cause.isEvent, pace: pace, usual: usual)
    }

    private func paceReason(_ entry: CycleOpenItem) -> Reason? {
        guard let usual = entry.usual, entry.pace == .slow || entry.pace == .bad else { return nil }
        let prefix = entry.ageIsLowerBound ? "at least " : ""
        return (entry.pace == .bad ? .red : .amber,
                "\(FeatureVocabulary.label(entry.status)) for \(prefix)\(CycleFormat.duration(entry.age)); usually \(CycleFormat.duration(usual.p50)), 85 % of visits take \(CycleFormat.duration(usual.p85)) or less")
    }

    /// Reopened or refused: said only while the item is neither finished nor dropped.
    private func troubleReasons(_ item: CycleItem) -> [Reason] {
        guard item.state != .finished, item.state != .cancelled else { return [] }
        var reasons: [Reason] = []
        if item.reopens > 0 {
            reasons.append((item.reopens > 1 ? .red : .amber, item.reopens == 1 ? "reopened once" : "reopened \(item.reopens) times"))
        }
        if let blocked = item.blocked {
            let why = (blocked.message ?? "the rules refused it").split(separator: "\n").first.map(String.init) ?? "the rules refused it"
            reasons.append((.amber, "the last request to move it was refused: \(String(why.prefix(120)))"))
        }
        return reasons
    }

    /// How long a finished item has waited at a status an acceptance step starts from; nil when it does not wait for one or
    /// there is too little history to compare with.
    private func acceptanceWait(_ item: CycleItem, usual: CycleDistribution?) -> (age: TimeInterval, reason: Reason?)? {
        guard item.state == .finished, let stay = item.current, stay.cause.isEvent, input.acceptsFrom(kind, stay.status),
              let usual, usual.count >= CyclePace.minimumSamples else { return nil }
        let waited = stay.duration(now: input.now)
        let text = "completed \(CycleFormat.duration(waited)) ago and not accepted; acceptance usually takes \(CycleFormat.duration(usual.p50))"
        switch CyclePace.judge(waited, against: usual) {
        case .bad: return (waited, (.red, text))
        case .slow: return (waited, (.amber, text))
        case .good, .unknown, .neutral: return (waited, nil)
        }
    }

    // MARK: Models

    /// The cycle time per model.
    private func modelRows(_ rows: [CycleMetricRow]) -> [CycleModelRow] {
        var perModel: [String: [TimeInterval]] = [:]
        for sample in rows.first(where: { $0.metric == .cycle })?.samples ?? [] {
            if let model = input.models[sample.key] { perModel[model, default: []].append(sample.seconds) }
        }
        return perModel.compactMap { name, values in CycleDistribution.make(values).map { CycleModelRow(model: name, distribution: $0) } }
            .sorted { ($0.distribution.count, $1.model) > ($1.distribution.count, $0.model) }
    }
}
