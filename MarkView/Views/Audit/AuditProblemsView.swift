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
                if listed.isEmpty {
                    Text(all.isEmpty ? "The last check found no problem." : "No open problem matches this choice.")
                        .uiFont(size: 13).foregroundColor(palette.text).padding(.vertical, 12)
                }
                ForEach(Array(listed.prefix(shown).enumerated()), id: \.element.key) { index, problem in
                    if index > 0 { Divider().background(palette.border) }
                    HStack(alignment: .top, spacing: 10) {
                        Toggle("Select \(problem.title)", isOn: Binding(get: { selected.contains(problem.key) }, set: { on in
                            if on { selected.insert(problem.key) } else { selected.remove(problem.key) }
                        }))
                        .labelsHidden().toggleStyle(.checkbox).padding(.top, 9)
                        AuditProblemRow(problem: problem, component: host.component(of: problem), showWhy: filter.rule == nil,
                                        open: { show(problem) }) {
                            if host.plan.problemKeys.contains(problem.key) {
                                Text("in the plan").uiFont(size: 11).foregroundColor(palette.textDim).padding(.top, 2)
                            }
                        }
                    }
                }
                if listed.count > shown {
                    Button("Show \(min(200, listed.count - shown)) more of \(listed.count.formatted())") { shown += 200 }.controlSize(.small).padding(.top, 6)
                }
            }
        }
        .onChange(of: filter) { _ in
            selected = []
            shown = 200
        }
    }

    private func filtered(_ all: [AuditProblem]) -> [AuditProblem] {
        let today = filter.newToday ? newToday : nil
        return all.filter { problem in
            (filter.group == nil || problem.group == filter.group) && (filter.rule == nil || problem.rule == filter.rule)
                && (filter.component == nil || host.components.component(of: problem.path) == filter.component)
                && (!filter.worstOnly || problem.level == .high) && (today == nil || today?.contains(problem.key) == true)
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
                let count = all.filter { $0.group == group }.count
                if count > 0 {
                    chip("\(group.title) \(count.formatted())", on: filter.group == group) {
                        filter.group = filter.group == group ? nil : group
                        filter.rule = nil
                    }
                }
            }
            Spacer(minLength: 8)
            chip("New today \(newToday.intersection(all.map(\.key)).count)", on: filter.newToday) { filter.newToday.toggle() }
            chip("Worst only", on: filter.worstOnly) { filter.worstOnly.toggle() }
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
