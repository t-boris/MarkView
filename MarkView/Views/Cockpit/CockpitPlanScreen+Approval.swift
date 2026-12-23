import SwiftUI

/// Approving the plan: the two approval bars, what they disclose and the confirmations before anything runs.
extension CockpitPlanScreen {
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
                ForEach(CockpitSubstitutionDelegation.limitsSummary, id: \.self) { limit in substitutionLimitRow(limit) }
            }
            .padding(.leading, 4)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(palette.bgActive.opacity(0.45)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border, lineWidth: 1))
    }

    /// Approve, then Start (REQ-001): the approval does not start anything, and Start asks whether the project has an unfinished run.
    @ViewBuilder private func draftApprovalBar(_ plan: CockpitPlan, state: Readiness) -> some View {
        let general = state.blockers.filter { $0.stepID == nil }
        let approved = session.draftApprovalHolds
        let feasibility = session.feasibilityReport
        let canApprove = canApproveDraft(prepared: state.prepared, feasibility: feasibility, approved: approved)
        VStack(alignment: .leading, spacing: 10) {
            generalBlockers(general)
            if feasibility?.hasMandatoryBlockers == true { unattendedBlockedLabel }
            if session.planNeedsRecheck { Label("Re-check the steps against the new goal or controls first.", systemImage: "arrow.triangle.2.circlepath").uiFont(size: 12).foregroundColor(palette.orange) }
            Text(Self.limitsSummary(plan)).uiFont(size: 11).foregroundColor(palette.textDim)
            substitutionDelegationSection(disabled: approved)
            startNotes
            draftActions(prepared: state.prepared, approved: approved, canApprove: canApprove)
        }.cockpitCard()
    }

    private func canApproveDraft(prepared: CockpitPlan?, feasibility: CockpitFeasibilityReport?, approved: Bool) -> Bool {
        let feasibilityBlocked = feasibility?.isBlocked(startingAt: 0, blockersConfirmed: false) ?? false
        let review = CockpitLaunchReview(feasibility: feasibility)
        return isValidApproval(prepared, review: review)
            && !feasibilityBlocked
            && !session.busy && !session.planNeedsRecheck && !approved
    }

    /// Whether the plan as prepared can carry an approval with this review.
    private func isValidApproval(_ prepared: CockpitPlan?, review: CockpitLaunchReview) -> Bool {
        prepared.flatMap {
            CockpitApproval(plan: $0, productionConfirmed: productionConfirmed,
                            delegation: CockpitSubstitutionDelegation(allowed: delegatedSubstitutions),
                            review: review)
        } != nil
    }

    private func generalBlockers(_ blockers: [CockpitPlan.Blocker]) -> some View {
        ForEach(blockers, id: \.message) { Label($0.message, systemImage: "exclamationmark.triangle.fill").uiFont(size: 12).foregroundColor(palette.orange) }
    }

    private var unattendedBlockedLabel: some View {
        Label("Resolve every mandatory blocker before starting unattended from step 1.", systemImage: "xmark.octagon.fill")
            .uiFont(size: 12, weight: .semibold).foregroundColor(palette.red)
    }

    private func draftActions(prepared: CockpitPlan?, approved: Bool, canApprove: Bool) -> some View {
        HStack(spacing: 12) {
            if approved { CockpitChip(text: "Approved", icon: "checkmark.seal.fill", tint: palette.green) }
            Text("Cockpit starts at the first step current evidence does not support.").uiFont(size: 11).foregroundColor(palette.textDim)
            Spacer()
            if approved {
                startDraftButton
            } else {
                Button("Review and approve") { reviewDraft(prepared) }
                    .buttonStyle(.borderedProminent).controlSize(.large).disabled(!canApprove)
            }
        }
    }

    private var startDraftButton: some View {
        Button(session.startingExecution ? "Starting…" : "Start") { confirmingStart = true }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .disabled(session.startingExecution || session.execution?.isActive == true)
    }

    private func reviewDraft(_ prepared: CockpitPlan?) {
        reviewedPlan = prepared
        reviewedStep = 0
        reviewedProduction = productionConfirmed
        reviewedDelegatedSubstitutions = delegatedSubstitutions
        reviewedBlockersConfirmed = false
        reviewingRevision = false
        reviewingRecovery = false
        approving = reviewedPlan != nil
    }

    /// Why the last Start did not start, and what evidence let the run skip.
    @ViewBuilder private var startNotes: some View {
        if let blocker = session.startBlocker { startBlockerNote(blocker) }
        if !session.evidenceNote.isEmpty { evidenceSkips }
    }

    private func startBlockerNote(_ blocker: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "hand.raised.fill").foregroundColor(palette.orange)
            Text(blocker).uiFont(size: 12).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let run = session.savedRuns.first(where: { $0.isUnfinished }) {
                Button("Show that run") { session.screen = .saved(run.id) }
            }
        }
    }

    private var evidenceSkips: some View {
        DisclosureGroup("Skipped on evidence (\(session.evidenceNote.count))") {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(session.evidenceNote, id: \.self) { Text($0).uiFont(size: 11).foregroundColor(palette.textDim) }
            }
        }.uiFont(size: 11)
    }

    // MARK: Approval

    @ViewBuilder func approvalBar(_ plan: CockpitPlan, state: Readiness) -> some View {
        let bar = runApprovalState(plan, state: state)
        if session.draft != nil && !bar.mayRevise { draftApprovalBar(plan, state: state) } else {
            runApprovalBar(plan, state: state, bar: bar)
        }
    }

    private func runApprovalState(_ plan: CockpitPlan, state: Readiness) -> CockpitRunApprovalState {
        let active = session.execution?.isActive == true
        let activeStatus = session.execution?.state?.status ?? ""
        let mayRevise = active && ["running", "paused"].contains(activeStatus) && session.runningPlan != state.prepared
        let canContinueInterrupted = active && activeStatus == "interrupted" && session.execution?.record?.plan.feature == nil
        let prereqBlocker = (active && !canContinueInterrupted) ? session.execution?.record?.revisionPrerequisiteBlocker(plan: state.prepared ?? plan, startingAt: startingStep) : nil
        var bar = CockpitRunApprovalState(general: state.blockers.filter { $0.stepID == nil }, active: active, mayRevise: mayRevise,
                                          canContinueInterrupted: canContinueInterrupted, prereqBlocker: prereqBlocker,
                                          feasibility: session.feasibilityReport, effectiveStart: max(0, startingStep))
        bar.canApprove = canApproveRun(plan, prepared: state.prepared, bar: bar)
        return bar
    }

    private func canApproveRun(_ plan: CockpitPlan, prepared: CockpitPlan?, bar: CockpitRunApprovalState) -> Bool {
        let feasibilityBlocked = bar.feasibility?.isBlocked(startingAt: bar.effectiveStart, blockersConfirmed: blockersConfirmed) ?? false
        let review = CockpitLaunchReview(startingStep: bar.effectiveStart, blockersConfirmed: blockersConfirmed, feasibility: bar.feasibility)
        return isValidApproval(prepared, review: review)
            && !feasibilityBlocked
            && isReadyForApproval(plan)
            && acceptsApproval(prepared, bar: bar)
    }

    /// Nothing is being written or started, and the plan on screen is checked and has the chosen step.
    private func isReadyForApproval(_ plan: CockpitPlan) -> Bool {
        !session.busy && !session.startingExecution && !session.revisingExecution
            && plan.steps.indices.contains(startingStep) && !session.planNeedsRecheck
    }

    /// The run going now, if any, can take this plan.
    private func acceptsApproval(_ prepared: CockpitPlan?, bar: CockpitRunApprovalState) -> Bool {
        (!bar.active || bar.mayRevise || bar.canContinueInterrupted) && bar.prereqBlocker == nil
            && (session.pendingPlan == nil || session.pendingPlan == prepared)
    }

    private func runApprovalBar(_ plan: CockpitPlan, state: Readiness, bar: CockpitRunApprovalState) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            startNotes
            if let error = session.error {
                Text(error).uiFont(size: 12).foregroundColor(palette.red).textSelection(.enabled)
            }
            if !bar.general.isEmpty { generalBlockers(bar.general) }
            revisionNotes(prepared: state.prepared, bar: bar)
            if let feasibility = bar.feasibility, feasibility.hasMandatoryBlockers { mandatoryBlockerNotice(feasibility) }
            if session.planNeedsRecheck { Label("Re-check the steps against the new goal or controls first, or choose \"Keep my edits\" above.", systemImage: "arrow.triangle.2.circlepath").uiFont(size: 12).foregroundColor(palette.orange) }
            activeRunNote(bar)
            Text(Self.limitsSummary(plan)).uiFont(size: 11).foregroundColor(palette.textDim)
            substitutionDelegationSection(disabled: false)
            runActions(plan, prepared: state.prepared, bar: bar)
        }.cockpitCard()
    }

    @ViewBuilder private func revisionNotes(prepared: CockpitPlan?, bar: CockpitRunApprovalState) -> some View {
        if let prereqBlocker = bar.prereqBlocker {
            Label(prereqBlocker, systemImage: "exclamationmark.shield.fill").uiFont(size: 12).foregroundColor(palette.red)
        }
        if let waiting = waitingRevisionNote(prepared: prepared, active: bar.active) {
            Label(waiting, systemImage: "arrow.triangle.2.circlepath").uiFont(size: 12).foregroundColor(palette.orange)
        }
    }

    @ViewBuilder private func mandatoryBlockerNotice(_ feasibility: CockpitFeasibilityReport) -> some View {
        if startingStep == 0 {
            unattendedBlockedLabel
        } else if startingStep > 0 {
            disclosedBlockersBox(feasibility.mandatoryBlockers, startingStep: startingStep)
        }
    }

    @ViewBuilder private func activeRunNote(_ bar: CockpitRunApprovalState) -> some View {
        if bar.canContinueInterrupted {
            Text("Approving stops the interrupted worker and continues this run from step \(bar.effectiveStart + 1), keeping completed steps.")
                .uiFont(size: 11).foregroundColor(palette.textDim)
        } else if invitesRevision(bar) {
            Text("Edit a step or revise the plan above to apply changes to the active run.").uiFont(size: 11).foregroundColor(palette.textDim)
        }
    }

    /// A run is going, nothing changed yet and nothing else explains why there is nothing to approve.
    private func invitesRevision(_ bar: CockpitRunApprovalState) -> Bool {
        bar.active && !bar.mayRevise && bar.prereqBlocker == nil && bar.general.isEmpty && !session.planNeedsRecheck && !session.busy
    }

    private func runActions(_ plan: CockpitPlan, prepared: CockpitPlan?, bar: CockpitRunApprovalState) -> some View {
        HStack(spacing: 12) {
            if !plan.steps.isEmpty { startStepPicker(plan) }
            Spacer()
            Button(reviewTitle(bar)) { reviewRun(prepared, bar: bar) }
                .buttonStyle(.borderedProminent).controlSize(.large).disabled(!bar.canApprove)
        }
    }

    private func startStepPicker(_ plan: CockpitPlan) -> some View {
        Picker("Start from", selection: $startingStep) {
            if session.recoveryRun != nil { Text("Choose a step").tag(-1) }
            // A group starts at its first member, never inside it (REQ-002).
            ForEach(Array(plan.steps.enumerated()).filter { plan.group(containing: $0.offset).lowerBound == $0.offset }, id: \.element.id) { index, step in
                Text("\(index + 1). \(step.title)").tag(index)
            }
        }.fixedSize().accessibilityLabel("Start from step")
    }

    private func reviewTitle(_ bar: CockpitRunApprovalState) -> String {
        if bar.mayRevise { return "Review and approve changes" }
        return (session.recoveryRun != nil || bar.canContinueInterrupted) ? "Review and continue" : "Review and approve"
    }

    private func reviewRun(_ prepared: CockpitPlan?, bar: CockpitRunApprovalState) {
        reviewedPlan = prepared
        reviewedStep = startingStep
        reviewedProduction = productionConfirmed
        reviewedDelegatedSubstitutions = delegatedSubstitutions
        reviewedBlockersConfirmed = blockersConfirmed
        reviewingRevision = bar.mayRevise
        reviewingRecovery = session.recoveryRun != nil
        reviewingInterruptedContinuation = bar.canContinueInterrupted
        approving = reviewedPlan != nil
    }

    /// Why approval waits while changes approved earlier have not reached the run yet (BUG-142): one revision at a time.
    private func waitingRevisionNote(prepared: CockpitPlan?, active: Bool) -> String? {
        guard active, let waiting = session.pendingPlan, waiting != prepared else { return nil }
        let accepted = (try? CockpitTemporalPlan(waiting).fingerprint) == session.execution?.state?.pendingFingerprint
        return accepted
            ? "Changes you approved earlier apply after the current step. Approve new changes once they are applied."
            : "Changes you approved earlier are waiting for the coordinator to confirm them. Approve new changes once they are applied."
    }

    private func substitutionLimitRow(_ limit: String) -> some View {
        HStack(alignment: .top, spacing: 5) {
            Text("•").uiFont(size: 10).foregroundColor(palette.textDim)
            Text(limit).uiFont(size: 10).foregroundColor(palette.textDim)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Confirmations

    func confirmingActions<Content: View>(_ view: Content) -> some View {
        view
            .alert(approvalTitle, isPresented: $approving) {
                Button(approvalActionTitle) { approveReviewedPlan() }
                Button("Cancel", role: .cancel) { reviewedPlan = nil }
            } message: {
                Text(approvalMessage)
            }
            .alert("Start this run?", isPresented: $confirmingStart) {
                Button("Start") { session.startDraft() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(session.plan.map { CockpitSession.permissionWarning(plan: $0) + " Cockpit starts at the first step current evidence does not support." } ?? "")
            }
    }

    private var approvalTitle: String {
        if reviewingRevision { return "Approve these changes?" }
        return reviewingInterruptedContinuation ? "Approve and continue?" : "Approve this plan?"
    }

    private var approvalActionTitle: String {
        if reviewingRevision { return "Approve changes" }
        if reviewingInterruptedContinuation { return "Approve and continue" }
        return session.draft != nil ? "Approve" : "Approve and start"
    }

    private var approvalMessage: String {
        if session.draft != nil { return "Approving does not start the run. You start it separately, when the project has no other unfinished run." }
        return (reviewingRecovery || reviewingInterruptedContinuation) ? "Your chosen step and all following steps may run with your full permissions. Repeating a step may repeat partial actions, and detached background processes may still be running." : "The selected step and all following steps may run with your full permissions. Controls are advisory. Detached background processes may continue after a pause or after MarkView closes."
    }

    /// Acts on the confirmation only while the plan on screen is still the one that was reviewed.
    private func approveReviewedPlan() {
        if let reviewedPlan, (try? session.preparedPlan(startingAt: reviewedStep)) == reviewedPlan {
            applyApproval(of: reviewedPlan)
        }
        reviewedPlan = nil
    }

    private func applyApproval(of plan: CockpitPlan) {
        if reviewingRevision {
            session.applyRevision(at: reviewedStep, reviewed: plan, productionConfirmed: reviewedProduction,
                                  delegatedSubstitutions: reviewedDelegatedSubstitutions, blockersConfirmed: reviewedBlockersConfirmed)
        } else if reviewingInterruptedContinuation {
            session.continueInterruptedFromPlan(at: reviewedStep, reviewed: plan, productionConfirmed: reviewedProduction,
                                                delegatedSubstitutions: reviewedDelegatedSubstitutions, blockersConfirmed: reviewedBlockersConfirmed)
        } else if session.draft != nil {
            session.approveDraft(reviewed: plan, productionConfirmed: reviewedProduction,
                                 delegatedSubstitutions: reviewedDelegatedSubstitutions, blockersConfirmed: reviewedBlockersConfirmed)
        } else {
            session.start(at: reviewedStep, reviewed: plan, productionConfirmed: reviewedProduction,
                          delegatedSubstitutions: reviewedDelegatedSubstitutions, blockersConfirmed: reviewedBlockersConfirmed)
        }
    }
}

/// What the approval bar of a plan or of a going run is drawn from.
struct CockpitRunApprovalState {
    let general: [CockpitPlan.Blocker]
    let active: Bool
    let mayRevise: Bool
    let canContinueInterrupted: Bool
    let prereqBlocker: String?
    let feasibility: CockpitFeasibilityReport?
    let effectiveStart: Int
    var canApprove = false
}
