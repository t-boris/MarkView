import Charts
import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The main screen of the Audit (Project Audit, REQ-012): what the checks noticed, newest first, beside today's counts,
/// the files that are changing and the open problems by kind.
struct AuditLiveView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var host: AuditHost
    let show: (AuditProblem) -> Void
    let seeAll: (AuditRuleGroup?) -> Void
    /// Opens the plan, where the batches are looked through and fixed.
    let openPlan: () -> Void
    @State private var kind: AuditFeedEvent.Kind?
    @State private var page = 0

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 14) {
                AuditPanel(title: "") { feed }
                if events.isEmpty { start }
            }
            VStack(spacing: 14) {
                today
                trend
                changing
                byKind
                AuditPanel(title: "How it watches") {
                    Text("The measured rules run on the files that changed, a moment after they are saved, with no assistant call. "
                         + "The assistant reads code only when you ask for a review.")
                        .uiFont(size: 11.5).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(width: 320)
        }
    }

    private var events: [AuditFeedEvent] {
        host.feed.events.filter { event in kind == nil || event.kind == kind || (kind == .appeared && event.kind == .worse) }
    }

    @ViewBuilder
    private var feed: some View {
        HStack(spacing: 6) {
            Text("WHAT CHANGED WHILE YOU WORK").uiFont(size: 10, weight: .semibold).foregroundColor(palette.textDim)
            Spacer()
            chip("All", nil)
            chip("New", .appeared)
            chip("Fixed", .fixed)
        }
        if events.isEmpty {
            emptyFeed
        } else {
            eventList
        }
    }

    private var emptyFeed: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(host.feed.events.isEmpty ? "Nothing has changed since the last check" : "Nothing of this kind yet")
                .uiFont(size: 14, weight: .semibold).foregroundColor(palette.textBright)
            Text(host.watching
                 ? "The audit is watching. When a saved file adds a problem, makes one worse or removes one, it is listed here."
                 : "Turn on Watch continuously and the audit checks every file you or an assistant saves, and lists here what appeared, "
                   + "got worse or was fixed. Without it, the list grows with every Check everything now.")
                .uiFont(size: 12).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
            emptyFeedActions
        }
        .padding(.vertical, 18)
    }

    private var emptyFeedActions: some View {
        HStack(spacing: 8) {
            if !host.watching { Button("Watch continuously") { host.setWatching(true) }.controlSize(.small) }
            Button("See the \(host.problems.count.formatted()) open problems") { seeAll(nil) }.controlSize(.small)
        }
    }

    @ViewBuilder
    private var eventList: some View {
        let shown = AuditPager.rows(of: events, page: page)
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(shown) { event in
                if event.id != shown.first?.id { Divider().background(palette.border) }
                row(event)
            }
        }
        AuditPager(count: events.count, page: $page)
    }

    /// The open problems over the checks of this project, by kind: whether the code is getting better or worse.
    @ViewBuilder
    private var trend: some View {
        let points = host.history.points
        if points.count > 1 {
            AuditPanel(title: "Open problems over time") {
                Chart {
                    ForEach(points) { point in
                        ForEach(AuditRuleGroup.allCases, id: \.self) { group in
                            AreaMark(x: .value("Check", point.date), y: .value("Open", point.counts[group.rawValue] ?? 0))
                                .foregroundStyle(by: .value("Kind", group.title))
                        }
                    }
                }
                .chartForegroundStyleScale(domain: AuditRuleGroup.allCases.map(\.title), range: AuditRuleGroup.allCases.map { palette.color(of: $0) })
                .chartLegend(.hidden)
                .frame(height: 110)
                if let first = points.first, let last = points.last {
                    let change = last.total - first.total
                    Text("\(first.total.formatted()) on \(first.date.formatted(date: .abbreviated, time: .omitted)), \(last.total.formatted()) now"
                         + (change == 0 ? "" : change < 0 ? ": \((-change).formatted()) fewer" : ": \(change.formatted()) more"))
                        .uiFont(size: 11).foregroundColor(change > 0 ? palette.red : change < 0 ? palette.green : palette.textDim)
                }
            }
        }
    }

    /// While the feed is empty the screen says where to start: the serious problems in the code that changes most.
    @ViewBuilder
    private var start: some View {
        let points = AuditScan.startingPoints(host.problems, churn: host.run?.churn ?? [:])
        if !points.isEmpty {
            AuditPanel(title: "Where to start") {
                startIntro(points)
                ForEach(points) { problem in
                    Divider().background(palette.border)
                    startRow(problem)
                }
            }
        }
    }

    private func startIntro(_ points: [AuditProblem]) -> some View {
        // Without a change history the order cannot follow it, and the screen says so (REQ-003).
        let order = host.run?.history.missing.map { "The files are not ordered by how often they change: \($0)." }
            ?? "Inside a kind come the files that changed most in the last 12 months: a problem in code nobody touches can wait."
        return HStack(alignment: .top) {
            Text("The serious problems first: safety, then architecture. " + order)
                .uiFont(size: 12).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Fix these \(points.count)…") {
                host.addToPlan(Set(points.map(\.key)))
                openPlan()
            }
            .controlSize(.small).help("Groups them into batches and opens the plan, where you start the fix")
        }
    }

    private func startRow(_ problem: AuditProblem) -> some View {
        AuditProblemRow(problem: problem, component: host.component(of: problem), showWhy: false, open: { show(problem) }) {
            HStack(spacing: 6) {
                Button("Show") { show(problem) }.controlSize(.small)
                planButton(problem.key)
            }
        }
    }

    private func planButton(_ key: String) -> some View {
        Button(host.plannedKeys.contains(key) ? "In the plan" : "Fix…") {
            host.addToPlan([key])
            openPlan()
        }
        .controlSize(.small).disabled(host.plannedKeys.contains(key))
    }

    private func chip(_ title: String, _ value: AuditFeedEvent.Kind?) -> some View {
        Button {
            kind = value
            page = 0
        } label: {
            Text(title).uiFont(size: 11, weight: kind == value ? .semibold : .regular)
                .foregroundColor(kind == value ? palette.textBright : palette.textDim)
                .padding(.horizontal, 9).padding(.vertical, 2)
                .background(kind == value ? palette.bgActive : palette.bgInput).cornerRadius(10)
        }
        .buttonStyle(.plain)
    }

    private func row(_ event: AuditFeedEvent) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(event.date.formatted(date: Calendar.current.isDateInToday(event.date) ? .omitted : .abbreviated, time: .shortened))
                .uiFont(size: 11).foregroundColor(palette.textDim).monospacedDigit().frame(width: 62, alignment: .leading).padding(.top, 10)
            AuditProblemRow(problem: marked(event), component: host.component(of: event.problem), label: event.title,
                            showWhy: event.kind != .fixed, open: { show(event.problem) }) {
                eventActions(event)
            }
        }
    }

    @ViewBuilder
    private func eventActions(_ event: AuditFeedEvent) -> some View {
        if event.kind == .fixed {
            Text("fixed").uiFont(size: 11).foregroundColor(palette.green)
        } else {
            HStack(spacing: 6) {
                Button("Ignore") { host.ignore([event.problem.key]) }.controlSize(.small)
                Button("Show") { show(event.problem) }.controlSize(.small)
                planButton(event.problem.key)
            }
        }
    }

    /// A fixed problem is drawn with the colour of "good", whatever its level was.
    private func marked(_ event: AuditFeedEvent) -> AuditProblem {
        guard event.kind == .fixed else { return event.problem }
        return event.problem.asFixed()
    }

    private var today: some View {
        let counts = host.feed.counts(since: Calendar.current.startOfDay(for: Date()))
        return AuditPanel(title: "Today") {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(host.problems.count.formatted()).uiFont(size: 26, weight: .semibold).foregroundColor(palette.textBright).monospacedDigit()
                    Text("open").uiFont(size: 12).foregroundColor(palette.textDim)
                }
                Text("+\(counts.appeared) new").uiFont(size: 12, weight: .medium).foregroundColor(counts.appeared > 0 ? palette.red : palette.textDim)
                Text("−\(counts.fixed) fixed").uiFont(size: 12, weight: .medium).foregroundColor(counts.fixed > 0 ? palette.green : palette.textDim)
            }
            if let previous = host.run?.previous {
                Text("The check before this one was on \(previous.date.formatted(date: .abbreviated, time: .shortened)).")
                    .uiFont(size: 11).foregroundColor(palette.textDim)
            }
        }
    }

    @ViewBuilder
    private var changing: some View {
        let day = Calendar.current.startOfDay(for: Date())
        let recent = host.feed.events.filter { $0.date >= day && !$0.problem.path.isEmpty }
        let paths = recent.map(\.problem.path).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        if !paths.isEmpty {
            AuditPanel(title: "Files that changed today") {
                ForEach(paths.prefix(8), id: \.self) { path in
                    changedFile(path, net: netChange(of: path, in: recent))
                }
            }
        }
    }

    /// The problems that appeared in the file minus the ones fixed there.
    private func netChange(of path: String, in recent: [AuditFeedEvent]) -> Int {
        recent.filter { $0.problem.path == path }.reduce(0) { $0 + ($1.kind == .appeared ? 1 : $1.kind == .fixed ? -1 : 0) }
    }

    private func changedFile(_ path: String, net: Int) -> some View {
        HStack {
            Text((path as NSString).lastPathComponent).uiFont(size: 12, design: .monospaced).foregroundColor(palette.accent)
                .lineLimit(1).truncationMode(.middle).help(path)
            Spacer()
            Text(net > 0 ? "+\(net)" : net < 0 ? "−\(-net)" : "0").uiFont(size: 12, weight: .medium)
                .foregroundColor(net > 0 ? palette.red : net < 0 ? palette.green : palette.textDim).monospacedDigit()
        }
    }

    private var byKind: some View {
        let problems = host.problems
        let counts = AuditRuleGroup.allCases.map { group in (group, problems.filter { $0.group == group }.count) }
        let largest = counts.map(\.1).max() ?? 0
        return AuditPanel(title: "Open, by kind") {
            ForEach(counts, id: \.0) { group, count in
                Button { seeAll(group) } label: {
                    AuditBar(name: group.title, value: count, largest: largest, color: palette.color(of: group)).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Button("See all \(problems.count.formatted())") { seeAll(nil) }.controlSize(.small).padding(.top, 4)
        }
    }
}
