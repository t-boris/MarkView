import AppKit
import SwiftUI

/// The transitions of a type, or of a process with its own, as an editable state diagram (BUG-112). Every status is a state and every
/// transition an arrow (the geometry is `WorkflowDiagram`); the diagram edits the draft of the Workflow tab and nothing else, so what
/// is stored does not change. Click a state to rename it, give it another role or remove it, and to see the arrows into and out of
/// it; click an arrow to change where it starts and ends, its kind and what each actor needs; drag from one state to another to draw
/// an arrow. A process changes only its arrows: its states are those of its type.
struct WorkflowTransitionsEditor: View {
    @Environment(\.palette) var palette
    @ObservedObject var editor: WorkflowEditorModel
    let scope: WorkflowScope

    enum Selection: Equatable { case state(String), rule(Int) }
    struct Pull: Equatable { var from: String; var at: CGPoint }

    @State var selection: Selection?
    @State var pull: Pull?
    /// The state or arrow the pointer is over.
    @State var hover: Selection?
    /// The width the diagram may take; it is drawn at its natural size and scaled down when the window is narrower.
    @State var available: CGFloat = 0
    @State private var newState = ""
    static let space = "workflow-diagram"

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if ownsStates { addStateRow }
            legend
            diagramView
            WorkflowDonePanel(editor: editor, scope: scope)
            inspector
            unattachedRules
            Button { addRule() } label: { Label("Add a transition", systemImage: "plus") }
                .buttonStyle(.plain).foregroundColor(palette.blue).uiFont(size: 11)
                .help("Adds a transition and opens it for editing. You can also drag from one state to another.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GeometryReader { proxy in
            Color.clear
                .onAppear { available = proxy.size.width }
                .onChange(of: proxy.size.width) { available = $0 }
        })
        .onChange(of: rules.count) { _ in keepSelectionValid() }
    }

    // MARK: Draft access

    var kind: IssueKind {
        switch scope {
        case .type(let kind): return kind
        case .process(let id): return editor.draft.variant(id)?.kind ?? .feature
        }
    }

    var ownsStates: Bool {
        if case .type = scope { return true }
        return false
    }

    var statuses: [WorkflowStatus] { editor.draft.lifecycle(kind).statuses }

    var rules: [LifecycleRule] {
        switch scope {
        case .type(let kind): return editor.draft.lifecycle(kind).rules
        case .process(let id): return editor.draft.variant(id)?.rules ?? []
        }
    }

    func setRules(_ rules: [LifecycleRule]) {
        switch scope {
        case .type(let kind):
            var current = editor.draft.lifecycle(kind)
            current.rules = rules
            editor.draft.setLifecycle(kind, current)
        case .process(let id):
            guard let index = editor.draft.variants.firstIndex(where: { $0.id == id }) else { return }
            editor.draft.variants[index].rules = rules
        }
    }

    // A selection can outlive what it points at (a state or a transition removed from the source view, or by removing a state), so
    // every binding checks that its target still exists: a stale one reads a blank value and writes nothing.

    private static let blankRule = LifecycleRule(from: [], to: "", kind: .spec, needs: [:])

    func ruleBinding(_ index: Int) -> Binding<LifecycleRule> {
        Binding(get: {
            let all = rules
            return all.indices.contains(index) ? all[index] : Self.blankRule
        }, set: { value in
            var all = rules
            guard all.indices.contains(index) else { return }
            all[index] = value
            setRules(all)
        })
    }

    func statusBinding(_ id: String) -> Binding<WorkflowStatus> {
        Binding(get: {
            statuses.first { $0.id == id } ?? WorkflowStatus(id: id, role: .notStarted)
        }, set: { value in
            var current = editor.draft.lifecycle(kind)
            guard let index = current.statuses.firstIndex(where: { $0.id == id }) else { return }
            current.statuses[index] = value
            editor.draft.setLifecycle(kind, current)
        })
    }

    func title(of id: String) -> String { statuses.first { $0.id == id }?.title ?? id }

    private func keepSelectionValid() {
        switch selection {
        case .rule(let index)?: if !rules.indices.contains(index) { selection = nil }
        case .state(let id)?: if !statuses.contains(where: { $0.id == id }) { selection = nil }
        case nil: break
        }
    }

    // MARK: Colours

    func roleColor(_ role: LifecycleRole) -> Color {
        switch role {
        case .notStarted: return palette.textDim
        case .active: return palette.blue
        case .completed: return palette.green
        case .cancelled: return palette.orange
        }
    }

    func kindColor(_ kind: TransitionKind) -> Color {
        switch kind {
        case .spec: return palette.purple
        case .start: return palette.blue
        case .completion: return palette.green
        case .acceptance: return palette.cyan
        case .reopen: return palette.red
        case .rollback: return palette.yellow
        case .cancellation: return palette.orange
        default: return palette.textDim
        }
    }

    static let kindOrder: [TransitionKind] = [.spec, .start, .completion, .acceptance, .rollback, .reopen, .cancellation]

    // MARK: Changes

    private var addStateRow: some View {
        HStack(spacing: 8) {
            TextField("new-status-id", text: $newState).textFieldStyle(.roundedBorder).frame(minWidth: 100, idealWidth: 190, maxWidth: 190)
            Button("Add a state") { addState() }.controlSize(.small).disabled(IssueStatus.normalize(newState).isEmpty)
            Text("Lower-case words joined by hyphens. An id cannot be renamed: add the new one and remove the old one.")
                .uiFont(size: 9).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func addState() {
        let id = IssueStatus.normalize(newState)
        var current = editor.draft.lifecycle(kind)
        guard !id.isEmpty, !current.isKnown(id) else { editor.message = "\(id) is already a status."; return }
        current.statuses.append(WorkflowStatus(id: id, role: .notStarted))
        editor.draft.setLifecycle(kind, current)
        newState = ""
        editor.message = nil
        selection = .state(id)
    }

    func removeState(_ id: String) {
        let dropped = editor.draft.removeStatus(id, kind: kind)
        editor.message = dropped == 0 ? nil : "Removing \(id) also removed \(dropped) transition\(dropped == 1 ? "" : "s") that ended there or started only there."
        selection = nil
    }

    func removeRule(_ index: Int) {
        var all = rules
        guard all.indices.contains(index) else { return }
        all.remove(at: index)
        setRules(all)
        selection = nil
    }

    private func addRule() {
        guard let first = statuses.first(where: { $0.role == .notStarted }) ?? statuses.first,
              let target = statuses.first(where: { $0.role == .active }) ?? statuses.last else { return }
        var all = rules
        let kind = WorkflowDiagram.inferredKind(from: first, to: target, statuses: statuses)
        all.append(LifecycleRule(from: [first.id], to: target.id, kind: kind, needs: WorkflowDiagram.defaultNeeds(for: kind)))
        setRules(all)
        selection = .rule(all.count - 1)
    }
}
