import SwiftUI

/// What a managed implementation run needs from the person on its run screen (agent-aware-implementation-runs): the Ask me action it
/// waits on, the delivery actions a review finding or a decline blocks, the processes of an interrupted step that still run, and how
/// to continue from the first step current evidence does not support.
struct CockpitManagedAttention: View {
    @ObservedObject var session: CockpitSession
    let run: CockpitRun
    /// The run is the one this window is running now, with its workflow alive.
    let live: Bool
    let phase: CockpitRunPhase
    @Environment(\.palette) private var palette

    /// The step the run paused on; in a group, the first member that failed.
    private var failedStep: CockpitStep? {
        guard let index = run.currentMembers.first(where: { run.steps[$0].status == .failed }),
              run.plan.steps.indices.contains(index) else { return nil }
        return run.plan.steps[index]
    }

    var body: some View {
        let canAct = live && session.execution?.state?.status == "paused"
        VStack(spacing: 8) {
            if let delegates = run.managed?.delegates, !delegates.isEmpty, phase == .running { delegatesBanner(delegates) }
            if let declined = declinedMandatoryStep, live, phase == .needsYou {
                banner(icon: "xmark.octagon.fill", tint: palette.red, title: "Delivery is blocked by \(declined.title)",
                       detail: "You declined it, and the project requires it for delivery.") {
                    Button("Approve after all") { session.decide(stepID: declined.id, approved: true) }
                    Button("Stop") { session.control("stop") }
                }
            } else if phase == .needsYou || phase == .interrupted || phase == .paused || (!live && !phase.isFinished && !phase.isGoing) {
                CockpitPauseHandoffCard(session: session, run: run, live: live, phase: phase, canAct: canAct,
                                        liveNeededInput: live ? session.execution?.state?.neededInput : nil)
            }
            if let blocker = session.startBlocker { banner(icon: "hand.raised.fill", tint: palette.orange, title: blocker) {} }
        }
    }

    private var declinedMandatoryStep: CockpitStep? {
        guard let step = failedStep,
              run.managed?.decision(for: step.id)?.approved == false,
              let doneItem = step.doneItem,
              run.plan.feature?.mandatory.contains(doneItem) == true else { return nil }
        return step
    }

    private func delegatesBanner(_ delegates: [CockpitProcessRecord]) -> some View {
        banner(icon: "person.2.badge.gearshape.fill", tint: palette.red, title: "Processes of the step may still write to the checkout",
               detail: "A retry waits until these have stopped:\n" + delegates.map { "• \($0.command) (process \($0.pid))" }.joined(separator: "\n")) {
            Button("Stop these processes") { session.stopDelegates(run) }
        }
    }

    private func banner<Actions: View>(icon: String, tint: Color, title: String, detail: String = "", @ViewBuilder _ actions: () -> Actions) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundColor(tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).uiFont(size: 12, weight: .semibold).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                if !detail.isEmpty { Text(detail).uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
            }
            Spacer(minLength: 8)
            HStack(spacing: 8) { actions() }.buttonStyle(.bordered).controlSize(.small)
        }.cockpitCard(outline: tint)
    }
}

/// Structured, actionable pause handoff card shown whenever a run pauses and requires the owner (REQ-003).
struct CockpitPauseHandoffCard: View {
    @ObservedObject var session: CockpitSession
    let run: CockpitRun
    let live: Bool
    let phase: CockpitRunPhase
    let canAct: Bool
    let liveNeededInput: String?
    @Environment(\.palette) private var palette

