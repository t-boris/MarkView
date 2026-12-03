import Foundation

/// A prerequisite a step declares it needs before unattended execution can succeed (REQ-001).
struct CockpitStepPrerequisite: Codable, Equatable, Hashable, Sendable {
    enum Kind: String, Codable, Equatable, Hashable, Sendable {
        case approval, account, environment, evidence, tool
    }

    var kind: Kind
    var name: String
    /// nil when availability is not yet established; false when known unavailable before launch.
    var available: Bool? = nil
    var reason: String? = nil
}

/// Explicit advance delegation of equivalent step substitutions (DEC-027, REQ-001).
struct CockpitSubstitutionDelegation: Codable, Equatable, Hashable, Sendable {
    static let defaultLimit = 3
    static let maxAllowedLimit = 5

    static let scopeSummary =
        "Cockpit may replace a blocked remaining step with an equivalent permitted step at a safe step boundary when evidence supports it."

    static let limitsSummary: [String] = [
        "Preserves the approved goal, completion criteria, mandatory checks, and delivery obligations.",
        "Stays within the current effective permissions and never enables disabled controls or widens deployment targets.",
        "Stays within the remaining approved time, fix-cycle, and substitution limits.",
        "Never bypasses separate confirmations, including exact-plan approval and production-step confirmations for production QA.",
        "Records every substitution, what changed, and the evidence-based reason in the same run's history."
    ]

    var allowed: Bool
    var maxSubstitutions: Int

    init(allowed: Bool = false, maxSubstitutions: Int = Self.defaultLimit) {
        self.allowed = allowed
        self.maxSubstitutions = min(max(1, maxSubstitutions), Self.maxAllowedLimit)
    }
}

/// One pre-launch feasibility finding: a mandatory blocker or a non-blocking advisory (REQ-001, DEC-031).
struct CockpitFeasibilityIssue: Codable, Equatable, Hashable, Sendable, Identifiable {
    enum Kind: String, Codable, Equatable, Hashable, Sendable {
        case agentUnavailable
        case agentInteractiveOnly
        case controlConflict
        case recoveryConflict
        case missingApproval
        case missingAccount
        case missingEnvironment
        case missingEvidence
        case missingTool
        case workspaceConflict
        case unavailableOutcome
        case plannedAskGate
    }

    enum ControlFix: String, Codable, Equatable, Hashable, Sendable {
        case enableFileBugs
        case enableFixBugs
        case openDeploymentControls
        case acknowledgeConflicts
    }

    var id: String
    var stepID: UUID?
    var stepTitle: String?
    var kind: Kind
    var mandatory: Bool
    /// The mandatory outcome or step result affected.
    var outcome: String
    /// The specific missing permission, approval, account, environment, tool, or evidence source.
    var missingPrerequisite: String
    /// Why the outcome is blocked under the current launch profile, workspace, and effective controls.
    var reason: String
    /// A feasible permitted alternative, when one exists.
    var alternative: String? = nil
    /// Direct 1-click control fix when the blocker is a run control or unacknowledged conflict.
    var controlFix: ControlFix? = nil
    /// Direct 1-click replacement agent when the step's agent is unavailable or interactive-only.
    var suggestedAgent: String? = nil
    /// Index into `step.prerequisites` when this issue came from a declared step prerequisite.
    var prerequisiteIndex: Int? = nil
}

/// The environment, workspace, tools, and approvals observed for pre-launch feasibility evaluation (REQ-001).
struct CockpitFeasibilityEnvironment: Codable, Equatable, Sendable {
    var workspacePath: String
    var isGitRepository: Bool
    var availableAgents: [String]
    /// Maps agent display name (`CLITool.displayName`) to its unattended launch arguments (`fullAccessArgs`).
    var agentFullAccessArgs: [String: [String]]
    /// nil when GitHub CLI authentication was not probed; false when confirmed unavailable.
    var ghAuthenticated: Bool? = nil
    /// Known configured deployment environment names (empty when unknown/unconfigured).
    var deploymentEnvironments: [String] = []
    /// Scenario IDs whose QA review/login/environment cannot be prepared, mapped to the missing prerequisite reason.
    var missingQAEvidenceSources: [String: String] = [:]
    /// Steps with `asksFirst == true` that already have an explicit approval recorded.
    var availableApprovalStepIDs: Set<UUID> = []

