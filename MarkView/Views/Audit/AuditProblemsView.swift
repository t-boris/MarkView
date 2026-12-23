import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// What the Problems screen is narrowed to. The other screens set it before they open the list.
struct AuditProblemFilter: Equatable {
    var group: AuditRuleGroup?
    var rule: AuditRule?
    /// A component's id, or nil for all.
    var component: String?
    var newToday = false
    var worstOnly = false

    /// Whether the list shows the problem; `today` is the keys of the problems new today, when only those are wanted.
    func allows(_ problem: AuditProblem, component ofProblem: @autoclosure () -> String?, today: Set<String>?) -> Bool {
        (group == nil || problem.group == group) && (rule == nil || problem.rule == rule)
            && (component == nil || ofProblem() == component)
            && (!worstOnly || problem.level == .high) && (today == nil || today?.contains(problem.key) == true)
    }
}

/// Every open problem in one list (Project Audit, REQ-015): narrowed by kind, component, level and "new today", selected
/// one by one or all at once, and then ignored or put into the plan.
struct AuditProblemsView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var host: AuditHost
    @Binding var filter: AuditProblemFilter
    let show: (AuditProblem) -> Void
    let openPlan: () -> Void
    @State private var selected: Set<String> = []
    @State private var shown = 200

    var body: some View {
        let all = host.problems
        let listed = filtered(all)
        VStack(alignment: .leading, spacing: 10) {
            chips(all)
            bar(listed)
            AuditPanel(title: "") {
                rows(listed, noneFound: all.isEmpty)
            }
        }
        .onChange(of: filter) { _ in
            selected = []
            shown = 200
        }
    }

    @ViewBuilder
    private func rows(_ listed: [AuditProblem], noneFound: Bool) -> some View {
        if listed.isEmpty {
            Text(noneFound ? "The last check found no problem." : "No open problem matches this choice.")
                .uiFont(size: 13).foregroundColor(palette.text).padding(.vertical, 12)
        }
        ForEach(Array(listed.prefix(shown).enumerated()), id: \.element.key) { index, problem in
            if index > 0 { Divider().background(palette.border) }
            row(problem)
        }
        if listed.count > shown {
            Button("Show \(min(200, listed.count - shown)) more of \(listed.count.formatted())") { shown += 200 }.controlSize(.small).padding(.top, 6)
        }
    }

    private func row(_ problem: AuditProblem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Toggle("Select \(problem.title)", isOn: selectionBinding(problem.key))
                .labelsHidden().toggleStyle(.checkbox).padding(.top, 9)
            AuditProblemRow(problem: problem, component: host.component(of: problem), showWhy: filter.rule == nil,
                            open: { show(problem) }) {
                if host.plan.problemKeys.contains(problem.key) {
                    Text("in the plan").uiFont(size: 11).foregroundColor(palette.textDim).padding(.top, 2)
                }
            }
        }
    }

    private func selectionBinding(_ key: String) -> Binding<Bool> {
        Binding(get: { selected.contains(key) }, set: { on in
            if on { selected.insert(key) } else { selected.remove(key) }
        })
    }

    private func filtered(_ all: [AuditProblem]) -> [AuditProblem] {
        let today = filter.newToday ? newToday : nil
        return all.filter { problem in
            filter.allows(problem, component: host.components.component(of: problem.path), today: today)
        }
    }

    /// The problems that appeared or got worse today and are still open.
    private var newToday: Set<String> {
        let day = Calendar.current.startOfDay(for: Date())
        return Set(host.feed.events.filter { $0.date >= day && $0.kind != .fixed }.map(\.problem.key))
    }

    private func chips(_ all: [AuditProblem]) -> some View {
        HStack(spacing: 6) {
            chip("All \(all.count.formatted())", on: filter.group == nil && filter.rule == nil) {
                filter.group = nil
                filter.rule = nil
            }
            ForEach(AuditRuleGroup.allCases, id: \.self) { group in
                groupChip(group, in: all)
            }
            Spacer(minLength: 8)
            chip("New today \(newToday.intersection(all.map(\.key)).count)", on: filter.newToday) { filter.newToday.toggle() }
            chip("Worst only", on: filter.worstOnly) { filter.worstOnly.toggle() }
            componentMenu(all)
        }
    }

    @ViewBuilder
    private func groupChip(_ group: AuditRuleGroup, in all: [AuditProblem]) -> some View {
        let count = all.filter { $0.group == group }.count
        if count > 0 {
            chip("\(group.title) \(count.formatted())", on: filter.group == group) {
                filter.group = filter.group == group ? nil : group
                filter.rule = nil
            }
        }
    }

    private func componentMenu(_ all: [AuditProblem]) -> some View {
        Menu {
            Button("All components") { filter.component = nil }
            Divider()
            ForEach(componentCounts(all), id: \.id) { item in
                Button("\(item.name)  \(item.count.formatted())") { filter.component = item.id }
            }
        } label: {
            Text(filter.component.map { host.components.name(of: $0) } ?? "Component: all").uiFont(size: 11)
        }
        .menuStyle(.borderlessButton).fixedSize()
    }

    private func componentCounts(_ all: [AuditProblem]) -> [(id: String, name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for problem in all { if let id = host.components.component(of: problem.path) { counts[id, default: 0] += 1 } }
        return counts.map { (id: $0.key, name: host.components.name(of: $0.key), count: $0.value) }.sorted { ($1.count, $0.name) < ($0.count, $1.name) }
    }

    private func chip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).uiFont(size: 11, weight: on ? .semibold : .regular).foregroundColor(on ? palette.textBright : palette.text)
                .padding(.horizontal, 9).padding(.vertical, 3)
                .background(on ? palette.bgActive : palette.bgInput).cornerRadius(11)
        }
        .buttonStyle(.plain)
    }

    private func bar(_ listed: [AuditProblem]) -> some View {
        let keys = Set(listed.map(\.key))
        let chosen = selected.intersection(keys)
        return HStack(spacing: 8) {
            Toggle("Select all", isOn: Binding(get: { !keys.isEmpty && chosen.count == keys.count }, set: { selected = $0 ? keys : [] }))
                .labelsHidden().toggleStyle(.checkbox)
            Text(chosen.isEmpty ? "Select all \(listed.count.formatted())" : "\(chosen.count.formatted()) selected")
                .uiFont(size: 12, weight: chosen.isEmpty ? .regular : .semibold).foregroundColor(chosen.isEmpty ? palette.textDim : palette.textBright)
            Spacer()
            if let notice = host.planNotice { Text(notice).uiFont(size: 11).foregroundColor(palette.textDim).lineLimit(1) }
            Button("Ignore") {
                host.ignore(chosen)
                selected = []
            }
            .controlSize(.small).disabled(chosen.isEmpty)
            Button("Add to plan") {
                host.addToPlan(chosen)
                selected = []
                openPlan()
            }
            .controlSize(.small).keyboardShortcut(.defaultAction).disabled(chosen.isEmpty)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(chosen.isEmpty ? palette.bgSidebar : palette.bgActive)
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(palette.border, lineWidth: 1))
        .cornerRadius(7)
    }
}
