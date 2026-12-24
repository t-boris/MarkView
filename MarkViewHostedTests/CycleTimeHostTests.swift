import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension EditorHostTests {
    func testCycleTimeAndReport() {
        // Cycle-time and report fixtures use journal records and temporary settings files.
        let fixture = CycleTimeFixture()
        fixture.checkFolding()
        fixture.checkReport()
        fixture.checkTrendsAndAttention()
        fixture.checkEvidenceAndSettings()
    }
}

/// One item's journal folded into rounds and durations.
extension CycleTimeFixture {
    func checkFolding() {
        checkKanbanBug()
        checkItemOlderThanSight()
        checkUnderWayOrDoneAtFirstSight()
        checkReplacedStatuses()
        checkReplacedCompletionAndMidFlow()
        checkReopening()
        checkRollbackOutsideEditAndCancellation()
        checkShortcutsAndAcceptance()
        checkUnknownStatusClockAndNoHistory()
        checkRefusedAndForcedSteps()
        checkStatusRoles()
    }

    private func checkKanbanBug() {
        let item = fold(info(status: "done"), [
            baseline(.bug, "B1", "backlog", at(0)),
            rec(to: "in-progress", at: at(2), RecordDetail(kindOfStep: .start)),
            rec(to: "in-review", at: at(5)),
            rec(to: "done", at: at(9), RecordDetail(kindOfStep: .completion)),
        ])
        check("kanban: waiting is creation to the first active status", hours(item.value(.waiting)) == 2)
        check("kanban: cycle time is the first active to the first completed status", hours(item.value(.cycle)) == 7)
        check("kanban: lead time is creation to completion", hours(item.value(.lead)) == 9)
        check("kanban: no acceptance lag where nobody accepts", missing(item.value(.acceptance)) == .notAccepted)
        check("kanban: finished, one round, no marks", item.state == .finished && item.rounds.count == 1 && item.marks.isEmpty)
        let dwell = item.dwell(in: item.rounds[0]).map { "\($0.status)=\($0.seconds / hour)" }
        check("kanban: time in status counts only visits that began and ended by real moves", dwell == ["in-progress=3.0", "in-review=4.0"])
        check("kanban: the first look is not an event", item.stays[0].cause == .firstSight && !item.stays[0].dwellKnown)
        check("kanban: who made a move reads as a person would say it", item.stays[0].actorText == "MarkView (system)" && item.stays[1].actorText == "boris")
    }

    private func checkItemOlderThanSight() {
        let item = fold(info(created: createdEarlier), [
            baseline(.bug, "B1", "backlog", at(0)),
            rec(to: "in-progress", at: at(2), RecordDetail(kindOfStep: .start)),
            rec(to: "done", at: at(5), RecordDetail(kindOfStep: .completion)),
        ])
        check("old item: waiting and lead time are unknown", missing(item.value(.waiting)) == .createdBeforeSight && missing(item.value(.lead)) == .createdBeforeSight)
        check("old item: cycle time is still measured", hours(item.value(.cycle)) == 3)
        check("old item: marked", item.marks.contains(.createdBeforeSight))
        let noDate = fold(info(created: nil), [baseline(.bug, "B1", "backlog", at(0)), rec(to: "done", at: at(1), RecordDetail(kindOfStep: .completion))])
        check("an item with no created date has an unknown start", missing(noDate.value(.lead)) == .createdBeforeSight)
    }

    private func checkUnderWayOrDoneAtFirstSight() {
        let active = fold(info(created: createdEarlier), [baseline(.bug, "B1", "in-progress", at(0)), rec(to: "done", at: at(4), RecordDetail(kindOfStep: .completion))])
        check("under way at first sight: cycle time unknown", missing(active.value(.cycle)) == .startedBeforeSight)
        check("under way at first sight: the item is still finished", active.state == .finished)
        let done = fold(info(created: createdEarlier), [baseline(.bug, "B1", "done", at(0))])
        check("done at first sight: nothing is measured", [CycleMetric.waiting, .cycle, .lead].allSatisfy { missing(done.value($0)) != nil })
        check("done at first sight: the reason is said", missing(done.value(.cycle)) == .finishedBeforeSight && missing(done.value(.lead)) == .createdBeforeSight)
    }

