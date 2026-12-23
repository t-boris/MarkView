import AppKit
import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The Workflow tab of the project window (BUG-108; feature-3, REQ-001, REQ-002, REQ-005). The workflow belongs to the project, so it
/// is configured inside the project's window, not in Settings: the statuses of features and bugs with their lifecycle roles, the
/// transitions between them and the conditions each kind of actor must meet, and the processes that say how an item of a type is
/// worked on, delivered and accepted (a process may have transitions of its own, as a quick feature does). The same draft is edited
/// graphically or as the JSON of `.dde/workflow/workflow.json`. Saving is checked as a whole; a status or process that work items
/// still use is removed only after a person chose what replaces it (DEC-021).
struct WorkflowTabView: View {
    @Environment(\.palette) var palette
    @ObservedObject var store: FeatureStore
    @ObservedObject var editor: WorkflowEditorModel
    @State var processToRemove: RuleVariant?

    private var load: WorkflowLoad { store.lifecycle.workflowLoad }
    private var editable: Bool { load.isEditable && store.root != nil }
    private var problems: [WorkflowProblem] { editor.draft.validate() }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Group {
                switch editor.mode {
                case .visual: visualBody
                case .source: sourceBody
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            footer
        }
        .background(palette.bg)
        .onAppear { editor.attach(to: store) }
        .onChange(of: editor.sourceText) { _ in editor.sourceChanged() }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            titleRow
            Text("How work moves in this project: the statuses of features and bugs, who may make each step and on what evidence, and the processes an item can follow. This is the authority for transitions; the Definition of Done and the project instructions only guide the work. Settings keeps the templates a process starts from.")
                .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            if let problem = load.problem {
                Text(problem).uiFont(size: 11).foregroundColor(palette.red).fixedSize(horizontal: false, vertical: true)
            }
            if let proposal = store.lifecycle.workflowProposal {
                WorkflowProposalBanner(proposal: proposal, current: store.lifecycle.workflow, draftHasEdits: editor.isDirty,
                                       review: { editor.apply(proposal) }, dismiss: { store.lifecycle.dismissWorkflowProposal() })
            }
            if editor.mode == .visual {
                visualControls
            }
        }
        .padding(16)
    }

    private var titleRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("Workflow").uiFont(size: 15, weight: .semibold)
            Text(ProjectPaths.workflowRelativePath).uiFont(size: 10, design: .monospaced).foregroundColor(palette.textDim).lineLimit(1)
            Spacer(minLength: 8)
            Picker("", selection: Binding(get: { editor.mode }, set: { editor.switchMode($0, store: store) })) {
                ForEach(WorkflowEditorModel.Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 170)
        }
    }

    /// The name, flow and page of the graphical view.
    @ViewBuilder
    private var visualControls: some View {
        HStack(spacing: 8) {
            Text("Name").uiFont(size: 11)
            TextField("Workflow name", text: $editor.draft.name).textFieldStyle(.roundedBorder).frame(maxWidth: 260)
            Spacer(minLength: 0)
            flowButton
            Text("Revision \(editor.draft.revision)").uiFont(size: 10).foregroundColor(palette.textDim)
        }
        Picker("", selection: $editor.page) {
            ForEach(WorkflowEditorModel.Page.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented).labelsHidden()
    }

    // MARK: Flows

    @State private var choosingFlow = false
    @ObservedObject private var library = WorkflowTemplateLibrary.shared

    private var flowButton: some View {
        Button { choosingFlow = true } label: {
            Text("Flow: " + (editor.currentFlow?.title ?? library.template(matching: editor.draft)?.name ?? "custom"))
        }
        .controlSize(.small).disabled(!editable)
        .help("Load a classic flow (Kanban, Scrum, …) or one of your saved templates into the draft, or save this workflow as a template. Nothing is saved to the project until you press Save.")
        .task { await library.reload() }
        .popover(isPresented: $choosingFlow, arrowEdge: .bottom) {
            WorkflowFlowPicker(editor: editor, library: library,
                               choose: { flow in editor.apply(flow); choosingFlow = false },
                               chooseTemplate: { template in editor.apply(template); choosingFlow = false })
        }
    }

    // MARK: Views

    private var visualBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                switch editor.page {
                case .features: lifecycleEditor(.feature)
                case .bugs: lifecycleEditor(.bug)
                case .processes: processesEditor
                }
                if !editor.impact.isEmpty { impactEditor }
            }
            .frame(maxWidth: 920, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .disabled(!editable)
    }

    private var sourceBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(editable
                 ? "The workflow as JSON. It follows what you type while it is valid; the graphical view shows the same draft."
                 : "The file as it is on disk. Repair it outside MarkView, then use “Reload from file”.")
                .uiFont(size: 10).foregroundColor(palette.textDim)
            WorkflowSourceEditor(text: $editor.sourceText, editable: editable)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(palette.border))
            if let error = editor.sourceError {
                Text("The text is not a workflow: " + error).uiFont(size: 10).foregroundColor(palette.red).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
    }

    // MARK: States and transitions of a type

    private func lifecycleEditor(_ kind: IssueKind) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("States and transitions", "Each state is a status of every \(kind.rawValue) process, in the column of its role: the role tells the rest of MarkView what a status means (completion, reopening, progress and GitHub follow roles, not names; a role alone never proves delivery). Each arrow is a step someone may make, with what each of them must have, for the processes that follow the transitions of the type. A step no arrow offers is not offered; only a person can force it, with a reason.")
            WorkflowTransitionsEditor(editor: editor, scope: .type(kind))
        }
    }


    // MARK: Items that lose a status or a process (DEC-021)

    private var impactEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Work items that need a replacement", "Some work items use a status or a process this change removes. Choose what they move to; each move is recorded in the item's history.")
            ForEach(editor.impact.statuses.keys.sorted { $0.rawValue < $1.rawValue }, id: \.self) { kind in
                ForEach((editor.impact.statuses[kind] ?? [:]).keys.sorted(), id: \.self) { status in
                    statusReplacementRow(kind, status)
                }
            }
            ForEach(editor.impact.variants.keys.sorted(), id: \.self) { variant in
                variantReplacementRow(variant)
            }
        }
        .padding(8)
        .background(palette.orange.opacity(0.08)).cornerRadius(6)
    }

    private func statusReplacementRow(_ kind: IssueKind, _ status: String) -> some View {
        HStack(spacing: 8) {
            Text("\(kind.rawValue.capitalized) status “\(status)” — \((editor.impact.statuses[kind]?[status] ?? []).joined(separator: ", "))")
                .uiFont(size: 11).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Picker("", selection: statusChoice("\(kind.rawValue):\(status)")) {
                Text("Choose…").tag("")
                ForEach(editor.draft.lifecycle(kind).statuses) { Text($0.title).tag($0.id) }
            }
            .labelsHidden().frame(width: 170)
        }
    }

    private func statusChoice(_ key: String) -> Binding<String> {
        Binding(get: { editor.statusChoices[key] ?? "" }, set: { editor.statusChoices[key] = $0 })
    }

    private func variantReplacementRow(_ variant: String) -> some View {
        HStack(spacing: 8) {
            Text("Process “\(variant)” — \((editor.impact.variants[variant] ?? []).joined(separator: ", "))")
                .uiFont(size: 11).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Picker("", selection: Binding(get: { editor.variantChoices[variant] ?? "" }, set: { editor.variantChoices[variant] = $0 })) {
                Text("Choose…").tag("")
                ForEach(editor.draft.variants(for: store.lifecycle.workflow.variant(variant)?.kind ?? .feature)) { Text($0.name).tag($0.id) }
            }
            .labelsHidden().frame(width: 170)
        }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(problems.prefix(4).enumerated()), id: \.offset) { _, problem in
                Text("• " + problem.message).uiFont(size: 10).foregroundColor(palette.red).fixedSize(horizontal: false, vertical: true)
            }
            if problems.count > 4 { Text("… and \(problems.count - 4) more").uiFont(size: 10).foregroundColor(palette.red) }
            if let message = editor.message { Text(message).uiFont(size: 11).foregroundColor(palette.orange).fixedSize(horizontal: false, vertical: true) }
            footerButtons
        }
        .padding(16)
    }

    private var footerButtons: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                resetButton
                reloadButton
                Spacer(minLength: 8)
                dirtyLabel
                saveButton
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) { dirtyLabel; Spacer(minLength: 8); saveButton }
                HStack(spacing: 8) { resetButton; reloadButton; Spacer(minLength: 0) }
            }
        }
    }

    private var resetButton: some View {
        Button("Reset to Standard") { editor.resetToStandard() }.controlSize(.small).disabled(!editable)
    }

    private var reloadButton: some View {
        Button("Reload from file") { editor.reload(from: store) }.controlSize(.small)
            .help("Reads .dde/workflow/workflow.json again and drops the edits that are not saved.")
    }

    private var dirtyLabel: some View {
        Text(editor.isDirty ? "Unsaved changes" : "Saved").uiFont(size: 10).foregroundColor(editor.isDirty ? palette.orange : palette.textDim)
    }

    private var saveButton: some View {
        Button(editor.impact.isEmpty ? "Save" : "Save and move items") { editor.save(in: store) }
            .disabled(!editable || !problems.isEmpty || editor.sourceError != nil || !editor.isDirty && editor.impact.isEmpty)
    }

    func sectionTitle(_ title: String, _ help: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).uiFont(size: 12, weight: .semibold)
            Text(help).uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
        }
    }

    static let allKinds: [IssueKind] = [.feature, .bug]
}

/// A plain monospaced text view for the source of the workflow. Typing quotes must stay straight quotes and nothing may be
/// corrected, so every substitution that a SwiftUI `TextEditor` may apply is off.
private struct WorkflowSourceEditor: NSViewRepresentable {
    @Binding var text: String
    var editable: Bool
    @Environment(\.palette) private var palette

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        let view = NSTextView()
        view.isRichText = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        view.textContainerInset = NSSize(width: 6, height: 6)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.delegate = context.coordinator
        view.string = text
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? NSTextView else { return }
        view.textColor = palette.nsText
        view.backgroundColor = NSColor(palette.model.bgInput)
        view.insertionPointColor = palette.nsAccent
        view.isEditable = editable
        if view.string != text {
            let selection = view.selectedRange()
            view.string = text
            let length = (text as NSString).length
            view.setSelectedRange(NSRange(location: min(selection.location, length), length: min(selection.length, max(0, length - selection.location))))
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: WorkflowSourceEditor
        init(_ parent: WorkflowSourceEditor) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.text = view.string
        }
    }
}
