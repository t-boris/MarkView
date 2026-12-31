import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// A piece of a sentence the AI Usage screen says, and how it is set.
struct UsagePhrase: Equatable, Sendable {
    enum Tone: Equatable, Sendable {
        case plain, strong
        /// A comparison with the stretch before: more was used, less, or about the same.
        case more, less, same
    }

    var text: String
    var tone = Tone.plain

    static func plain(_ text: String) -> UsagePhrase { UsagePhrase(text: text) }
    static func strong(_ text: String) -> UsagePhrase { UsagePhrase(text: text, tone: .strong) }
}

/// How a figure stands against the same figure of the stretch before.
enum UsageChange: Equatable, Sendable {
    /// Nothing was used before.
    case new
    case same
    /// By how many percent.
    case more(Int)
    case less(Int)

    init(now: Double, before: Double) {
        guard before > 0 else { self = .new; return }
        let percent = Int(((now - before) / before * 100).rounded())
        self = abs(percent) < 3 ? .same : (percent > 0 ? .more(percent) : .less(-percent))
    }
}

/// Something in the figures that deserves a look, with what can be done about it.
struct UsageFinding: Identifiable, Equatable, Sendable {
    enum Action: Equatable, Sendable {
        case showChats, showNotAccepted, showFailed

        var title: String { self == .showChats ? "Show and assign" : "Show the calls" }
    }

    var id: String
    /// It asks for a look; false for a note that only explains a figure.
    var warns = true
    var phrases: [UsagePhrase]
    var action: Action?
}

extension UsageFormat {
    private static let counts: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US")
        formatter.maximumFractionDigits = 0
        return formatter
    }()

    /// "1,912".
    static func count(_ value: Int) -> String {
        counts.string(from: NSNumber(value: value)) ?? String(value)
    }

    /// "42 s", "31 m", "1 h 08 m".
    static func duration(_ seconds: Double) -> String {
        let whole = Int(max(0, seconds).rounded())
        if whole < 60 { return "\(whole) s" }
        let minutes = Int((max(0, seconds) / 60).rounded())
        if minutes < 60 { return "\(minutes) m" }
        return "\(minutes / 60) h " + String(format: "%02d", minutes % 60) + " m"
    }

    /// A value of `measure` as the screen writes it.
    static func amount(_ value: Double, in measure: UsageMeasure) -> String {
        switch measure {
        case .tokens: return tokens(Int(value.rounded()))
        case .requests: return count(Int(value.rounded()))
        case .time: return duration(value)
        }
    }

    static func amount(_ sum: UsageSum, in measure: UsageMeasure) -> String {
        amount(measure.value(of: sum), in: measure)
    }

    /// The share of `part` in `whole`, in percent.
    static func share(_ part: Double, of whole: Double) -> Int {
        whole > 0 ? Int((part / whole * 100).rounded()) : 0
    }
}

extension UsageScreenModel {
    /// The sentence at the top: what the period used, against the stretch before, and what used the most.
    func sentence(for report: UsageReport, calendar: Calendar = UsageQuery.calendar) -> [UsagePhrase] {
        let query = report.query, measure = query.measure, now = report.now
        let whose = !query.filters.isEmpty ? "what is chosen" : (query.scope == .project ? "this project" : "all projects")
        var said: [UsagePhrase] = [
            .plain(Self.periodWords(query, span: report.span, calendar: calendar) + " " + whose + " used "),
            .strong(UsageFormat.tokens(now.tokens) + " tokens"), .plain(" in "),
            .strong(UsageFormat.count(now.requests) + (now.requests == 1 ? " request" : " requests")), .plain(" and "),
            .strong(UsageFormat.duration(now.seconds)), .plain(" of assistant time")
        ]
        if let before = report.before {
            let words = report.span.beforeWords
            switch UsageChange(now: measure.value(of: now), before: measure.value(of: before)) {
            case .new:
                said.append(.plain("; nothing was used " + (words == "yesterday" ? words : "in " + words)))
            case .same:
                said += [.plain(": "), UsagePhrase(text: "about the same as " + words, tone: .same),
                         .plain(" (" + UsageFormat.amount(before, in: measure) + ")")]
            case .more(let percent):
                said += [.plain(": "), UsagePhrase(text: "\(percent)% more than " + words, tone: .more),
                         .plain(" (" + UsageFormat.amount(before, in: measure) + ")")]
            case .less(let percent):
                said += [.plain(": "), UsagePhrase(text: "\(percent)% less than " + words, tone: .less),
                         .plain(" (" + UsageFormat.amount(before, in: measure) + ")")]
            }
        }
        said.append(.plain(". "))
        guard let leader = report.leader else { return said }
        var name = name(of: leader.key, by: leader.dimension)
        if leader.dimension == .work { name = name.lowercased() }
        said += [.strong("\(UsageFormat.share(measure.value(of: leader.sum), of: measure.value(of: now)))%"), .plain(" went to " + name)]
        if let task = report.largestTask {
            said += [.plain("; the largest task is "), .strong(self.name(of: task.key, by: .task)),
                     .plain(" (" + UsageFormat.amount(task.sum, in: measure) + ")")]
        }
        said.append(.plain("."))
        return said
    }