    private func checkReplacedStatuses() {
        // Feature in the old flow: real start and completion, then the flow lost `implemented` and a person moved it to `done`.
        let item = fold(info(.feature, "F1", status: "done"), [
            baseline(.feature, "F1", "ready", at(0)),
            rec(RecordSubject(.applied, .feature, "F1"), to: "implementing", at: at(1), RecordDetail(kindOfStep: .start)),
            rec(RecordSubject(.applied, .feature, "F1"), to: "implemented", at: at(3), RecordDetail(kindOfStep: .completion)),
            rec(RecordSubject(.applied, .feature, "F1"), to: "done", at: at(500), RecordDetail(kindOfStep: .replacement)),
        ])
        check("replacement: the completion time is the real one", hours(item.value(.cycle)) == 2 && hours(item.value(.lead)) == 3)
        check("replacement: marked, and the item is finished", item.marks.contains(.replaced) && item.state == .finished)
        check("replacement: moving between completed statuses is not an acceptance", item.rounds[0].accepted == nil)

        // Waiting item that a flow change moved into a status where work is under way: nobody started it.
        let moved = fold(info(.feature, "F4", status: "in-progress"), [
            baseline(.feature, "F4", "ready", at(0)),
            rec(RecordSubject(.applied, .feature, "F4"), to: "in-progress", at: at(500), RecordDetail(kindOfStep: .replacement)),
        ])
        check("replacement: a waiting item moved into an active status has not started", moved.rounds[0].firstActive == nil && moved.rounds[0].startedBeforeSight
              && missing(moved.value(.cycle)) == .startedBeforeSight)
        check("replacement: the statuses of dropped flows keep their roles", item.stays[1].role == .active && item.stays[2].role == .completed)
    }

    private func checkReplacedCompletionAndMidFlow() {
        // A bug that was `fixed` before the switch and is only `done` by replacement.
        let bug = fold(info(.bug, "B2", created: createdEarlier), [
            baseline(.bug, "B2", "fixed", at(0)),
            rec(RecordSubject(.applied, .bug, "B2"), to: "done", at: at(500), RecordDetail(kindOfStep: .replacement)),
        ])
        check("replacement: a rewritten completed status is not a completion", missing(bug.value(.cycle)) == .finishedBeforeSight && bug.rounds[0].completed == nil)

        // Mid-flow: real start, then the status of the work was replaced by another one that is also under way.
        let mid = fold(info(.feature, "F3", status: "in-progress"), [
            baseline(.feature, "F3", "ready", at(0)),
            rec(RecordSubject(.applied, .feature, "F3"), to: "implementing", at: at(2), RecordDetail(kindOfStep: .start)),
            rec(RecordSubject(.applied, .feature, "F3"), to: "in-progress", at: at(500), RecordDetail(kindOfStep: .replacement)),
            rec(RecordSubject(.applied, .feature, "F3"), to: "done", at: at(510), RecordDetail(kindOfStep: .completion)),
        ])
        check("replacement: work that went on across it keeps its real start", mid.rounds[0].firstActive == at(2) && hours(mid.value(.cycle)) == 508)
        check("replacement: a stay cut off by it has no known length", mid.stays[1].dwellKnown == false && mid.stays[2].dwellKnown == false)
    }

