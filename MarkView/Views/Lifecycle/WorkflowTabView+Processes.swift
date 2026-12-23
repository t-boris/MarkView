import SwiftUI

/// The Processes page of the Workflow tab: the processes of each type, their settings and transitions, and the default for new items.
extension WorkflowTabView {
    // MARK: Processes

    var processesEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Processes", "A process is how one kind of work moves: how it reaches the default branch, which checks must pass, which event counts as delivery, who accepts it and, when it has transitions of its own, which steps it takes between the statuses of its type. A person picks one for each item; the workflow's current rules apply to its next step.")
            ForEach(Self.allKinds, id: \.self) { kind in
                Text(kind.rawValue.capitalized + " processes").uiFont(size: 11, weight: .semibold).padding(.top, 4)
                ForEach(editor.draft.variants(for: kind)) { processRow($0.id) }
            }
            addProcessMenu
            HStack(spacing: 12) {
                defaultPicker(.feature, $editor.draft.defaultFeatureVariant)
                defaultPicker(.bug, $editor.draft.defaultBugVariant)
            }
        }
        .confirmationDialog("Choose a new default process", isPresented: Binding(
            get: { processToRemove != nil }, set: { if !$0 { processToRemove = nil } }
        ), titleVisibility: .visible, presenting: processToRemove) { process in
            ForEach(editor.draft.variants(for: process.kind).filter { $0.id != process.id }) { candidate in
                Button("\(candidate.name) (\(candidate.id))") {
                    editor.removeProcess(process.id, replacementDefault: candidate.id)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { process in
            Text("“\(process.name)” is the default for new \(process.kind.rawValue)s. Choose which process they will use after you remove it.")
        }
    }

    private var addProcessMenu: some View {
        Menu {
            ForEach(Self.allKinds, id: \.self) { kind in
                templateMenu(kind)
            }
        } label: { Label("New process from a template", systemImage: "plus") }
        .fixedSize().controlSize(.small)
    }

    private func templateMenu(_ kind: IssueKind) -> some View {
        Menu(kind.rawValue.capitalized) {
            Section("With transitions of its own") {
                ForEach(ProcessTemplate.allCases.filter { $0.applies(to: kind) }) { template in
                    ownTransitionsChoice(template, kind)
                }
            }
            Section("Following the transitions of the type") {
                ForEach(VariantTemplate.allCases, id: \.self) { template in
                    typeTransitionsChoice(template, kind)
                }
            }
        }
    }

    private func ownTransitionsChoice(_ template: ProcessTemplate, _ kind: IssueKind) -> some View {
        Button(template.title) { addProcess(template, kind) }
    }

    private func typeTransitionsChoice(_ template: VariantTemplate, _ kind: IssueKind) -> some View {
        Button(template.title) { addProcess(template, kind) }
    }

    private func defaultPicker(_ kind: IssueKind, _ selection: Binding<String>) -> some View {
        HStack(spacing: 6) {
            Text("Default for new \(kind.rawValue)s").uiFont(size: 11)
            Picker("", selection: selection) { ForEach(editor.draft.variants(for: kind)) { Text($0.name).tag($0.id) } }
                .labelsHidden().frame(width: 190)
        }
    }

    private func processRow(_ id: String) -> some View {
        let variant = editor.variantBinding(id)
        let process = variant.wrappedValue
        let own = process.rules != nil
        let canRemove = editor.draft.variants(for: process.kind).count > 1
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("Name", text: variant.name).textFieldStyle(.roundedBorder)
                Text(id).uiFont(size: 9, design: .monospaced).foregroundColor(palette.textDim).lineLimit(1)
                Button { removeProcess(process) } label: { Image(systemName: "trash") }
                    .buttonStyle(.plain)
                    .disabled(!canRemove)
                    .accessibilityLabel("Remove process \(process.name)")
                    .help(canRemove ? "Remove this process. Items that use it follow a process you choose when you save."
                          : "Keep at least one process for \(process.kind.rawValue)s.")
            }
            flowStrip(id)
            WorkflowProcessControls(variant: variant, parts: .all)
            Text(variant.wrappedValue.description).uiFont(size: 9).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            transitionsSection(id, own: own)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(palette.bgInput))
    }

    /// The statuses of the type in order, the ones this process uses lit and coloured by role, the others dim: the shape of the
    /// process at a glance.
    private func flowStrip(_ id: String) -> some View {
        let kind = editor.draft.variant(id)?.kind ?? .feature
        let statuses = editor.draft.lifecycle(kind).statuses
        let table = editor.draft.lifecycle(kind, variant: id).rules
        let used = table.reduce(into: Set<String>()) { $0.formUnion($1.from); $0.insert($1.to) }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(statuses) { status in
                    let lit = used.contains(status.id)
                    Text(status.title).uiFont(size: 9, weight: .medium)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .foregroundColor(lit ? roleColor(status.role) : palette.textDim)
                        .background(Capsule().fill((lit ? roleColor(status.role) : palette.textDim).opacity(lit ? 0.16 : 0.08)))
                        .help(lit ? "\(status.title): used by this process" : "\(status.title): this process has no transition to or from it")
                }
            }
        }
    }

    private func roleColor(_ role: LifecycleRole) -> Color {
        switch role {
        case .notStarted: return palette.textDim
        case .active: return palette.blue
        case .completed: return palette.green
        case .cancelled: return palette.orange
        }
    }

    private func transitionsSection(_ id: String, own: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if own {
                ownTransitions(id)
            } else {
                typeTransitions(id)
            }
        }
    }

    private func ownTransitions(_ id: String) -> some View {
        DisclosureGroup(isExpanded: isExpanded(id)) {
            VStack(alignment: .leading, spacing: 8) {
                WorkflowTransitionsEditor(editor: editor, scope: .process(id))
                Button("Follow the transitions of the type again") { followType(id) }
                    .controlSize(.small).help("Drops the transitions of this process; it reads those of its type.")
            }
            .padding(.top, 6)
        } label: {
            Text("Own transitions (\(editor.draft.variant(id)?.rules?.count ?? 0))").uiFont(size: 11, weight: .medium)
        }
    }

    private func isExpanded(_ id: String) -> Binding<Bool> {
        Binding(get: { editor.expanded.contains(id) },
                set: { if $0 { editor.expanded.insert(id) } else { editor.expanded.remove(id) } })
    }

    private func typeTransitions(_ id: String) -> some View {
        HStack(spacing: 8) {
            Text("Follows the transitions of its type.").uiFont(size: 10).foregroundColor(palette.textDim)
            Button("Give it its own transitions") { giveOwnTransitions(id) }.controlSize(.small)
                .help("Starts from a copy of the transitions of the type, to change for this process only.")
        }
    }

    private func addProcess(_ template: ProcessTemplate, _ kind: IssueKind) {
        let base = template == .quickFeature ? ProcessTemplate.quickFeatureID : kind.rawValue + "-" + template.rawValue
        let id = editor.draft.freshVariantID(base)
        editor.draft.variants.append(template.variant(kind: kind, id: id, in: editor.draft))
        editor.expanded.insert(id)
    }

    private func addProcess(_ template: VariantTemplate, _ kind: IssueKind) {
        let id = editor.draft.freshVariantID(kind.rawValue + "-" + template.rawValue)
        editor.draft.variants.append(template.variant(kind: kind, id: id))
    }

    private func removeProcess(_ process: RuleVariant) {
        if editor.draft.defaultVariantID(process.kind) == process.id,
           editor.draft.variants(for: process.kind).count > 2 {
            processToRemove = process
        } else {
            editor.removeProcess(process.id)
        }
    }

    private func giveOwnTransitions(_ id: String) {
        guard let index = editor.draft.variants.firstIndex(where: { $0.id == id }) else { return }
        editor.draft.variants[index].rules = editor.draft.lifecycle(editor.draft.variants[index].kind).rules
        editor.expanded.insert(id)
    }

    private func followType(_ id: String) {
        guard let index = editor.draft.variants.firstIndex(where: { $0.id == id }) else { return }
        editor.draft.variants[index].rules = nil
        editor.expanded.remove(id)
    }
}
