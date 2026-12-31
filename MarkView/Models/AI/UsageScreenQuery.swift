import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Whose figures the AI Usage screen shows.
enum UsageScope: String, CaseIterable, Sendable {
    case project, all

    var title: String { self == .project ? "This project" : "All projects" }
}

/// The time the screen shows figures of.
enum UsagePeriod: String, CaseIterable, Sendable {
    case today, week = "7", days30 = "30", thisMonth = "month", all
    /// Between two dates the person names.
    case dates

    /// The periods offered side by side; two dates are asked for apart.
    static let offered: [UsagePeriod] = [.today, .week, .days30, .thisMonth, .all]

    var title: String {
        switch self {
        case .today: return "Today"
        case .week: return "7 days"
        case .days30: return "30 days"
        case .thisMonth: return "This month"
        case .all: return "All"
        case .dates: return "Dates"
        }
    }
}

/// What a figure counts.
enum UsageMeasure: String, CaseIterable, Sendable {
    case tokens, requests, time

    var title: String {
        switch self {
        case .tokens: return "Tokens"
        case .requests: return "Requests"
        case .time: return "Time"
        }
    }

    func value(of sum: UsageSum) -> Double {
        switch self {
        case .tokens: return Double(sum.tokens)
        case .requests: return Double(sum.requests)
        case .time: return sum.seconds
        }
    }
}

/// The step of the calendar the chart is drawn in.
enum UsageStep: String, CaseIterable, Sendable {
    case day, week, month

    var title: String { rawValue.capitalized }
}

/// Which single calls are listed in place of the breakdown.
enum UsageCallList: String, Sendable {
    case all
    /// Calls whose answer was not accepted.
    case notAccepted
    /// Calls whose run did not end well.
    case failed
}

extension UsageDimension {
    /// The breakdowns the screen offers, in the order of their switch.
    static let offered: [UsageDimension] = [.work, .project, .task, .model, .assistant, .operation, .source]

    var title: String {
        switch self {
        case .work: return "Type of work"
        case .project: return "Project"
        case .task: return "Task"
        case .model: return "Model"
        case .assistant: return "Assistant"
        case .operation: return "Operation"
        case .source: return "Started from"
        case .session: return "Session"
        }
    }
}

/// A span of time and the one it is compared with.
struct UsageSpan: Equatable, Sendable {
    /// Nil: from the first call counted.
    var from: Date?
    var to: Date
    /// The same stretch one step earlier, up to the same moment of it; nil when there is nothing to compare with.
    var before: Range<Date>?
    /// How the earlier stretch is called in a sentence: "yesterday", "the 7 days before".
    var beforeWords = ""
}

/// What the person chose on the AI Usage screen: every figure on it follows from this and the ledger.
struct UsageQuery: Equatable, Sendable {
    struct Filter: Equatable, Sendable {
        var dimension: UsageDimension
        var value: String
    }

    var scope = UsageScope.project
    var period = UsagePeriod.week
    /// The two days of `.dates`, both counted.
    var firstDay = Date()
    var lastDay = Date()
    var measure = UsageMeasure.tokens
    var step = UsageStep.day
    var by = UsageDimension.work
    /// The rows the person opened, outermost first.
    var filters: [Filter] = []
    /// The single calls shown in place of the breakdown; nil for the breakdown.
    var calls: UsageCallList?

    /// How deep a row opens before its single calls are shown.
    static let depth = 3