    private func checkReopening() {
        let item = fold(info(.bug, "B1", status: "fixed"), [
            baseline(.bug, "B1", "open", at(0)),
            rec(to: "fixing", at: at(1), RecordDetail(kindOfStep: .start)),
            rec(to: "fixed", at: at(3), RecordDetail(kindOfStep: .completion)),
            rec(to: "closed", at: at(10), RecordDetail(kindOfStep: .acceptance)),
            rec(to: "open", at: at(20), RecordDetail(kindOfStep: .reopen)),
            rec(to: "fixing", at: at(21), RecordDetail(kindOfStep: .start)),
            rec(to: "fixed", at: at(25), RecordDetail(kindOfStep: .completion)),
        ], roles: standardRoles)
        check("reopen: two rounds and one rework", item.rounds.count == 2 && item.reopens == 1)
        check("reopen: the second round begins at the reopening", item.rounds[1].start == at(20))
        check("reopen: durations use the latest round that has them", hours(item.value(.waiting)) == 1 && hours(item.value(.cycle)) == 4 && hours(item.value(.lead)) == 5)
        check("reopen: acceptance falls back to the round that has it", hours(item.value(.acceptance)) == 7)
        if case .value(_, _, let round) = item.value(.acceptance) { check("reopen: and says which round", round == 0) } else { check("reopen: acceptance has a value", false) }
        check("reopen: the first round keeps its own numbers", hours(item.value(.cycle, in: item.rounds[0])) == 2)
    }

    private func checkRollbackOutsideEditAndCancellation() {
        let rollback = fold(info(.feature, "F1", status: "done"), [
            baseline(.feature, "F1", "ready", at(0)),
            rec(RecordSubject(.applied, .feature, "F1"), to: "implementing", at: at(1), RecordDetail(kindOfStep: .start)),
            rec(RecordSubject(.applied, .feature, "F1"), to: "ready", at: at(2), RecordDetail(kindOfStep: .rollback)),
            rec(RecordSubject(.applied, .feature, "F1"), to: "implementing", at: at(6), RecordDetail(kindOfStep: .start)),
            rec(RecordSubject(.applied, .feature, "F1"), to: "implemented", at: at(8), RecordDetail(kindOfStep: .completion)),
        ], roles: standardRoles)
        check("rollback: counted, and the first start stays the start", rollback.rollbacks == 1 && rollback.rounds[0].firstActive == at(1) && hours(rollback.value(.cycle)) == 7)

        let outside = fold(info(status: "done"), [
            baseline(.bug, "B1", "backlog", at(0)),
            rec(RecordSubject(.external, .bug, "B1"), to: "in-progress", at: at(2)),
            rec(to: "done", at: at(4), RecordDetail(kindOfStep: .completion)),
        ])
        check("outside edit: counted at the time it was found, and marked", hours(outside.value(.cycle)) == 2 && outside.marks.contains(.outsideEdit))

        let cancelled = fold(info(status: "wont-do"), [
            baseline(.bug, "B1", "backlog", at(0)),
            rec(to: "in-progress", at: at(2), RecordDetail(kindOfStep: .start)),
            rec(to: "wont-do", at: at(3), RecordDetail(kindOfStep: .cancellation)),
        ])
        check("cancelled: waiting is real, cycle and lead are not", hours(cancelled.value(.waiting)) == 2 && missing(cancelled.value(.cycle)) == .cancelled && missing(cancelled.value(.lead)) == .cancelled)
        check("cancelled: the state", cancelled.state == .cancelled && cancelled.rounds[0].cancelled == at(3))
    }

