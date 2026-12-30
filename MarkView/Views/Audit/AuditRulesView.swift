import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// What the audit looks for (Project Audit, REQ-011): every rule with how it is checked, its limits, how many places
/// break it now and how that moved today. A rule is turned off or given its own limits for this project here.
struct AuditRulesView: View {
    @Environment(\.palette) var palette
    @ObservedObject var host: AuditHost
    let run: AuditRun
    let seeRule: (AuditRule) -> Void
    let openFile: (String, Int?) -> Void
    let review: () -> Void
    /// The project rules whose places are listed under their row.
    @State var openedRules: Set<String> = []
    /// The project rule the sheet writes or changes.
    @State var editing: AuditProjectRuleEditor.Subject?

    /// The columns of the table: the seven with a title, and the actions of a project rule.
    static let columns = 8

    var body: some View {
        let open = Dictionary(grouping: host.problems, by: \.rule).mapValues(\.count)
        let state = RuleState(today: todayByRule, notes: coverageNotes)
        VStack(alignment: .leading, spacing: 14) {
            AuditPanel(title: "What the audit looks for") {
                ruleGrid(open: open, state: state)
                Text("Every built-in rule is measured from the code and its change history, with no assistant call. The dependency rules "
                     + "need the project's layers (\(AuditRules.fileName)); hotspots need a git history. A language a rule cannot read is not "
                     + "checked by it and is named under the rule; without a function reader: \(notCovered). A project rule that is on is "
                     + "checked with them: a pattern whenever the code is checked, a rule in words by the assistant with a full check.")
                    .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
                skipped
            }
            AuditRuleReviewView(host: host)
            languages
            ignored
            judgement
            AuditPanel(title: "External tools") {
                AuditToolsView(host: host, run: run, openFile: openFile)
            }
        }
        .onAppear { host.loadOwnRules() }
        .sheet(item: $editing) { subject in
            AuditProjectRuleEditor(subject: subject, save: save, close: { editing = nil }).environment(\.palette, palette)
        }
    }

    /// Puts the rule the sheet wrote in the place of the one it changed, or at the end.
    private func save(_ rule: AuditCustomRule) {
        host.change { rules in
            if let index = rules.rules.firstIndex(where: { $0.id == rule.id }) { rules.rules[index] = rule } else { rules.rules.append(rule) }
        }
    }

    /// What the rows say besides the open problems, worked out once a redraw.
    struct RuleState {
        /// New minus fixed problems of each rule since midnight.
        let today: [AuditRule: Int]
        /// What a rule does not check in this project: languages it cannot read, a missing history.
        let notes: [AuditRule: String]
    }

