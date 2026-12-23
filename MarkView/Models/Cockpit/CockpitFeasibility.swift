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
    var workspacePath: String = ""
    var isGitRepository: Bool = true
    var availableAgents: [String] = []
    /// Maps agent display name (`CLITool.displayName`) to its unattended launch arguments (`fullAccessArgs`).
    var agentFullAccessArgs: [String: [String]] = [:]
    /// nil when GitHub CLI authentication was not probed; false when confirmed unavailable.
    var ghAuthenticated: Bool? = nil
    /// Known configured deployment environment names (empty when unknown/unconfigured).
    var deploymentEnvironments: [String] = []
    /// Scenario IDs whose QA review/login/environment cannot be prepared, mapped to the missing prerequisite reason.
    var missingQAEvidenceSources: [String: String] = [:]
    /// Steps with `asksFirst == true` that already have an explicit approval recorded.
    var availableApprovalStepIDs: Set<UUID> = []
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

/// What the person has chosen on top of the approved plan that changes what is feasible.
struct CockpitOwnerChoices: Equatable, Sendable {
    /// The levers the person switched off (DEC-028).
    var cuts = CockpitLiveSwitches()
    /// The person confirmed the data-changing actions of a production QA run.
    var productionConfirmed = false
}

/// Pre-launch feasibility validation against launch profile, target workspace, effective controls, and prerequisites (REQ-001).
enum CockpitFeasibility {
    static func evaluate(plan: CockpitPlan, startingAt rawStart: Int = 0, environment: CockpitFeasibilityEnvironment,
                         choices: CockpitOwnerChoices = CockpitOwnerChoices(), now: Date = Date()) -> CockpitFeasibilityReport {
        let start = min(max(0, rawStart), plan.steps.count)
        var issues = unavailableOutcomeIssues(plan) + conflictIssues(plan)
        // Per-step checks ONLY from `start..<plan.steps.count`, leaving earlier prerequisites unverified (DEC-031).
        for index in start..<plan.steps.count {
            let check = CockpitFeasibilityStepCheck(plan: plan, index: index, environment: environment, choices: choices)
            issues += check.issues(reportingWorkspace: index == start)
        }
        return CockpitFeasibilityReport(issues: issues, startingStep: start, checkedAt: now, workspacePath: environment.workspacePath)
    }

    /// Plan-level unavailable outcomes declared by the planner.
    /// Only hard-block when the planner could not produce executable steps (explanation-only infeasible plan).
    /// When the plan already has valid steps working around those exclusions, they are already disclosed in the
    /// Unavailable outcomes section and must not falsely block launch.
    private static func unavailableOutcomeIssues(_ plan: CockpitPlan) -> [CockpitFeasibilityIssue] {
        guard plan.steps.isEmpty else { return [] }
        return plan.unavailableOutcomes.enumerated().compactMap { offset, unavailable in
            let trimmed = unavailable.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let alt = offset < plan.alternatives.count ? plan.alternatives[offset].trimmingCharacters(in: .whitespacesAndNewlines) : nil
            return CockpitFeasibilityIssue(
                id: "plan:unavailable:\(offset)",
                stepID: nil,
                stepTitle: nil,
                kind: .unavailableOutcome,
                mandatory: true,
                outcome: trimmed,
                missingPrerequisite: "Executable plan steps",
                reason: "No feasible execution steps could be proposed for this outcome.",
                alternative: (alt?.isEmpty == false) ? alt : nil
            )
        }
    }

    /// Unacknowledged managed delivery conflicts.
    private static func conflictIssues(_ plan: CockpitPlan) -> [CockpitFeasibilityIssue] {
        guard let feature = plan.feature, !feature.conflictsAcknowledged else { return [] }
        return feature.conflicts.enumerated().map { offset, conflict in
            CockpitFeasibilityIssue(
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
            )
        }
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

        let needsGitHub = plan.steps.contains(where: \.needsGitHub)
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

extension CockpitStep {
    /// The step reads or changes something on GitHub.
    var needsGitHub: Bool { kind == .pullRequest || kind == .checks || kind == .merge || kind == .release || verifiesCI }
}
