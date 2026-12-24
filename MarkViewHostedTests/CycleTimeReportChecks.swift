import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The distribution and pace rules, and the report built over many items.
extension CycleTimeFixture {
    func checkReport() {
        checkDistributionAndPace()
        checkFormat()
        let items = reportItems()
        let now = at(2000)
        let report = CycleReport.make(input(items, now: now)).bugs
        checkReportCycleRow(report)
        checkReportStatusesAndAttention(report)
        checkReportCounts(report)
        checkPaceNeedsHistory(items, now: now)
        checkExclusionAndWindow(items, now: now)
        checkRepeatedItem(items, now: now)
        checkFlowChangeKeepsNumbers()
    }

    private func checkDistributionAndPace() {
        let values = (1...10).map { Double($0) * hour }
        let d = CycleDistribution.make(values)!
        check("distribution: median, P85, bounds, mean", d.p50 == 5.5 * hour && d.p85 == 9 * hour && d.lowest == hour && d.highest == 10 * hour && d.mean == 5.5 * hour && d.count == 10)
        check("distribution: one value", CycleDistribution.make([hour])!.p85 == hour)
        check("distribution: nothing", CycleDistribution.make([]) == nil)
        check("pace: at most the median is good", CyclePace.judge(5 * hour, against: d) == .good && CyclePace.judge(5.5 * hour, against: d) == .good)
        check("pace: up to P85 is slow, above is bad", CyclePace.judge(8 * hour, against: d) == .slow && CyclePace.judge(9 * hour, against: d) == .slow && CyclePace.judge(9.5 * hour, against: d) == .bad)
        check("pace: under eight samples there is no colour", CyclePace.judge(100 * hour, against: CycleDistribution.make((1...7).map { Double($0) * hour })) == .unknown)
        check("pace: no distribution, no colour", CyclePace.judge(hour, against: nil) == .unknown)
    }

    private func checkFormat() {
        check("format: days, hours, minutes", CycleFormat.duration(2 * dayLength + 3 * hour + 15 * 60) == "2d 3h 15m" && CycleFormat.duration(90 * 60) == "1h 30m" && CycleFormat.duration(5 * 60) == "5m")
        check("format: under a minute", CycleFormat.duration(20) == "<1m" && CycleFormat.duration(0) == "0m")
    }

    /// Ten finished bugs, three open ones of different ages in progress and one old backlog item.
    private func reportItems() -> [(CycleItemInfo, [TransitionRecord])] {
        var items = (1...10).map { finishedBug("B\($0)", wait: 1, work: Double($0)) }
        // Open items in progress for 12 h (beyond P85 = 9 h), 7 h (above the median) and 3 h; one in the backlog for ages.
        items.append(openBug("B20", since: 2000 - 12))
        items.append(openBug("B21", since: 2000 - 7))
        items.append(openBug("B22", since: 2000 - 3))
        items.append((info(.bug, "B23", status: "backlog"), [baseline(.bug, "B23", "backlog", at(0))]))
        return items
    }

    private func openBug(_ id: String, since: Double, status: String = "in-progress") -> (CycleItemInfo, [TransitionRecord]) {
        (info(.bug, id, status: status, created: calendar.startOfDay(for: at(since - 1))),
         [baseline(.bug, id, "backlog", at(since - 1)), rec(RecordSubject(.applied, .bug, id), to: status, at: at(since), RecordDetail(kindOfStep: .start))])
    }

    private func checkReportCycleRow(_ report: CycleKindReport) {
        check("report: ten finished bugs are the cycle samples", report.row(.cycle)?.used == 10 && report.row(.cycle)?.distribution?.p50 == 5.5 * hour)
        check("report: the cycle row counts every item in scope", report.row(.cycle)?.inScope == 14)
        check("report: and says why the others are left out", report.row(.cycle)?.leftOut.map { "\($0.reason.rawValue):\($0.keys.count)" } == ["not-finished:3", "never-active:1"])
        check("report: the used items and the left-out ones add up to all of them", (report.row(.cycle)?.used ?? 0) + (report.row(.cycle)?.leftOut.reduce(0) { $0 + $1.keys.count } ?? 0) == 14)
        check("report: samples are longest first with their pace", report.row(.cycle)?.samples.first?.key == "bug:B10" && report.row(.cycle)?.samples.first?.pace == .bad
              && report.row(.cycle)?.samples.last?.pace == .good)
        var same = true
        for row in report.rows { for sample in row.samples { same = same && report.items[sample.key]?.value(row.metric).seconds == sample.seconds } }
        check("report: the item detail shows the same number as the summary row", same && !report.rows.isEmpty)
        check("report: no acceptance row where the flow has no acceptance", report.row(.acceptance) == nil && report.hasAcceptanceStep == false)
    }

