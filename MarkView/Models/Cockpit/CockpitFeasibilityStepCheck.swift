import Foundation

/// The pre-launch checks of one step of a plan (REQ-001): what the step needs that the launch profile, the workspace or the effective
/// controls do not give.
struct CockpitFeasibilityStepCheck {
    let plan: CockpitPlan
    let index: Int
    let environment: CockpitFeasibilityEnvironment
    let choices: CockpitOwnerChoices

    private var step: CockpitStep { plan.steps[index] }
    private var label: String { "Step \(index + 1): \(step.title)" }
    private var effective: CockpitControls { plan.controls.narrowed(by: choices.cuts) }
    private var stepText: String { "\(step.title)\n\(step.assignment)\n\(step.completionCondition)" }
    private var recoveryText: String { step.recovery?.trimmedAssignment ?? "" }
    private var allowsRepair: Bool { plan.allowsRepair(by: choices.cuts) }
    private var allowsStepWrite: Bool {
        if let kind = step.kind {
            return CockpitManagedRun.changeRule(for: kind, recoveryAttempt: nil) == .allowed
        }
        return effective.fixBugs
    }

    /// The step's issues in the order they are shown. `reportingWorkspace`: a problem of the whole workspace is reported once, on
    /// the first step checked.
    func issues(reportingWorkspace: Bool) -> [CockpitFeasibilityIssue] {
        let control = [agentIssue, bugFilingIssue, repairIssue, verificationRecoveryIssue, deploymentIssue].compactMap { $0 }
        let workspace = [githubIssue, reportingWorkspace ? repositoryIssue : nil].compactMap { $0 }
        return control + prerequisiteIssues + workspace + qaIssues + [askGateIssue].compactMap { $0 }
    }

    // MARK: Agent and controls

    /// Agent availability and unattended launch profile.
    private var agentIssue: CockpitFeasibilityIssue? {
        guard !environment.availableAgents.isEmpty || !environment.agentFullAccessArgs.isEmpty else { return nil }
        if !environment.availableAgents.contains(step.agent) { return unavailableAgentIssue }
        guard let args = environment.agentFullAccessArgs[step.agent], args.isEmpty else { return nil }
        return interactiveAgentIssue
    }

    private var unattendedAgent: String? {
        environment.availableAgents.first { !(environment.agentFullAccessArgs[$0] ?? []).isEmpty }
    }

    private var unavailableAgentIssue: CockpitFeasibilityIssue {
        let altAgent = unattendedAgent
        return CockpitFeasibilityIssue(
            id: "\(step.id.uuidString):agentUnavailable",
            stepID: step.id,
            stepTitle: label,
            kind: .agentUnavailable,
            mandatory: true,
            outcome: step.completionCondition,
            missingPrerequisite: "\(step.agent) CLI with MarkView MCP enabled",
            reason: "\(label) uses \(step.agent), which is not installed or does not have MarkView MCP enabled.",
            alternative: altAgent.map { "Switch \(label) to \($0), which is ready for unattended runs." },
            suggestedAgent: altAgent
        )
    }

    private var interactiveAgentIssue: CockpitFeasibilityIssue {
        let altAgent = unattendedAgent
        return CockpitFeasibilityIssue(
            id: "\(step.id.uuidString):agentInteractiveOnly",
            stepID: step.id,
            stepTitle: label,
            kind: .agentInteractiveOnly,
            mandatory: true,
            outcome: step.completionCondition,
            missingPrerequisite: "Unattended launch profile for \(step.agent)",
            reason: "\(label) uses \(step.agent), which cannot run unattended without interactive permission prompts.",
            alternative: altAgent.map { "Switch \(label) to \($0), which supports unattended execution." },
            suggestedAgent: altAgent
        )
    }

