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
    /// Only the problems of test files (true) or of production code (false); nil for both.
    var tests: Bool?

    /// Whether the list shows the problem; `today` is the keys of the problems new today, when only those are wanted,
    /// and `testPaths` the measured test files.
    func allows(_ problem: AuditProblem, component ofProblem: @autoclosure () -> String?, today: Set<String>?, testPaths: Set<String>) -> Bool {
        (group == nil || problem.group == group) && (rule == nil || problem.rule == rule)
            && (tests == nil || testPaths.contains(problem.path) == tests)
            && (component == nil || ofProblem() == component)
            && (!worstOnly || problem.level == .high) && (today == nil || today?.contains(problem.key) == true)
    }
}

/// Every open problem in one list (Project Audit, REQ-015): narrowed by kind, component, level and "new today", selected
/// one by one or all at once, and then ignored or handed to the plan to be fixed. The list is drawn a page at a time.
struct AuditProblemsView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var host: AuditHost
    @Binding var filter: AuditProblemFilter
    let show: (AuditProblem) -> Void
    let openPlan: () -> Void
    @State private var selected: Set<String> = []
    @State private var page = 0

    var body: some View {
        // Everything a redraw needs is worked out here once, not by a chip or a row.
        let all = host.problems
        let today = newToday
        let listed = filtered(all, today: today)
        VStack(alignment: .leading, spacing: 10) {
            chips(all, today: today)
            bar(listed)
            AuditPanel(title: "") {
                rows(listed, noneFound: all.isEmpty)
            }
        }
        .onChange(of: filter) { _ in
            selected = []
            page = 0
        }
    }

    @ViewBuilder
    private func rows(_ listed: [AuditProblem], noneFound: Bool) -> some View {
        if listed.isEmpty {
            Text(noneFound ? "The last check found no problem." : "No open problem matches this choice.")
                .uiFont(size: 13).foregroundColor(palette.text).padding(.vertical, 12)
        }
        let shown = AuditPager.rows(of: listed, page: page)
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(shown) { problem in
                if problem.key != shown.first?.key { Divider().background(palette.border) }
                row(problem)
            }
        }
        AuditPager(count: listed.count, page: $page)
    }

    private func row(_ problem: AuditProblem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Toggle("Select \(problem.title)", isOn: selectionBinding(problem.key))
                .labelsHidden().toggleStyle(.checkbox).padding(.top, 9)
            AuditProblemRow(problem: problem, component: host.component(of: problem), showWhy: filter.rule == nil,
                            open: { show(problem) }) {
                if host.plannedKeys.contains(problem.key) {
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

    private func filtered(_ all: [AuditProblem], today: Set<String>) -> [AuditProblem] {
        let narrowed = filter.newToday ? today : nil
        let testPaths = host.testPaths
        return all.filter { problem in
            filter.allows(problem, component: host.components.component(of: problem.path), today: narrowed, testPaths: testPaths)
        }
    }

    /// The problems that appeared or got worse today and are still open.
    private var newToday: Set<String> {
        let day = Calendar.current.startOfDay(for: Date())
        return Set(host.feed.events.filter { $0.date >= day && $0.kind != .fixed }.map(\.problem.key))
    }

    private func chips(_ all: [AuditProblem], today: Set<String>) -> some View {
        var byGroup: [AuditRuleGroup: Int] = [:]
        var newCount = 0, inTests = 0
        let testPaths = host.testPaths
        for problem in all {
            byGroup[problem.group, default: 0] += 1
            if today.contains(problem.key) { newCount += 1 }
            if testPaths.contains(problem.path) { inTests += 1 }
        }
        return HStack(spacing: 6) {
            chip("All \(all.count.formatted())", on: filter.group == nil && filter.rule == nil && filter.tests == nil) {
                filter.group = nil
                filter.rule = nil
                filter.tests = nil
            }
            ForEach(AuditRuleGroup.allCases, id: \.self) { group in
                groupChip(group, count: byGroup[group] ?? 0)
            }
            // Test code apart from production code: both counts are always said once a test file has a problem.
            if inTests > 0 {
                Divider().frame(height: 14)
                chip("Production \((all.count - inTests).formatted())", on: filter.tests == false) { filter.tests = filter.tests == false ? nil : false }
                chip("Tests \(inTests.formatted())", on: filter.tests == true) { filter.tests = filter.tests == true ? nil : true }
            }
            Spacer(minLength: 8)
            chip("New today \(newCount)", on: filter.newToday) { filter.newToday.toggle() }
            chip("Worst only", on: filter.worstOnly) { filter.worstOnly.toggle() }
            componentMenu(all)
        }
    }

    @ViewBuilder
    private func groupChip(_ group: AuditRuleGroup, count: Int) -> some View {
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
            Text(chosen.isEmpty ? "Select all \(listed.count.formatted()), on every page" : "\(chosen.count.formatted()) selected")
                .uiFont(size: 12, weight: chosen.isEmpty ? .regular : .semibold).foregroundColor(chosen.isEmpty ? palette.textDim : palette.textBright)
            Spacer()
            if let notice = host.planNotice { Text(notice).uiFont(size: 11).foregroundColor(palette.textDim).lineLimit(1) }
            Button("Ignore") {
                host.ignore(chosen)
                selected = []
            }
            .controlSize(.small).disabled(chosen.isEmpty)
            Button("Fix…") {
                host.addToPlan(chosen)
                selected = []
                openPlan()
            }
            .controlSize(.small).keyboardShortcut(.defaultAction).disabled(chosen.isEmpty)
            .help("Groups them into batches by kind and opens the plan, where you look through the batches and start the fix")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(chosen.isEmpty ? palette.bgSidebar : palette.bgActive)
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(palette.border, lineWidth: 1))
        .cornerRadius(7)
    }
}
