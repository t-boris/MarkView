import SwiftUI

/// "Models you choose" on the plan screen: the rules counted from the agents and models the person put on the steps of the plans
/// they approved (`CockpitModelChoices`), each with its switch, its replacement as a menu (or several, taken in turn) and Delete,
/// and a rule of the person's own to add. Folded, it is one line saying how many rules a new plan gets.
struct CockpitModelChoicesCard: View {
    @Environment(\.palette) private var palette
    @ObservedObject var store: CockpitModelChoicesStore
    let agents: [CockpitAgentChoice]
    /// Whether the table is open; the plan screen keeps it, as it keeps the fold of the controls.
    @Binding var unfolded: Bool
    @State private var adding = false
    @State private var newNature: CockpitStepNature = .planned(.coding)
    @State private var newFrom: CockpitAssignment?
    @State private var newTo: CockpitAssignment?

    private var offer: CockpitOffer? { agents.isEmpty ? nil : CockpitPlanRequest.offer(of: agents) }
    private var rules: [CockpitModelRule] { store.choices.rules(offer: offer) }

    var body: some View {
        if unfolded { detail } else { folded }
    }

    // MARK: Folded

    private var summary: String {
        let rules = rules
        let applied = rules.filter(\.applies).count
        let plans = store.choices.records.count
        if rules.isEmpty && plans == 0 { return "Nothing yet: what you put on the steps of an approved plan is counted here" }
        let learned = plans == 1 ? "1 approved plan" : "\(plans) approved plans"
        if applied == 0 { return "No rule applies yet · \(learned) counted" }
        return (applied == 1 ? "1 rule is applied to a new plan" : "\(applied) rules are applied to a new plan") + " · \(learned) counted"
    }

    private var folded: some View {
        Button { unfolded = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right").foregroundColor(palette.textDim)
                Text("Models you choose").uiFont(size: 13, weight: .semibold)
                Text(summary).uiFont(size: 11).foregroundColor(palette.textDim).lineLimit(1)
                Spacer()
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).cockpitCard(padding: 10)
    }

    // MARK: Unfolded