    init(workspacePath: String = "", isGitRepository: Bool = true, availableAgents: [String] = [],
         agentFullAccessArgs: [String: [String]] = [:], ghAuthenticated: Bool? = nil,
         deploymentEnvironments: [String] = [], missingQAEvidenceSources: [String: String] = [:],
         availableApprovalStepIDs: Set<UUID> = []) {
        self.workspacePath = workspacePath
        self.isGitRepository = isGitRepository
        self.availableAgents = availableAgents
        self.agentFullAccessArgs = agentFullAccessArgs
        self.ghAuthenticated = ghAuthenticated
        self.deploymentEnvironments = deploymentEnvironments
        self.missingQAEvidenceSources = missingQAEvidenceSources
        self.availableApprovalStepIDs = availableApprovalStepIDs
    }
}

/// The result of pre-launch feasibility evaluation for a plan starting at `startingStep` (REQ-001, DEC-031).
struct CockpitFeasibilityReport: Codable, Equatable, Sendable {
    var issues: [CockpitFeasibilityIssue]
    var startingStep: Int
    var checkedAt: Date
    var workspacePath: String

    var mandatoryBlockers: [CockpitFeasibilityIssue] { issues.filter(\.mandatory) }
    var advisories: [CockpitFeasibilityIssue] { issues.filter { !$0.mandatory } }
    var hasMandatoryBlockers: Bool { !mandatoryBlockers.isEmpty }

    /// From step 0, any known infeasible mandatory outcome blocks launch until resolved.
    /// From a selected step (> 0), earlier prerequisites remain unverified and known mandatory blockers block
    /// launch unless the owner explicitly confirms proceeding despite the disclosed blockers (DEC-031).
    func isBlocked(startingAt step: Int, blockersConfirmed: Bool) -> Bool {
        guard hasMandatoryBlockers else { return false }
        if step <= 0 { return true }
        return !blockersConfirmed
    }

    func blockers(for stepID: UUID) -> [CockpitFeasibilityIssue] {
        mandatoryBlockers.filter { $0.stepID == stepID }
    }
}