    private func checkReportStatusesAndAttention(_ report: CycleKindReport) {
        let inProgress = report.statuses.first { $0.status == "in-progress" }
        check("report: a status row knows how long visits last, and an open visit is not one of them", inProgress?.visits?.count == 10 && inProgress?.here == 3)
        check("report: the open items are judged by their age in the status",
              Dictionary(uniqueKeysWithValues: report.open.map { ($0.key, $0.pace) }) == ["bug:B20": .bad, "bug:B21": .slow, "bug:B22": .good, "bug:B23": .neutral])
        check("report: the backlog is not judged", report.open.first { $0.key == "bug:B23" }?.pace == .neutral)
        check("report: attention lists the red before the amber, with a sentence", report.attention.map(\.key) == ["bug:B20", "bug:B21"] && report.attention.first?.severity == .red
              && report.attention.first?.reasons.first?.contains("usually") == true)
    }

    private func checkReportCounts(_ report: CycleKindReport) {
        let sum = report.counts.finished + report.counts.open + report.counts.cancelled + report.counts.finishedBeforeSight + report.counts.noHistory
        check("report: every counted item is in exactly one state", sum == report.counts.inScope)
        check("report: counts", report.counts.total == 14 && report.counts.finished == 10 && report.counts.open == 4 && report.counts.bad == 1 && report.counts.slow == 1 && report.counts.good == 1)
    }

    private func checkPaceNeedsHistory(_ items: [(CycleItemInfo, [TransitionRecord])], now: Date) {
        // Pace needs eight finished visits: seven give no colour at all.
        let few = CycleReport.make(input(Array(items.prefix(7)) + [openBug("B20", since: 2000 - 50)], now: now)).bugs
        check("report: too little history gives no pace and no attention", few.open.first { $0.key == "bug:B20" }?.pace == .unknown && few.attention.isEmpty)
    }

    private func checkExclusionAndWindow(_ items: [(CycleItemInfo, [TransitionRecord])], now: Date) {
        // Exclusion and window
        let excluded = CycleReport.make(input(items, settings: CycleSettings.empty.excluding(.bug, "B10", reason: "test data"), now: now)).bugs
        check("settings: an excluded item leaves every row and is listed as such", excluded.row(.cycle)?.used == 9 && excluded.row(.cycle)?.leftOut.last?.reason == .excluded
              && excluded.counts.excluded == 1 && excluded.items["bug:B10"]?.marks.contains(.excluded) == true)
        check("settings: including it again brings it back", CycleSettings.empty.excluding(.bug, "B10", reason: "x").including(.bug, "B10").excluded.isEmpty)
        let windowed = CycleReport.make(input(items, settings: CycleSettings(since: at(2000 - 20), excluded: []), now: now)).bugs
        check("settings: Measure since leaves out items whose round began earlier", windowed.row(.cycle)?.used == 0 && windowed.counts.outsideWindow == 11 && windowed.counts.inScope == 3)
        check("settings: and says so in the row", windowed.row(.cycle)?.leftOut.contains { $0.reason == .outsideWindow && $0.keys.count == 11 } == true)
    }

    private func checkRepeatedItem(_ items: [(CycleItemInfo, [TransitionRecord])], now: Date) {
        // Duplicate infos do not trap (BUG-114).
        let twice = CycleReport.make(input([items[0], items[0]], now: now)).bugs
        check("report: a repeated item does not trap", twice.items.count == 1)
    }

    private func checkFlowChangeKeepsNumbers() {
        var plain = (1...9).map { finishedBug("B\($0)", wait: 1, work: Double($0)) }
        let before = CycleReport.make(input(plain, now: at(900))).bugs
        // The same items, each rewritten from `done` to a status the new flow calls differently, in one second.
        plain = plain.map { item in
            let id = item.0.issue
            var records = item.1
            records.append(rec(RecordSubject(.applied, .bug, id), to: "fixed", at: at(800), RecordDetail(kindOfStep: .replacement)))
            records.append(rec(RecordSubject(.applied, .bug, id), to: "done", at: at(800.001), RecordDetail(kindOfStep: .replacement)))
            return (item.0, records)
        }
        let after = CycleReport.make(input(plain, now: at(900))).bugs
        for metric in [CycleMetric.waiting, .cycle, .lead] {
            check("flow change: \(metric.rawValue) is the same with the 2026-11-09 style rewrite", before.row(metric)?.distribution == after.row(metric)?.distribution)
        }
        check("flow change: the items are marked, not counted", after.items.values.allSatisfy { $0.marks.contains(.replaced) })
    }
}