    /// Bug filing disabled while the step requires a bug record (REQ-001 AC #1).
    private var bugFilingIssue: CockpitFeasibilityIssue? {
        guard !effective.fileBugs,
              CockpitFeasibility.requiresBugRecord(stepText) || CockpitFeasibility.requiresBugRecord(recoveryText) else { return nil }
        let isMandatory = step.isPrerequisite || step.kind != nil
            || CockpitFeasibility.requiresBugRecord(step.completionCondition) || CockpitFeasibility.requiresBugRecord(stepText)
        return CockpitFeasibilityIssue(
            id: "\(step.id.uuidString):fileBugsDisabled",
            stepID: step.id,
            stepTitle: label,
            kind: .controlConflict,
            mandatory: isMandatory,
            outcome: step.completionCondition,
            missingPrerequisite: "File bugs permission (currently disabled)",
            reason: "\(label) requires creating a bug record, but File bugs is disabled in Controls.",
            alternative: "Enable File bugs in Controls, or revise the step to record issues in its step report instead of filing MarkView bugs.",
            controlFix: .enableFileBugs
        )
    }

    /// Bug fixing or repair control while the step or its recovery requires source or bug fixes.
    private var repairIssue: CockpitFeasibilityIssue? {
        guard !allowsRepair else { return nil }
        if step.verifiesCI { return ciRepairIssue }
        guard !allowsStepWrite,
              CockpitFeasibility.requiresBugFixing(stepText) || CockpitFeasibility.requiresBugFixing(recoveryText) else { return nil }
        return fixingDisabledIssue
    }

    private var ciRepairIssue: CockpitFeasibilityIssue {
        CockpitFeasibilityIssue(
            id: "\(step.id.uuidString):ciRepairDisabled",
            stepID: step.id,
            stepTitle: label,
            kind: .recoveryConflict,
            mandatory: step.isPrerequisite && step.recovery?.isConfigured == true,
            outcome: step.completionCondition,
            missingPrerequisite: "Fix bugs permission for CI repair",
            reason: "\(label) verifies CI with repair expectations, but Fix bugs is off so Cockpit cannot repair failing checks.",
            alternative: "Enable Fix bugs in Controls, or remove automatic CI repair from this step.",
            controlFix: .enableFixBugs
        )
    }

    private var fixingDisabledIssue: CockpitFeasibilityIssue {
        CockpitFeasibilityIssue(
            id: "\(step.id.uuidString):fixBugsDisabled",
            stepID: step.id,
            stepTitle: label,
            kind: .controlConflict,
            mandatory: step.isPrerequisite || CockpitFeasibility.requiresBugFixing(step.completionCondition),
            outcome: step.completionCondition,
            missingPrerequisite: "Fix bugs permission (currently disabled)",
            reason: "\(label) requires fixing bugs or modifying source code, but Fix bugs is disabled in Controls.",
            alternative: "Enable Fix bugs in Controls, or narrow the step to diagnosis and reporting.",
            controlFix: .enableFixBugs
        )
    }

    /// Managed verification step recovery and write rules.
    private var verificationRecoveryIssue: CockpitFeasibilityIssue? {
        guard step.kind?.isVerification == true, step.recovery?.isConfigured == true, !allowsRepair else { return nil }
        return CockpitFeasibilityIssue(
            id: "\(step.id.uuidString):verificationRecovery",
            stepID: step.id,
            stepTitle: label,
            kind: .recoveryConflict,
            mandatory: true,
            outcome: step.completionCondition,
            missingPrerequisite: "Repair permission for verification recovery",
            reason: "\(label) configures bounded recovery, but repair permissions are unavailable.",
            alternative: "Enable Fix bugs or remove bounded recovery from \(label).",
            controlFix: .enableFixBugs
        )
    }

    // MARK: Deployment

    /// Deployment control while the step requires a deployment.
    private var deploymentIssue: CockpitFeasibilityIssue? {
        guard CockpitFeasibility.requiresDeployment(stepText) || CockpitFeasibility.requiresDeployment(recoveryText) else { return nil }
        if CockpitStepPolicy.isDeploymentDisabled(effective.deployment) { return deploymentDisabledIssue }
        let target = effective.deployment
        let known = environment.deploymentEnvironments
        guard !known.isEmpty, !known.contains(where: { $0.caseInsensitiveCompare(target) == .orderedSame }) else { return nil }
        return missingEnvironmentIssue
    }