/// Pre-launch feasibility validation against launch profile, target workspace, effective controls, and prerequisites (REQ-001).
enum CockpitFeasibility {
    static func evaluate(plan: CockpitPlan, startingAt rawStart: Int = 0, environment: CockpitFeasibilityEnvironment,
                         cuts: CockpitLiveSwitches = CockpitLiveSwitches(), productionConfirmed: Bool = false,
                         now: Date = Date()) -> CockpitFeasibilityReport {
        let start = min(max(0, rawStart), plan.steps.count)
        let effective = plan.controls.narrowed(by: cuts)
        var issues: [CockpitFeasibilityIssue] = []

        // 1. Plan-level unavailable outcomes declared by the planner.
        // Only hard-block when the planner could not produce executable steps (explanation-only infeasible plan).
        // When the plan already has valid steps working around those exclusions, they are already disclosed in the
        // Unavailable outcomes section and must not falsely block launch.
        if plan.steps.isEmpty {
            for (offset, unavailable) in plan.unavailableOutcomes.enumerated() {
                let trimmed = unavailable.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                let alt = offset < plan.alternatives.count ? plan.alternatives[offset].trimmingCharacters(in: .whitespacesAndNewlines) : nil
                issues.append(CockpitFeasibilityIssue(
                    id: "plan:unavailable:\(offset)",
                    stepID: nil,
                    stepTitle: nil,
                    kind: .unavailableOutcome,
                    mandatory: true,
                    outcome: trimmed,
                    missingPrerequisite: "Executable plan steps",
                    reason: "No feasible execution steps could be proposed for this outcome.",
                    alternative: (alt?.isEmpty == false) ? alt : nil
                ))
            }
        }

        // 2. Unacknowledged managed delivery conflicts.
        if let feature = plan.feature, !feature.conflicts.isEmpty, !feature.conflictsAcknowledged {
            for (offset, conflict) in feature.conflicts.enumerated() {
                issues.append(CockpitFeasibilityIssue(
                    id: "plan:conflict:\(offset)",
                    stepID: nil,
                    stepTitle: nil,
                    kind: .controlConflict,
                    mandatory: true,
                    outcome: conflict.itemID,
                    missingPrerequisite: "Checklist alignment with project delivery rules",
                    reason: conflict.message,
                    alternative: "Update the Definition of Done checklist or acknowledge the conflict before approving.",
                    controlFix: .acknowledgeConflicts
                ))
            }
        }

        // 3. Per-step checks ONLY from `start..<plan.steps.count`, leaving earlier prerequisites unverified (DEC-031).
        let availableSet = Set(environment.availableAgents)
        let needsGitForRun = plan.feature != nil || !effective.fixBugs
        var gitReported = false

        for index in start..<plan.steps.count {
            let step = plan.steps[index]
            let stepLabel = "Step \(index + 1): \(step.title)"
            let stepText = "\(step.title)\n\(step.assignment)\n\(step.completionCondition)"
            let recoveryText = step.recovery?.trimmedAssignment ?? ""
            let isManagedVerification = step.kind?.isVerification == true
            let allowsStepWrite: Bool = {
                if let kind = step.kind {
                    return CockpitManagedRun.changeRule(for: kind, recoveryAttempt: nil) == .allowed
                }
                return effective.fixBugs
            }()

            // 3a. Agent availability & unattended launch profile.
            if !availableSet.isEmpty || !environment.agentFullAccessArgs.isEmpty {
                if !availableSet.contains(step.agent) {
                    let altAgent = environment.availableAgents.first { !(environment.agentFullAccessArgs[$0] ?? []).isEmpty }
                    issues.append(CockpitFeasibilityIssue(
                        id: "\(step.id.uuidString):agentUnavailable",
                        stepID: step.id,
                        stepTitle: stepLabel,
                        kind: .agentUnavailable,
                        mandatory: true,
                        outcome: step.completionCondition,
                        missingPrerequisite: "\(step.agent) CLI with MarkView MCP enabled",
                        reason: "\(stepLabel) uses \(step.agent), which is not installed or does not have MarkView MCP enabled.",
                        alternative: altAgent.map { "Switch \(stepLabel) to \($0), which is ready for unattended runs." },
                        suggestedAgent: altAgent
                    ))
                } else if let args = environment.agentFullAccessArgs[step.agent], args.isEmpty {
                    let altAgent = environment.availableAgents.first { !(environment.agentFullAccessArgs[$0] ?? []).isEmpty }
                    issues.append(CockpitFeasibilityIssue(
                        id: "\(step.id.uuidString):agentInteractiveOnly",
                        stepID: step.id,
                        stepTitle: stepLabel,
                        kind: .agentInteractiveOnly,
                        mandatory: true,
                        outcome: step.completionCondition,
                        missingPrerequisite: "Unattended launch profile for \(step.agent)",
                        reason: "\(stepLabel) uses \(step.agent), which cannot run unattended without interactive permission prompts.",
                        alternative: altAgent.map { "Switch \(stepLabel) to \($0), which supports unattended execution." },
                        suggestedAgent: altAgent
                    ))
                }
            }

            // 3b. Bug filing disabled vs step requiring a bug record (REQ-001 AC #1).
            if !effective.fileBugs, requiresBugRecord(stepText) || requiresBugRecord(recoveryText) {
                let isMandatory = step.isPrerequisite || step.kind != nil || requiresBugRecord(step.completionCondition) || requiresBugRecord(stepText)
                issues.append(CockpitFeasibilityIssue(
                    id: "\(step.id.uuidString):fileBugsDisabled",
                    stepID: step.id,
                    stepTitle: stepLabel,
                    kind: .controlConflict,
                    mandatory: isMandatory,
                    outcome: step.completionCondition,
                    missingPrerequisite: "File bugs permission (currently disabled)",
                    reason: "\(stepLabel) requires creating a bug record, but File bugs is disabled in Controls.",
                    alternative: "Enable File bugs in Controls, or revise the step to record issues in its step report instead of filing MarkView bugs.",
                    controlFix: .enableFileBugs
                ))
            }

            // 3c. Bug fixing / repair control vs step or recovery requiring source/bug fixes.
            if !plan.allowsRepair(by: cuts) {
                if step.verifiesCI {
                    issues.append(CockpitFeasibilityIssue(
                        id: "\(step.id.uuidString):ciRepairDisabled",
                        stepID: step.id,
                        stepTitle: stepLabel,
                        kind: .recoveryConflict,
                        mandatory: step.isPrerequisite && step.recovery?.isConfigured == true,
                        outcome: step.completionCondition,
                        missingPrerequisite: "Fix bugs permission for CI repair",
                        reason: "\(stepLabel) verifies CI with repair expectations, but Fix bugs is off so Cockpit cannot repair failing checks.",
                        alternative: "Enable Fix bugs in Controls, or remove automatic CI repair from this step.",
                        controlFix: .enableFixBugs
                    ))
                } else if !allowsStepWrite, requiresBugFixing(stepText) || requiresBugFixing(recoveryText) {
                    issues.append(CockpitFeasibilityIssue(
                        id: "\(step.id.uuidString):fixBugsDisabled",
                        stepID: step.id,
                        stepTitle: stepLabel,
                        kind: .controlConflict,
                        mandatory: step.isPrerequisite || requiresBugFixing(step.completionCondition),
                        outcome: step.completionCondition,
                        missingPrerequisite: "Fix bugs permission (currently disabled)",
                        reason: "\(stepLabel) requires fixing bugs or modifying source code, but Fix bugs is disabled in Controls.",
                        alternative: "Enable Fix bugs in Controls, or narrow the step to diagnosis and reporting.",
                        controlFix: .enableFixBugs
                    ))
                }
            }

            // 3d. Managed verification step recovery / write rules.
            if isManagedVerification, let recovery = step.recovery, recovery.isConfigured, !plan.allowsRepair(by: cuts) {
                issues.append(CockpitFeasibilityIssue(
                    id: "\(step.id.uuidString):verificationRecovery",
                    stepID: step.id,
                    stepTitle: stepLabel,
                    kind: .recoveryConflict,
                    mandatory: true,
                    outcome: step.completionCondition,
                    missingPrerequisite: "Repair permission for verification recovery",
                    reason: "\(stepLabel) configures bounded recovery, but repair permissions are unavailable.",
                    alternative: "Enable Fix bugs or remove bounded recovery from \(stepLabel).",
                    controlFix: .enableFixBugs
                ))
            }

            // 3e. Deployment control vs step requiring deployment.
            let deploymentDisabled = CockpitStepPolicy.isDeploymentDisabled(effective.deployment)
            if requiresDeployment(stepText) || requiresDeployment(recoveryText) {
                if deploymentDisabled {
                    issues.append(CockpitFeasibilityIssue(
                        id: "\(step.id.uuidString):deploymentDisabled",
                        stepID: step.id,
                        stepTitle: stepLabel,
                        kind: .controlConflict,
                        mandatory: step.isPrerequisite || step.kind == .release || requiresDeployment(step.completionCondition),
                        outcome: step.completionCondition,
                        missingPrerequisite: "Deployment permission (currently Disabled)",
                        reason: "\(stepLabel) requires running a deployment, but Deployment is disabled in Controls.",
                        alternative: "Set a target Deployment environment in Controls, or remove the deployment requirement from the step.",
                        controlFix: .openDeploymentControls
                    ))
                } else if !environment.deploymentEnvironments.isEmpty,
                          !environment.deploymentEnvironments.contains(where: { $0.caseInsensitiveCompare(effective.deployment) == .orderedSame }) {
                    issues.append(CockpitFeasibilityIssue(
                        id: "\(step.id.uuidString):deploymentEnvMissing",
                        stepID: step.id,
                        stepTitle: stepLabel,
                        kind: .missingEnvironment,
                        mandatory: true,
                        outcome: step.completionCondition,
                        missingPrerequisite: "Configured deployment environment \"\(effective.deployment)\"",
                        reason: "\(stepLabel) targets deployment environment \"\(effective.deployment)\", which is not among the configured environments (\(environment.deploymentEnvironments.joined(separator: ", "))).",
                        alternative: "Choose one of the configured deployment environments in Controls.",
                        controlFix: .openDeploymentControls
                    ))
                }
            }

            // 3f. Declared step prerequisites (unavailable = mandatory blocker; unverified/nil = non-blocking advisory) (REQ-001 AC #2).
            for (pOffset, prereq) in (step.prerequisites ?? []).enumerated() where prereq.available != true {
                let kind: CockpitFeasibilityIssue.Kind
                switch prereq.kind {
                case .approval: kind = .missingApproval
                case .account: kind = .missingAccount
                case .environment: kind = .missingEnvironment
                case .evidence: kind = .missingEvidence
                case .tool: kind = .missingTool
                }
                let detail = prereq.reason?.trimmingCharacters(in: .whitespacesAndNewlines)
                let knownUnavailable = prereq.available == false
                issues.append(CockpitFeasibilityIssue(
                    id: "\(step.id.uuidString):prereq:\(pOffset)",
                    stepID: step.id,
                    stepTitle: stepLabel,
                    kind: kind,
                    mandatory: knownUnavailable && (step.isPrerequisite || step.kind != nil || prereq.kind == .approval || prereq.kind == .account || prereq.kind == .environment || prereq.kind == .evidence),
                    outcome: step.completionCondition,
                    missingPrerequisite: prereq.name,
                    reason: (detail?.isEmpty == false) ? detail! : (knownUnavailable
                        ? "\(stepLabel) requires \(prereq.name), which is unavailable before launch."
                        : "\(stepLabel) depends on \(prereq.name), which will be checked during the run."),
                    alternative: knownUnavailable
                        ? "Confirm \(prereq.name) is ready, or revise the plan to adapt or omit this step."
                        : nil,
                    prerequisiteIndex: pOffset
                ))
            }

            // 3g. GitHub authentication for external GitHub delivery steps.
            let needsGitHub = (step.kind == .pullRequest || step.kind == .checks || step.kind == .merge || step.kind == .release) || step.verifiesCI
            if needsGitHub, environment.ghAuthenticated == false {
                issues.append(CockpitFeasibilityIssue(
                    id: "\(step.id.uuidString):ghAuth",
                    stepID: step.id,
                    stepTitle: stepLabel,
                    kind: .missingAccount,
                    mandatory: true,
                    outcome: step.completionCondition,
                    missingPrerequisite: "GitHub CLI (gh) authentication",
                    reason: "\(stepLabel) interacts with GitHub, but `gh` is not authenticated in this environment.",
                    alternative: "Run `gh auth login` before launching the run."
                ))
            }

            // 3h. Git repository check for managed/source-audited steps.
            if needsGitForRun, !environment.isGitRepository, !gitReported {
                gitReported = true
                issues.append(CockpitFeasibilityIssue(
                    id: "\(step.id.uuidString):notGitRepo",
                    stepID: step.id,
                    stepTitle: stepLabel,
                    kind: .workspaceConflict,
                    mandatory: plan.feature != nil,
                    outcome: step.completionCondition,
                    missingPrerequisite: "Git repository at target workspace",
                    reason: "Target workspace \(environment.workspacePath) is not a git repository, so branch/commit delivery and source-change audits cannot run.",
                    alternative: "Open a git checkout of the project or adjust the run's workspace."
                ))
            }

            // 3i. QA scenario environment / saved login / production confirmation prerequisites.
            if let scenarioID = step.qaScenarioID {
                if let missingReason = environment.missingQAEvidenceSources[scenarioID], !missingReason.isEmpty {
                    issues.append(CockpitFeasibilityIssue(
                        id: "\(step.id.uuidString):qaSource",
                        stepID: step.id,
                        stepTitle: stepLabel,
                        kind: .missingEvidence,
                        mandatory: true,
                        outcome: step.completionCondition,
                        missingPrerequisite: "QA environment/login for scenario \(scenarioID)",
                        reason: "\(stepLabel) cannot run QA scenario \(scenarioID): \(missingReason)",
                        alternative: "Select a ready QA environment and saved login for scenario \(scenarioID), or remove it from the plan."
                    ))
                }
                if let review = plan.qaReviews?.first(where: { $0.scenarioID == scenarioID }),
                   review.productionConfirmationRequired, !productionConfirmed {
                    issues.append(CockpitFeasibilityIssue(
                        id: "\(step.id.uuidString):prodQA",
                        stepID: step.id,
                        stepTitle: stepLabel,
                        kind: .missingApproval,
                        mandatory: true,
                        outcome: step.completionCondition,
                        missingPrerequisite: "Production QA data-change confirmation",
                        reason: "\(stepLabel) runs production QA with data-changing actions and requires explicit owner confirmation.",
                        alternative: "Review the exact production QA plan and confirm the data-changing actions."
                    ))
                }
            }

            // 3j. Intentional "Ask me" managed gate: disclose as a non-blocking advisory so the owner knows where it will pause.
            if step.asksFirst == true, !environment.availableApprovalStepIDs.contains(step.id) {
                issues.append(CockpitFeasibilityIssue(
                    id: "\(step.id.uuidString):asksFirst",
                    stepID: step.id,
                    stepTitle: stepLabel,
                    kind: .plannedAskGate,
                    mandatory: false,
                    outcome: step.completionCondition,
                    missingPrerequisite: "Owner decision at \"Ask me\" checkpoint",
                    reason: "\(stepLabel) is set to \"Ask me\" and will pause for your approval when reached.",
                    alternative: "Switch this checklist item to Require in Build if you want it to run unattended."
                ))
            }
        }

        return CockpitFeasibilityReport(issues: issues, startingStep: start, checkedAt: now, workspacePath: environment.workspacePath)
    }