    private func checkShortcutsAndAcceptance() {
        let straight = fold(info(status: "done"), [baseline(.bug, "B1", "backlog", at(0)), rec(to: "done", at: at(4), RecordDetail(kindOfStep: .completion))])
        check("straight to done: lead time yes, waiting and cycle time say why not",
              hours(straight.value(.lead)) == 4 && missing(straight.value(.waiting)) == .skippedActive && missing(straight.value(.cycle)) == .skippedActive)

        let accepted = fold(info(.feature, "F1", status: "verified"), [
            baseline(.feature, "F1", "ready", at(0)),
            rec(RecordSubject(.applied, .feature, "F1"), to: "implementing", at: at(1), RecordDetail(kindOfStep: .start)),
            rec(RecordSubject(.applied, .feature, "F1"), to: "implemented", at: at(3), RecordDetail(kindOfStep: .completion)),
            rec(RecordSubject(.applied, .feature, "F1"), to: "verified", at: at(30), RecordDetail(kindOfStep: .acceptance)),
        ], roles: standardRoles)
        check("acceptance lag: completed to accepted", hours(accepted.value(.acceptance)) == 27)

        let notAccepted = fold(info(.feature, "F1", status: "implemented"), [
            baseline(.feature, "F1", "ready", at(0)),
            rec(RecordSubject(.applied, .feature, "F1"), to: "implementing", at: at(1), RecordDetail(kindOfStep: .start)),
            rec(RecordSubject(.applied, .feature, "F1"), to: "implemented", at: at(3), RecordDetail(kindOfStep: .completion)),
        ], roles: standardRoles)
        check("acceptance lag: not accepted yet is said", missing(notAccepted.value(.acceptance)) == .notAccepted)
    }

    private func checkUnknownStatusClockAndNoHistory() {
        let unknown = fold(info(status: "blocked-by-legal"), [baseline(.bug, "B1", "backlog", at(0)), rec(to: "blocked-by-legal", at: at(1))])
        check("unknown status: no role, counted as waiting, marked", unknown.stays[1].role == nil && unknown.state == .open && unknown.marks.contains(.unknownStatus))

        let skew = fold(info(status: "done"), [baseline(.bug, "B1", "backlog", at(5)), rec(to: "in-progress", at: at(3)), rec(to: "done", at: at(8), RecordDetail(kindOfStep: .completion))])
        check("clock skew: moved forward to keep the order, marked", skew.stays[1].entered == at(5) && skew.marks.contains(.clockSkew))

        let nothing = fold(info(), [])
        check("no history: a state of its own", nothing.state == .noHistory && nothing.marks == [.noHistory] && missing(nothing.value(.cycle)) == .noHistory)
    }

    private func checkRefusedAndForcedSteps() {
        let refused = fold(info(status: "backlog"), [
            baseline(.bug, "B1", "backlog", at(0)),
            rec(RecordSubject(.rejected, .bug, "B1"), to: "done", at: at(2), RecordDetail(message: "Delivery evidence is missing.")),
        ])
        check("a refused request after the last change is kept", refused.blocked?.message == "Delivery evidence is missing.")
        let moved = fold(info(status: "in-progress"), [
            baseline(.bug, "B1", "backlog", at(0)),
            rec(RecordSubject(.rejected, .bug, "B1"), to: "done", at: at(2), RecordDetail(message: "no")),
            rec(to: "in-progress", at: at(3), RecordDetail(kindOfStep: .start)),
        ])
        check("a refusal before the last change is history", moved.blocked == nil)

        let forced = fold(info(status: "done"), [baseline(.bug, "B1", "backlog", at(0)), rec(to: "done", at: at(1), RecordDetail(kindOfStep: .completion, override: true))])
        check("a forced step is marked", forced.marks.contains(.forced))
    }

    private func checkStatusRoles() {
        check("roles: the workflow answers first", roles.role(.bug, "in-review") == .active)
        check("roles: a dropped status keeps its role from the flows MarkView knows", roles.role(.feature, "implemented") == .completed && roles.role(.bug, "fixing") == .active)
        check("roles: a status written by hand is read by its words", CycleRoles(workflow: { _, _ in nil }, known: { _, _ in nil }).role(.feature, "Done") == .completed)
        check("roles: and a rejected feature is dropped work", CycleRoles(workflow: { _, _ in nil }, known: { _, _ in nil }).role(.feature, "rejected") == .cancelled)
        check("roles: a name nothing knows has none", CycleRoles(workflow: { _, _ in nil }, known: { _, _ in nil }).role(.bug, "zebra") == nil)
    }
}
