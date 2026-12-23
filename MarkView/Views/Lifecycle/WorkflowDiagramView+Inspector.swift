import SwiftUI

// The inspector of the transitions editor: the card of the selected state or arrow, and the transitions that have no arrow.

extension WorkflowTransitionsEditor {
    @ViewBuilder
    var inspector: some View {
        switch selection {
        case .state(let id)?:
            if statuses.contains(where: { $0.id == id }) { stateInspector(id) }
        case .rule(let index)?:
            if rules.indices.contains(index) { ruleInspector(index) }
        case nil:
            Text(editor.page == .processes
                 ? "Point at a state or an arrow to light its path. Click an arrow to see what makes the step happen and to change it, or a state to see the arrows into and out of it. Drag from one state to another to add an arrow. “automatic” on an arrow: MarkView moves the item by itself when the event happens."
                 : "Point at a state or an arrow to light its path. Click a state to rename it or change its role, an arrow to see what makes the step happen, who may make it and on what evidence. Drag from one state to another to add an arrow. “automatic” on an arrow: MarkView moves the item by itself when the event happens.")
                .uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func stateInspector(_ id: String) -> some View {
        let into = rules.indices.filter { rules[$0].to == id }
        let out = rules.indices.filter { rules[$0].from.contains(id) }
        return VStack(alignment: .leading, spacing: 6) {
            if ownsStates {
                stateEditor(id)
            } else {
                stateSummary(id)
            }
            ruleList("Arrows into this state", into)
            ruleList("Arrows out of this state", out)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(palette.bgInput))
    }

    @ViewBuilder
    private func stateEditor(_ id: String) -> some View {
        HStack(spacing: 8) {
            TextField("Title", text: statusBinding(id).title).textFieldStyle(.roundedBorder)
                .frame(minWidth: 80, idealWidth: 190, maxWidth: 260)
            rolePicker(id)
            Spacer(minLength: 0)
            Button { removeState(id) } label: { Image(systemName: "trash") }
                .buttonStyle(.plain).help("Remove this state and the arrows that end there or start only there. Work items in it are moved to a status you choose when you save.")
        }
        Text(id).uiFont(size: 9, design: .monospaced).foregroundColor(palette.textDim).lineLimit(1).truncationMode(.middle)
            .help("The stored id of this status. It cannot be renamed: add the new state and remove the old one.")
    }

    private func rolePicker(_ id: String) -> some View {
        Picker("", selection: statusBinding(id).role) {
            ForEach(LifecycleRole.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .labelsHidden().frame(width: 120)
    }

    @ViewBuilder
    private func stateSummary(_ id: String) -> some View {
        Text(title(of: id)).uiFont(size: 11, weight: .semibold)
        Text("The states of a process are those of its type. Change them on the \(kind == .feature ? "Features" : "Bugs") page.")
            .uiFont(size: 9).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
    }

    private func ruleList(_ heading: String, _ indices: [Int]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(heading).uiFont(size: 10, weight: .semibold).foregroundColor(palette.textDim)
            if indices.isEmpty {
                Text("None").uiFont(size: 10).foregroundColor(palette.textDim)
            } else {
                ForEach(indices, id: \.self) { index in ruleLink(index).help(summary(of: rules[index])) }
            }
        }
    }

    /// A transition by its summary; a click opens its card.
    private func ruleLink(_ index: Int) -> some View {
        Button { selection = .rule(index) } label: {
            Text(summary(of: rules[index])).uiFont(size: 11).lineLimit(1).truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain).foregroundColor(palette.blue)
    }

    /// "Start: 5 states → Implementing".
    private func summary(of rule: LifecycleRule) -> String {
        let from = rule.from.isEmpty ? "no state" : (rule.from.count == 1 ? title(of: rule.from.first ?? "") : "\(rule.from.count) states")
        return "\(rule.kind.editorTitle): \(from) → \(title(of: rule.to))"
    }

    // MARK: The card of an arrow

    /// The card of an arrow (BUG-115): where it goes, then when it happens, who may make it, and the evidence each process asks for,
    /// with the controls that change them.
    private func ruleInspector(_ index: Int) -> some View {
        let rule = ruleBinding(index)
        let story = TransitionStory.make(rule.wrappedValue, processes: editor.followers(of: scope))
        return VStack(alignment: .leading, spacing: 8) {
            endpointsRow(rule, index: index)
            cardSection("When") {
                Text(story.trigger).uiFont(size: 11, weight: .medium).fixedSize(horizontal: false, vertical: true)
            }
            cardSection("Who") { actorList(rule, story) }
            cardSection("Evidence") { evidence(story) }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(palette.bgInput))
    }

    private func endpointsRow(_ rule: Binding<LifecycleRule>, index: Int) -> some View {
        HStack(spacing: 8) {
            sourcesMenu(rule)
            Image(systemName: "arrow.right").foregroundColor(palette.textDim)
            Picker("", selection: rule.to) { ForEach(statuses) { Text($0.title).tag($0.id) } }
                .labelsHidden().frame(minWidth: 80, maxWidth: 150)
            Picker("", selection: rule.kind) {
                ForEach(Self.editableKinds, id: \.self) { Text($0.editorTitle).tag($0) }
            }
            .labelsHidden().frame(minWidth: 80, maxWidth: 130)
            Button { removeRule(index) } label: { Image(systemName: "trash") }
                .buttonStyle(.plain).help("Remove this transition")
        }
    }

    private func sourcesMenu(_ rule: Binding<LifecycleRule>) -> some View {
        let from = "From: " + (rule.wrappedValue.from.isEmpty ? "none" : statuses.filter { rule.wrappedValue.from.contains($0.id) }.map(\.title).joined(separator: ", "))
        return Menu {
            ForEach(statuses) { status in
                Toggle(status.title, isOn: sourceBinding(rule, status.id))
            }
        } label: {
            Text(from).lineLimit(1).truncationMode(.tail)
        }
        .controlSize(.small)
        // The menu takes what the row has left and truncates: a step that starts from every status (cancellation) names
        // them all, and a label of that length once made the whole editor wider than its window (BUG-108).
        .frame(minWidth: 50, maxWidth: .infinity, alignment: .leading)
        .help(from)
    }

    private func sourceBinding(_ rule: Binding<LifecycleRule>, _ status: String) -> Binding<Bool> {
        Binding(
            get: { rule.wrappedValue.from.contains(status) },
            set: { on in
                if on { rule.wrappedValue.from.insert(status) } else { rule.wrappedValue.from.remove(status) }
            })
    }

    private func actorList(_ rule: Binding<LifecycleRule>, _ story: TransitionStory) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(story.actors, id: \.actor) { line in actorRow(rule, line) }
        }
    }

    private func actorRow(_ rule: Binding<LifecycleRule>, _ line: TransitionStory.ActorLine) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            actorMenu(rule, line.actor, text: line.text).frame(width: 96, alignment: .leading)
            Text(line.text).uiFont(size: 10).foregroundColor(line.allowed ? palette.text : palette.textDim)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func evidence(_ story: TransitionStory) -> some View {
        if story.parts.isEmpty {
            Text("This step reads no setting of a process: only the conditions above.").uiFont(size: 10).foregroundColor(palette.textDim)
        } else if editor.followers(of: scope).isEmpty {
            Text("No process follows these transitions.").uiFont(size: 10).foregroundColor(palette.textDim)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(editor.followers(of: scope)) { process in processEvidence(process, story) }
            }
        }
    }

