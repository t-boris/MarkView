import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// End-to-End QA (feature end-to-end-qa): the scenario list, the graph editor and the generation sheet. The graph is native SwiftUI over
// QAGraphLayout (a pure layered layout), so it needs no bridge to the web editor. Every edit goes through QAModel, which saves it.

// MARK: - The tab

struct QATabView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var model: QAModel
    @State private var showGenerate = false
    /// The scenario the New scenario sheet starts from when it was opened from a scenario's menu.
    @State private var generateBase: String?
    @State private var confirmDelete: String?

    /// Below this width the list is not shown beside the editor: the centre area of a window shares its width with the side panels.
    private static let wideWidth: CGFloat = 1000

    var body: some View {
        GeometryReader { geometry in
            layout(wide: geometry.size.width >= Self.wideWidth)
                .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .background(palette.bg)
        .sheet(isPresented: $showGenerate, onDismiss: { generateBase = nil }) {
            QAGenerateSheet(model: model, isPresented: $showGenerate, baseID: generateBase)
        }
        .onDisappear { model.flush() }
    }

    @ViewBuilder private func layout(wide: Bool) -> some View {
        if wide {
            sideBySide
        } else if model.current != nil {
            QAEditorView(model: model, wide: false)
        } else {
            list
        }
    }

    private var sideBySide: some View {
        HStack(spacing: 0) {
            list.frame(width: 250)
            Divider()
            if model.current != nil { QAEditorView(model: model, wide: true) } else { placeholder.frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            listHeader
            Divider()
            scenarioScroll
            if let notice = model.notice {
                Divider()
                Text(notice).uiFont(size: 10.5).foregroundColor(palette.textDim).padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(palette.bgSidebar)
        .alert("Delete this scenario?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
            Button("Delete", role: .destructive) { deleteConfirmed() }
            Button("Cancel", role: .cancel) { confirmDelete = nil }
        } message: {
            Text("The file is removed from the project. Runs already made stay.")
        }
    }

    private var listHeader: some View {
        HStack {
            Text("Scenarios").uiFont(size: 12, weight: .semibold)
            Spacer()
            Button { showGenerate = true } label: { Label("New", systemImage: "plus") }
                .uiFont(size: 11)
                .help("Describe a goal and let the assistant write a scenario")
        }
        .padding(10)
    }

    private var scenarioScroll: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                scenarioRows
            }
            .accessibilityRepresentation { VStack(alignment: .leading, spacing: 2) { scenarioRows } }
            .padding(6)
        }
    }

    private func deleteConfirmed() {
        if let id = confirmDelete { model.delete(id) }
        confirmDelete = nil
    }

    @ViewBuilder private var scenarioRows: some View {
        if model.scenarios.isEmpty && model.unreadable.isEmpty {
            Text("No scenarios yet. Describe what to check and the assistant writes the first one.")
                .uiFont(size: 11).foregroundColor(palette.textDim).padding(10)
        }
        ForEach(model.scenarios) { scenario in row(scenario) }
        ForEach(model.unreadable, id: \.file) { item in
            VStack(alignment: .leading, spacing: 2) {
                Text(item.file).uiFont(size: 11, weight: .medium)
                Text(item.message).uiFont(size: 10).foregroundColor(palette.orange)
            }
            .padding(8)
            .help("This file is left untouched")
        }
    }

    private func row(_ scenario: QAScenario) -> some View {
        let selected = model.current?.id == scenario.id
        let problems = scenario.problems().count
        return Button { model.open(scenario.id) } label: {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(scenario.title.isEmpty ? scenario.id : scenario.title).uiFont(size: 11.5, weight: .medium).lineLimit(1)
                    Text("\(scenario.nodes.count) steps · \(scenario.apps.count) \(scenario.apps.count == 1 ? "app" : "apps") · \(scenario.actors.count) \(scenario.actors.count == 1 ? "player" : "players")")
                        .uiFont(size: 10).foregroundColor(palette.textDim)
                }
                Spacer(minLength: 0)
                if problems > 0 {
                    Image(systemName: "exclamationmark.triangle.fill").uiFont(size: 10).foregroundColor(palette.orange).help("\(problems) to fix")
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 6).fill(selected ? palette.selection : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Duplicate") { model.duplicate(scenario.id) }
            Button("New Scenario Based on This…") { generateBase = scenario.id; showGenerate = true }
            Divider()
            Button("Delete…", role: .destructive) { confirmDelete = scenario.id }
        }
    }

    private var placeholder: some View {
        VStack(spacing: 10) {
            Image(systemName: "checklist.checked").uiFont(size: 34).foregroundColor(palette.textDim)
            Text("End-to-End QA").uiFont(size: 15, weight: .semibold)
            Text("Describe what a person should be able to do. The assistant writes a scenario with its branches, and you decide which branches to check.")
                .uiFont(size: 12).foregroundColor(palette.textDim).multilineTextAlignment(.center).frame(maxWidth: 380)
            Button("New scenario…") { showGenerate = true }.buttonStyle(.borderedProminent)
        }
        .padding(30)
    }
}