    private var deploymentDisabledIssue: CockpitFeasibilityIssue {
        CockpitFeasibilityIssue(
            id: "\(step.id.uuidString):deploymentDisabled",
            stepID: step.id,
            stepTitle: label,
            kind: .controlConflict,
            mandatory: step.isPrerequisite || step.kind == .release || CockpitFeasibility.requiresDeployment(step.completionCondition),
            outcome: step.completionCondition,
            missingPrerequisite: "Deployment permission (currently Disabled)",
            reason: "\(label) requires running a deployment, but Deployment is disabled in Controls.",
            alternative: "Set a target Deployment environment in Controls, or remove the deployment requirement from the step.",
            controlFix: .openDeploymentControls
        )
    }

    private var missingEnvironmentIssue: CockpitFeasibilityIssue {
        let known = environment.deploymentEnvironments.joined(separator: ", ")
        return CockpitFeasibilityIssue(
            id: "\(step.id.uuidString):deploymentEnvMissing",
            stepID: step.id,
            stepTitle: label,
            kind: .missingEnvironment,
            mandatory: true,
            outcome: step.completionCondition,
            missingPrerequisite: "Configured deployment environment \"\(effective.deployment)\"",
            reason: "\(label) targets deployment environment \"\(effective.deployment)\", which is not among the configured environments (\(known)).",
            alternative: "Choose one of the configured deployment environments in Controls.",
            controlFix: .openDeploymentControls
        )
    }
}

// MARK: - Prerequisites, accounts, workspace and QA

extension CockpitFeasibilityStepCheck {
    /// Declared step prerequisites: unavailable is a mandatory blocker, unverified a non-blocking advisory (REQ-001 AC #2).
    private var prerequisiteIssues: [CockpitFeasibilityIssue] {
        (step.prerequisites ?? []).enumerated()
            .filter { $0.element.available != true }
            .map { prerequisiteIssue($0.element, at: $0.offset) }
    }

    private func prerequisiteIssue(_ prereq: CockpitStepPrerequisite, at offset: Int) -> CockpitFeasibilityIssue {
        let knownUnavailable = prereq.available == false
        let detail = prereq.reason?.trimmingCharacters(in: .whitespacesAndNewlines)
        let stated = detail.flatMap { $0.isEmpty ? nil : $0 }
        let fallback = knownUnavailable
            ? "\(label) requires \(prereq.name), which is unavailable before launch."
            : "\(label) depends on \(prereq.name), which will be checked during the run."
        return CockpitFeasibilityIssue(
            id: "\(step.id.uuidString):prereq:\(offset)",
            stepID: step.id,
            stepTitle: label,
            kind: prereq.kind.missingIssue,
            mandatory: knownUnavailable && (step.isPrerequisite || step.kind != nil || prereq.kind != .tool),
            outcome: step.completionCondition,
            missingPrerequisite: prereq.name,
            reason: stated ?? fallback,
            alternative: knownUnavailable
                ? "Confirm \(prereq.name) is ready, or revise the plan to adapt or omit this step."
                : nil,
            prerequisiteIndex: offset
        )
    }

    /// GitHub authentication for external GitHub delivery steps.
    private var githubIssue: CockpitFeasibilityIssue? {
        guard step.needsGitHub, environment.ghAuthenticated == false else { return nil }
        return CockpitFeasibilityIssue(
            id: "\(step.id.uuidString):ghAuth",
            stepID: step.id,
            stepTitle: label,
            kind: .missingAccount,
            mandatory: true,
            outcome: step.completionCondition,
            missingPrerequisite: "GitHub CLI (gh) authentication",
            reason: "\(label) interacts with GitHub, but `gh` is not authenticated in this environment.",
            alternative: "Run `gh auth login` before launching the run."
        )
    }

