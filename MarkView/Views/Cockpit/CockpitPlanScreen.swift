import SwiftUI

/// Screen one of the Cockpit: write the goal, choose who does what, see and edit the plan, approve it.
struct CockpitPlanScreen: View {
    @ObservedObject var session: CockpitSession
    @Environment(\.palette) private var palette
    @FocusState private var goalFocused: Bool
    @FocusState private var refinementFocused: Bool
    @State private var startingStep = 0
    @State private var approving = false
    @State private var reviewedPlan: CockpitPlan?
    @State private var productionConfirmed = false
    @State private var delegatedSubstitutions = false
    @State private var blockersConfirmed = false
    @State private var reviewedStep = 0
    @State private var reviewedProduction = false
    @State private var reviewedDelegatedSubstitutions = false
    @State private var reviewedBlockersConfirmed = false
    @State private var reviewingRevision = false
    @State private var reviewingRecovery = false
    @State private var reviewingInterruptedContinuation = false
    @State private var expandedID: UUID?
    @State private var showingGuardNote = false
    /// The Start confirmation of an approved feature draft, with the launch-profile warning (REQ-004).
    @State private var confirmingStart = false
    /// The controls are what the plan was written for; once there is a plan they fold into one line so the plan comes first.
    @State private var showControls = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if let draft = session.draft { featureCard(draft) }
                if session.draft == nil, session.execution?.isActive == true, let liveRun = session.execution?.record { liveRunBanner(liveRun) }
                if session.recoveryRun != nil { recoveryBanner }
                goalCard
                rolesCard
                guardrailsCard
                if let error = session.error { Text(error).uiFont(size: 12).foregroundColor(palette.red).textSelection(.enabled) }
                if let plan = session.plan { planBody(plan) } else { emptyState }
            }
            .padding(20).frame(maxWidth: 900, alignment: .leading).frame(maxWidth: .infinity)
        }
        .onAppear {
            if session.plan != nil { showControls = false }
            applyPreferredStartStep()
            triggerFeasibilityRefresh()
        }
        .onChange(of: session.preferredStartStep) { _ in applyPreferredStartStep() }
        .onChange(of: session.plan?.id) { id in
            if id != nil { showControls = false }
            delegatedSubstitutions = false
            blockersConfirmed = false
        }
        .onChange(of: session.plan?.steps.count) { count in
            guard let count, session.recoveryRun == nil else { return }
            if count == 0 { startingStep = 0 }
            else if startingStep >= count { startingStep = count - 1 }
        }
        .onChange(of: session.goal) { _ in session.goalOrControlsChanged() }
        .onChange(of: session.controls) { _ in
            session.goalOrControlsChanged()
            blockersConfirmed = false
            triggerFeasibilityRefresh()
        }
        .onChange(of: session.recoveryRun?.id) { id in if id != nil { startingStep = -1 } }
        .onChange(of: session.qaTargets) { _ in
            productionConfirmed = false
            triggerFeasibilityRefresh()
        }
        .onChange(of: productionConfirmed) { _ in triggerFeasibilityRefresh() }
        .onChange(of: session.agents) { _ in triggerFeasibilityRefresh() }
        .onChange(of: startingStep) { _ in
            productionConfirmed = false
            blockersConfirmed = false
            triggerFeasibilityRefresh()
        }
        .onChange(of: session.plan) { plan in
            productionConfirmed = false
            blockersConfirmed = false
            // A run starts at a group's first member, never inside it (REQ-002).
            if let plan, startingStep > 0 { startingStep = plan.group(containing: startingStep).lowerBound }
            triggerFeasibilityRefresh()
        }
        .alert(reviewingRevision ? "Approve these changes?" : (reviewingInterruptedContinuation ? "Approve and continue?" : "Approve this plan?"), isPresented: $approving) {
            Button(reviewingRevision ? "Approve changes" : (reviewingInterruptedContinuation ? "Approve and continue" : (session.draft != nil ? "Approve" : "Approve and start"))) {
                if let reviewedPlan, (try? session.preparedPlan(startingAt: reviewedStep)) == reviewedPlan {
                    if reviewingRevision {
                        session.applyRevision(at: reviewedStep, reviewed: reviewedPlan, productionConfirmed: reviewedProduction,
                                              delegatedSubstitutions: reviewedDelegatedSubstitutions, blockersConfirmed: reviewedBlockersConfirmed)
                    } else if reviewingInterruptedContinuation {
                        session.continueInterruptedFromPlan(at: reviewedStep, reviewed: reviewedPlan, productionConfirmed: reviewedProduction,
                                                            delegatedSubstitutions: reviewedDelegatedSubstitutions, blockersConfirmed: reviewedBlockersConfirmed)
                    } else if session.draft != nil {
                        session.approveDraft(reviewed: reviewedPlan, productionConfirmed: reviewedProduction,
                                             delegatedSubstitutions: reviewedDelegatedSubstitutions, blockersConfirmed: reviewedBlockersConfirmed)
                    } else {
                        session.start(at: reviewedStep, reviewed: reviewedPlan, productionConfirmed: reviewedProduction,
                                      delegatedSubstitutions: reviewedDelegatedSubstitutions, blockersConfirmed: reviewedBlockersConfirmed)
                    }
                }
                reviewedPlan = nil
            }
            Button("Cancel", role: .cancel) { reviewedPlan = nil }
        } message: {
            Text(session.draft != nil ? "Approving does not start the run. You start it separately, when the project has no other unfinished run."
                 : (reviewingRecovery || reviewingInterruptedContinuation) ? "Your chosen step and all following steps may run with your full permissions. Repeating a step may repeat partial actions, and detached background processes may still be running." : "The selected step and all following steps may run with your full permissions. Controls are advisory. Detached background processes may continue after a pause or after MarkView closes.")
        }
        .alert("Start this run?", isPresented: $confirmingStart) {
            Button("Start") { session.startDraft() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(session.plan.map { CockpitSession.permissionWarning(plan: $0) + " Cockpit starts at the first step current evidence does not support." } ?? "")
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text(session.recoveryRun != nil ? "Choose how to continue" : "Plan").uiFont(size: 20, weight: .semibold)
                Spacer()
                if let plan = session.plan { stateChip(plan) }
            }
            if let plan = session.plan {
                if plan.title != nil { Text(plan.displayTitle).uiFont(size: 14, weight: .semibold).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
                Text(summary(plan)).uiFont(size: 12).foregroundColor(palette.textDim)
            }
            else { Text("Describe the goal, choose who plans and who supervises, then let the Copilot propose steps you can edit.").uiFont(size: 12).foregroundColor(palette.textDim) }
        }
    }

    private func stateChip(_ plan: CockpitPlan) -> some View {
        let count = blockers(plan).blockers.count
        let feasibility = session.feasibilityReport
        let effectiveStart = session.draft != nil ? 0 : max(0, startingStep)
        let feasibilityBlocked = feasibility?.isBlocked(startingAt: effectiveStart, blockersConfirmed: session.draft != nil ? false : blockersConfirmed) ?? false
        let mandatoryCount = feasibility?.mandatoryBlockers.count ?? 0
        return Group {
            if session.planNeedsRecheck { CockpitChip(text: "Goal or controls changed", icon: "exclamationmark.triangle.fill", tint: palette.orange) }
            else if count > 0 { CockpitChip(text: "\(count) to fix", icon: "exclamationmark.triangle.fill", tint: palette.orange) }
            else if feasibilityBlocked { CockpitChip(text: "\(mandatoryCount) blocked", icon: "xmark.octagon.fill", tint: palette.red) }
            else { CockpitChip(text: "Ready to approve", icon: "checkmark.circle.fill", tint: palette.green) }
        }
    }

    private func triggerFeasibilityRefresh() {
        session.refreshFeasibility(startingAt: max(0, startingStep), productionConfirmed: productionConfirmed)
    }

    private func summary(_ plan: CockpitPlan) -> String {
        var parts = ["\(plan.steps.count) step\(plan.steps.count == 1 ? "" : "s")"]
        let byAgent = Dictionary(grouping: plan.steps, by: \.agent).sorted { $0.key < $1.key }
        if !byAgent.isEmpty { parts.append(byAgent.map { "\($0.key) ×\($0.value.count)" }.joined(separator: ", ")) }
        if !plan.scenarios.isEmpty { parts.append("\(plan.scenarios.count) QA scenario\(plan.scenarios.count == 1 ? "" : "s")") }
        if let minutes = plan.controls.timeLimitMinutes { parts.append("\(CockpitFormat.duration(Double(minutes) * 60)) limit") }
        if !plan.parallelGroups.isEmpty { parts.append(Self.groupSummary(plan)) }
        return parts.joined(separator: " · ")
    }

    /// Which steps run at the same time, as the approval covers them (REQ-002, REQ-007).
    static func groupSummary(_ plan: CockpitPlan) -> String {
        guard plan.controls.parallelSteps else { return "off" }
        let groups = plan.parallelGroups
        guard !groups.isEmpty else { return "on, no steps run together" }
        return groups.map { group -> String in
            let numbers = group.map { String($0 + 1) }.joined(separator: ", ")
            return "steps \(numbers) together"
        }.joined(separator: "; ")
    }

    /// The approval bar's line about time, delegation and parallel steps, built in typed steps (one long `+` chain does not
    /// type-check in time on CI's compiler).
    static func limitsSummary(_ plan: CockpitPlan) -> String {
        let time: String = plan.controls.timeLimitMinutes.map { CockpitFormat.duration(Double($0) * 60) + " of agent work in total" } ?? "none"
        let delegation = plan.controls.allowDelegation ? "allowed where the agent supports it" : "off"
        return "Time limit: \(time) · Delegation: \(delegation) · Parallel steps: \(groupSummary(plan))"
    }

    private func applyPreferredStartStep() {
        guard let preferred = session.preferredStartStep else { return }
        session.preferredStartStep = nil
        if let plan = session.plan, !plan.steps.isEmpty {
            startingStep = plan.group(containing: min(max(0, preferred), plan.steps.count - 1)).lowerBound
        } else {
            startingStep = 0
        }
    }

    private func liveRunBanner(_ run: CockpitRun) -> some View {
        let phase = CockpitRunPhase(run: run, coordinator: session.execution?.state?.status)
        let members = run.currentMembers.filter { run.plan.steps.indices.contains($0) }
        let currentTitle = members.isEmpty ? nil : members.map { "Step \($0 + 1): \(run.plan.steps[$0].title)" }.joined(separator: " · ")
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: phase.icon).foregroundColor(phase.tint(palette))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(phase == .interrupted ? "Interrupted run — edit and continue" : "Editing plan for the active run")
                        .uiFont(size: 12, weight: .semibold)
                    CockpitChip(text: phase.title, icon: phase.icon, tint: phase.tint(palette))
                }
                if let currentTitle {
                    Text(currentTitle + (run.isPausedOnFailedPrerequisite ? " (prerequisite failed — dependent steps stay paused until it passes)" : ""))
                        .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
                }
                if phase == .interrupted {
                    Text(run.effectivePauseHandoff.causeSummary)
                        .uiFont(size: 11).foregroundColor(palette.orange).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    Text("Edit any step or choose a starting step below, then click \"Review and continue\" to stop the interrupted worker and resume.")
                        .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Edit steps directly or ask the Copilot to revise this plan below, then approve changes to apply them to this run.")
                        .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                if phase == .interrupted {
                    Button("End run") { session.stopAndEndRun(run) }.buttonStyle(.bordered).controlSize(.small)
                }
                Button("Back to run") { session.screen = .live }.buttonStyle(.bordered).controlSize(.small)
            }
        }.cockpitCard(outline: phase.tint(palette))
    }

    private var recoveryBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Choose a step to continue from. Retrying an interrupted step may repeat partial actions; separately detached background processes may still be running.",
                  systemImage: "exclamationmark.triangle.fill").uiFont(size: 12).foregroundColor(palette.orange)
            Button("Cancel continuation") { session.cancelRecovery(); startingStep = 0 }.buttonStyle(.borderless).uiFont(size: 12)
        }.cockpitCard(outline: palette.orange)
    }

    // MARK: Goal

    private var goalCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            CockpitSectionTitle(title: "Goal", detail: "What the whole run should achieve, in your words.")
            DictationInput(text: $session.goal, isFocused: { goalFocused }) { voice in
                VStack(alignment: .leading) {
                    TextEditor(text: $session.goal).uiFont(size: 13).focused($goalFocused).frame(height: 84)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(palette.border))
                        .overlay(alignment: .bottomTrailing) { voice.mic().padding(6) }
                    voice.status
                }
            }
        }.cockpitCard()
    }

    // MARK: Roles

    private var rolesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            CockpitSectionTitle(title: "Who does what", detail: "Every role can use a different agent and model. The step agents are chosen per step below.")
            roleRow(icon: "wand.and.stars", title: "Planner", detail: "Writes the steps and proposes an agent and model for each.") {
                CockpitAgentMenu(agents: session.agents, agent: session.plannerAgent, model: session.plannerModel, inheritLabel: "Project's assistant") { agent, model in
                    session.plannerAgent = agent; session.plannerModel = model
                }
                planButtons
            }
            Divider()
            roleRow(icon: "person.badge.shield.checkmark", title: "Supervisor", detail: supervisorDetail) {
                if session.controls.supervisor {
                    CockpitAgentMenu(agents: session.agents, agent: session.controls.supervisorAgent, model: session.controls.supervisorModel, inheritLabel: "Project's assistant") { agent, model in
                        session.controls.supervisorAgent = agent; session.controls.supervisorModel = model
                    }
                }
                Toggle("Supervisor answers the agents' questions", isOn: $session.controls.supervisor).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            Divider()
            roleRow(icon: "cpu", title: "Step agents", detail: "Each step starts its own agent terminal with the agent and model shown on its card.") {
                CockpitChip(text: "Chosen per step", icon: "arrow.down")
            }
        }.cockpitCard()
    }

    private var supervisorDetail: String {
        session.controls.supervisor
            ? "Answers the step agents' questions by its own judgment and waits for nobody. Anything outside this plan is answered \"do not\" and recorded as a blocker."
            : "Off: step agents cannot ask anything. They decide conservatively inside the controls or record a blocker."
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

    @ViewBuilder private var guardrailsCard: some View {
        if showControls { guardrailsDetail } else {
            Button { showControls = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right").foregroundColor(palette.textDim)
                    Text("Controls").uiFont(size: 13, weight: .semibold)
                    Text(controlsSummary).uiFont(size: 11).foregroundColor(palette.textDim).lineLimit(1)
                    Spacer()
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).cockpitCard(padding: 10)
        }
    }

    private var guardrailsDetail: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                CockpitSectionTitle(title: "Controls", detail: "What MarkView holds the agents to while the plan runs.")
                Spacer()
                Button { showingGuardNote.toggle() } label: { Image(systemName: "info.circle") }.buttonStyle(.plain).foregroundColor(palette.textDim)
                    .popover(isPresented: $showingGuardNote) {
                        Text("MarkView refuses the MarkView tools a control forbids, and starting other agents is always refused. The agent still has its own shell and editor with your full permissions: source files and scenarios changed against a control are detected after the step, but a build or a deployment run from the agent's own shell is neither stopped nor detected.")
                            .uiFont(size: 12).padding(12).frame(width: 340)
                    }
                if session.plan != nil { Button { showControls = false } label: { Image(systemName: "chevron.up") }.buttonStyle(.plain).foregroundColor(palette.textDim).help("Fold the controls") }
            }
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

    private func control<Content: View>(_ title: String, note: String, tint: Color, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 8) {
            Text(title).uiFont(size: 12)
            Spacer(minLength: 8)
            content().labelsHidden().controlSize(.small)
            CockpitChip(text: note, tint: tint).frame(width: 190, alignment: .trailing)
        }
    }

    // MARK: Plan

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "list.bullet.rectangle").font(.system(size: 28)).foregroundColor(palette.textDim)
            Text(session.busy ? "The Copilot is writing the plan…" : "No plan yet").uiFont(size: 13, weight: .semibold)
            Text("The plan appears here as steps you can read, edit, reorder and assign to an agent and model.").uiFont(size: 12).foregroundColor(palette.textDim)
        }.frame(maxWidth: .infinity).padding(30).cockpitCard()
    }

    private func readiness(_ plan: CockpitPlan) -> (prepared: CockpitPlan?, blockers: [CockpitPlan.Blocker], reason: String?) {
        do {
            let prepared = try session.preparedPlan(startingAt: startingStep)
            return (prepared, prepared.approvalBlockers(productionConfirmed: productionConfirmed), nil)
        } catch {
            let reason = plan.scenarios.isEmpty ? nil : error.localizedDescription
            return (nil, plan.structuralBlockers + (reason.map { [CockpitPlan.Blocker(stepID: nil, message: $0)] } ?? []), reason)
        }
    }

    private func blockers(_ plan: CockpitPlan) -> (blockers: [CockpitPlan.Blocker], prepared: CockpitPlan?, reason: String?) {
        let value = readiness(plan)
        return (value.blockers, value.prepared, value.reason)
    }

    @ViewBuilder private func planBody(_ plan: CockpitPlan) -> some View {
        let state = readiness(plan)
        if session.planNeedsRecheck { recheckBanner }
        ForEach(plan.advisories, id: \.self) { advisory in
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundColor(palette.orange)
                Text(advisory).uiFont(size: 12).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Spacer(minLength: 0)
            }.cockpitCard(outline: palette.orange)
        }
        feasibilityCard
        VStack(alignment: .leading, spacing: 0) {
            CockpitSectionTitle(title: "Steps", detail: "Open a step to edit it. Changing a step, its agent or its model changes what you approve.").padding(.bottom, 10)
            ForEach(Array(plan.steps.enumerated()), id: \.element.id) { index, step in
                CockpitStepCard(session: session, plan: plan, index: index,
                                problems: stepProblems(for: step.id, structural: state.blockers), expandedID: $expandedID)
            }
            Button { addStep(plan) } label: { Label("Add a step", systemImage: "plus.circle.fill") }
                .buttonStyle(.plain).foregroundColor(palette.accent).uiFont(size: 12).padding(.top, 8).padding(.leading, 36)
        }
        CockpitTextList(title: "Success criteria", detail: "The run is judged against these; each needs evidence.", items: plan.successCriteria, addTitle: "Add a criterion") { items in
            session.editPlan { $0.successCriteria = items }
        }.cockpitCard()
        if !plan.unavailableOutcomes.isEmpty {
            CockpitTextList(title: "Unavailable outcomes", detail: "What the Copilot found it cannot deliver here.", items: plan.unavailableOutcomes, addTitle: "Add") { items in
                session.editPlan { $0.unavailableOutcomes = items }
            }.cockpitCard()
        }
        if !plan.alternatives.isEmpty {
            CockpitTextList(title: "Alternatives", detail: "What it proposes instead.", items: plan.alternatives, addTitle: "Add") { items in
                session.editPlan { $0.alternatives = items }
            }.cockpitCard()
        }
        if !plan.scenarios.isEmpty {
            CockpitQAPlanView(session: session, plan: plan, startingStep: startingStep, prepared: state.prepared, reason: state.reason, productionConfirmed: $productionConfirmed)
        }
        refineCard
        approvalBar(plan, state: state)
    }

    private func stepProblems(for stepID: UUID, structural: [CockpitPlan.Blocker]) -> [String] {
        var result = structural.filter { $0.stepID == stepID }.map(\.message)
        for issue in session.feasibilityReport?.blockers(for: stepID) ?? [] {
            let line = "\(issue.missingPrerequisite): \(issue.reason)"
            if !result.contains(line) { result.append(line) }
        }
        return result
    }

    /// Pre-launch feasibility summary showing mandatory blockers, non-blocking advisories, and unverified earlier steps (REQ-001, DEC-031).
    @ViewBuilder private var feasibilityCard: some View {
        let report = session.feasibilityReport
        let blockers = report?.mandatoryBlockers ?? []
        let advisories = report?.advisories ?? []
        let skippedEarlier = startingStep > 0
        if !blockers.isEmpty || !advisories.isEmpty || skippedEarlier {
            let outline: Color = !blockers.isEmpty ? palette.red : (!advisories.isEmpty ? palette.orange : palette.blue)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    CockpitSectionTitle(
                        title: "Pre-launch feasibility",
                        detail: !blockers.isEmpty
                            ? "Checked against the launch profile, target workspace, effective controls, and declared prerequisites."
                            : "Non-blocking notes for unattended execution."
                    )
                    Spacer(minLength: 8)
                    if !blockers.isEmpty {
                        CockpitChip(text: "\(blockers.count) mandatory \(blockers.count == 1 ? "blocker" : "blockers")", icon: "xmark.octagon.fill", tint: palette.red)
                    }
                }
                if !blockers.isEmpty {
                    HStack(spacing: 8) {
                        Button {
                            reviseToResolve(blockers)
                        } label: {
                            Label("Resolve with Copilot", systemImage: "sparkles")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(session.busy)

                        Button {
                            session.refreshFeasibility(startingAt: max(0, startingStep), productionConfirmed: productionConfirmed)
                        } label: {
                            Label("Re-check", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(session.busy)
                    }
                }
                if skippedEarlier {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle.fill").foregroundColor(palette.blue)
                        Text(startingStep == 1
                             ? "Starting from step 2: step 1 and its prerequisites remain unverified."
                             : "Starting from step \(startingStep + 1): earlier steps (1–\(startingStep)) and their prerequisites remain unverified.")
                            .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !blockers.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(blockers) { issue in
                            feasibilityIssueRow(issue, blocking: true)
                        }
                    }
                }
                if !advisories.isEmpty {
                    if !blockers.isEmpty || skippedEarlier { Divider() }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Advisories (non-blocking)").uiFont(size: 11, weight: .semibold).foregroundColor(palette.textDim)
                        ForEach(advisories) { issue in
                            feasibilityIssueRow(issue, blocking: false)
                        }
                    }
                }
            }.cockpitCard(outline: outline)
        }
    }

    private func feasibilityIssueRow(_ issue: CockpitFeasibilityIssue, blocking: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: blocking ? "xmark.octagon.fill" : "info.circle")
                .foregroundColor(blocking ? palette.red : palette.orange)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(issue.stepTitle ?? issue.outcome)
                    .uiFont(size: 12, weight: .semibold)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if issue.stepTitle != nil, !issue.outcome.isEmpty, issue.outcome != issue.stepTitle {
                    Text("Outcome: \(issue.outcome)")
                        .uiFont(size: 11).foregroundColor(palette.textDim)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                Text("Missing prerequisite: \(issue.missingPrerequisite)")
                    .uiFont(size: 11, weight: .medium)
                    .foregroundColor(blocking ? palette.red : palette.orange)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Text(issue.reason)
                    .uiFont(size: 11).foregroundColor(palette.textDim)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                if let alternative = issue.alternative, !alternative.isEmpty {
                    Text("Suggested resolution: \(alternative)")
                        .uiFont(size: 11).foregroundColor(palette.blue)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                if blocking {
                    feasibilityIssueActions(issue)
                }
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private func feasibilityIssueActions(_ issue: CockpitFeasibilityIssue) -> some View {
        HStack(spacing: 6) {
            if let fix = issue.controlFix {
                switch fix {
                case .enableFileBugs:
                    Button("Enable File bugs") {
                        session.controls.fileBugs = true
                        session.editPlan { $0.controls.fileBugs = true }
                        session.acknowledgePlanRecheck()
                        session.refreshFeasibility(startingAt: max(0, startingStep), productionConfirmed: productionConfirmed)
                    }.buttonStyle(.bordered).controlSize(.mini).disabled(session.busy)
                case .enableFixBugs:
                    Button("Enable Fix bugs") {
                        session.controls.fixBugs = true
                        session.editPlan { $0.controls.fixBugs = true }
                        session.acknowledgePlanRecheck()
                        session.refreshFeasibility(startingAt: max(0, startingStep), productionConfirmed: productionConfirmed)
                    }.buttonStyle(.bordered).controlSize(.mini).disabled(session.busy)
                case .openDeploymentControls:
                    Button("Open Controls") {
                        showControls = true
                    }.buttonStyle(.bordered).controlSize(.mini)
                case .acknowledgeConflicts:
                    Button("Acknowledge conflicts") {
                        session.editPlan { $0.feature?.conflictsAcknowledged = true }
                        session.refreshFeasibility(startingAt: max(0, startingStep), productionConfirmed: productionConfirmed)
                    }.buttonStyle(.bordered).controlSize(.mini).disabled(session.busy)
                }
            }
            if let altAgent = issue.suggestedAgent, let stepID = issue.stepID {
                Button("Switch to \(altAgent)") {
                    session.editPlan { $0.setAgent(altAgent, forStep: stepID) }
                    session.refreshFeasibility(startingAt: max(0, startingStep), productionConfirmed: productionConfirmed)
                }.buttonStyle(.bordered).controlSize(.mini).disabled(session.busy)
            }
            if let prereqIndex = issue.prerequisiteIndex, let stepID = issue.stepID {
                Button("Mark ready") {
                    session.editPlan { plan in
                        if let stepIndex = plan.steps.firstIndex(where: { $0.id == stepID }),
                           var prereqs = plan.steps[stepIndex].prerequisites,
                           prereqs.indices.contains(prereqIndex) {
                            prereqs[prereqIndex].available = true
                            plan.steps[stepIndex].prerequisites = prereqs
                        }
                    }
                    session.refreshFeasibility(startingAt: max(0, startingStep), productionConfirmed: productionConfirmed)
                }.buttonStyle(.bordered).controlSize(.mini).disabled(session.busy)
            }
            if let stepID = issue.stepID {
                Button("Edit step") {
                    expandedID = stepID
                }.buttonStyle(.bordered).controlSize(.mini)
            }
            Button("Fix with Copilot") {
                reviseToResolve([issue])
            }.buttonStyle(.bordered).controlSize(.mini).disabled(session.busy)
        }
        .padding(.top, 3)
    }

    private func reviseToResolve(_ issues: [CockpitFeasibilityIssue]) {
        let lines = issues.map { issue -> String in
            let target = issue.stepTitle ?? issue.outcome
            let alt = issue.alternative.map { " Suggested: \($0)" } ?? ""
            return "- \(target) [\(issue.missingPrerequisite)]: \(issue.reason)\(alt)"
        }
        session.refinement = "Resolve these pre-launch feasibility blockers within the current controls so the plan is executable unattended (adapt, split, or remove blocked steps, and mark conditional checks as status \"unverified\" rather than \"unavailable\"):\n" + lines.joined(separator: "\n")
        session.generate(refining: true)
    }

    /// Explicit advance delegation of equivalent step substitutions with scope and hard limits always visible (REQ-001, DEC-027).
    private func substitutionDelegationSection(disabled: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Allow equivalent substitutions of remaining steps", isOn: $delegatedSubstitutions)
                .toggleStyle(.checkbox)
                .uiFont(size: 12, weight: .medium)
                .disabled(disabled)
            Text(CockpitSubstitutionDelegation.scopeSummary)
                .uiFont(size: 11).foregroundColor(palette.textDim)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(CockpitSubstitutionDelegation.limitsSummary, id: \.self) { limit in
                    HStack(alignment: .top, spacing: 5) {
                        Text("•").uiFont(size: 10).foregroundColor(palette.textDim)
                        Text(limit).uiFont(size: 10).foregroundColor(palette.textDim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.leading, 4)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(palette.bgActive.opacity(0.45)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border, lineWidth: 1))
    }

    private var recheckBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundColor(palette.orange)
            Text("The goal or the controls changed after the plan was written. The steps were not re-checked against them; your edits are kept.")
                .uiFont(size: 12).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            HStack(spacing: 8) {
                Button("Keep my edits") { session.acknowledgePlanRecheck() }.disabled(session.busy)
                Button("Revise with the Copilot") { session.refinement = "The goal or the controls changed. Adjust the steps to fit them."; session.generate(refining: true) }
                    .disabled(session.busy)
            }
        }.cockpitCard(outline: palette.orange)
    }

    private func addStep(_ plan: CockpitPlan) {
        let agent = plan.steps.last?.agent ?? session.agents.first?.name ?? ""
        let step = CockpitStep(title: "New step", agent: agent, assignment: "", completionCondition: "")
        session.editPlan { $0.insertStep(step, at: $0.steps.count) }
        expandedID = step.id
    }

    private var refinementBlocker: String? {
        if session.busy { return "Planning is in progress. Wait for it to finish or stop it before sending another revision." }
        if session.goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Enter a goal above before revising this plan." }
        return nil
    }

    private var refineCard: some View {
        let trimmedRefinement = session.refinement.trimmingCharacters(in: .whitespacesAndNewlines)
        let blocker = refinementBlocker
        return DisclosureGroup("Ask the Copilot to revise this plan") {
            VStack(alignment: .leading, spacing: 8) {
                DictationInput(text: $session.refinement, isFocused: { refinementFocused }) { voice in
                    VStack(alignment: .leading) {
                        TextEditor(text: $session.refinement).uiFont(size: 12).focused($refinementFocused).frame(height: 64)
                            .accessibilityLabel("Plan revision instructions")
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(palette.border))
                            .overlay(alignment: .bottomTrailing) { voice.mic().padding(6) }
                        voice.status
                    }
                }
                HStack(spacing: 8) {
                    Button("Revise plan") { session.generate(refining: true) }
                        .disabled(blocker != nil || trimmedRefinement.isEmpty)
                    if session.busy {
                        ProgressView().controlSize(.small)
                        Text("Planning…").uiFont(size: 11).foregroundColor(palette.textDim)
                        Button("Stop") { session.cancel() }.controlSize(.small)
                    }
                }
                if let blocker {
                    Label(blocker, systemImage: "exclamationmark.triangle.fill").uiFont(size: 11).foregroundColor(palette.orange)
                }
                if let error = session.error {
                    Text(error).uiFont(size: 11).foregroundColor(palette.red).textSelection(.enabled)
                }
                Text("Your hand edits are sent along, so the Copilot revises what you see.").uiFont(size: 10).foregroundColor(palette.textDim)
            }.padding(.top, 6)
        }.uiFont(size: 12).cockpitCard()
    }

    // MARK: Feature draft

    /// The feature this plan implements, how its preparation went, and where the checklist leaves out what the project requires.
    private func featureCard(_ draft: CockpitDraft) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "shippingbox").foregroundColor(palette.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Implements \(draft.feature.title)").uiFont(size: 13, weight: .semibold).fixedSize(horizontal: false, vertical: true)
                    Text(draft.feature.folder).uiFont(size: 11).foregroundColor(palette.textDim).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 8)
                Button("New plan of your own") { session.leaveDraft() }.buttonStyle(.borderless).uiFont(size: 11).fixedSize()
            }
            Text("MarkView adds the branch, tests, an independent review, fixes, re-verification and the delivery steps of your checklist (\(draft.feature.done.items.filter { $0.mode != .skip }.count) items; Skip items are left out).")
                .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            if draft.preparation == .blocked {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "xmark.octagon.fill").foregroundColor(palette.red)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Cockpit could not prepare the plan").uiFont(size: 12, weight: .semibold)
                        Text(draft.blocker ?? "").uiFont(size: 11).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button("Try again") { session.generate() }.disabled(session.busy)
                    Button("Hand to the AI terminal instead") { session.handOffDraftDirectly() }
                }
            }
            let conflicts = session.plan?.feature?.conflicts ?? draft.feature.conflicts
            if !conflicts.isEmpty {
                ForEach(conflicts) { Label($0.message, systemImage: "exclamationmark.triangle.fill").uiFont(size: 11).foregroundColor(palette.orange) }
                Toggle("Run with the checklist as it is: this run delivers only what it asks", isOn: Binding(
                    get: { session.plan?.feature?.conflictsAcknowledged ?? draft.feature.conflictsAcknowledged },
                    set: { session.acknowledgeConflicts($0) })).toggleStyle(.checkbox).uiFont(size: 11)
            }
        }.cockpitCard(outline: draft.preparation == .blocked ? palette.red : palette.accent)
    }

    /// Approve, then Start (REQ-001): the approval does not start anything, and Start asks whether the project has an unfinished run.
    @ViewBuilder private func draftApprovalBar(_ plan: CockpitPlan, state: (prepared: CockpitPlan?, blockers: [CockpitPlan.Blocker], reason: String?)) -> some View {
        let general = state.blockers.filter { $0.stepID == nil }
        let approved = session.draftApprovalHolds
        let feasibility = session.feasibilityReport
        let feasibilityBlocked = feasibility?.isBlocked(startingAt: 0, blockersConfirmed: false) ?? false
        let canApprove = state.prepared.flatMap {
            CockpitApproval(plan: $0, productionConfirmed: productionConfirmed,
                            delegation: CockpitSubstitutionDelegation(allowed: delegatedSubstitutions),
                            review: CockpitLaunchReview(feasibility: feasibility))
        } != nil
            && !feasibilityBlocked
            && !session.busy && !session.planNeedsRecheck && !approved
        VStack(alignment: .leading, spacing: 10) {
            ForEach(general, id: \.message) { Label($0.message, systemImage: "exclamationmark.triangle.fill").uiFont(size: 12).foregroundColor(palette.orange) }
            if feasibility?.hasMandatoryBlockers == true {
                Label("Resolve every mandatory blocker before starting unattended from step 1.", systemImage: "xmark.octagon.fill")
                    .uiFont(size: 12, weight: .semibold).foregroundColor(palette.red)
            }
            if session.planNeedsRecheck { Label("Re-check the steps against the new goal or controls first.", systemImage: "arrow.triangle.2.circlepath").uiFont(size: 12).foregroundColor(palette.orange) }
            Text(Self.limitsSummary(plan)).uiFont(size: 11).foregroundColor(palette.textDim)
            substitutionDelegationSection(disabled: approved)
            startNotes
            HStack(spacing: 12) {
                if approved { CockpitChip(text: "Approved", icon: "checkmark.seal.fill", tint: palette.green) }
                Text("Cockpit starts at the first step current evidence does not support.").uiFont(size: 11).foregroundColor(palette.textDim)
                Spacer()
                if approved {
                    Button(session.startingExecution ? "Starting…" : "Start") { confirmingStart = true }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                        .disabled(session.startingExecution || session.execution?.isActive == true)
                } else {
                    Button("Review and approve") {
                        reviewedPlan = state.prepared
                        reviewedStep = 0
                        reviewedProduction = productionConfirmed
                        reviewedDelegatedSubstitutions = delegatedSubstitutions
                        reviewedBlockersConfirmed = false
                        reviewingRevision = false
                        reviewingRecovery = false
                        approving = reviewedPlan != nil
                    }.buttonStyle(.borderedProminent).controlSize(.large).disabled(!canApprove)
                }
            }
        }.cockpitCard()
    }

    /// Why the last Start did not start, and what evidence let the run skip.
    @ViewBuilder private var startNotes: some View {
        if let blocker = session.startBlocker {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "hand.raised.fill").foregroundColor(palette.orange)
                Text(blocker).uiFont(size: 12).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if let run = session.savedRuns.first(where: { $0.isUnfinished }) {
                    Button("Show that run") { session.screen = .saved(run.id) }
                }
            }
        }
        if !session.evidenceNote.isEmpty {
            DisclosureGroup("Skipped on evidence (\(session.evidenceNote.count))") {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(session.evidenceNote, id: \.self) { Text($0).uiFont(size: 11).foregroundColor(palette.textDim) }
                }
            }.uiFont(size: 11)
        }
    }

    // MARK: Approval

    @ViewBuilder private func approvalBar(_ plan: CockpitPlan, state: (prepared: CockpitPlan?, blockers: [CockpitPlan.Blocker], reason: String?)) -> some View {
        let general = state.blockers.filter { $0.stepID == nil }
        let active = session.execution?.isActive == true
        let activeStatus = session.execution?.state?.status ?? ""
        let mayRevise = active && ["running", "paused"].contains(activeStatus) && session.runningPlan != state.prepared
        let canContinueInterrupted = active && activeStatus == "interrupted" && session.execution?.record?.plan.feature == nil
        let prereqBlocker = (active && !canContinueInterrupted) ? session.execution?.record?.revisionPrerequisiteBlocker(plan: state.prepared ?? plan, startingAt: startingStep) : nil
        let feasibility = session.feasibilityReport
        let effectiveStart = max(0, startingStep)
        let feasibilityBlocked = feasibility?.isBlocked(startingAt: effectiveStart, blockersConfirmed: blockersConfirmed) ?? false
        let canApprove = state.prepared.flatMap {
            CockpitApproval(plan: $0, productionConfirmed: productionConfirmed,
                            delegation: CockpitSubstitutionDelegation(allowed: delegatedSubstitutions),
                            review: CockpitLaunchReview(startingStep: effectiveStart, blockersConfirmed: blockersConfirmed,
                                                        feasibility: feasibility))
        } != nil
            && !feasibilityBlocked
            && !session.busy && !session.startingExecution && !session.revisingExecution && (!active || mayRevise || canContinueInterrupted)
            && plan.steps.indices.contains(startingStep) && !session.planNeedsRecheck && prereqBlocker == nil
            && (session.pendingPlan == nil || session.pendingPlan == state.prepared)
        if session.draft != nil && !mayRevise { draftApprovalBar(plan, state: state) } else {
        VStack(alignment: .leading, spacing: 10) {
            startNotes
            if let error = session.error {
                Text(error).uiFont(size: 12).foregroundColor(palette.red).textSelection(.enabled)
            }
            if !general.isEmpty {
                ForEach(general, id: \.message) { Label($0.message, systemImage: "exclamationmark.triangle.fill").uiFont(size: 12).foregroundColor(palette.orange) }
            }
            if let prereqBlocker {
                Label(prereqBlocker, systemImage: "exclamationmark.shield.fill").uiFont(size: 12).foregroundColor(palette.red)
            }
            if let waiting = waitingRevisionNote(prepared: state.prepared, active: active) {
                Label(waiting, systemImage: "arrow.triangle.2.circlepath").uiFont(size: 12).foregroundColor(palette.orange)
            }
            if let feasibility, feasibility.hasMandatoryBlockers {
                if startingStep == 0 {
                    Label("Resolve every mandatory blocker before starting unattended from step 1.", systemImage: "xmark.octagon.fill")
                        .uiFont(size: 12, weight: .semibold).foregroundColor(palette.red)
                } else if startingStep > 0 {
                    disclosedBlockersBox(feasibility.mandatoryBlockers, startingStep: startingStep)
                }
            }
            if session.planNeedsRecheck { Label("Re-check the steps against the new goal or controls first, or choose \"Keep my edits\" above.", systemImage: "arrow.triangle.2.circlepath").uiFont(size: 12).foregroundColor(palette.orange) }
            if canContinueInterrupted {
                Text("Approving stops the interrupted worker and continues this run from step \(effectiveStart + 1), keeping completed steps.")
                    .uiFont(size: 11).foregroundColor(palette.textDim)
            } else if active, !mayRevise, prereqBlocker == nil, general.isEmpty, !session.planNeedsRecheck, !session.busy {
                Text("Edit a step or revise the plan above to apply changes to the active run.").uiFont(size: 11).foregroundColor(palette.textDim)
            }
            Text(Self.limitsSummary(plan)).uiFont(size: 11).foregroundColor(palette.textDim)
            substitutionDelegationSection(disabled: false)
            HStack(spacing: 12) {
                if !plan.steps.isEmpty {
                    Picker("Start from", selection: $startingStep) {
                        if session.recoveryRun != nil { Text("Choose a step").tag(-1) }
                        // A group starts at its first member, never inside it (REQ-002).
                        ForEach(Array(plan.steps.enumerated()).filter { plan.group(containing: $0.offset).lowerBound == $0.offset }, id: \.element.id) { index, step in
                            Text("\(index + 1). \(step.title)").tag(index)
                        }
                    }.fixedSize().accessibilityLabel("Start from step")
                }
                Spacer()
                Button(mayRevise ? "Review and approve changes" : ((session.recoveryRun != nil || canContinueInterrupted) ? "Review and continue" : "Review and approve")) {
                    reviewedPlan = state.prepared
                    reviewedStep = startingStep
                    reviewedProduction = productionConfirmed
                    reviewedDelegatedSubstitutions = delegatedSubstitutions
                    reviewedBlockersConfirmed = blockersConfirmed
                    reviewingRevision = mayRevise
                    reviewingRecovery = session.recoveryRun != nil
                    reviewingInterruptedContinuation = canContinueInterrupted
                    approving = reviewedPlan != nil
                }.buttonStyle(.borderedProminent).controlSize(.large).disabled(!canApprove)
            }
        }.cockpitCard()
        }
    }

    /// Why approval waits while changes approved earlier have not reached the run yet (BUG-142): one revision at a time.
    private func waitingRevisionNote(prepared: CockpitPlan?, active: Bool) -> String? {
        guard active, let waiting = session.pendingPlan, waiting != prepared else { return nil }
        let accepted = (try? CockpitTemporalPlan(waiting).fingerprint) == session.execution?.state?.pendingFingerprint
        return accepted
            ? "Changes you approved earlier apply after the current step. Approve new changes once they are applied."
            : "Changes you approved earlier are waiting for the coordinator to confirm them. Approve new changes once they are applied."
    }

    private func disclosedBlockersBox(_ blockers: [CockpitFeasibilityIssue], startingStep: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Disclosed mandatory blockers from step \(startingStep + 1)", systemImage: "exclamationmark.triangle.fill")
                .uiFont(size: 12, weight: .semibold).foregroundColor(palette.orange)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(blockers) { issue in
                    HStack(alignment: .top, spacing: 6) {
                        Text("•").uiFont(size: 11).foregroundColor(palette.orange)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(issue.stepTitle ?? issue.outcome) — \(issue.missingPrerequisite)")
                                .uiFont(size: 11, weight: .semibold).fixedSize(horizontal: false, vertical: true)
                            Text(issue.reason)
                                .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            Toggle("Proceed unattended from step \(startingStep + 1) despite these disclosed blockers (approved completion criteria and permissions remain in effect)", isOn: $blockersConfirmed)
                .toggleStyle(.checkbox)
                .uiFont(size: 12, weight: .medium)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(palette.orange.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.orange.opacity(0.45), lineWidth: 1))
    }
}
