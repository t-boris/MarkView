import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// Trends, rework facts, waiting acceptance, per-model numbers and model names.
extension CycleTimeFixture {
    func checkTrendsAndAttention() {
        checkTrend()
        checkReworkAndFacts()
        checkWaitingAcceptance()
        checkBulkCreation()
        checkModelRows()
        checkModelNames()
    }

    private func checkTrend() {
        let now = at(24 * 80)
        // Ten finished bugs: five finished 40..60 days ago taking 2 h, five finished within 20 days taking 4 h.
        var items: [(CycleItemInfo, [TransitionRecord])] = []
        for n in 0..<5 { items.append(finishedBug("P\(n)", wait: 1, work: 2, begin: 24 * Double(20 + n * 3))) }
        for n in 0..<5 { items.append(finishedBug("R\(n)", wait: 1, work: 4, begin: 24 * Double(62 + n * 3))) }
        let trend = CycleReport.make(input(items, now: now)).bugs.row(.cycle)?.trend
        check("trend: the last 30 days against the 30 before", trend != nil && trend?.recent == 4 * hour && trend?.previous == 2 * hour && trend?.direction == .slower)
        check("trend: the change is a share of the earlier median", trend.map { abs($0.change - 1.0) < 0.0001 } == true)
        let thin = CycleReport.make(input(Array(items.dropFirst()), now: now)).bugs.row(.cycle)?.trend
        check("trend: under five samples in a window there is none", thin == nil)
    }

    private func checkReworkAndFacts() {
        let reopened = (info(.bug, "B90", status: "open"), [
            baseline(.bug, "B90", "open", at(0)),
            rec(RecordSubject(.applied, .bug, "B90"), to: "fixing", at: at(1), RecordDetail(kindOfStep: .start)),
            rec(RecordSubject(.applied, .bug, "B90"), to: "fixed", at: at(2), RecordDetail(kindOfStep: .completion)),
            rec(RecordSubject(.applied, .bug, "B90"), to: "open", at: at(3), RecordDetail(kindOfStep: .reopen)),
            rec(RecordSubject(.applied, .bug, "B90"), to: "fixing", at: at(4), RecordDetail(kindOfStep: .start)),
            rec(RecordSubject(.applied, .bug, "B90"), to: "fixed", at: at(5), RecordDetail(kindOfStep: .completion)),
            rec(RecordSubject(.applied, .bug, "B90"), to: "open", at: at(6), RecordDetail(kindOfStep: .reopen)),
        ])
        let blocked = (info(.bug, "B91", status: "backlog"), [baseline(.bug, "B91", "backlog", at(0)), rec(RecordSubject(.rejected, .bug, "B91"), to: "done", at: at(2), RecordDetail(message: "Delivery evidence is missing.\nMore text."))])
        let standardInput = CycleInput(items: [reopened.0, blocked.0], records: reopened.1 + blocked.1, roles: standardRoles,
                                       statusOrder: { ProjectWorkflow.standard.lifecycle($0).statusIDs }, acceptanceStep: { _ in true },
                                       acceptsFrom: { _, _ in false }, settings: .empty, now: at(100))
        let report = CycleReport.make(standardInput).bugs
        check("facts: reopened twice is red", report.attention.first { $0.key == "bug:B90" }?.severity == .red && report.attention.first { $0.key == "bug:B90" }?.reasons == ["reopened 2 times"])
        check("facts: a refused request is amber and quotes the first line", report.attention.first { $0.key == "bug:B91" }?.severity == .amber
              && report.attention.first { $0.key == "bug:B91" }?.reasons.first?.hasSuffix("Delivery evidence is missing.") == true)
        check("facts: rework counts", report.rework.itemsReopened == 1 && report.rework.reopens == 2 && report.rework.inScope == 2)
        check("report: the flow with an acceptance step has the row", report.row(.acceptance) != nil)
    }

