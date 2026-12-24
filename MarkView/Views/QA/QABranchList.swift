import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - The branches

struct QABranchList: View {
    @Environment(\.palette) private var palette
    @ObservedObject var model: QAModel
    let scenario: QAScenario

    var body: some View {
        let enumeration = scenario.enumerateBranches()
        let selected = Set(scenario.selected)
        VStack(spacing: 0) {
            header(enumeration, selected: selected)
            Divider()
            if enumeration.branches.isEmpty {
                Text("A branch is a path from the start to an end. Add steps and connect them to get branches.")
                    .uiFont(size: 11).foregroundColor(palette.textDim).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 0)
            } else {
                branchScroll(enumeration, selected: selected)
            }
        }
        .background(palette.bgSidebar)
    }

    private func header(_ enumeration: QABranchEnumeration, selected: Set<String>) -> some View {
        HStack {
            Text("Branches").uiFont(size: 11.5, weight: .semibold)
            Text("\(selected.intersection(Set(enumeration.branches.map(\.id))).count) of \(enumeration.branches.count) chosen")
                .uiFont(size: 10.5).foregroundColor(palette.textDim)
            Spacer()
            Button("All") { model.edit { $0.selectAllBranches() } }
            Button("None") { model.edit { $0.clearSelection() } }
        }
        .uiFont(size: 11)
        .padding(.horizontal, 10).padding(.vertical, 6)
    }

    private func branchScroll(_ enumeration: QABranchEnumeration, selected: Set<String>) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 1) {
                ForEach(enumeration.branches, id: \.id) { branch in
                    row(branch, isOn: selected.contains(branch.id))
                }
                if enumeration.truncated {
                    Text("Only the first \(enumeration.branches.count) branches are listed.").uiFont(size: 10).foregroundColor(palette.orange).padding(8)
                }
            }
            .padding(4)
        }
    }

    private func row(_ branch: QABranch, isOn: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Toggle("", isOn: Binding(get: { isOn }, set: { value in model.edit { $0.setSelected(branch.id, value) } }))
                .labelsHidden().toggleStyle(.checkbox)
            Text(scenario.label(of: branch)).uiFont(size: 11).lineLimit(2)
            Spacer(minLength: 0)
            if scenario.apps.count > 1 {
                Text(scenario.apps(in: branch).compactMap { scenario.app($0)?.name }.joined(separator: " + "))
                    .uiFont(size: 10).foregroundColor(palette.textDim).lineLimit(1)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 5).fill(model.lit == branch.id ? palette.bgHover : Color.clear))
        .onHover { inside in
            if inside { model.lit = branch.id } else if model.lit == branch.id { model.lit = nil }
        }
    }
}