    private var detail: some View {
        let rules = rules
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                CockpitSectionTitle(title: "Models you choose",
                                    detail: "Who you put on a step in the plans you approved, in every project. A choice you keep making "
                                        + "is put into a new plan for you, and the step says so.")
                Spacer()
                Button { unfolded = false } label: { Image(systemName: "chevron.up") }.buttonStyle(.plain).foregroundColor(palette.textDim)
                    .help("Fold the choices")
            }
            if let habits = habitsText { Text(habits).uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true) }
            if rules.isEmpty {
                Text("No rule yet. Approve a plan after changing who runs its steps, or write a rule now.")
                    .uiFont(size: 12).foregroundColor(palette.textDim)
            }
            ForEach(rules) { rule in
                Divider().opacity(0.4)
                row(rule)
            }
            Divider().opacity(0.4)
            if adding { addForm } else {
                Button("Add a rule…") { startAdding() }.controlSize(.small)
                    .help("A rule of your own applies to the next plan at once")
            }
            if let problem = store.problem { Text(problem).uiFont(size: 11).foregroundColor(palette.red).textSelection(.enabled) }
        }.cockpitCard()
    }

    private var habitsText: String? {
        let habits = store.choices.habits()
        guard habits.plans > 0 else { return nil }
        var parts: [String] = []
        if habits.models > 0 { parts.append("changed models in \(habits.models)") }
        if habits.agents > 0 { parts.append("changed agents in \(habits.agents)") }
        if habits.rewritten > 0 { parts.append("rewrote steps in \(habits.rewritten)") }
        if habits.removed > 0 { parts.append("removed steps in \(habits.removed)") }
        if habits.added > 0 { parts.append("added steps in \(habits.added)") }
        let plans = habits.plans == 1 ? "your last plan" : "your last \(habits.plans) plans"
        let kept = "\(habits.asProposed) approved as proposed"
        return parts.isEmpty ? "In \(plans): \(kept)." : "In \(plans) you \(parts.joined(separator: ", ")); \(kept)."
    }

    // MARK: A rule

    private func row(_ rule: CockpitModelRule) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Toggle("Apply the rule for \(rule.key.nature.label)", isOn: Binding(get: { isOn(rule) }, set: { on in
                    store.change { $0.setRule(rule.key, to: rule.to, on: on) }
                })).labelsHidden().toggleStyle(.switch).controlSize(.mini)
                Text(rule.key.nature.label).uiFont(size: 12, weight: .semibold).lineLimit(1).fixedSize().help(rule.key.nature.detail)
                // In a narrow window this is the part that gives way: its full text is in the tooltip.
                Text(rule.key.from.map(name) ?? "whatever is proposed").uiFont(size: 12).foregroundColor(palette.textDim).lineLimit(1)
                    .truncationMode(.middle).help(rule.key.from.map { "When the planner proposes \(name($0))" } ?? "Whatever the planner proposes")
                Image(systemName: "arrow.right").font(.system(size: 10, weight: .semibold)).foregroundColor(palette.textDim)
                // One choice stays on the line; several taken in turn get a line of their own, which wraps in a narrow window.
                if rule.takesTurns {
                    Text("in turn").uiFont(size: 12, weight: .semibold).lineLimit(1).fixedSize()
                } else if let choice = rule.to.first {
                    HStack(spacing: 4) {
                        turnMenu(rule, 0, choice)
                        addTurnMenu(rule)
                    }.fixedSize()
                }
                Spacer(minLength: 8)
                stateChip(rule)
                Button { store.change { $0.forget(rule) } } label: { Image(systemName: "trash") }
                    .buttonStyle(.plain).foregroundColor(palette.textDim)
                    .help(rule.origin == .own ? "Remove your rule; what was counted for it shows again"
                                              : "Forget this choice: the steps it was counted from are counted no more")
                    .accessibilityLabel("Delete the rule for \(rule.key.nature.label)")
            }
            if rule.takesTurns { turns(of: rule).padding(.leading, 44) }
            Text(evidence(rule)).uiFont(size: 11).foregroundColor(palette.textDim).padding(.leading, 44).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Who a step of the rule gets: one menu, or several joined by a turn mark when the rule takes its choices in turn. A menu
    /// changes its choice or, in a rule with several, takes it out; the plus adds one more to the turn.
    private func turns(of rule: CockpitModelRule) -> some View {
        FlowLayout(spacing: 6) {
            ForEach(Array(rule.to.enumerated()), id: \.offset) { index, choice in
                HStack(spacing: 4) {
                    if rule.takesTurns {
                        Text("\(index + 1).").uiFont(size: 11).foregroundColor(palette.textDim).monospacedDigit()
                            .help("Taken in turn: the steps of this kind get these one after another, and the next plan goes on where the last one stopped")
                    }
                    turnMenu(rule, index, choice)
                }
            }
            if rule.to.count < CockpitModelChoices.turnLimit { addTurnMenu(rule) }
        }
    }

    private func turnMenu(_ rule: CockpitModelRule, _ index: Int, _ choice: CockpitAssignment) -> some View {
        CockpitAgentMenu(agents: agents, agent: choice.agent, model: choice.usesDefaultModel ? nil : choice.model,
                         inheritLabel: rule.takesTurns ? "Take out of the turn" : nil) { agent, model in
            var to = rule.to
            if let agent { to[index] = CockpitAssignment(agent: agent, model: model) } else { to.remove(at: index) }
            store.change { $0.setRule(rule.key, to: to, on: isOn(rule)) }
        }.help("Who a step of this kind gets. Changing it makes the rule yours.")
    }

    private func addTurnMenu(_ rule: CockpitModelRule) -> some View {
        Menu {
            ForEach(agents) { entry in
                Menu(entry.name) {
                    Button(entry.label(forModel: nil)) { add(CockpitAssignment(agent: entry.name, model: nil), to: rule) }
                    ForEach(entry.models.filter { !$0.id.isEmpty }) { model in
                        Button(model.name) { add(CockpitAssignment(agent: entry.name, model: model.id), to: rule) }
                    }
                }
            }
        } label: { Image(systemName: "plus.circle").foregroundColor(palette.textDim) }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("Take another model in turn: not every step of a kind needs the same one")
        .accessibilityLabel("Add a model to take in turn for \(rule.key.nature.label)")
    }

    private func add(_ choice: CockpitAssignment, to rule: CockpitModelRule) {
        store.change { $0.setRule(rule.key, to: rule.to + [choice], on: isOn(rule)) }
    }

    private func isOn(_ rule: CockpitModelRule) -> Bool {
        switch rule.state {
        case .applied: return true
        case .unavailable: return true
        case .off, .seen, .suggested, .heldBack: return false
        }
    }

    private func stateChip(_ rule: CockpitModelRule) -> some View {
        let text: String, tint: Color, help: String
        switch rule.state {
        case .applied:
            (text, tint) = (rule.takesTurns ? "Applied · in turn" : rule.origin == .own ? "Applied · yours" : "Applied", palette.green)
            help = rule.takesTurns
                ? "The steps of this kind in a new plan get these one after another; the next plan goes on where the last one stopped."
                : "A new plan gets this choice, and the step says it came from your earlier choices."
        case .off:
            (text, tint) = ("Off", palette.textDim)
            help = "You switched this rule off: the planner's proposal stays."
        case .seen:
            (text, tint) = ("Not applied yet", palette.blue)
            help = "It is applied by itself once you made this choice in \(CockpitModelChoices.plansNeeded) of your latest plans and on two "
                + "thirds of such steps. Switch it on to apply it now."
        case .suggested:
            (text, tint) = ("In turn? Not applied", palette.blue)
            help = "You spread such steps over these agents and models. Switch the rule on and a new plan takes them in turn."
        case .unavailable:
            (text, tint) = ("Not offered now", palette.orange)
            help = "This agent or model is not among those a step can get now, so the rule is not applied."
        case .heldBack:
            (text, tint) = ("Held back: mostly failed", palette.red)
            help = "More than half of the finished steps with this choice failed, so it is not applied by itself. Switch it on to apply it anyway."
        }
        return CockpitChip(text: text, tint: tint).fixedSize().help(help)
    }

    private func evidence(_ rule: CockpitModelRule) -> String {
        var parts: [String] = []
        if rule.of > 0 {
            let plans = rule.plans == 1 ? "1 plan" : "\(rule.plans) plans"
            let what = rule.takesTurns ? "one of them" : "it"
            parts.append(rule.held > 0 ? "you chose \(what) on \(rule.held) of \(rule.of) such steps, in \(plans)" : "not chosen on the \(rule.of) such steps counted")
        } else if rule.origin == .own {
            parts.append("your rule")
        }
        let results = rule.results
        if results.finished == 0 {
            parts.append("no step with it has finished yet")
        } else {
            var ran = ["\(results.atOnce) passed at once"]
            if results.retried > 0 { ran.append("\(results.retried) after a retry") }
            if results.failed > 0 { ran.append("\(results.failed) failed") }
            parts.append("of \(results.finished) finished: " + ran.joined(separator: ", "))
        }
        return parts.joined(separator: " · ")
    }

    /// An agent and a model as the step menus name them.
    private func name(_ assignment: CockpitAssignment) -> String {
        guard let choice = agents.first(where: { $0.name == assignment.agent }) else {
            return assignment.agent + " · " + (assignment.usesDefaultModel ? "default model" : assignment.model)
        }
        return choice.name + " · " + choice.label(forModel: assignment.usesDefaultModel ? nil : assignment.model)
    }

    // MARK: Adding

    private static let natures: [CockpitStepNature] = CockpitWorkCategory.allCases.map { .planned($0) }
        + CockpitStepKind.allCases.filter { $0 != .work }.map { .own($0) }

    private func startAdding() {
        newNature = .planned(.coding)
        newFrom = nil
        newTo = agents.first.map { CockpitAssignment(agent: $0.name, model: nil) }
        adding = true
    }

    private var addForm: some View {
        HStack(spacing: 8) {
            Picker("Kind of step", selection: $newNature) {
                Section("Steps the planner writes") {
                    ForEach(CockpitWorkCategory.allCases) { Text($0.shortLabel).tag(CockpitStepNature.planned($0)) }
                }
                Section("MarkView's own steps of a feature's plan") {
                    ForEach(Self.natures.filter { if case .own = $0 { return true } else { return false } }, id: \.self) { Text($0.label).tag($0) }
                }
            }.labelsHidden().fixedSize().controlSize(.small)
            CockpitAgentMenu(agents: agents, agent: newFrom?.agent, model: newFrom.flatMap { $0.usesDefaultModel ? nil : $0.model },
                             inheritLabel: "whatever is proposed") { agent, model in
                newFrom = agent.map { CockpitAssignment(agent: $0, model: model) }
            }.help("The proposal the rule replaces")
            Image(systemName: "arrow.right").font(.system(size: 10, weight: .semibold)).foregroundColor(palette.textDim)
            CockpitAgentMenu(agents: agents, agent: newTo?.agent, model: newTo.flatMap { $0.usesDefaultModel ? nil : $0.model }, inheritLabel: nil) { agent, model in
                newTo = agent.map { CockpitAssignment(agent: $0, model: model) }
            }.help("Who such a step gets")
            Spacer(minLength: 8)
            Button("Cancel") { adding = false }.controlSize(.small)
            Button("Add") {
                guard let to = newTo else { return }
                let key = CockpitModelRule.Key(nature: newNature, from: newFrom)
                store.change { $0.setRule(key, to: [to]) }
                adding = false
            }.controlSize(.small).keyboardShortcut(.defaultAction).disabled(newTo == nil || newTo == newFrom)
        }
    }
}
