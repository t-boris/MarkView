import SwiftUI

/// Screen one of the Cockpit: write the goal, choose who does what, see and edit the plan, approve it.
struct CockpitPlanScreen: View {
    /// The plan as it would be approved from the chosen step, what blocks that, and why it could not be prepared.
    typealias Readiness = (prepared: CockpitPlan?, blockers: [CockpitPlan.Blocker], reason: String?)

    @ObservedObject var session: CockpitSession
    @Environment(\.palette) var palette
    @FocusState var goalFocused: Bool
    @FocusState var refinementFocused: Bool
    @State var startingStep = 0
    @State var approving = false
    @State var reviewedPlan: CockpitPlan?
    @State var productionConfirmed = false
    @State var delegatedSubstitutions = false
    @State var blockersConfirmed = false
    @State var reviewedStep = 0
    @State var reviewedProduction = false
    @State var reviewedDelegatedSubstitutions = false
    @State var reviewedBlockersConfirmed = false
    @State var reviewingRevision = false
    @State var reviewingRecovery = false
    @State var reviewingInterruptedContinuation = false
    @State var expandedID: UUID?
    @State var showingGuardNote = false
    /// The Start confirmation of an approved feature draft, with the launch-profile warning (REQ-004).
    @State var confirmingStart = false
    /// The controls are what the plan was written for; once there is a plan they fold into one line so the plan comes first.
    @State var showControls = true
    @State var showModelChoices = false

    var body: some View {
        confirmingActions(observingInputs(observingPlanShape(content)))
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                runNotices
                goalCard
                rolesCard
                guardrailsCard
                CockpitModelChoicesCard(store: session.modelChoices, agents: session.agents, unfolded: $showModelChoices)
                if let error = session.error { Text(error).uiFont(size: 12).foregroundColor(palette.red).textSelection(.enabled) }
                if let plan = session.plan { planBody(plan) } else { emptyState }
            }
            .padding(20).frame(maxWidth: 900, alignment: .leading).frame(maxWidth: .infinity)
        }
    }

    /// The feature draft, the run this plan edits and the interrupted run it continues, when there is one.
    @ViewBuilder private var runNotices: some View {
        if let draft = session.draft { featureCard(draft) }
        if session.draft == nil, session.execution?.isActive == true, let liveRun = session.execution?.record { liveRunBanner(liveRun) }
        if session.recoveryRun != nil { recoveryBanner }
    }

    // MARK: Changes the screen follows

    private func observingPlanShape<Content: View>(_ view: Content) -> some View {
        view
            .onAppear(perform: screenAppeared)
            .onChange(of: session.preferredStartStep) { _ in applyPreferredStartStep() }
            .onChange(of: session.plan?.id) { planIdentityChanged($0) }
            .onChange(of: session.plan?.steps.count) { stepCountChanged($0) }
    }

    private func observingInputs<Content: View>(_ view: Content) -> some View {
        view
            .onChange(of: session.goal) { _ in session.goalOrControlsChanged() }
            .onChange(of: session.controls) { _ in controlsChanged() }
            .onChange(of: session.recoveryRun?.id) { id in if id != nil { startingStep = -1 } }
            .onChange(of: session.qaTargets) { _ in qaTargetsChanged() }
            .onChange(of: productionConfirmed) { _ in triggerFeasibilityRefresh() }
            .onChange(of: session.agents) { _ in triggerFeasibilityRefresh() }
            .onChange(of: startingStep) { _ in startingStepChanged() }
            .onChange(of: session.plan) { planChanged($0) }
    }

    private func screenAppeared() {
        if session.plan != nil { showControls = false }
        applyPreferredStartStep()
        triggerFeasibilityRefresh()
    }

    private func planIdentityChanged(_ id: UUID?) {
        if id != nil { showControls = false }
        delegatedSubstitutions = false
        blockersConfirmed = false
    }

    private func stepCountChanged(_ count: Int?) {
        guard let count, session.recoveryRun == nil else { return }
        if count == 0 { startingStep = 0 }
        else if startingStep >= count { startingStep = count - 1 }
    }

    private func controlsChanged() {
        session.goalOrControlsChanged()
        blockersConfirmed = false
        triggerFeasibilityRefresh()
    }

    private func qaTargetsChanged() {
        productionConfirmed = false
        triggerFeasibilityRefresh()
    }

    private func startingStepChanged() {
        productionConfirmed = false
        blockersConfirmed = false
        triggerFeasibilityRefresh()
    }

    private func planChanged(_ plan: CockpitPlan?) {
        productionConfirmed = false
        blockersConfirmed = false
        // A run starts at a group's first member, never inside it (REQ-002).
        if let plan, startingStep > 0 { startingStep = plan.group(containing: startingStep).lowerBound }
        triggerFeasibilityRefresh()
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

    func triggerFeasibilityRefresh() {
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
}
