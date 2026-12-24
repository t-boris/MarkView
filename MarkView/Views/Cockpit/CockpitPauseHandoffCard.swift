import SwiftUI

/// Structured, actionable pause handoff card shown whenever a run pauses and requires the owner (REQ-003).
struct CockpitPauseHandoffCard: View {
    @ObservedObject var session: CockpitSession
    let run: CockpitRun
    let live: Bool
    let phase: CockpitRunPhase
    let canAct: Bool
    let liveNeededInput: String?
    @Environment(\.palette) private var palette

    /// What the card knows about the pause it shows, read once per drawing.
    struct Facts {
        let handoff: CockpitPauseHandoff
        /// The run implements a feature under Cockpit's management.
        let isManaged: Bool
        let isPrereq: Bool
        let aliveDelegates: [CockpitProcessRecord]
        let showConversation: Bool
    }

    var body: some View {
        let facts = pauseFacts()
        let tint = causeTint(facts.handoff.cause)

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: causeIcon(facts.handoff.cause)).foregroundColor(tint)
                details(facts)
            }
            if facts.showConversation {
                CockpitSupervisorConversationView(session: session, run: run, canContinue: canContinue(aliveDelegates: facts.aliveDelegates))
                    .padding(.leading, 24)
            }
            actionRow(facts)
                .padding(.leading, 24)
        }
        .cockpitCard(outline: tint)
    }

    private func pauseFacts() -> Facts {
        let handoff = run.effectivePauseHandoff
        let step = handoff.stepID.flatMap { id in run.plan.steps.first { $0.id == id } }
        return Facts(handoff: handoff,
                     isManaged: run.plan.feature != nil,
                     isPrereq: step?.isPrerequisite == true,
                     aliveDelegates: run.managed?.delegates ?? [],
                     showConversation: CockpitConversation.isOffered(for: run) && (!live || canAct))
    }

    private func details(_ facts: Facts) -> some View {
        let handoff = facts.handoff
        return VStack(alignment: .leading, spacing: 6) {
            heading(facts)
            warningChips(handoff)
            Text(handoff.causeSummary)
                .uiFont(size: 12).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            undecidedNote
            preservedWork(handoff)
            if !facts.aliveDelegates.isEmpty { survivingProcesses(facts.aliveDelegates) }
            if !handoff.triedActions.isEmpty { triedActions(handoff.triedActions) }
            neededBox(resolvedNeededAction(handoff), externalAuth: handoff.externalAuthorizationRequired, isPrereq: facts.isPrereq)
        }
    }

    private func heading(_ facts: Facts) -> some View {
        let handoff = facts.handoff
        let stepHeading = handoff.stepNumber.map { "Step \($0) — \(handoff.stepTitle)" } ?? handoff.stepTitle
        return HStack(spacing: 6) {
            Text(stepHeading).uiFont(size: 12, weight: .semibold).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if facts.isPrereq {
                CockpitChip(text: "Prerequisite", icon: "checkmark.shield", tint: palette.orange)
            }
        }
    }

    @ViewBuilder private func warningChips(_ handoff: CockpitPauseHandoff) -> some View {
        if handoff.externalAuthorizationRequired {
            CockpitChip(text: "External authorization stays with the authorized person", icon: "lock.shield.fill", tint: palette.red)
        }
        if let pendingWrite = run.pendingWriteApproval, pendingWrite.approved == nil {
            CockpitChip(text: "New write action requires owner approval", icon: "pencil.and.outline", tint: palette.orange)
        }
    }

    @ViewBuilder private var undecidedNote: some View {
        if let undecided = run.conversation?.undecided, undecided.pause == CockpitAutopilot.pauseKey(run) {
            Label(undecided.byOwner == true ? undecided.reason : "The supervisor could not decide: \(undecided.reason)", systemImage: "scalemass")
                .uiFont(size: 11, weight: .semibold).foregroundColor(palette.red)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
    }

    private func preservedWork(_ handoff: CockpitPauseHandoff) -> some View {
        Label("Completed work preserved: \(handoff.preservedPassedSteps) passed \(handoff.preservedPassedSteps == 1 ? "step" : "steps")",
              systemImage: "checkmark.circle")
            .uiFont(size: 11)
            .foregroundColor(handoff.preservedPassedSteps > 0 ? palette.green : palette.textDim)
    }

    private func survivingProcesses(_ processes: [CockpitProcessRecord]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Surviving background processes:").uiFont(size: 11, weight: .semibold).foregroundColor(palette.red)
            ForEach(processes, id: \.pid) { proc in
                Text("• \(proc.command) (process \(proc.pid))").uiFont(size: 11).foregroundColor(palette.textDim)
            }
        }
    }

    private func triedActions(_ actions: [String]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("What Cockpit already tried").uiFont(size: 11, weight: .semibold).foregroundColor(palette.textDim)
            ForEach(Array(actions.enumerated()), id: \.offset) { _, action in triedAction(action) }
        }
    }

    private func triedAction(_ action: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("•").uiFont(size: 11).foregroundColor(palette.textDim)
            Text(action).uiFont(size: 11).foregroundColor(palette.textDim)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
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
    func canContinue(aliveDelegates: [CockpitProcessRecord]) -> Bool {
        !session.startingExecution && !session.revisingExecution && !(!live && session.execution?.isActive == true) && aliveDelegates.isEmpty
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

    private static let causeIcons: [CockpitPauseHandoff.Cause: String] = [
        .needsInput: "person.fill.questionmark",
        .needsApproval: "hand.raised.fill",
        .externalAuthorization: "lock.shield.fill",
        .controlBlocked: "exclamationmark.shield.fill",
        .planChangeNeeded: "exclamationmark.triangle.fill",
        .disclosedBlocker: "exclamationmark.triangle.fill",
        .reconciliationUnknown: "bolt.circle.fill",
        .appRestarted: "bolt.circle.fill",
        .limitReached: "hourglass",
        .delegatesRunning: "person.2.badge.gearshape.fill",
        .prerequisiteFailed: "exclamationmark.circle.fill",
        .pausedByUser: "pause.circle.fill"
    ]

    private func causeIcon(_ cause: CockpitPauseHandoff.Cause) -> String {
        Self.causeIcons[cause] ?? "exclamationmark.triangle.fill"
    }
}