    var body: some View {
        let handoff = run.effectivePauseHandoff
        let isManaged = run.plan.feature != nil
        let aliveDelegates = run.managed?.delegates ?? []
        let step = handoff.stepID.flatMap { id in run.plan.steps.first { $0.id == id } }
        let isPrereq = step?.isPrerequisite == true
        let tint = causeTint(handoff.cause)
        let neededText = resolvedNeededAction(handoff)
        let stepHeading = handoff.stepNumber.map { "Step \($0) — \(handoff.stepTitle)" } ?? handoff.stepTitle
        let showConversation = CockpitConversation.isOffered(for: run) && (!live || canAct)

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: causeIcon(handoff.cause)).foregroundColor(tint)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(stepHeading).uiFont(size: 12, weight: .semibold).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        if isPrereq {
                            CockpitChip(text: "Prerequisite", icon: "checkmark.shield", tint: palette.orange)
                        }
                    }
                    if handoff.externalAuthorizationRequired {
                        CockpitChip(text: "External authorization stays with the authorized person", icon: "lock.shield.fill", tint: palette.red)
                    }
                    if let pendingWrite = run.pendingWriteApproval, pendingWrite.approved == nil {
                        CockpitChip(text: "New write action requires owner approval", icon: "pencil.and.outline", tint: palette.orange)
                    }
                    Text(handoff.causeSummary)
                        .uiFont(size: 12).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    if let undecided = run.conversation?.undecided, undecided.pause == CockpitAutopilot.pauseKey(run) {
                        Label(undecided.byOwner == true ? undecided.reason : "The supervisor could not decide: \(undecided.reason)", systemImage: "scalemass")
                            .uiFont(size: 11, weight: .semibold).foregroundColor(palette.red)
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                    Label("Completed work preserved: \(handoff.preservedPassedSteps) passed \(handoff.preservedPassedSteps == 1 ? "step" : "steps")",
                          systemImage: "checkmark.circle")
                        .uiFont(size: 11)
                        .foregroundColor(handoff.preservedPassedSteps > 0 ? palette.green : palette.textDim)
                    if !aliveDelegates.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Surviving background processes:").uiFont(size: 11, weight: .semibold).foregroundColor(palette.red)
                            ForEach(aliveDelegates, id: \.pid) { proc in
                                Text("• \(proc.command) (process \(proc.pid))").uiFont(size: 11).foregroundColor(palette.textDim)
                            }
                        }
                    }
                    if !handoff.triedActions.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("What Cockpit already tried").uiFont(size: 11, weight: .semibold).foregroundColor(palette.textDim)
                            ForEach(Array(handoff.triedActions.enumerated()), id: \.offset) { _, action in
                                HStack(alignment: .top, spacing: 6) {
                                    Text("•").uiFont(size: 11).foregroundColor(palette.textDim)
                                    Text(action).uiFont(size: 11).foregroundColor(palette.textDim)
                                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                                }
                            }
                        }
                    }
                    neededBox(neededText, externalAuth: handoff.externalAuthorizationRequired, isPrereq: isPrereq)
                }
            }
            if showConversation {
                CockpitSupervisorConversationView(session: session, run: run, canContinue: canContinue(aliveDelegates: aliveDelegates))
                    .padding(.leading, 24)
            }
            actionRow(handoff: handoff, isManaged: isManaged, isPrereq: isPrereq, aliveDelegates: aliveDelegates, showConversation: showConversation)
                .padding(.leading, 24)
        }
        .cockpitCard(outline: tint)
    }

    private func resolvedNeededAction(_ handoff: CockpitPauseHandoff) -> String {
        if let liveNeeded = liveNeededInput?.trimmingCharacters(in: .whitespacesAndNewlines), !liveNeeded.isEmpty,
           run.failedStepNeededInput == nil,
           (handoff.cause == .needsInput || handoff.cause == .prerequisiteFailed) {
            return liveNeeded
        }
        return handoff.neededAction
    }

    private func neededBox(_ text: String, externalAuth: Bool, isPrereq: Bool) -> some View {
        let boxTint = externalAuth ? palette.red : palette.orange
        return VStack(alignment: .leading, spacing: 3) {
            Label("Needed to continue", systemImage: externalAuth ? "lock.shield" : "person.fill.questionmark")
                .uiFont(size: 11, weight: .semibold).foregroundColor(boxTint)
            Text(text).uiFont(size: 12).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if isPrereq {
                Text("Dependent steps remain paused until this prerequisite passes.")
                    .uiFont(size: 10).foregroundColor(palette.textDim)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(boxTint.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(boxTint.opacity(0.35), lineWidth: 1))
    }

    /// The run may go on from the card now: nothing else starts or revises, no other run goes in this window, and no process of the
    /// step still runs.
    private func canContinue(aliveDelegates: [CockpitProcessRecord]) -> Bool {
        !session.startingExecution && !session.revisingExecution && !(!live && session.execution?.isActive == true) && aliveDelegates.isEmpty
    }

    private func actionRow(handoff: CockpitPauseHandoff, isManaged: Bool, isPrereq: Bool,
                           aliveDelegates: [CockpitProcessRecord], showConversation: Bool) -> some View {
        let actions = handoff.recommendedActions
        let answering = session.answeringRuns.contains(run.id)
        let isOrdinaryInterrupted = !isManaged && phase == .interrupted && (run.status == .paused || run.status == .stopped)
        let interruptedIndex = run.currentMembers.first(where: { run.steps[$0].status == .interrupted }) ?? run.currentIndex
        let nextAfterInterrupted: Int? = interruptedIndex.flatMap { idx in
            let upper = run.plan.group(containing: idx).upperBound
            return run.plan.steps.indices.contains(upper) ? upper : nil
        }
        let blockedByOtherLiveRun = !live && session.execution?.isActive == true
        let isCurrentFailed = run.currentMembers.contains { run.steps[$0].status == .failed }
        // A run paused on a failed step that no window runs any more (after a restart) retries in a new workflow from that step.
        let canRetry = (canAct || (!live && !isManaged && run.status == .paused)) && (isPrereq || isCurrentFailed)
        let decisions = run.conversation.map { $0.decided != $0.delivered ? $0.decided.count : 0 } ?? 0
        let retryLabel = (isPrereq ? "Retry prerequisite" : "Retry step")
            + (decisions > 0 ? " with \(decisions) \(decisions == 1 ? "decision" : "decisions")" : "")
        return HStack(spacing: 8) {
            if actions.contains(.stopDelegates), !aliveDelegates.isEmpty {
                Button("Stop these processes") { session.stopDelegates(run) }
                    .buttonStyle(.borderedProminent).controlSize(.small)
            }
            if actions.contains(.approveStep), live, let stepID = handoff.stepID {
                Button("Approve") { session.decide(stepID: stepID, approved: true) }
                    .buttonStyle(.borderedProminent).controlSize(.small)
                Button("Decline") { session.decide(stepID: stepID, approved: false) }
                    .buttonStyle(.bordered).controlSize(.small)
            }
            if actions.contains(.approveWriteAction), let pendingWrite = run.pendingWriteApproval, pendingWrite.approved == nil {
                Button("Approve write & resume") { session.approvePendingWriteAndResume(run) }
                    .buttonStyle(.borderedProminent).controlSize(.small)
                    .disabled(session.revisingExecution || session.startingExecution || blockedByOtherLiveRun || !aliveDelegates.isEmpty)
                Button("Decline") { session.declinePendingWrite(run) }
                    .buttonStyle(.bordered).controlSize(.small)
                    .disabled(session.revisingExecution || session.startingExecution)
            }
            if run.liveControls.supervisor, CockpitConversation.isOffered(for: run), canAct || !live {
                let again = run.conversation?.undecided.map { $0.pause == CockpitAutopilot.pauseKey(run) && $0.byOwner != true } ?? false
                Button(again ? "Ask the supervisor again" : "Let the supervisor decide") { session.decideForOwner(run, byOwner: true) }
                    .buttonStyle(.borderedProminent).controlSize(.small)
                    .disabled(!canContinue(aliveDelegates: aliveDelegates) || answering)
                    .help("The supervisor decides this stop in your place, inside the controls you approved, and the run goes on.")
            }
            if isOrdinaryInterrupted {
                if let interruptedIndex {
                    Button("Retry step \(interruptedIndex + 1)") {
                        session.retryInterruptedStep(run, skipToNext: false)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.small)
                    .disabled(session.startingExecution || blockedByOtherLiveRun)
                }
                if let nextIndex = nextAfterInterrupted {
                    Button("Skip to step \(nextIndex + 1)") {
                        session.retryInterruptedStep(run, skipToNext: true)
                    }
                    .buttonStyle(.bordered).controlSize(.small)
                    .disabled(session.startingExecution || blockedByOtherLiveRun)
                }
                Button("Edit plan & continue") {
                    if live { session.stopAndPrepareRecovery(run) }
                    else { session.prepareRecovery(run) }
                }
                .buttonStyle(.bordered).controlSize(.small)
                .disabled(session.loadingRecovery || blockedByOtherLiveRun)
                if run.pendingRevision != nil {
                    Button("Review pending plan") {
                        if live { session.stopAndPrepareRecovery(run, usePending: true) }
                        else { session.prepareRecovery(run, usePending: true) }
                    }
                    .buttonStyle(.bordered).controlSize(.small)
                    .disabled(session.loadingRecovery || blockedByOtherLiveRun)
                }
            } else {
                if actions.contains(.retryStep), canRetry {
                    let retry = Button(retryLabel) { session.retryWithDecisions(run) }
                    let disabled = !canContinue(aliveDelegates: aliveDelegates) || answering
                    if showConversation { retry.buttonStyle(.borderedProminent).controlSize(.small).disabled(disabled) }
                    else { retry.buttonStyle(.bordered).controlSize(.small).disabled(disabled) }
                }
                if actions.contains(.resumeRun), canAct {
                    Button("Resume") { session.control("resume") }
                        .buttonStyle(.borderedProminent).controlSize(.small)
                }
                if isManaged, actions.contains(.continueFromEvidence) {
                    Button(session.continuingManaged ? "Checking evidence…" : "Continue from evidence") { session.continueManagedWithDecisions(run) }
                        .buttonStyle(.borderedProminent).controlSize(.small)
                        .disabled(!aliveDelegates.isEmpty || session.continuingManaged || blockedByOtherLiveRun || answering)
                }
                if actions.contains(.openPlanForReview) {
                    Button("Open remaining plan") { session.openPlanForRun(run) }
                        .buttonStyle(.bordered).controlSize(.small).disabled(answering)
                }
            }
            if run.isUnfinished, (actions.contains(.endRun) || phase.needsAttention), (!live || phase == .interrupted) {
                Button("End run") {
                    if live { session.stopAndEndRun(run) } else { session.endRun(run) }
                }
                .buttonStyle(.bordered).controlSize(.small)
                .disabled(session.startingExecution)
            }
            Spacer(minLength: 0)
        }
    }

    private func causeTint(_ cause: CockpitPauseHandoff.Cause) -> Color {
        switch cause {
        case .externalAuthorization, .controlBlocked, .delegatesRunning, .prerequisiteFailed:
            return palette.red
        case .needsInput, .needsApproval, .planChangeNeeded, .disclosedBlocker,
             .reconciliationUnknown, .appRestarted, .limitReached, .pausedByUser:
            return palette.orange
        }
    }

    private func causeIcon(_ cause: CockpitPauseHandoff.Cause) -> String {
        switch cause {
        case .needsInput: return "person.fill.questionmark"
        case .needsApproval: return "hand.raised.fill"
        case .externalAuthorization: return "lock.shield.fill"
        case .controlBlocked: return "exclamationmark.shield.fill"
        case .planChangeNeeded, .disclosedBlocker: return "exclamationmark.triangle.fill"
        case .reconciliationUnknown, .appRestarted: return "bolt.circle.fill"
        case .limitReached: return "hourglass"
        case .delegatesRunning: return "person.2.badge.gearshape.fill"
        case .prerequisiteFailed: return "exclamationmark.circle.fill"
        case .pausedByUser: return "pause.circle.fill"
        }
    }
}

/// Which delivery steps of a managed run completed, which were done outside Cockpit, and which are pending, declined or blocked
/// (REQ-004 partial delivery).
struct CockpitDeliveryCard: View {
    let run: CockpitRun
    @Environment(\.palette) private var palette

    var body: some View {
        let lines = CockpitManagedRun.deliveryStatus(run)
        VStack(alignment: .leading, spacing: 6) {
            CockpitSectionTitle(title: "Delivery", detail: CockpitManagedRun.deliveryComplete(run) ? "Every delivery step is done." : "What is done, and what is pending or blocked.")
            ForEach(lines) { line in
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: icon(line.state)).foregroundColor(tint(line.state)).frame(width: 16)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(line.title).uiFont(size: 12)
                        Text(text(line.state)).uiFont(size: 11).foregroundColor(palette.textDim).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        if let envEvidence = line.environmentVerification {
                            HStack(alignment: .top, spacing: 5) {
                                Image(systemName: "checkmark.shield.fill")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundColor(palette.green)
                                    .padding(.top, 2)
                                Text("Environment verified: \(envEvidence.displayEnvironment) serving \(DeploymentRevision.short(envEvidence.observedRevision)) · Smoke check: \(envEvidence.smokeCheckResult.rawValue) · \(envEvidence.observedAt.formatted(date: .abbreviated, time: .standard))")
                                    .uiFont(size: 11)
                                    .foregroundColor(palette.green)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 5).fill(palette.green.opacity(0.12)))
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(palette.green.opacity(0.3), lineWidth: 1))
                            .padding(.top, 2)
                        }
                    }
                }
            }
        }.cockpitCard()
    }

    private func icon(_ state: CockpitManagedRun.DeliveryLine.State) -> String {
        switch state {
        case .done: return "checkmark.circle.fill"
        case .external: return "checkmark.circle.badge.questionmark"
        case .declined(let blocking): return blocking ? "xmark.octagon.fill" : "minus.circle"
        case .blocked: return "exclamationmark.triangle.fill"
        case .running: return "play.circle.fill"
        case .pending: return "circle"
        }
    }

    private func tint(_ state: CockpitManagedRun.DeliveryLine.State) -> Color {
        switch state {
        case .done: return palette.green
        case .external: return palette.blue
        case .declined(let blocking): return blocking ? palette.red : palette.textDim
        case .blocked: return palette.orange
        case .running: return palette.accent
        case .pending: return palette.textDim
        }
    }

    private func text(_ state: CockpitManagedRun.DeliveryLine.State) -> String {
        switch state {
        case .done(let detail): return detail.isEmpty ? "Done." : detail
        case .external(let evidence): return "Done outside Cockpit, without its approval. " + evidence
        case .declined(let blocking): return blocking ? "Declined by you; the project requires it, so delivery is blocked." : "Declined by you."
        case .blocked(let reason): return reason
        case .running: return "Running now."
        case .pending: return "Pending."
        }
    }
}