    private func ruleGrid(open: [AuditRule: Int], state: RuleState) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 0) {
            columnTitles
            ForEach(AuditRuleGroup.allCases, id: \.self) { group in
                rows(of: group, open: open, state: state)
            }
            projectRules
        }
    }

    private var columnTitles: some View {
        GridRow {
            ForEach(["On", "Rule", "Why it matters", "Limit: warning / high", "In the project now", "Open", "Today", ""], id: \.self) { title in
                Text(title).uiFont(size: 11).foregroundColor(palette.textDim).padding(.vertical, 5)
            }
        }
    }

    @ViewBuilder
    private func rows(of group: AuditRuleGroup, open: [AuditRule: Int], state: RuleState) -> some View {
        GridRow {
            AuditTag(text: group.title, color: palette.color(of: group)).gridCellColumns(Self.columns).padding(.top, 12).padding(.bottom, 4)
        }
        ForEach(AuditRule.allCases.filter { $0.group == group }, id: \.self) { rule in
            Divider().background(palette.border)
            row(rule, open: open[rule] ?? 0, today: state.today[rule] ?? 0, note: state.notes[rule])
        }
    }

    private var judgement: some View {
        AuditPanel(title: "Rules that need judgement") {
            Text("Whether a function is dangerous, a type does the work of two layers, or a name lies about what the code does cannot be "
                 + "measured. The project's assistant reads the files that are complex and change most, and a second call checks each "
                 + "finding against the cited lines. It runs only when you ask.")
                .uiFont(size: 12).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
            Button("Open the assistant review") { review() }.controlSize(.small)
        }
    }

    private var notCovered: String {
        let sizeOnly = run.sizeOnlyLanguages(of: Set(run.files.map(\.path))).map(\.language)
        return sizeOnly.isEmpty ? "none in this project" : sizeOnly.joined(separator: ", ") + " (size only)"
    }

    /// New minus fixed problems of each rule since midnight.
    private var todayByRule: [AuditRule: Int] {
        let day = Calendar.current.startOfDay(for: Date())
        var net: [AuditRule: Int] = [:]
        for event in host.feed.events where event.date >= day {
            net[event.problem.rule, default: 0] += event.kind == .appeared ? 1 : event.kind == .fixed ? -1 : 0
        }
        return net
    }

    private func row(_ rule: AuditRule, open: Int, today: Int, note: String?) -> some View {
        let on = host.settings.isOn(rule)
        return GridRow {
            Toggle("Check \(rule.title)", isOn: Binding(get: { on }, set: { host.set(rule, on: $0) }))
                .labelsHidden().toggleStyle(.switch).controlSize(.mini)
            VStack(alignment: .leading, spacing: 2) {
                Text(rule.title).uiFont(size: 12, weight: .medium).foregroundColor(on ? palette.textBright : palette.textDim)
                if on, let note {
                    Text(note).uiFont(size: 11).foregroundColor(palette.yellow).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 240, alignment: .leading)
                }
            }
            Text(rule.why).uiFont(size: 11.5).foregroundColor(palette.textDim).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 440, alignment: .leading)
            limit(rule)
            standing(rule)
            Button(open.formatted()) { seeRule(rule) }.buttonStyle(.plain)
                .uiFont(size: 12, weight: .medium).foregroundColor(open > 0 && on ? palette.accent : palette.textDim).monospacedDigit()
                .disabled(open == 0 || !on).help("Show these problems")
            Text(today > 0 ? "+\(today)" : today < 0 ? "−\(-today)" : "·").uiFont(size: 12)
                .foregroundColor(today > 0 ? palette.red : today < 0 ? palette.green : palette.textDim).monospacedDigit()
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private func limit(_ rule: AuditRule) -> some View {
        if let limit = host.settings.limit(rule), let measure = rule.measure {
            HStack(spacing: 4) {
                Stepper(value: Binding(get: { limit.warning }, set: { host.set(rule, warning: $0, high: max($0, limit.high)) }), in: 0...100_000) {
                    Text("\(limit.warning)").uiFont(size: 12).foregroundColor(palette.text).monospacedDigit()
                }
                Text("/").uiFont(size: 12).foregroundColor(palette.textDim)
                Stepper(value: Binding(get: { limit.high }, set: { host.set(rule, warning: min(limit.warning, $0), high: $0) }), in: 0...100_000) {
                    Text("\(limit.high)").uiFont(size: 12).foregroundColor(palette.text).monospacedDigit()
                }
                Text(measure).uiFont(size: 11).foregroundColor(palette.textDim)
                resetButton(rule)
            }
            .disabled(host.isBusy).fixedSize()
        } else {
            Text("none allowed").uiFont(size: 12).foregroundColor(palette.textDim)
        }
    }

    /// Where the project stands against the rule's limit: the largest value found, and how many items sit just under the
    /// limit, so the limit can be judged and code cut only to pass it shows.
    @ViewBuilder
    private func standing(_ rule: AuditRule) -> some View {
        if let limit = host.settings.limit(rule), let now = run.standing(of: rule, warning: limit.warning) {
            VStack(alignment: .leading, spacing: 1) {
                Text("largest \(now.largest.formatted())").uiFont(size: 12)
                    .foregroundColor(now.largest > limit.high ? palette.red : now.largest > limit.warning ? palette.yellow : palette.text).monospacedDigit()
                if now.nearLimit > 0 {
                    Text("\(now.nearLimit.formatted()) just under \(limit.warning)").uiFont(size: 11).foregroundColor(palette.textDim).monospacedDigit()
                        .help("Within 5% under the limit. Many of them are code cut to pass the limit, not code that became simpler.")
                }
            }
        } else {
            Text("·").uiFont(size: 12).foregroundColor(palette.textDim)
        }
    }

    /// Offered only while this project has its own limits for the rule.
    @ViewBuilder
    private func resetButton(_ rule: AuditRule) -> some View {
        if host.settings.limits[rule.rawValue] != nil, let base = rule.defaultLimit {
            Button("Reset") { host.set(rule, warning: base.warning, high: base.high) }.controlSize(.mini)
        }
    }

    @ViewBuilder
    private var ignored: some View {
        let settings = host.settings
        if !settings.ignored.isEmpty || !settings.ignoredPaths.isEmpty {
            AuditPanel(title: "Ignored") {
                Text("\(settings.ignored.count.formatted()) \(settings.ignored.count == 1 ? "problem" : "problems") ignored"
                     + (settings.ignoredPaths.isEmpty ? "." : "; nothing is reported in: \(settings.ignoredPaths.joined(separator: ", "))."))
                    .uiFont(size: 12).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
                Button("Show them again") { host.restoreIgnored() }.controlSize(.small)
            }
        }
    }
}