    /// Probes the actual workspace, installed agents, git/GitHub state, and QA readiness off the main thread where needed.
    static func probeEnvironment(root: URL, plan: CockpitPlan, availableAgents: [String],
                                 qaMissingSources: [String: String] = [:],
                                 approvedAskStepIDs: Set<UUID> = []) async -> CockpitFeasibilityEnvironment {
        let worktree = plan.feature.map { ($0.branch, $0.worktreePath) }
        let workspace: URL
        if let (branch, path) = worktree {
            workspace = await CockpitDeliveryProbe.resolveCheckout(root: root, branch: branch, approvedWorktreePath: path)
        } else {
            workspace = root.standardizedFileURL
        }
        let gitResult = await GitHubClient.execute(["rev-parse", "--is-inside-work-tree"], in: workspace, git: true, timeout: 10)
        let isGit = gitResult.status == 0 && gitResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "true"

        let needsGitHub = plan.steps.contains {
            $0.kind == .pullRequest || $0.kind == .checks || $0.kind == .merge || $0.kind == .release || $0.verifiesCI
        }
        var ghAuth: Bool? = nil
        if needsGitHub {
            let status = await GitHubClient.execute(["auth", "status"], in: workspace, timeout: 15)
            ghAuth = status.status == 0
        }

        var fullAccess: [String: [String]] = [:]
        for tool in CLITool.allCases {
            fullAccess[tool.displayName] = tool.fullAccessArgs
        }

        return CockpitFeasibilityEnvironment(
            workspacePath: workspace.path,
            isGitRepository: isGit,
            availableAgents: availableAgents,
            agentFullAccessArgs: fullAccess,
            ghAuthenticated: ghAuth,
            deploymentEnvironments: [],
            missingQAEvidenceSources: qaMissingSources,
            availableApprovalStepIDs: approvedAskStepIDs
        )
    }