    /// Git repository check for managed and source-audited steps.
    private var repositoryIssue: CockpitFeasibilityIssue? {
        let needsGitForRun = plan.feature != nil || !effective.fixBugs
        guard needsGitForRun, !environment.isGitRepository else { return nil }
        return CockpitFeasibilityIssue(
            id: "\(step.id.uuidString):notGitRepo",
            stepID: step.id,
            stepTitle: label,
            kind: .workspaceConflict,
            mandatory: plan.feature != nil,
            outcome: step.completionCondition,
            missingPrerequisite: "Git repository at target workspace",
            reason: "Target workspace \(environment.workspacePath) is not a git repository, so branch/commit delivery and source-change audits cannot run.",
            alternative: "Open a git checkout of the project or adjust the run's workspace."
        )
    }

    /// QA scenario environment, saved login and production confirmation prerequisites.
    private var qaIssues: [CockpitFeasibilityIssue] {
        guard let scenarioID = step.qaScenarioID else { return [] }
        return [qaSourceIssue(scenarioID), productionQAIssue(scenarioID)].compactMap { $0 }
    }

    private func qaSourceIssue(_ scenarioID: String) -> CockpitFeasibilityIssue? {
        guard let missingReason = environment.missingQAEvidenceSources[scenarioID], !missingReason.isEmpty else { return nil }
        return CockpitFeasibilityIssue(
            id: "\(step.id.uuidString):qaSource",
            stepID: step.id,
            stepTitle: label,
            kind: .missingEvidence,
            mandatory: true,
            outcome: step.completionCondition,
            missingPrerequisite: "QA environment/login for scenario \(scenarioID)",
            reason: "\(label) cannot run QA scenario \(scenarioID): \(missingReason)",
            alternative: "Select a ready QA environment and saved login for scenario \(scenarioID), or remove it from the plan."
        )
    }

    private func productionQAIssue(_ scenarioID: String) -> CockpitFeasibilityIssue? {
        guard let review = plan.qaReviews?.first(where: { $0.scenarioID == scenarioID }),
              review.productionConfirmationRequired, !choices.productionConfirmed else { return nil }
        return CockpitFeasibilityIssue(
            id: "\(step.id.uuidString):prodQA",
            stepID: step.id,
            stepTitle: label,
            kind: .missingApproval,
            mandatory: true,
            outcome: step.completionCondition,
            missingPrerequisite: "Production QA data-change confirmation",
            reason: "\(label) runs production QA with data-changing actions and requires explicit owner confirmation.",
            alternative: "Review the exact production QA plan and confirm the data-changing actions."
        )
    }

    /// An intentional "Ask me" managed gate: a non-blocking advisory so the owner knows where the run will pause.
    private var askGateIssue: CockpitFeasibilityIssue? {
        guard step.asksFirst == true, !environment.availableApprovalStepIDs.contains(step.id) else { return nil }
        return CockpitFeasibilityIssue(
            id: "\(step.id.uuidString):asksFirst",
            stepID: step.id,
            stepTitle: label,
            kind: .plannedAskGate,
            mandatory: false,
            outcome: step.completionCondition,
            missingPrerequisite: "Owner decision at \"Ask me\" checkpoint",
            reason: "\(label) is set to \"Ask me\" and will pause for your approval when reached.",
            alternative: "Switch this checklist item to Require in Build if you want it to run unattended."
        )
    }
}

extension CockpitStepPrerequisite.Kind {
    /// The feasibility issue a missing prerequisite of this kind raises.
    fileprivate var missingIssue: CockpitFeasibilityIssue.Kind {
        switch self {
        case .approval: return .missingApproval
        case .account: return .missingAccount
        case .environment: return .missingEnvironment
        case .evidence: return .missingEvidence
        case .tool: return .missingTool
        }
    }
}