/// The independent review's confirmed findings, what each violates, the revision it was found in, and its fix or accepted risk
/// (REQ-004, DEC-029, DEC-032). Risk can be accepted only for a finding against an acceptance criterion, with a rationale, for the
/// revision in the checkout.
struct CockpitReviewFindingsCard: View {
    @ObservedObject var session: CockpitSession
    let run: CockpitRun
    let live: Bool
    @State private var rationale: [String: String] = [:]
    @Environment(\.palette) private var palette

    var body: some View {
        let findings = run.managed?.findings ?? []
        VStack(alignment: .leading, spacing: 8) {
            CockpitSectionTitle(title: "Review findings", detail: findings.isEmpty ? "The independent review has reported no finding yet." : "Merge and release wait for each finding until its fix is verified or its risk is accepted for the revision delivered.")
            ForEach(findings) { finding in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text("\(finding.id) · \(finding.title)").uiFont(size: 12, weight: .semibold)
                        Spacer()
                        CockpitChip(text: state(finding), tint: finding.state == .open ? palette.red : (finding.state == .fixed ? palette.green : palette.orange))
                    }
                    Text("Violates \(finding.basis == .criterion ? "acceptance criterion" : "project rule"): \(finding.reference)").uiFont(size: 11)
                    Text("Found in \(String(finding.revision.prefix(9))). \(finding.detail)").uiFont(size: 11).foregroundColor(palette.textDim).textSelection(.enabled)
                    if let evidence = finding.fixEvidence { Text("Fix evidence: \(evidence)").uiFont(size: 11).foregroundColor(palette.textDim).textSelection(.enabled) }
                    if let acceptance = finding.acceptance {
                        Text("You accepted the risk for \(String(acceptance.revision.prefix(9))): \(acceptance.rationale)").uiFont(size: 11).foregroundColor(palette.orange)
                    }
                    if live, finding.state != .fixed || finding.verifiedRevision == nil {
                        if finding.mayAcceptRisk {
                            HStack(spacing: 6) {
                                TextField("Why you accept this risk", text: Binding(get: { rationale[finding.id] ?? "" }, set: { rationale[finding.id] = $0 }))
                                    .textFieldStyle(.roundedBorder).uiFont(size: 11)
                                Button("Accept risk for this revision") { session.acceptRisk(findingID: finding.id, rationale: rationale[finding.id] ?? "") }
                                    .controlSize(.small).disabled((rationale[finding.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                        } else {
                            Text("A mandatory project rule: only a verified fix lifts it.").uiFont(size: 10).foregroundColor(palette.textDim)
                        }
                    }
                }.cockpitCard(padding: 10)
            }
        }.cockpitCard()
    }

    private func state(_ finding: CockpitReviewFinding) -> String {
        switch finding.state {
        case .open: return "Open"
        case .fixed: return finding.verifiedRevision.map { "Fix verified at \(String($0.prefix(9)))" } ?? "Fixed, not yet verified"
        case .accepted: return "Risk accepted"
        }
    }
}
