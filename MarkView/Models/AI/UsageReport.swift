import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// One value of a breakdown. A task is a project's (two projects may each have a "BUG-7"), so among several projects the row of
/// a task names its project as well.
struct UsageRowKey: Hashable, Sendable {
    var value: String
    var project: String?

    init(_ value: String, project: String? = nil) {
        self.value = value
        self.project = project
    }
}

/// A row of the breakdown: what one value used in the period, and in the stretch before it.
struct UsageRow: Identifiable, Equatable, Sendable {
    var key: UsageRowKey
    var sum: UsageSum
    /// Nil when the value used nothing in the stretch before.
    var before: UsageSum?

    var id: UsageRowKey { key }
}

/// One bar of the chart: a day, a week or a month, and what each value of the breakdown used in it.
struct UsageChartBar: Identifiable, Equatable, Sendable {
    var start: Date
    var label: String
    var parts: [UsageRowKey: UsageSum] = [:]

    var id: Date { start }
}

/// What the AI Usage screen shows of the ledger for one `UsageQuery`. Every figure is a sum of ledger entries.
struct UsageReport: Equatable, Sendable {
    /// The value that used the most, for the sentence at the top.
    struct Leader: Equatable, Sendable {
        var dimension: UsageDimension
        var key: UsageRowKey
        var sum: UsageSum
    }

    /// Why there is nothing to show.
    enum Nothing: Equatable, Sendable {
        /// Nothing was ever counted for the scope.
        case ever
        /// Nothing in the period; the scope has entries at other times.
        case inPeriod
        /// Nothing in the rows the person opened.
        case chosen
    }

    var query: UsageQuery
    var span: UsageSpan
    /// When the ledger was read.
    var made: Date
    /// What is shown, and what the same choice used in the stretch before (nil when there is nothing to compare with).
    var now = UsageSum()
    var before: UsageSum?
    var leader: Leader?
    var largestTask: UsageRow?
    /// The chats with no task among what is shown, largest first.
    var chats: [UsageChat] = []
    /// The breakdown, largest first by the measure.
    var rows: [UsageRow] = []
    /// The values that have a colour of their own, in the order of the colours; every other value is drawn as "Other".
    var series: [UsageRowKey] = []
    var bars: [UsageChartBar] = []
    /// The newest single calls, when the query lists them.
    var calls: [UsageEntry] = []
    var nothing: Nothing?

    /// How many values are told apart by colour.
    static let colours = 7
    /// How many single calls are listed.
    static let listedCalls = 200

    /// The chats with no task add up to this.
    var loose: UsageSum {
        chats.reduce(into: UsageSum()) { $0.add($1.sum) }
    }
}

extension UsageReport {
    /// Reads the ledger for `query`, for a window whose project is `project`. It waits for the ledger: never call it on the
    /// main thread.
    static func make(_ query: UsageQuery, project: String, ledger: UsageLedger, now: Date = Date(),
                     calendar: Calendar = UsageQuery.calendar) -> UsageReport {
        // One state of the ledger for the whole report: a write between two of its reads would make its sums disagree.
        ledger.together { read(query, project: project, ledger: ledger, now: now, calendar: calendar) }
    }