    /// What deserves a look in what is shown, each with what can be done about it.
    func findings(for report: UsageReport) -> [UsageFinding] {
        let now = report.now
        var found: [UsageFinding] = []
        if !report.chats.isEmpty, !report.query.showsChatsWithNoTask {
            let loose = report.loose
            found.append(UsageFinding(id: "chats", phrases: [
                .strong(report.chats.count == 1 ? "1 chat with no task" : "\(UsageFormat.count(report.chats.count)) chats with no task"),
                .plain(" used \(UsageFormat.tokens(loose.tokens)) tokens (\(UsageFormat.share(Double(loose.tokens), of: Double(now.tokens)))% of what is shown).")
            ], action: .showChats))
        }
        if now.notAccepted > 0, report.query.calls != .notAccepted {
            found.append(UsageFinding(id: "not-accepted", phrases: [
                .strong(now.notAccepted == 1 ? "1 answer" : "\(UsageFormat.count(now.notAccepted)) answers"),
                .plain(" \(now.notAccepted == 1 ? "was" : "were") not accepted: \(UsageFormat.tokens(now.notAcceptedTokens)) tokens went into \(now.notAccepted == 1 ? "it" : "them").")
            ], action: .showNotAccepted))
        }
        if now.failed > 0, report.query.calls != .failed {
            found.append(UsageFinding(id: "failed", phrases: [
                .strong(now.failed == 1 ? "1 call" : "\(UsageFormat.count(now.failed)) calls"),
                .plain(" failed, ran out of time or \(now.failed == 1 ? "was" : "were") stopped after the assistant had used \(UsageFormat.tokens(now.failedTokens)) tokens.")
            ], action: .showFailed))
        }
        if now.waited >= 60 {
            found.append(UsageFinding(id: "waited", warns: false, phrases: [
                .plain("Assistants waited "), .strong(UsageFormat.duration(now.waited)),
                .plain(" for an answer of yours; that time is not in the figures.")
            ]))
        }
        for (assistant, why) in intake.problems.sorted(by: { $0.key.displayName < $1.key.displayName }) {
            found.append(UsageFinding(id: "logs:" + assistant.rawValue, warns: false, phrases: [
                .plain("The sessions of "), .strong(assistant.displayName), .plain(" are not counted: " + why)
            ]))
        }
        return found
    }

    func act(_ action: UsageFinding.Action) {
        change { query in
            switch action {
            case .showChats: query.showChatsWithNoTask()
            case .showNotAccepted: query.list(.notAccepted)
            case .showFailed: query.list(.failed)
            }
        }
    }

    /// "Today", "In the last 7 days", "From Dec 1 to Dec 15".
    static func periodWords(_ query: UsageQuery, span: UsageSpan, calendar: Calendar) -> String {
        switch query.period {
        case .today: return "Today"
        case .week: return "In the last 7 days"
        case .days30: return "In the last 30 days"
        case .thisMonth: return "This month"
        case .all: return "In all the time counted"
        case .dates:
            let last = calendar.date(byAdding: .day, value: -1, to: span.to) ?? span.to
            guard let first = span.from, !calendar.isDate(first, inSameDayAs: last) else { return "On " + dayWords(last, calendar: calendar) }
            return "From " + dayWords(first, calendar: calendar) + " to " + dayWords(last, calendar: calendar)
        }
    }

    /// "Dec 30", and with its year when it is not this one.
    static func dayWords(_ day: Date, calendar: Calendar, now: Date = Date()) -> String {
        let names = DateFormatter()
        names.calendar = calendar
        names.timeZone = calendar.timeZone
        names.locale = Locale(identifier: "en_US")
        names.dateFormat = calendar.component(.year, from: day) == calendar.component(.year, from: now) ? "MMM d" : "MMM d, yyyy"
        return names.string(from: day)
    }
}