    private func checkWaitingAcceptance() {
        var items: [(CycleItemInfo, [TransitionRecord])] = []
        for n in 1...10 {
            let id = "F\(n)"
            items.append((info(.feature, id, status: "verified"), [
                baseline(.feature, id, "ready", at(0)),
                rec(RecordSubject(.applied, .feature, id), to: "implementing", at: at(1), RecordDetail(kindOfStep: .start)),
                rec(RecordSubject(.applied, .feature, id), to: "implemented", at: at(2), RecordDetail(kindOfStep: .completion)),
                rec(RecordSubject(.applied, .feature, id), to: "verified", at: at(2 + Double(n)), RecordDetail(kindOfStep: .acceptance)),
            ]))
        }
        items.append((info(.feature, "F20", status: "implemented"), [
            baseline(.feature, "F20", "ready", at(0)),
            rec(RecordSubject(.applied, .feature, "F20"), to: "implementing", at: at(1), RecordDetail(kindOfStep: .start)),
            rec(RecordSubject(.applied, .feature, "F20"), to: "implemented", at: at(2), RecordDetail(kindOfStep: .completion)),
        ]))
        let waiting = CycleInput(items: items.map(\.0), records: items.flatMap(\.1), roles: standardRoles,
                                 statusOrder: { ProjectWorkflow.standard.lifecycle($0).statusIDs }, acceptanceStep: { _ in true },
                                 acceptsFrom: { _, status in status == "implemented" }, settings: .empty, now: at(2 + 30))
        let report = CycleReport.make(waiting).features
        check("acceptance: the lag is measured over the accepted ones", report.row(.acceptance)?.used == 10 && report.row(.acceptance)?.distribution?.p50 == 5.5 * hour)
        check("acceptance: one waiting far longer than usual is red", report.attention.first?.key == "feature:F20" && report.attention.first?.severity == .red
              && report.attention.first?.reasons.first?.contains("not accepted") == true)
    }

    private func checkBulkCreation() {
        var five: [(CycleItemInfo, [TransitionRecord])] = (1...5).map { finishedBug("M\($0)", wait: 1, work: 1) }
        five += (1...4).map { finishedBug("N\($0)", wait: 1, work: 1, begin: 3) }
        let report = CycleReport.make(input(five)).bugs
        check("bulk: five items created in one minute are marked, four are not",
              (1...5).allSatisfy { report.items["bug:M\($0)"]?.marks.contains(.bulkCreated) == true } && (1...4).allSatisfy { report.items["bug:N\($0)"]?.marks.contains(.bulkCreated) == false })
    }

    private func checkModelRows() {
        var items = (1...10).map { finishedBug("B\($0)", wait: 1, work: Double($0)) }
        items.append(finishedBug("B11", wait: 1, work: 20))
        var models: [String: String] = [:]
        for n in 1...5 { models["bug:B\(n)"] = "Claude Opus 5.5" }
        for n in 6...11 { models["bug:B\(n)"] = "Claude Sonnet 5.5" }
        let byModel = CycleReport.make(input(items, models: models)).bugs.models
        check("models: the cycle time per model, most items first", byModel.map(\.model) == ["Claude Sonnet 5.5", "Claude Opus 5.5"] && byModel[0].distribution.count == 6 && byModel[1].distribution.count == 5)
        check("models: five items are enough to compare, four are not", byModel[0].tooFew == false && CycleModelRow(model: "x", distribution: CycleDistribution.make([1, 2, 3, 4])!).tooFew)
    }

    private func checkModelNames() {
        let names = ["a": "opus", "b": "claude-opus-5-5", "c": "Claude Opus 5.5", "d": "anthropic/claude-opus-5.5", "e": "claude-opus-5-5-20251101", "f": "claude-sonnet-5-5[1m]"]
        let resolved = CycleModelNames.resolve(names)
        check("model names: the spellings of one model are one row", Set(["a", "b", "c", "d", "e"].compactMap { resolved[$0] }) == ["Claude Opus 5.5"])
        check("model names: another family stays another row", resolved["f"] == "Claude Sonnet 5.5")
        check("model names: a bare family is not guessed when the project has two versions",
              CycleModelNames.resolve(["a": "opus", "b": "claude-opus-5-5", "c": "claude-opus-4-1"])["a"] == "Claude Opus")
        check("model names: an unknown name is kept as written", CycleModelNames.resolve(["a": " gpt-5.1-codex "])["a"] == "gpt-5.1-codex")
        check("model names: an empty name is no model", CycleModelNames.resolve(["a": "  "])["a"] == nil)
        check("model names: the older spelling with the version first", CycleModelNames.parse("claude-3-5-sonnet-latest")?.display == "Claude Sonnet 3.5")
    }
}
