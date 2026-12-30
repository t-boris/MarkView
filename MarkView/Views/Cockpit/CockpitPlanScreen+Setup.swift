import SwiftUI

/// What the person decides before there is a plan: the goal, who plans and supervises, and the controls.
extension CockpitPlanScreen {
    // MARK: Goal

    var goalCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            CockpitSectionTitle(title: "Goal", detail: "What the whole run should achieve, in your words.")
            DictationInput(text: $session.goal, isFocused: { goalFocused }) { voice in goalEditor(voice) }
        }.cockpitCard()
    }

    private func goalEditor(_ voice: DictationParts) -> some View {
        VStack(alignment: .leading) {
            TextEditor(text: $session.goal).uiFont(size: 13).focused($goalFocused).frame(height: 84)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(palette.border))
                .overlay(alignment: .bottomTrailing) { voice.mic().padding(6) }
            voice.status
        }
    }

    // MARK: Roles

    var rolesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            CockpitSectionTitle(title: "Who does what", detail: "Every role can use a different agent and model. The step agents are chosen per step below.")
            plannerRow
            Divider()
            supervisorRow
            Divider()
            roleRow(icon: "cpu", title: "Step agents", detail: "Each step starts its own agent terminal with the agent and model shown on its card.") {
                CockpitChip(text: "Chosen per step", icon: "arrow.down")
            }
        }.cockpitCard()
    }

    private var plannerRow: some View {
        roleRow(icon: "wand.and.stars", title: "Planner", detail: "Writes the steps and proposes an agent and model for each.") {
            CockpitAgentMenu(agents: session.agents, agent: session.plannerAgent, model: session.plannerModel, inheritLabel: "Project's assistant") { agent, model in
                session.plannerAgent = agent; session.plannerModel = model
            }
            planButtons
        }
    }

    private var supervisorRow: some View {
        roleRow(icon: "person.badge.shield.checkmark", title: "Supervisor", detail: supervisorDetail) {
            if session.controls.supervisor { supervisorMenu }
            Toggle("Supervisor answers the agents' questions", isOn: $session.controls.supervisor).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }

    private var supervisorMenu: some View {
        CockpitAgentMenu(agents: session.agents, agent: session.controls.supervisorAgent, model: session.controls.supervisorModel, inheritLabel: "Project's assistant") { agent, model in
            session.controls.supervisorAgent = agent; session.controls.supervisorModel = model
        }
    }

    private var supervisorDetail: String {
        session.controls.supervisor
            ? "Answers the step agents' questions by its own judgment and waits for nobody. Anything outside this plan is answered \"do not\" and recorded as a blocker."
            : "Off: a step agent's question comes to you as a notification, and its step waits for your answer without a time limit."
    }

    private func roleRow<Trailing: View>(icon: String, title: String, detail: String, @ViewBuilder _ trailing: () -> Trailing) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundColor(palette.accent).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).uiFont(size: 13, weight: .semibold)
                Text(detail).uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            HStack(spacing: 8) { trailing() }
        }
    }

    private var planButtons: some View {
        HStack(spacing: 8) {
            if session.busy { ProgressView().controlSize(.small); Button("Stop") { session.cancel() } }
            else {
                Button(session.plan == nil ? "Propose plan" : "Propose again") { session.generate() }
                    .buttonStyle(.borderedProminent).disabled(session.goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    // MARK: Guardrails

    private var controlsSummary: String {
        let controls = session.controls
        var parts = [controls.fileBugs ? "Files bugs" : "No bug filing", controls.fixBugs ? "Fixes bugs" : "No bug fixing", controls.build ? "Builds" : "No builds"]
        parts.append("Deployment: \(controls.deployment)")
        parts.append(controls.timeLimitMinutes.map { "\(CockpitFormat.duration(Double($0) * 60)) limit" } ?? "No time limit")
        if controls.allowDelegation { parts.append("Delegation allowed") }
        if controls.parallelSteps { parts.append("Parallel steps") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder var guardrailsCard: some View {
        if showControls { guardrailsDetail } else {
            Button { showControls = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right").foregroundColor(palette.textDim)
                    Text("Controls").uiFont(size: 13, weight: .semibold)
                    Text(controlsSummary).uiFont(size: 11).foregroundColor(palette.textDim).lineLimit(1)
                    if session.controls == session.rememberedControls {
                        Text("as you last approved").uiFont(size: 10, weight: .medium).foregroundColor(palette.accent).lineLimit(1).fixedSize()
                            .help("These are the switches of the plan you last approved in this project. A new plan starts with them.")
                    }
                    Spacer()
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).cockpitCard(padding: 10)
        }
    }

    private var guardrailsDetail: some View {
        VStack(alignment: .leading, spacing: 8) {
            controlsHeader
            rememberedNote
            control("Create scenarios", note: "Checked after each step", tint: palette.blue) { Toggle("Create scenarios", isOn: $session.controls.createScenarios) }
            control("File bugs", note: "Enforced", tint: palette.green) { Toggle("File bugs", isOn: $session.controls.fileBugs) }
            control("Fix bugs", note: session.draft != nil ? "Enforced; verification steps checked" : "Enforced; source changes checked", tint: palette.green) {
                Toggle("Fix bugs", isOn: $session.controls.fixBugs)
            }
            control("Build", note: "Instruction only", tint: palette.orange) { Toggle("Build", isOn: $session.controls.build) }
            control("Deployment environment", note: "Enforced", tint: palette.green) {
                TextField("Disabled", text: $session.controls.deployment).textFieldStyle(.roundedBorder).frame(width: 150).accessibilityLabel("Deployment environment")
            }
            control("Delegation to subagents", note: "Where the agent supports it", tint: palette.blue) {
                Toggle("Delegation to subagents", isOn: $session.controls.allowDelegation)
            }
            control("Parallel steps", note: "Steps that only inspect run together", tint: palette.blue) {
                Toggle("Parallel steps", isOn: $session.controls.parallelSteps)
            }
            control("Time limit, minutes", note: "Enforced", tint: palette.green) {
                TextField("none", value: $session.controls.timeLimitMinutes, format: .number).textFieldStyle(.roundedBorder).frame(width: 90).accessibilityLabel("Time limit, minutes")
            }
            control("Fix cycle limit", note: "Enforced", tint: palette.green) {
                TextField("none", value: $session.controls.fixCycleLimit, format: .number).textFieldStyle(.roundedBorder).frame(width: 90).accessibilityLabel("Fix cycle limit")
            }
            control("Extra checks", note: "Instruction only", tint: palette.orange) {
                TextField("Checks the agents should run", text: $session.controls.checks).textFieldStyle(.roundedBorder).frame(width: 260).accessibilityLabel("Extra checks")
            }
            if !session.controls.build {
                Text("Checks requiring a newly built version are unavailable while builds are disabled.").uiFont(size: 11).foregroundColor(palette.textDim)
            }
        }
        .cockpitCard()
        .onChange(of: session.controls.timeLimitMinutes) { value in if let value, value <= 0 { session.controls.timeLimitMinutes = nil } }
        .onChange(of: session.controls.fixCycleLimit) { value in if let value, value <= 0 { session.controls.fixCycleLimit = nil } }
    }

    private var controlsHeader: some View {
        HStack {
            CockpitSectionTitle(title: "Controls", detail: "What MarkView holds the agents to while the plan runs.")
            Spacer()
            guardNoteButton
            if session.plan != nil { foldControlsButton }
        }
    }

    /// Where the switches on screen come from and what approving does with them: a project starts a new plan with the switches of
    /// the plan the person last approved in it.
    private var rememberedNote: some View {
        let remembered = session.rememberedControls
        let text: String
        if remembered == nil {
            text = "Approving a plan remembers these switches: the next plan of this project starts with them."
        } else if session.controls == remembered {
            text = "The switches of the plan you last approved in this project. A new plan starts with them."
        } else {
            text = "Changed from the plan you last approved in this project. Approving this plan makes these the switches a new plan starts with."
        }
        return HStack(spacing: 8) {
            Text(text).uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            Spacer()
            if let remembered, session.controls != remembered {
                Button("As last approved") { session.controls = remembered }.controlSize(.small)
                    .help("Back to the switches of the plan you last approved in this project")
            }
            if remembered != nil, session.controls != .newPlan {
                Button("Use the defaults") { session.controls = .newPlan }.controlSize(.small)
                    .help("The switches of a project that has approved no plan: bugs are filed and not fixed, no build, no deployment")
            }
        }
    }

    private var guardNoteButton: some View {
        Button { showingGuardNote.toggle() } label: { Image(systemName: "info.circle") }.buttonStyle(.plain).foregroundColor(palette.textDim)
            .popover(isPresented: $showingGuardNote) {
                Text("MarkView refuses the MarkView tools a control forbids, and starting other agents is always refused. The agent still has its own shell and editor with your full permissions: source files and scenarios changed against a control are detected after the step, but a build or a deployment run from the agent's own shell is neither stopped nor detected.")
                    .uiFont(size: 12).padding(12).frame(width: 340)
            }
    }

    private var foldControlsButton: some View {
        Button { showControls = false } label: { Image(systemName: "chevron.up") }.buttonStyle(.plain).foregroundColor(palette.textDim).help("Fold the controls")
    }

    private func control<Content: View>(_ title: String, note: String, tint: Color, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 8) {
            Text(title).uiFont(size: 12)
            Spacer(minLength: 8)
            content().labelsHidden().controlSize(.small)
            CockpitChip(text: note, tint: tint).frame(width: 190, alignment: .trailing)
        }
    }
}