    /// The calendar the screen counts in: the ledger names a day by its Gregorian date in this Mac's time zone, whatever
    /// calendar the person's settings name; the week starts where their settings say.
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        calendar.firstWeekday = Calendar.current.firstWeekday
        return calendar
    }

    func span(now: Date, calendar: Calendar) -> UsageSpan {
        let today = calendar.startOfDay(for: now)
        func days(_ count: Int, from day: Date) -> Date { calendar.date(byAdding: .day, value: count, to: day) ?? day }
        let end = days(1, from: today)
        switch period {
        case .today:
            return UsageSpan(from: today, to: end, before: days(-1, from: today)..<days(-1, from: now), beforeWords: "yesterday")
        case .week, .days30:
            let length = period == .week ? 7 : 30
            let from = days(1 - length, from: today)
            return UsageSpan(from: from, to: end, before: days(-length, from: from)..<days(-length, from: now),
                             beforeWords: "the \(length) days before")
        case .thisMonth:
            let from = calendar.dateInterval(of: .month, for: now)?.start ?? today
            let earlier = calendar.date(byAdding: .month, value: -1, to: from) ?? from
            let until = min(calendar.date(byAdding: .month, value: -1, to: now) ?? from, from)
            return UsageSpan(from: from, to: end, before: earlier..<max(earlier, until), beforeWords: "the same days of last month")
        case .all:
            return UsageSpan(from: nil, to: end)
        case .dates:
            let from = calendar.startOfDay(for: min(firstDay, lastDay))
            let to = days(1, from: calendar.startOfDay(for: max(firstDay, lastDay)))
            let length = max(1, calendar.dateComponents([.day], from: from, to: to).day ?? 1)
            // Days that are not over yet are compared with the same part of the stretch before, as the other periods are.
            let earlier = days(-length, from: from)
            return UsageSpan(from: from, to: to, before: earlier..<max(earlier, min(from, days(-length, from: now))),
                             beforeWords: length == 1 ? "the day before" : "the \(length) days before")
        }
    }

    // MARK: - Opening rows

    /// The breakdown shown after a row is opened: the first the person has not chosen a value of yet.
    private var nextBreakdown: UsageDimension {
        let used = Set(filters.map(\.dimension))
        let order: [UsageDimension] = [.work, .task, .operation, .model, .source, .project, .assistant]
        return order.first { !used.contains($0) && !($0 == .project && scope == .project) } ?? by
    }

    /// A row of the breakdown is opened: only its entries are shown, by the next breakdown, and at last as single calls.
    /// `project` is the project of a task's row shown among several projects: the task is that project's.
    mutating func open(_ value: String, project: String? = nil) {
        guard calls == nil, !filters.contains(where: { $0.dimension == by }) else { return }
        if let project, by == .task, !filters.contains(where: { $0.dimension == .project }) {
            filters.append(Filter(dimension: .project, value: project))
        }
        filters.append(Filter(dimension: by, value: value))
        if filters.count >= Self.depth {
            calls = .all
        } else {
            by = nextBreakdown
        }
    }

    /// One of the opened rows is closed. A task is its project's: among all projects it is closed with its project.
    mutating func drop(_ index: Int) {
        guard filters.indices.contains(index) else { return }
        let dropped = filters.remove(at: index)
        if dropped.dimension == .project, scope == .all { filters.removeAll { $0.dimension == .task && !$0.value.isEmpty } }
        calls = nil
        if filters.contains(where: { $0.dimension == by }) { by = nextBreakdown }
    }

    /// Another breakdown is chosen: the rows opened by it are closed, since a breakdown by a value already chosen is one row.
    mutating func breakDown(by dimension: UsageDimension) {
        filters.removeAll { $0.dimension == dimension }
        by = dimension
        calls = nil
    }

    /// The chats nobody gave a task among what is shown, by where they were started; those of one project when the row
    /// pressed was a project's.
    mutating func showChatsWithNoTask(of project: String? = nil) {
        filters.removeAll { $0.dimension == .task || (project != nil && $0.dimension == .project) }
        if let project { filters.append(Filter(dimension: .project, value: project)) }
        filters.append(Filter(dimension: .task, value: ""))
        calls = nil
        by = filters.contains { $0.dimension == .source } ? nextBreakdown : .source
    }

    /// This project or all of them, in a window whose project is `project`. One project's figures are of that project: a
    /// project chosen among all is let go. A task opened in this project stays this project's among all of them.
    mutating func choose(_ scope: UsageScope, project: String?) {
        let widened = scope == .all && self.scope == .project
        self.scope = scope
        if widened, let project, !filters.contains(where: { $0.dimension == .project }),
           let task = filters.firstIndex(where: { $0.dimension == .task && !$0.value.isEmpty }) {
            filters.insert(Filter(dimension: .project, value: project), at: task)
            if by == .project { by = nextBreakdown }
        }
        guard scope == .project, filters.contains(where: { $0.dimension == .project }) else { return }
        filters.removeAll { $0.dimension == .project }
        if calls != nil, filters.count < Self.depth { calls = nil }
        if filters.contains(where: { $0.dimension == by }) { by = nextBreakdown }
    }

    /// The whole of one task of this project, since its first call: what the line on a feature or a bug opens.
    mutating func show(_ task: UsageTask, now: Date = Date(), calendar: Calendar = UsageQuery.calendar) {
        scope = .project
        choose(.all, now: now, calendar: calendar)
        filters = [Filter(dimension: .task, value: task.key)]
        calls = nil
        by = nextBreakdown
    }

    /// Another period: the chart starts in the step that shows it best, which the person may change afterwards.
    mutating func choose(_ period: UsagePeriod, now: Date = Date(), calendar: Calendar = UsageQuery.calendar) {
        self.period = period
        let span = span(now: now, calendar: calendar)
        guard let from = span.from else { step = .week; return }
        let days = calendar.dateComponents([.day], from: from, to: span.to).day ?? 1
        step = days <= 45 ? .day : (days <= 200 ? .week : .month)
    }

    /// The part of the query a window keeps between sessions, as it is stored; the rows the person opened are not kept.
    struct Kept: Equatable {
        var scope: String
        var period: String
        var firstDay: Double
        var lastDay: Double
        var measure: String
        var step: String
        var breakdown: String
    }

    var kept: Kept {
        get {
            Kept(scope: scope.rawValue, period: period.rawValue, firstDay: firstDay.timeIntervalSince1970,
                 lastDay: lastDay.timeIntervalSince1970, measure: measure.rawValue, step: step.rawValue, breakdown: by.rawValue)
        }
        set {
            // A value this MarkView does not know (written by a later one) leaves the choice as it is.
            scope = UsageScope(rawValue: newValue.scope) ?? scope
            period = UsagePeriod(rawValue: newValue.period) ?? period
            if newValue.firstDay > 0 { firstDay = Date(timeIntervalSince1970: newValue.firstDay) }
            if newValue.lastDay > 0 { lastDay = Date(timeIntervalSince1970: newValue.lastDay) }
            measure = UsageMeasure(rawValue: newValue.measure) ?? measure
            step = UsageStep(rawValue: newValue.step) ?? step
            if let breakdown = UsageDimension(rawValue: newValue.breakdown), UsageDimension.offered.contains(breakdown),
               !filters.contains(where: { $0.dimension == breakdown }) {
                by = breakdown
            }
        }
    }

    /// The single calls of what is shown, in place of the breakdown; nil brings the breakdown back.
    mutating func list(_ calls: UsageCallList?) {
        self.calls = calls
        if calls == nil, filters.contains(where: { $0.dimension == by }) { by = nextBreakdown }
    }

    mutating func showEverything() {
        filters = []
        calls = nil
        by = .work
    }

    /// Only the chats nobody gave a task are shown: the screen lists them to be assigned.
    var showsChatsWithNoTask: Bool {
        calls == nil && filters.contains { $0.dimension == .task && $0.value.isEmpty }
    }
}
