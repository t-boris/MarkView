import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - The inspector

struct QAInspector: View {
    @Environment(\.palette) var palette
    @ObservedObject var model: QAModel
    let scenario: QAScenario
    @WindowStorage(Setting.qaShowApps) private var showApps: Bool
    @WindowStorage(Setting.qaShowPlayers) private var showPlayers: Bool
    @WindowStorage(Setting.qaShowEnvironments) private var showEnvironments: Bool
    @WindowStorage(Setting.qaShowBaseline) private var showBaseline: Bool
    let panel: QAPanel
    /// The sign-in being added for a player; one at a time.
    @State var loginDraft: QALoginDraft?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                panelContent
            }
            .padding(12)
        }
        .background(palette.bgSidebar)
    }

    @ViewBuilder private var panelContent: some View {
        switch panel {
        case .step, .branches: selectionContent
        case .setup: setupContent
        case .run: QARunPanel(model: model, scenario: scenario)
        }
    }

    @ViewBuilder private var selectionContent: some View {
        if let id = model.selectedNode, let node = scenario.node(id) {
            nodeSection(node)
        } else if let edge = model.selectedEdge {
            edgeSection(edge)
        } else {
            Text("Select a step or a connection in the graph to edit it.").uiFont(size: 11).foregroundColor(palette.textDim)
        }
    }

    @ViewBuilder private var setupContent: some View {
        DisclosureGroup(isExpanded: $showApps) { appsSection.padding(.top, 6) } label: { heading("Applications (\(scenario.apps.count))") }
        DisclosureGroup(isExpanded: $showPlayers) { actorsSection.padding(.top, 6) } label: { heading("Players (\(scenario.actors.count))") }
        DisclosureGroup(isExpanded: $showEnvironments) { environmentsSection.padding(.top, 6) } label: { heading("Environments (\(scenario.targets.count))") }
        DisclosureGroup(isExpanded: $showBaseline) { baselineSection.padding(.top, 6) } label: { heading("Baseline") }
    }

    // A step

    private func nodeSection(_ node: QANode) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            nodeTextFields(node)
            nodeAssignment(node)
            if scenario.appKind == .api { QAAPIRequestEditor(model: model, node: node) }
            conditionSection(node)
            nodeActions(node)
        }
    }

    @ViewBuilder private func nodeTextFields(_ node: QANode) -> some View {
        heading("Step \(node.id)")
        TextField("Title", text: node.binding(model, read: { $0.title }, write: { $0.title = $1 })).textFieldStyle(.roundedBorder)
        Picker("Kind", selection: node.binding(model, read: { $0.kind }, write: { $0.kind = $1 })) {
            Text("Action").tag(QANodeKind.action)
            Text("Check").tag(QANodeKind.check)
            Text("Alternative").tag(QANodeKind.alternative)
            Text("Failure").tag(QANodeKind.failure)
        }
        Text(node.kind == .check || node.kind == .failure ? "What must hold" : "What happens").uiFont(size: 10.5).foregroundColor(palette.textDim)
        TextEditor(text: node.binding(model, read: { $0.detail }, write: { $0.detail = $1 })).uiFont(size: 11.5).frame(minHeight: 70)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(palette.border))
    }

    /// Who does the step, in which application, and whether it changes data.
    @ViewBuilder private func nodeAssignment(_ node: QANode) -> some View {
        Picker("Player", selection: playerBinding(node)) {
            Text("Same as before").tag("")
            ForEach(scenario.actors) { Text($0.name).tag($0.id) }
        }
        if scenario.apps.count > 1 {
            Picker("Application", selection: applicationBinding(node)) {
                Text("The player's own").tag("")
                ForEach(scenario.apps) { Text($0.name).tag($0.id) }
            }
        }
        Picker("Changes data", selection: node.binding(model, read: { $0.changesData }, write: { $0.changesData = $1 })) {
            Text("Unknown").tag(QADataChange.unknown)
            Text("Yes").tag(QADataChange.yes)
            Text("No").tag(QADataChange.no)
        }
        .help("A step that changes data needs a prepared baseline before each check")
    }

    private func playerBinding(_ node: QANode) -> Binding<String> {
        Binding(get: { node.actor ?? "" }, set: { value in editNode(node.id) { $0.actor = value.isEmpty ? nil : value } })
    }

    private func applicationBinding(_ node: QANode) -> Binding<String> {
        Binding(get: { node.app ?? "" }, set: { value in editNode(node.id) { $0.app = value.isEmpty ? nil : value } })
    }

    private func editNode(_ id: String, _ change: (inout QANode) -> Void) {
        model.edit { scenario in
            scenario.update(node: id) { change(&$0) }
        }
    }

    private func nodeActions(_ node: QANode) -> some View {
        HStack {
            Button("Add step after") { addStep(after: node.id) }
            Spacer()
            Button("Delete", role: .destructive) { model.edit { $0.removeNode(node.id, reconnect: true) }; model.selectedNode = nil }
        }
        .uiFont(size: 11)
    }

    private func addStep(after parent: String) {
        var id: String?
        model.edit { id = $0.addNode(.action, title: "Action", after: parent) }
        if let id { model.selectedNode = id }
    }

    // The condition of a step

    private func conditionSection(_ node: QANode) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Needs a condition", isOn: needsConditionBinding(node))
            if let condition = node.condition { conditionFields(condition, of: node.id) }
        }
        .uiFont(size: 11)
    }

    private func needsConditionBinding(_ node: QANode) -> Binding<Bool> {
        Binding(get: { node.condition != nil }, set: { on in
            editNode(node.id) { $0.condition = on ? QACondition(kind: .state, establish: "", verify: "") : nil }
        })
    }

    @ViewBuilder private func conditionFields(_ condition: QACondition, of id: String) -> some View {
        Picker("Kind", selection: conditionKindBinding(condition, of: id)) {
            Text("State").tag(QAConditionKind.state)
            Text("Data").tag(QAConditionKind.data)
            Text("Network fault").tag(QAConditionKind.networkFault)
            Text("Delay").tag(QAConditionKind.delay)
        }
        if condition.kind == .state || condition.kind == .data {
            Toggle("I set it up myself", isOn: manualBinding(condition, of: id))
                .help("For what the application's pages cannot do: the run asks you to do it before the check and does not try itself")
        }
        Text(condition.manual == true ? "What you do" : "How to set it up").uiFont(size: 10.5).foregroundColor(palette.textDim)
        TextField("Establish", text: establishBinding(condition, of: id), axis: .vertical)
            .textFieldStyle(.roundedBorder).lineLimit(1...3)
        Text("How to confirm it holds").uiFont(size: 10.5).foregroundColor(palette.textDim)
        TextField("Verify", text: verifyBinding(condition, of: id), axis: .vertical)
            .textFieldStyle(.roundedBorder).lineLimit(1...3)
        if condition.kind == .networkFault || condition.kind == .delay { faultFields(condition, of: id) }
    }

    private func conditionKindBinding(_ condition: QACondition, of id: String) -> Binding<QAConditionKind> {
        Binding(get: { condition.kind }, set: { value in
            changeCondition(id) { condition in
                condition.kind = value
                if value == .networkFault && condition.fault == nil { condition.fault = QAFault(urlPattern: "", mode: .fail) }
            }
        })
    }

    private func manualBinding(_ condition: QACondition, of id: String) -> Binding<Bool> {
        Binding(get: { condition.manual == true }, set: { on in changeCondition(id) { $0.manual = on ? true : nil } })
    }

    private func establishBinding(_ condition: QACondition, of id: String) -> Binding<String> {
        Binding(get: { condition.establish }, set: { value in changeCondition(id) { $0.establish = value } })
    }

    private func verifyBinding(_ condition: QACondition, of id: String) -> Binding<String> {
        Binding(get: { condition.verify }, set: { value in changeCondition(id) { $0.verify = value } })
    }

    @ViewBuilder private func faultFields(_ condition: QACondition, of id: String) -> some View {
        Picker("HTTP method", selection: faultMethodBinding(condition, of: id)) {
            Text("Any method").tag("")
            ForEach(QAFault.methods, id: \.self) { Text($0).tag($0) }
        }
        TextField("Address pattern", text: faultPatternBinding(condition, of: id)).textFieldStyle(.roundedBorder)
    }

    private func faultMethodBinding(_ condition: QACondition, of id: String) -> Binding<String> {
        Binding(get: { condition.fault?.method ?? "" }, set: { value in
            changeFault(id) { $0.method = value.isEmpty ? nil : value }
        })
    }

    private func faultPatternBinding(_ condition: QACondition, of id: String) -> Binding<String> {
        Binding(get: { condition.fault?.urlPattern ?? "" }, set: { value in
            changeFault(id) { $0.urlPattern = value }
        })
    }

    /// Edits the network fault of a step's condition, starting one that matches the condition's kind when there is none.
    private func changeFault(_ id: String, _ change: @escaping (inout QAFault) -> Void) {
        changeCondition(id) { condition in
            var fault = condition.fault ?? QAFault(urlPattern: "", mode: condition.kind == .delay ? .delay : .fail)
            change(&fault)
            condition.fault = fault
        }
    }

    /// Edits the condition of a step as one value, so the change touches the scenario once.
    private func changeCondition(_ id: String, _ change: @escaping (inout QACondition) -> Void) {
        model.edit { scenario in
            scenario.update(node: id) { node in
                guard var condition = node.condition else { return }
                change(&condition)
                node.condition = condition
            }
        }
    }

    // A connection

    private func edgeSection(_ edge: QAEdge) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            heading("\(scenario.node(edge.from)?.title ?? edge.from) → \(scenario.node(edge.to)?.title ?? edge.to)")
            TextField("Label (for example: card declined)", text: edgeLabelBinding(edge)).textFieldStyle(.roundedBorder)
            HStack {
                Button("Insert step") { insertStep(on: edge) }
                Spacer()
                Button("Remove connection", role: .destructive) { removeConnection(edge) }
            }
            .uiFont(size: 11)
        }
    }

    private func edgeLabelBinding(_ edge: QAEdge) -> Binding<String> {
        Binding(get: { scenario.edges.first { $0.from == edge.from && $0.to == edge.to }?.label ?? "" }, set: { value in
            model.edit { $0.setLabel(value, from: edge.from, to: edge.to) }
        })
    }

    private func insertStep(on edge: QAEdge) {
        var id: String?
        model.edit { id = $0.insertNode(.action, title: "Action", between: edge.from, and: edge.to) }
        if let id { model.selectedNode = id; model.selectedEdge = nil }
    }

    private func removeConnection(_ edge: QAEdge) {
        model.edit { $0.disconnect(edge.from, edge.to) }
        model.selectedEdge = nil
    }

    func heading(_ text: String) -> some View {
        Text(text).uiFont(size: 11.5, weight: .semibold).lineLimit(2)
    }
}

extension QANode {
    /// A binding that writes one field of this step through the model, so the edit is saved.
    @MainActor
    func binding<Value: Sendable>(_ model: QAModel, read: @escaping @Sendable (QANode) -> Value,
                                 write: @escaping @Sendable (inout QANode, Value) -> Void) -> Binding<Value> {
        let id = self.id
        let current = read(self)
        // SwiftUI reads and writes a binding on the main thread; the closures are declared `@Sendable`.
        return Binding(get: { MainActor.assumeIsolated { model.current?.node(id).map(read) ?? current } },
                       set: { value in MainActor.assumeIsolated { Self.save(value, of: id, in: model, write: write) } })
    }

    @MainActor
    private static func save<Value>(_ value: Value, of id: String, in model: QAModel, write: (inout QANode, Value) -> Void) {
        model.edit { $0.update(node: id) { write(&$0, value) } }
    }
}
