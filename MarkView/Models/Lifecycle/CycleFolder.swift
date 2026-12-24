import Foundation

// The fold of the workflow journal into the stays and rounds of one item (`CycleTime.swift` holds the values). Foundation only.

// MARK: - Folding the journal

/// What the app knows about an item besides its journal.
struct CycleItemInfo: Equatable, Sendable {
    let kind: IssueKind
    let issue: String
    let title: String
    /// The status stored in the item's file now.
    let status: String
    /// The `created` date of the item's front matter: the start of that day in UTC, the way MarkView writes it (FeatureStore.today);
    /// nil when it has none.
    let created: Date?
}

enum CycleFolder {
    /// `created` is a UTC date (FeatureStore.today), so the day of the first look is read the same way.
    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }()

    /// The journal records of one item, folded into stays and rounds. `role` answers for any status string; the caller gives the
    /// project's workflow first and the flows MarkView knows after it, so that a status the workflow has dropped keeps its role.
    static func fold(_ info: CycleItemInfo, records: [TransitionRecord], role: (String) -> LifecycleRole?, now: Date) -> CycleItem {
        let history = IssueHistory(kind: info.kind, issue: info.issue, all: records)
        var marks: Set<CycleQuality> = []
        let stays = stays(of: history.changes, role: role, marks: &marks)
        guard let first = stays.first else {
            return CycleItem(kind: info.kind, issue: info.issue, title: info.title, status: info.status, stays: [], rounds: [],
                             marks: [.noHistory])
        }

        // The item was created at its first sight only when its `created` date is that very day (the date has no time of day);
        // an earlier date means the item waited unseen, and no date means nothing is known.
        var roundStart: Date? = nil
        if let created = info.created, utc.isDate(created, inSameDayAs: first.entered) { roundStart = first.entered }
        if roundStart == nil { marks.insert(.createdBeforeSight) }

        var builder = CycleRoundBuilder(start: roundStart, observedFrom: first.entered)
        for (index, stay) in stays.enumerated() { builder.add(stay, at: index) }

        // A request the rules refused after the last change.
        var blocked: TransitionRecord?
        if let rejection = history.rejections.last, let change = history.lastChange, rejection.at > change.at { blocked = rejection }

        return CycleItem(kind: info.kind, issue: info.issue, title: info.title, status: info.status, stays: stays, rounds: builder.rounds,
                         reopens: builder.reopens, rollbacks: builder.rollbacks, marks: marks, blocked: blocked)
    }

    /// The changes as stays: each record of a new status closes the stay before it.
    private static func stays(of changes: [TransitionRecord], role: (String) -> LifecycleRole?,
                              marks: inout Set<CycleQuality>) -> [CycleStay] {
        var stays: [CycleStay] = []
        for record in changes {
            let status = LifecycleVocabulary.normalize(record.to)
            if stays.last?.status == status { continue }
            let cause = cause(of: record)
            var at = record.at
            if let previous = stays.last, at < previous.entered { at = previous.entered; marks.insert(.clockSkew) }
            if !stays.isEmpty {
                stays[stays.count - 1].left = at
                stays[stays.count - 1].leftBy = cause
            }
            let resolved = role(status)
            if resolved == nil { marks.insert(.unknownStatus) }
            switch cause {
            case .outsideEdit: marks.insert(.outsideEdit)
            case .replacement: marks.insert(.replaced)
            case .firstSight, .transition: break
            }
            if record.override { marks.insert(.forced) }
            stays.append(CycleStay(status: status, role: resolved, entered: at, left: nil, cause: cause, leftBy: nil, actor: record.actor,
                                   forced: record.override, reason: record.reason))
        }
        return stays
    }

    private static func cause(of record: TransitionRecord) -> CycleCause {
        switch record.phase {
        case .baseline: return .firstSight
        case .external: return .outsideEdit
        default: return record.transitionKind == .replacement ? .replacement : .transition(record.transitionKind)
        }
    }
}

