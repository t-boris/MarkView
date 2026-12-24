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
            pauseNotice(canAct: canAct)
            if let blocker = session.startBlocker { banner(icon: "hand.raised.fill", tint: palette.orange, title: blocker) {} }
        }
    }

    @ViewBuilder private func pauseNotice(canAct: Bool) -> some View {
        if let declined = declinedMandatoryStep, live, phase == .needsYou {
            declinedBanner(declined)
        } else if isWaitingForOwner {
            CockpitPauseHandoffCard(session: session, run: run, live: live, phase: phase, canAct: canAct,
                                    liveNeededInput: live ? session.execution?.state?.neededInput : nil)
        }
    }

    private var isWaitingForOwner: Bool {
        phase == .needsYou || phase == .interrupted || phase == .paused || (!live && !phase.isFinished && !phase.isGoing)
    }

    private func declinedBanner(_ declined: CockpitStep) -> some View {
        banner(icon: "xmark.octagon.fill", tint: palette.red, title: "Delivery is blocked by \(declined.title)",
               detail: "You declined it, and the project requires it for delivery.") {
            Button("Approve after all") { session.decide(stepID: declined.id, approved: true) }
            Button("Stop") { session.control("stop") }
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

/// Which delivery steps of a managed run completed, which were done outside Cockpit, and which are pending, declined or blocked
/// (REQ-004 partial delivery).
struct CockpitDeliveryCard: View {
    let run: CockpitRun
    @Environment(\.palette) private var palette

    var body: some View {
        let lines = CockpitManagedRun.deliveryStatus(run)
        VStack(alignment: .leading, spacing: 6) {
            CockpitSectionTitle(title: "Delivery", detail: CockpitManagedRun.deliveryComplete(run) ? "Every delivery step is done." : "What is done, and what is pending or blocked.")
            ForEach(lines) { line in lineRow(line) }
        }.cockpitCard()
    }

    private func lineRow(_ line: CockpitManagedRun.DeliveryLine) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: icon(line.state)).foregroundColor(tint(line.state)).frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(line.title).uiFont(size: 12)
                Text(text(line.state)).uiFont(size: 11).foregroundColor(palette.textDim).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if let envEvidence = line.environmentVerification { environmentNote(envEvidence) }
            }
        }
    }

    private func environmentNote(_ envEvidence: CockpitEnvironmentVerificationEvidence) -> some View {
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
            ForEach(findings) { finding in findingCard(finding) }
        }.cockpitCard()
    }

    private func findingCard(_ finding: CockpitReviewFinding) -> some View {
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
            if live, finding.state != .fixed || finding.verifiedRevision == nil { riskControls(finding) }
        }.cockpitCard(padding: 10)
    }

    @ViewBuilder private func riskControls(_ finding: CockpitReviewFinding) -> some View {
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

    private func state(_ finding: CockpitReviewFinding) -> String {
        switch finding.state {
        case .open: return "Open"
        case .fixed: return finding.verifiedRevision.map { "Fix verified at \(String($0.prefix(9)))" } ?? "Fixed, not yet verified"
        case .accepted: return "Risk accepted"
        }
    }
}
