import SwiftUI

/// Pre-launch feasibility: what blocks an unattended run, and the actions that resolve each blocker.
extension CockpitPlanScreen {
    /// Pre-launch feasibility summary showing mandatory blockers, non-blocking advisories, and unverified earlier steps (REQ-001, DEC-031).
    @ViewBuilder var feasibilityCard: some View {
        let report = session.feasibilityReport
        let blockers = report?.mandatoryBlockers ?? []
        let advisories = report?.advisories ?? []
        let skippedEarlier = startingStep > 0
        if !blockers.isEmpty || !advisories.isEmpty || skippedEarlier {
            VStack(alignment: .leading, spacing: 10) {
                feasibilityHeading(blockers)
                if !blockers.isEmpty { feasibilityResolveButtons(blockers) }
                if skippedEarlier { unverifiedEarlierNote }
                if !blockers.isEmpty { blockerRows(blockers) }
                if !advisories.isEmpty { advisoryRows(advisories, divided: !blockers.isEmpty || skippedEarlier) }
            }.cockpitCard(outline: feasibilityOutline(hasBlockers: !blockers.isEmpty, hasAdvisories: !advisories.isEmpty))
        }
    }

    private func feasibilityOutline(hasBlockers: Bool, hasAdvisories: Bool) -> Color {
        hasBlockers ? palette.red : (hasAdvisories ? palette.orange : palette.blue)
    }

    private func feasibilityHeading(_ blockers: [CockpitFeasibilityIssue]) -> some View {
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
    }

    private func feasibilityResolveButtons(_ blockers: [CockpitFeasibilityIssue]) -> some View {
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
                triggerFeasibilityRefresh()
            } label: {
                Label("Re-check", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(session.busy)
        }
    }

    private var unverifiedEarlierNote: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle.fill").foregroundColor(palette.blue)
            Text(startingStep == 1
                 ? "Starting from step 2: step 1 and its prerequisites remain unverified."
                 : "Starting from step \(startingStep + 1): earlier steps (1–\(startingStep)) and their prerequisites remain unverified.")
                .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func blockerRows(_ blockers: [CockpitFeasibilityIssue]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(blockers) { issue in
                feasibilityIssueRow(issue, blocking: true)
            }
        }
    }

    @ViewBuilder private func advisoryRows(_ advisories: [CockpitFeasibilityIssue], divided: Bool) -> some View {
        if divided { Divider() }
        VStack(alignment: .leading, spacing: 6) {
            Text("Advisories (non-blocking)").uiFont(size: 11, weight: .semibold).foregroundColor(palette.textDim)
            ForEach(advisories) { issue in
                feasibilityIssueRow(issue, blocking: false)
            }
        }
    }

    private func feasibilityIssueRow(_ issue: CockpitFeasibilityIssue, blocking: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: blocking ? "xmark.octagon.fill" : "info.circle")
                .foregroundColor(blocking ? palette.red : palette.orange)
                .frame(width: 16)
            feasibilityIssueText(issue, blocking: blocking)
            Spacer(minLength: 0)
        }
    }

    private func feasibilityIssueText(_ issue: CockpitFeasibilityIssue, blocking: Bool) -> some View {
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
    }

    @ViewBuilder private func feasibilityIssueActions(_ issue: CockpitFeasibilityIssue) -> some View {
        HStack(spacing: 6) {
            if let fix = issue.controlFix { controlFixButton(fix) }
            if let altAgent = issue.suggestedAgent, let stepID = issue.stepID { switchAgentButton(altAgent, stepID: stepID) }
            if let prereqIndex = issue.prerequisiteIndex, let stepID = issue.stepID { markReadyButton(prereqIndex, stepID: stepID) }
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

    @ViewBuilder private func controlFixButton(_ fix: CockpitFeasibilityIssue.ControlFix) -> some View {
        switch fix {
        case .enableFileBugs:
            enableControlButton("Enable File bugs", control: \.fileBugs)
        case .enableFixBugs:
            enableControlButton("Enable Fix bugs", control: \.fixBugs)
        case .openDeploymentControls:
            Button("Open Controls") {
                showControls = true
            }.buttonStyle(.bordered).controlSize(.mini)
        case .acknowledgeConflicts:
            Button("Acknowledge conflicts") {
                session.editPlan { $0.feature?.conflictsAcknowledged = true }
                triggerFeasibilityRefresh()
            }.buttonStyle(.bordered).controlSize(.mini).disabled(session.busy)
        }
    }

    /// Turns a control on for the screen and for the plan written under it, which then needs no re-check.
    private func enableControlButton(_ title: String, control: WritableKeyPath<CockpitControls, Bool>) -> some View {
        Button(title) {
            session.controls[keyPath: control] = true
            session.editPlan { $0.controls[keyPath: control] = true }
            session.acknowledgePlanRecheck()
            triggerFeasibilityRefresh()
        }.buttonStyle(.bordered).controlSize(.mini).disabled(session.busy)
    }

    private func switchAgentButton(_ agent: String, stepID: UUID) -> some View {
        Button("Switch to \(agent)") {
            session.editPlan { $0.setAgent(agent, forStep: stepID) }
            triggerFeasibilityRefresh()
        }.buttonStyle(.bordered).controlSize(.mini).disabled(session.busy)
    }

    private func markReadyButton(_ prerequisiteIndex: Int, stepID: UUID) -> some View {
        Button("Mark ready") {
            session.editPlan { markPrerequisiteAvailable(in: &$0, stepID: stepID, index: prerequisiteIndex) }
            triggerFeasibilityRefresh()
        }.buttonStyle(.bordered).controlSize(.mini).disabled(session.busy)
    }

    private func markPrerequisiteAvailable(in plan: inout CockpitPlan, stepID: UUID, index: Int) {
        if let stepIndex = plan.steps.firstIndex(where: { $0.id == stepID }),
           var prereqs = plan.steps[stepIndex].prerequisites,
           prereqs.indices.contains(index) {
            prereqs[index].available = true
            plan.steps[stepIndex].prerequisites = prereqs
        }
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


    func disclosedBlockersBox(_ blockers: [CockpitFeasibilityIssue], startingStep: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Disclosed mandatory blockers from step \(startingStep + 1)", systemImage: "exclamationmark.triangle.fill")
                .uiFont(size: 12, weight: .semibold).foregroundColor(palette.orange)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(blockers) { issue in disclosedBlockerRow(issue) }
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

    private func disclosedBlockerRow(_ issue: CockpitFeasibilityIssue) -> some View {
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
