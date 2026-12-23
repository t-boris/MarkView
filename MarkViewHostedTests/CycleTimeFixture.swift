import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The journal records, role tables and helpers the cycle-time checks are written with.
struct CycleTimeFixture {
    var calendar = Calendar(identifier: .gregorian)
    let day0: Date
    let hour: TimeInterval = 3600, dayLength: TimeInterval = 86_400
    let createdToday: Date
    let createdEarlier: Date
    let kanban = WorkflowFlow.kanban
    let roles: CycleRoles
    let standardRoles = CycleRoles(workflow: { kind, status in ProjectWorkflow.standard.role(kind, status) }, known: { _, _ in nil })

    /// Whose journal a record belongs to, and in which phase it was written.
    struct RecordSubject {
        var phase: TransitionRecord.Phase
        var kind: IssueKind
        var issue: String

        init(_ phase: TransitionRecord.Phase = .applied, _ kind: IssueKind = .bug, _ issue: String = "B1") {
            self.phase = phase
            self.kind = kind
            self.issue = issue
        }
    }

    /// How the recorded step was made.
    struct RecordDetail {
        var kindOfStep: TransitionKind?
        var actor: LifecycleActor = .human("boris")
        var override = false
        var message: String?
    }

    init() {
        calendar.timeZone = TimeZone(identifier: "UTC")!
        day0 = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_790_000_000))
        createdToday = day0
        createdEarlier = day0.addingTimeInterval(-3 * dayLength)
        let kanban = WorkflowFlow.kanban
        roles = CycleRoles(
            workflow: { kind, status in kanban.lifecycle(kind).role(of: status) },
            known: { kind, status in
                if let role = ProjectWorkflow.standard.role(kind, status) { return role }
                for flow in WorkflowFlow.catalogue { if let role = flow.lifecycle(kind).role(of: status) { return role } }
                return nil
            })
    }

    func check(_ message: String, _ condition: Bool, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(condition, message, file: file, line: line)
    }

    /// Hours after 08:00 of the fixture day.
    func at(_ hours: Double) -> Date { day0.addingTimeInterval(8 * hour + hours * hour) }

    func rec(_ subject: RecordSubject = RecordSubject(), to: String, at time: Date, _ detail: RecordDetail = RecordDetail()) -> TransitionRecord {
        TransitionRecord(phase: subject.phase, command: "t", kind: subject.kind, issue: subject.issue, to: to, actor: detail.actor, at: time,
                         transitionKind: detail.kindOfStep, override: detail.override, message: detail.message)
    }

    func baseline(_ kind: IssueKind = .bug, _ issue: String = "B1", _ status: String, _ time: Date) -> TransitionRecord {
        rec(RecordSubject(.baseline, kind, issue), to: status, at: time, RecordDetail(actor: .system("MarkView")))
    }

    func info(_ kind: IssueKind = .bug, _ issue: String = "B1", status: String = "done", created: Date? = Date(timeIntervalSince1970: 1_789_948_800)) -> CycleItemInfo {
        CycleItemInfo(kind: kind, issue: issue, title: issue + " title", status: status, created: created)
    }

    func fold(_ item: CycleItemInfo, _ records: [TransitionRecord], roles selectedRoles: CycleRoles? = nil, now: Date = Date(timeIntervalSince1970: 1_789_948_800 + 1008 * 3600)) -> CycleItem {
        CycleFolder.fold(item, records: records, role: { (selectedRoles ?? roles).role(item.kind, $0) }, now: now)
    }

    func hours(_ value: CycleValue) -> Double? { value.seconds.map { $0 / hour } }
    func missing(_ value: CycleValue) -> CycleMissing? { if case .missing(let reason) = value { return reason }; return nil }

    /// A bug that waited `wait` hours, was worked on for `work` hours and finished `done` hours after 08:00 of the fixture day.
    func finishedBug(_ id: String, wait: Double, work: Double, begin: Double = 0) -> (CycleItemInfo, [TransitionRecord]) {
        (info(.bug, id, status: "done", created: calendar.startOfDay(for: at(begin))),
         [baseline(.bug, id, "backlog", at(begin)),
          rec(RecordSubject(.applied, .bug, id), to: "in-progress", at: at(begin + wait), RecordDetail(kindOfStep: .start)),
          rec(RecordSubject(.applied, .bug, id), to: "done", at: at(begin + wait + work), RecordDetail(kindOfStep: .completion))])
    }

    func input(_ items: [(CycleItemInfo, [TransitionRecord])], settings: CycleSettings = .empty, now: Date = Date(timeIntervalSince1970: 1_789_948_800 + 2008 * 3600), models: [String: String] = [:]) -> CycleInput {
        CycleInput(items: items.map(\.0), records: items.flatMap(\.1), roles: roles,
                   statusOrder: { kind in kanban.lifecycle(kind).statusIDs }, acceptanceStep: { _ in false }, acceptsFrom: { _, _ in false },
                   settings: settings, models: models, now: now)
    }

    func event(_ stage: EvidenceStage, _ note: String?, at time: Date, model: String? = nil, source: LifecycleSource = .automatic) -> LifecycleEvent {
        LifecycleEvent(id: UUID(), project: "/p", feature: "f", stage: stage, timestamp: time, actor: "boris", source: source, model: model, note: note)
    }
}