    private static func read(_ query: UsageQuery, project: String, ledger: UsageLedger, now: Date, calendar: Calendar) -> UsageReport {
        let span = query.span(now: now, calendar: calendar)
        var scope: [UsageDimension: String] = [:]
        if query.scope == .project { scope[.project] = project }
        var matching = scope
        for filter in query.filters { matching[filter.dimension] = filter.value }
        let filter = UsageFilter(from: span.from, to: span.to, matching: matching)
        let earlier = span.before.map { UsageFilter(from: $0.lowerBound, to: $0.upperBound, matching: matching) }

        var report = UsageReport(query: query, span: span, made: now)
        report.now = ledger.total(filter)
        report.before = earlier.map { ledger.total($0) }
        guard report.now.entries > 0 || report.now.tokens > 0 else {
            if !query.filters.isEmpty {
                report.nothing = .chosen
            } else {
                report.nothing = ledger.total(UsageFilter(matching: scope)).entries > 0 ? .inPeriod : .ever
            }
            return report
        }

        let measure = query.measure
        func largestFirst(_ groups: [UsageRowKey: UsageSum]) -> [(key: UsageRowKey, sum: UsageSum)] {
            groups.map { (key: $0.key, sum: $0.value) }.sorted {
                let (a, b) = (measure.value(of: $0.sum), measure.value(of: $1.sum))
                if a != b { return a > b }
                if $0.sum.tokens != $1.sum.tokens { return $0.sum.tokens > $1.sum.tokens }
                return ($0.key.value, $0.key.project ?? "") < ($1.key.value, $1.key.project ?? "")
            }
        }

        let current = groups(filter, by: query.by, in: ledger)
        let previous = earlier.map { groups($0, by: query.by, in: ledger) } ?? [:]
        report.rows = largestFirst(current).map { UsageRow(key: $0.key, sum: $0.sum, before: previous[$0.key]) }

        // The colour of a value follows the value, not its place in the table: it is given by what the value used in tokens
        // over the period, and stays when the measure or the step of the calendar changes.
        report.series = current.sorted {
            if $0.value.tokens != $1.value.tokens { return $0.value.tokens > $1.value.tokens }
            return ($0.key.value, $0.key.project ?? "") < ($1.key.value, $1.key.project ?? "")
        }.prefix(colours).map(\.key)

        let chosen = Set(query.filters.map(\.dimension))
        if let named = [UsageDimension.work, .operation, .model].first(where: { !chosen.contains($0) }) {
            let of = named == query.by ? current : groups(filter, by: named, in: ledger)
            report.leader = largestFirst(of).first.map { Leader(dimension: named, key: $0.key, sum: $0.sum) }
        }
        if !chosen.contains(.task) {
            let tasks = query.by == .task ? current : groups(filter, by: .task, in: ledger)
            report.largestTask = largestFirst(tasks).first { !$0.key.value.isEmpty }.map { UsageRow(key: $0.key, sum: $0.sum) }
        }
        if matching[.task, default: ""].isEmpty {
            var loose = filter
            loose.matching[.task] = ""
            loose.only = .sessions
            report.chats = ledger.chats(loose)
        }

        report.bars = bars(days(filter, by: query.by, in: ledger), span: span, step: query.step, calendar: calendar)
        if let list = query.calls {
            var listed = filter
            switch list {
            case .all: break
            case .notAccepted: listed.only = .notAccepted
            case .failed: listed.only = .failed
            }
            report.calls = ledger.calls(listed, limit: listedCalls)
        }
        return report
    }

    /// The dimension the groups of a breakdown lie within: a task is a project's, so among several projects each project's
    /// tasks are groups of their own.
    private static func outer(of filter: UsageFilter, by dimension: UsageDimension) -> UsageDimension? {
        dimension == .task && filter.matching[.project] == nil ? .project : nil
    }

    private static func groups(_ filter: UsageFilter, by dimension: UsageDimension, in ledger: UsageLedger) -> [UsageRowKey: UsageSum] {
        let found = ledger.groups(filter, by: dimension, within: outer(of: filter, by: dimension))
        // Two spellings the ledger tells apart and Swift does not (a folder's name composed and decomposed) are one row.
        return Dictionary(found.map { (UsageRowKey($0.key, project: $0.within), $0.sum) }) { one, other in
            var sum = one
            sum.add(other)
            return sum
        }
    }

    private static func days(_ filter: UsageFilter, by dimension: UsageDimension, in ledger: UsageLedger) -> [(day: String, key: UsageRowKey, sum: UsageSum)] {
        ledger.days(filter, by: dimension, within: outer(of: filter, by: dimension)).map { ($0.day, UsageRowKey($0.key, project: $0.within), $0.sum) }
    }

    /// The bars of the period in the local calendar: every day, week or month of it, also one in which nothing was used. A
    /// period with no first day ("All") starts at the first day that has entries.
    private static func bars(_ days: [(day: String, key: UsageRowKey, sum: UsageSum)], span: UsageSpan, step: UsageStep,
                             calendar: Calendar) -> [UsageChartBar] {
        func date(_ day: String) -> Date? {
            let parts = day.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3 else { return nil }
            return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        }
        func start(of day: Date) -> Date {
            switch step {
            case .day: return calendar.startOfDay(for: day)
            case .week: return calendar.dateInterval(of: .weekOfYear, for: day)?.start ?? day
            case .month: return calendar.dateInterval(of: .month, for: day)?.start ?? day
            }
        }
        let dated = days.compactMap { item in date(item.day).map { (date: $0, key: item.key, sum: item.sum) } }
        guard let first = span.from ?? dated.map(\.date).min() else { return [] }

        let names = DateFormatter()
        names.calendar = calendar
        names.timeZone = calendar.timeZone
        names.locale = Locale(identifier: "en_US")
        names.dateFormat = step == .month ? "MMM yyyy" : "MMM d"

        var bars: [UsageChartBar] = []
        var place: [Date: Int] = [:]
        var day = calendar.startOfDay(for: first)
        while day < span.to {
            let at = start(of: day)
            if place[at] == nil {
                place[at] = bars.count
                bars.append(UsageChartBar(start: at, label: (step == .week ? "Week of " : "") + names.string(from: at)))
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        for item in dated {
            guard let index = place[start(of: item.date)] else { continue }
            bars[index].parts[item.key, default: UsageSum()].add(item.sum)
        }
        return bars
    }
}
