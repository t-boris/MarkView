import SwiftUI

/// The plan itself: its notices, the steps and lists to edit, and the request to revise it.
extension CockpitPlanScreen {
    // MARK: Plan

    var emptyState: some View {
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

    func blockers(_ plan: CockpitPlan) -> (blockers: [CockpitPlan.Blocker], prepared: CockpitPlan?, reason: String?) {
        let value = readiness(plan)
        return (value.blockers, value.prepared, value.reason)
    }

    @ViewBuilder func planBody(_ plan: CockpitPlan) -> some View {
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


    func liveRunBanner(_ run: CockpitRun) -> some View {
        let phase = CockpitRunPhase(run: run, coordinator: session.execution?.state?.status)
        let members = run.currentMembers.filter { run.plan.steps.indices.contains($0) }
        let currentTitle = members.isEmpty ? nil : members.map { "Step \($0 + 1): \(run.plan.steps[$0].title)" }.joined(separator: " · ")
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: phase.icon).foregroundColor(phase.tint(palette))
            liveRunDetail(run, phase: phase, currentTitle: currentTitle)
            Spacer(minLength: 8)
            liveRunButtons(run, phase: phase)
        }.cockpitCard(outline: phase.tint(palette))
    }

    private func liveRunButtons(_ run: CockpitRun, phase: CockpitRunPhase) -> some View {
        HStack(spacing: 6) {
            if phase == .interrupted {
                Button("End run") { session.stopAndEndRun(run) }.buttonStyle(.bordered).controlSize(.small)
            }
            Button("Back to run") { session.screen = .live }.buttonStyle(.bordered).controlSize(.small)
        }
    }

    private func liveRunDetail(_ run: CockpitRun, phase: CockpitRunPhase, currentTitle: String?) -> some View {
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
            liveRunGuidance(run, phase: phase)
        }
    }

    @ViewBuilder private func liveRunGuidance(_ run: CockpitRun, phase: CockpitRunPhase) -> some View {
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

    var recoveryBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Choose a step to continue from. Retrying an interrupted step may repeat partial actions; separately detached background processes may still be running.",
                  systemImage: "exclamationmark.triangle.fill").uiFont(size: 12).foregroundColor(palette.orange)
            Button("Cancel continuation") { session.cancelRecovery(); startingStep = 0 }.buttonStyle(.borderless).uiFont(size: 12)
        }.cockpitCard(outline: palette.orange)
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
            refineForm(blocker: blocker, isEmpty: trimmedRefinement.isEmpty)
        }.uiFont(size: 12).cockpitCard()
    }

    private func refineForm(blocker: String?, isEmpty: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            DictationInput(text: $session.refinement, isFocused: { refinementFocused }) { voice in refinementEditor(voice) }
            refineActions(disabled: blocker != nil || isEmpty)
            if let blocker {
                Label(blocker, systemImage: "exclamationmark.triangle.fill").uiFont(size: 11).foregroundColor(palette.orange)
            }
            if let error = session.error {
                Text(error).uiFont(size: 11).foregroundColor(palette.red).textSelection(.enabled)
            }
            Text("Your hand edits are sent along, so the Copilot revises what you see.").uiFont(size: 10).foregroundColor(palette.textDim)
        }.padding(.top, 6)
    }

    private func refinementEditor(_ voice: DictationParts) -> some View {
        VStack(alignment: .leading) {
            TextEditor(text: $session.refinement).uiFont(size: 12).focused($refinementFocused).frame(height: 64)
                .accessibilityLabel("Plan revision instructions")
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(palette.border))
                .overlay(alignment: .bottomTrailing) { voice.mic().padding(6) }
            voice.status
        }
    }

    private func refineActions(disabled: Bool) -> some View {
        HStack(spacing: 8) {
            Button("Revise plan") { session.generate(refining: true) }
                .disabled(disabled)
            if session.busy { planningProgress }
        }
    }

    @ViewBuilder private var planningProgress: some View {
        ProgressView().controlSize(.small)
        Text("Planning…").uiFont(size: 11).foregroundColor(palette.textDim)
        Button("Stop") { session.cancel() }.controlSize(.small)
    }

    // MARK: Feature draft

    /// The feature this plan implements, how its preparation went, and where the checklist leaves out what the project requires.
    func featureCard(_ draft: CockpitDraft) -> some View {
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
            if draft.preparation == .blocked { blockedPreparation(draft) }
            checklistConflicts(draft)
        }.cockpitCard(outline: draft.preparation == .blocked ? palette.red : palette.accent)
    }

    private func blockedPreparation(_ draft: CockpitDraft) -> some View {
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

    @ViewBuilder private func checklistConflicts(_ draft: CockpitDraft) -> some View {
        let conflicts = session.plan?.feature?.conflicts ?? draft.feature.conflicts
        if !conflicts.isEmpty {
            ForEach(conflicts) { Label($0.message, systemImage: "exclamationmark.triangle.fill").uiFont(size: 11).foregroundColor(palette.orange) }
            Toggle("Run with the checklist as it is: this run delivers only what it asks", isOn: Binding(
                get: { session.plan?.feature?.conflictsAcknowledged ?? draft.feature.conflictsAcknowledged },
                set: { session.acknowledgeConflicts($0) })).toggleStyle(.checkbox).uiFont(size: 11)
        }
    }
}