/// Cuts the stays of an item into rounds, in the order they are added.
private struct CycleRoundBuilder {
    private var closed: [CycleRound] = []
    private var current: CycleRound
    private var previous: CycleStay?
    private(set) var reopens = 0
    private(set) var rollbacks = 0

    var rounds: [CycleRound] { closed + [current] }

    init(start: Date?, observedFrom: Date) {
        current = CycleRound(index: 0, start: start, observedFrom: observedFrom, stays: 0...0)
    }

    mutating func add(_ stay: CycleStay, at index: Int) {
        let before = previous?.effectiveRole
        if isReopening(stay, after: before) { beginRound(with: stay, at: index) }
        current.stays = current.stays.lowerBound...index
        switch stay.effectiveRole {
        case .active: noteWork(stay, after: before)
        case .completed: noteCompletion(stay, after: before)
        case .cancelled: noteCancellation(stay, after: before)
        case .notStarted: if stay.cause.isEvent, before == .active { rollbacks += 1 }
        }
        previous = stay
    }

    /// A real move from a completed or dropped status back to work or to waiting.
    private func isReopening(_ stay: CycleStay, after before: LifecycleRole?) -> Bool {
        guard stay.cause.isEvent, before == .completed || before == .cancelled else { return false }
        return stay.effectiveRole == .notStarted || stay.effectiveRole == .active
    }

    private mutating func beginRound(with stay: CycleStay, at index: Int) {
        current.stays = current.stays.lowerBound...(index - 1)
        closed.append(current)
        reopens += 1
        current = CycleRound(index: closed.count, start: stay.entered, observedFrom: stay.entered, stays: index...index)
    }

    private mutating func noteWork(_ stay: CycleStay, after before: LifecycleRole?) {
        guard before != .active, current.firstActive == nil, !current.startedBeforeSight else { return }
        if stay.cause.isEvent { current.firstActive = stay.entered } else { current.startedBeforeSight = true }
    }

    /// The first completed status finishes the round; a further one accepts the delivery.
    private mutating func noteCompletion(_ stay: CycleStay, after before: LifecycleRole?) {
        if before == .completed {
            if stay.cause.isEvent, current.completed != nil, current.accepted == nil { current.accepted = stay.entered }
            return
        }
        guard current.completed == nil, !current.finishedBeforeSight else { return }
        if stay.cause.isEvent {
            current.completed = stay.entered
            current.completedStatus = stay.status
        } else {
            current.finishedBeforeSight = true
        }
    }

    private mutating func noteCancellation(_ stay: CycleStay, after before: LifecycleRole?) {
        if before != .cancelled, stay.cause.isEvent, current.cancelled == nil { current.cancelled = stay.entered }
    }
}

// MARK: - Roles of statuses

/// Where a status gets its role from: the project's workflow first, then the flows MarkView knows (so a status the workflow dropped
/// keeps the meaning it had), then the words of the status itself. Nil only for a name nothing recognises.
struct CycleRoles: Sendable {
    /// The project workflow's answer for (kind, status).
    let workflow: @Sendable (IssueKind, String) -> LifecycleRole?
    /// The flows MarkView ships (`WorkflowFlow.catalogue` and the standard workflow), in the order to try them.
    let known: @Sendable (IssueKind, String) -> LifecycleRole?

    func role(_ kind: IssueKind, _ status: String) -> LifecycleRole? {
        let value = LifecycleVocabulary.normalize(status)
        return workflow(kind, value) ?? known(kind, value) ?? Self.byName(kind, value)
    }

    /// The words of a status written by hand (`done`, `rejected`): the same sets the filters use.
    static func byName(_ kind: IssueKind, _ status: String) -> LifecycleRole? {
        let value = LifecycleVocabulary.normalize(status)
        if IssueStatus.inProgress.contains(value) { return .active }
        switch kind {
        case .feature:
            if IssueStatus.implementedFeature.contains(value) { return .completed }
            if IssueStatus.closedFeature.contains(value) { return .cancelled }
        case .bug:
            if IssueStatus.closedBug.contains(value) { return .completed }
        }
        return nil
    }
}
