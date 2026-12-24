import SwiftUI

/// What on the run screen needs the person: the banners of the run's state and outcome, and the audit of delegated substitutions.
extension CockpitRunScreen {
    // MARK: Attention

    @ViewBuilder func attention(_ run: CockpitRun, now: Date) -> some View {
        let phase = phase(run)
        VStack(spacing: 8) {
            runtimeBanners
            if activeNow { CockpitStepQuestionCard(run: run) }
            stopAttention(run, phase: phase)
            continuationBanner(run)
            silenceBanner(run, now: now, phase: phase)
            if phase.isFinished { outcomeBanner(run) }
            CockpitSupervisorDecidedCard(session: session, run: run, live: activeNow, phase: phase)
            if let waiting = run.conversation?.waiting, !waiting.isEmpty {
                CockpitWaitingForOwnerCard(session: session, run: run, waiting: waiting, phase: phase)
            }
            pendingPlanBanner
        }
    }

    /// What the runtime itself reports: its error and the limit it reached.
    @ViewBuilder private var runtimeBanners: some View {
        if let error = session.error ?? execution?.error { banner(icon: "xmark.octagon.fill", tint: palette.red, title: error) {} }
        if isLive, let notice = execution?.limitNotice { banner(icon: "hourglass", tint: palette.orange, title: notice) {} }
    }

    /// The card of the stop the run stands at: the supervisor deciding it, or what the person has to do.
    @ViewBuilder private func stopAttention(_ run: CockpitRun, phase: CockpitRunPhase) -> some View {
        if phase == .deciding {
            CockpitSupervisorDecidingCard(session: session, run: run)
        } else if run.plan.feature != nil {
            CockpitManagedAttention(session: session, run: run, live: activeNow, phase: phase)
        } else {
            if let blocker = session.startBlocker, !activeNow { banner(icon: "hand.raised.fill", tint: palette.orange, title: blocker) {} }
            if phase == .needsYou || phase == .interrupted || phase == .paused {
                CockpitPauseHandoffCard(session: session, run: run, live: activeNow, phase: phase,
                                        canAct: activeNow && execution?.state?.status == "paused",
                                        liveNeededInput: isLive ? execution?.state?.neededInput : nil)
            }
        }
    }

    @ViewBuilder private func continuationBanner(_ run: CockpitRun) -> some View {
        if let explanation = run.continuationExplanation?.trimmingCharacters(in: .whitespacesAndNewlines), !explanation.isEmpty {
            banner(icon: "arrow.uturn.forward.circle", tint: palette.blue, title: "Continuation point", detail: explanation) {}
        }
    }

    @ViewBuilder private func silenceBanner(_ run: CockpitRun, now: Date, phase: CockpitRunPhase) -> some View {
        if activeNow, phase == .running, let quiet = run.quietSeconds(now: now, activity: execution?.lastSignal, stepActivity: execution?.stepActivity ?? [:]),
           run.isSilent(now: now, activity: execution?.lastSignal, stepActivity: execution?.stepActivity ?? [:]) {
            banner(icon: "moon.zzz.fill", tint: palette.orange, title: "No report for \(CockpitFormat.duration(quiet))",
                   detail: "The agent may be waiting for an answer or a permission in its terminal, which MarkView cannot see.") {
                Button("Show agent terminal") { session.showAgentTerminal() }
                Button("Stop") { session.control("stop") }
            }
        }
    }

    @ViewBuilder private var pendingPlanBanner: some View {
        if let pending = session.pendingPlan, isLive, execution?.isActive == true {
            let fingerprint = try? CockpitTemporalPlan(pending).fingerprint
            banner(icon: "arrow.triangle.2.circlepath", tint: palette.orange,
                   title: fingerprint == execution?.state?.pendingFingerprint ? "Approved changes will apply after the current step." : "Waiting for the coordinator to confirm the approved changes.") {}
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

    @ViewBuilder private func outcomeBanner(_ run: CockpitRun) -> some View {
        let verdict = run.completionVerdict
        switch verdict.status {
        case .succeeded:
            let detail = successOutcomeNotes(verdict)
            banner(icon: "checkmark.seal.fill", tint: palette.green, title: verdict.summary, detail: detail) {}
        case .failed, .incomplete:
            unmetOutcomeBanner(verdict)
        }
    }

    private func unmetOutcomeBanner(_ verdict: CockpitCompletionVerdict) -> some View {
        let tint = verdict.status == .failed ? palette.red : palette.orange
        let icon = verdict.status == .failed ? "xmark.octagon.fill" : "exclamationmark.triangle.fill"
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundColor(tint)
            VStack(alignment: .leading, spacing: 4) {
                Text(verdict.summary).uiFont(size: 12, weight: .semibold).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                if !verdict.remainingItems.isEmpty {
                    remainingList(verdict.remainingItems, tint: tint)
                }
            }
            Spacer(minLength: 0)
        }.cockpitCard(outline: tint)
    }

    private func remainingList(_ items: [String], tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .top, spacing: 6) {
                    Text("•").uiFont(size: 11).foregroundColor(tint)
                    Text(item).uiFont(size: 11).foregroundColor(palette.textDim)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
        }
    }

    private func successOutcomeNotes(_ verdict: CockpitCompletionVerdict) -> String {
        var notes: [String] = []
        if !verdict.resolvedFailures.isEmpty {
            let items = verdict.resolvedFailures.map { failure -> String in
                let prefix = failure.stepNumber.map { "Step \($0) (\(failure.stepTitle))" } ?? failure.stepTitle
                let ev = failure.resolutionEvidence.map { " — \($0)" } ?? ""
                return "\(prefix)\(ev)"
            }
            notes.append("Recovered & verified failures: " + items.joined(separator: "; "))
        }
        if verdict.delegatedSubstitutionCount > 0 {
            let count = verdict.delegatedSubstitutionCount
            notes.append("\(count) delegated \(count == 1 ? "substitution" : "substitutions") applied within approved limits.")
        }
        return notes.joined(separator: "\n")
    }

    /// Audit trail of equivalent step substitutions applied automatically under explicit plan-approval delegation (REQ-002, REQ-004).
    func delegatedSubstitutionsCard(_ substitutions: [CockpitSubstitutionRecord]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            CockpitSectionTitle(
                title: "Delegated substitutions (\(substitutions.count))",
                detail: "Equivalent remaining-step substitutions applied within the approved goal, criteria, permissions, and limits."
            )
            ForEach(substitutions) { sub in
                substitutionRecord(sub)
            }
        }.cockpitCard(outline: palette.purple)
    }

    private func substitutionRecord(_ sub: CockpitSubstitutionRecord) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.triangle.swap").foregroundColor(palette.purple)
                Text("Applied from step \(sub.fromStepIndex + 1)").uiFont(size: 12, weight: .semibold)
                Spacer()
                Text(CockpitFormat.moment(sub.at)).uiFont(size: 10).foregroundColor(palette.textDim)
            }
            if !sub.replacedStepTitles.isEmpty {
                Text("Replaced: " + sub.replacedStepTitles.joined(separator: ", "))
                    .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            if !sub.newStepTitles.isEmpty {
                Text("Replaced with: " + sub.newStepTitles.joined(separator: ", "))
                    .uiFont(size: 11).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            Text("Reason: \(sub.reason)")
                .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            Text("Evidence: \(sub.evidence)")
                .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }.cockpitCard(padding: 10)
    }
}