    private func processEvidence(_ process: RuleVariant, _ story: TransitionStory) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(process.name).uiFont(size: 10, weight: .semibold)
            ForEach(story.processes.first { $0.id == process.id }?.lines ?? [], id: \.self) { line in
                Text("• " + line).uiFont(size: 10).fixedSize(horizontal: false, vertical: true)
            }
            WorkflowProcessControls(variant: editor.variantBinding(process.id), parts: story.parts)
                .padding(.top, 2)
        }
    }

    private func cardSection<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(title.uppercased()).uiFont(size: 9, weight: .semibold).foregroundColor(palette.textDim).frame(width: 52, alignment: .leading)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func actorMenu(_ rule: Binding<LifecycleRule>, _ actor: LifecycleActorKind, text: String) -> some View {
        let needs = rule.wrappedValue.needs[actor]
        return Menu {
            Toggle("May make this step", isOn: permissionBinding(rule, actor))
            Divider()
            ForEach(Self.editableConditions, id: \.self) { condition in
                Toggle(condition.words, isOn: conditionBinding(rule, actor, condition))
                    .disabled(needs == nil)
            }
        } label: {
            Text(Self.actorTitle(actor)).lineLimit(1)
        }
        .controlSize(.small)
        .help(text)
    }

    private func permissionBinding(_ rule: Binding<LifecycleRule>, _ actor: LifecycleActorKind) -> Binding<Bool> {
        Binding(
            get: { rule.wrappedValue.needs[actor] != nil },
            set: { on in rule.wrappedValue.needs[actor] = on ? (rule.wrappedValue.needs[actor] ?? []) : nil })
    }

    private func conditionBinding(_ rule: Binding<LifecycleRule>, _ actor: LifecycleActorKind,
                                  _ condition: LifecycleCondition) -> Binding<Bool> {
        Binding(
            get: { rule.wrappedValue.needs[actor]?.contains(condition) == true },
            set: { on in
                var list = rule.wrappedValue.needs[actor] ?? []
                list.removeAll { $0 == condition }
                if on { list.append(condition) }
                rule.wrappedValue.needs[actor] = list
            })
    }

    private static let editableKinds: [TransitionKind] = [.spec, .start, .completion, .acceptance, .reopen, .rollback, .cancellation]
    private static let editableConditions: [LifecycleCondition] = [.startEvidence, .deliveryEvidence, .acceptanceEvidence, .regressionEvidence,
                                                                   .cancellationEvidence, .reason, .humanAcceptance]

    private static func actorTitle(_ actor: LifecycleActorKind) -> String {
        switch actor {
        case .human: return "Person"
        case .ai: return "AI"
        case .system: return "MarkView"
        }
    }

    // MARK: Transitions that have no arrow

    /// A transition without a source, or with a status the type does not have, has no arrow to click: it is edited from here.
    @ViewBuilder
    var unattachedRules: some View {
        let diagram = WorkflowDiagram(statuses: statuses, rules: rules, width: 760)
        if !diagram.unattached.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text("Transitions that cannot be drawn").uiFont(size: 10, weight: .semibold).foregroundColor(palette.red)
                ForEach(diagram.unattached, id: \.self) { index in ruleLink(index) }
            }
        }
    }
}