    // MARK: Step requirement heuristics

    static func requiresBugRecord(_ text: String) -> Bool {
        let lower = text.lowercased()
        guard !lower.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let negated = [
            "do not file bug", "don't file bug", "without filing bug", "no bug filing",
            "do not create bug", "don't create bug", "without creating bug",
            "do not call markview_create_bug", "never file bug", "не создавать баг", "не заводить баг"
        ]
        if negated.contains(where: { lower.contains($0) }) { return false }
        let markers = [
            "markview_create_bug", "file a bug", "file bugs", "create a bug", "create bug record",
            "bug record", "log a bug", "open a bug", "report a bug in markview",
            "создать баг", "завести баг", "зарегистрировать баг"
        ]
        return markers.contains { lower.contains($0) }
    }

    static func requiresBugFixing(_ text: String) -> Bool {
        let lower = text.lowercased()
        guard !lower.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let negated = [
            "do not fix", "don't fix", "do not modify", "do not change files", "read-only", "read only",
            "without changing source", "не менять файлы", "не исправлять"
        ]
        if negated.contains(where: { lower.contains($0) }) { return false }
        let markers = [
            "markview_set_bug_status", "fix the bug", "fix bugs", "apply a fix", "patch the bug",
            "implement the fix", "repair the code", "исправить баг"
        ]
        return markers.contains { lower.contains($0) }
    }

    static func requiresDeployment(_ text: String) -> Bool {
        let lower = text.lowercased()
        guard !lower.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let negated = [
            "do not deploy", "don't deploy", "no deployment", "without deploying", "skip deploy", "не деплоить"
        ]
        if negated.contains(where: { lower.contains($0) }) { return false }
        let markers = [
            "markview_deployments_run", "markview_deployments_propose", "markview_confirm_delivery",
            "deploy to ", "run deployment", "trigger deployment", "выкатить в "
        ]
        return markers.contains { lower.contains($0) }
    }
}
