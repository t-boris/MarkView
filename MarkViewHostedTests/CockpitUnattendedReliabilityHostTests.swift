import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// Verification of `reliable-unattended-co-pilot-runs` (REQ-001 through REQ-005, DEC-027, DEC-030, DEC-031, DEC-032):
/// pre-launch feasibility validation, explicit delegation of equivalent substitutions, selected-step blocker confirmation,
/// multi-remedy autonomous recovery, actionable pause handoffs, worktree-aware evidence resumption,
/// interruption reconciliation (auto-continue while MarkView stays open vs explicit owner decision after close),
/// and verified completion retaining failure & recovery history.
@MainActor
final class CockpitUnattendedReliabilityHostTests: XCTestCase {
    private func env(
        workspace: String = "/tmp/project",
        isGit: Bool = true,
        agents: [String] = ["Codex", "Claude Code"],
        fullAccess: [String: [String]] = ["Codex": ["--dangerously-bypass-approvals-and-sandbox"], "Claude Code": ["--dangerously-skip-permissions"]],
        ghAuthenticated: Bool? = true,
        deploymentEnvironments: [String] = [],
        missingQA: [String: String] = [:]
    ) -> CockpitFeasibilityEnvironment {
        CockpitFeasibilityEnvironment(
            workspacePath: workspace,
            isGitRepository: isGit,
            availableAgents: agents,
            agentFullAccessArgs: fullAccess,
            ghAuthenticated: ghAuthenticated,
            deploymentEnvironments: deploymentEnvironments,
            missingQAEvidenceSources: missingQA
        )
    }

    private func step(
        _ title: String,
        agent: String = "Codex",
        assignment: String? = nil,
        condition: String? = nil,
        prerequisite: Bool = false,
        kind: CockpitStepKind? = nil,
        recovery: CockpitStepRecovery? = nil,
        prerequisites: [CockpitStepPrerequisite]? = nil
    ) -> CockpitStep {
        CockpitStep(
            title: title,
            agent: agent,
            assignment: assignment ?? "Perform \(title)",
            completionCondition: condition ?? "\(title) verified",
            isPrerequisite: prerequisite,
            kind: kind,
            recovery: recovery,
            prerequisites: prerequisites
        )
    }

    private func makePlan(
        steps: [CockpitStep],
        controls: CockpitControls = CockpitControls(),
        criteria: [String] = ["All checks pass"],
        unavailable: [String] = [],
        alternatives: [String] = [],
        feature: CockpitFeatureContext? = nil
    ) -> CockpitPlan {
        var plan = CockpitPlan(
            goal: "Ship feature unattended",
            controls: controls,
            scenarios: [],
            steps: steps,
            successCriteria: criteria,
            unavailableOutcomes: unavailable,
            alternatives: alternatives,
            productionQA: nil
        )
        plan.feature = feature
        return plan
    }

    // MARK: REQ-001 — Validate feasibility before launch (DEC-027, DEC-031)

    func testBugFilingDisabledWithBugRecordStepIdentifiesBlockerAndPermittedAlternative() {
        var controls = CockpitControls()
        controls.fileBugs = false
        let bugStep = step(
            "Audit and file bugs",
            assignment: "Inspect checkout and call markview_create_bug for every defect found.",
            condition: "Every defect has a MarkView bug record.",
            prerequisite: true
        )
        let plan = makePlan(steps: [bugStep], controls: controls)
        let report = CockpitFeasibility.evaluate(plan: plan, startingAt: 0, environment: env())

        XCTAssertTrue(report.hasMandatoryBlockers)
        let blocker = try? XCTUnwrap(report.mandatoryBlockers.first)
        XCTAssertEqual(blocker?.stepID, bugStep.id)
        XCTAssertEqual(blocker?.kind, .controlConflict)
        XCTAssertEqual(blocker?.controlFix, .enableFileBugs)
        XCTAssertTrue(blocker?.missingPrerequisite.contains("File bugs") == true)
        XCTAssertNotNil(blocker?.alternative)
        XCTAssertTrue(report.isBlocked(startingAt: 0, blockersConfirmed: false))
        XCTAssertTrue(report.isBlocked(startingAt: 0, blockersConfirmed: true), "step 0 always blocks mandatory blockers")
        XCTAssertNil(CockpitApproval(plan: plan, productionConfirmed: false, feasibility: report, startingStep: 0, blockersConfirmed: true))
    }

    func testUnavailableOutcomesOnExecutablePlanDoNotFalselyBlockAndUnverifiedPrerequisitesAreAdvisories() throws {
        // Planner disclaimers in unavailableOutcomes must NOT block a plan that already has valid executable steps.
        let conditionalStep = step(
            "Release and deploy",
            prerequisite: true,
            prerequisites: [
                CockpitStepPrerequisite(kind: .approval, name: "ACH verification", available: nil, reason: "Will be checked in step 1"),
                CockpitStepPrerequisite(kind: .account, name: "Confirmed missing prod token", available: false, reason: "Token absent")
            ]
        )
        let executablePlan = makePlan(
            steps: [step("Inventory", prerequisite: true), conditionalStep],
            unavailable: ["Deployment outside prod is disabled", "New QA scenarios are disabled"],
            alternatives: ["Use existing scenarios"]
        )
        let report = CockpitFeasibility.evaluate(plan: executablePlan, startingAt: 0, environment: env())
        XCTAssertEqual(report.mandatoryBlockers.count, 1, "only confirmed unavailable prerequisite blocks; unavailableOutcomes disclosures and unverified checks do not")
        XCTAssertEqual(report.mandatoryBlockers.first?.missingPrerequisite, "Confirmed missing prod token")
        XCTAssertEqual(report.mandatoryBlockers.first?.prerequisiteIndex, 1)
        XCTAssertEqual(report.advisories.count, 1)
        XCTAssertEqual(report.advisories.first?.missingPrerequisite, "ACH verification")

        // Marking the confirmed prerequisite ready clears the blocker.
        var resolvedPlan = executablePlan
        resolvedPlan.steps[1].prerequisites?[1].available = true
        let afterMarkReady = CockpitFeasibility.evaluate(plan: resolvedPlan, startingAt: 0, environment: env())
        XCTAssertTrue(afterMarkReady.mandatoryBlockers.isEmpty)

        // Explanation-only infeasible plan (no executable steps) still blocks on unavailableOutcomes.
        let infeasibleOnly = makePlan(steps: [], unavailable: ["Nothing can run"], alternatives: ["Enable controls"])
        let infeasibleReport = CockpitFeasibility.evaluate(plan: infeasibleOnly, startingAt: 0, environment: env())
        XCTAssertEqual(infeasibleReport.mandatoryBlockers.count, 1)
        XCTAssertEqual(infeasibleReport.mandatoryBlockers.first?.kind, .unavailableOutcome)

        // Parser maps status: unverified -> nil, unavailable -> false, available -> true.
        let rawPlan: [String: Any] = [
            "title": "Sample",
            "scenarios": [],
            "steps": [[
                "title": "Deploy",
                "agent": "Codex",
                "model": "",
                "assignment": "Deploy",
                "completionCondition": "Deployed",
                "isPrerequisite": true,
                "qaScenarioID": "",
                "prerequisites": [
                    ["kind": "approval", "name": "Conditional gate", "status": "unverified", "reason": "Checked at step 1"],
                    ["kind": "account", "name": "Missing token", "status": "unavailable", "reason": "Confirmed missing"],
                    ["kind": "tool", "name": "git", "status": "available"]
                ]
            ]],
            "successCriteria": ["Done"],
            "unavailableOutcomes": [],
            "alternatives": []
        ]
        let parsed = try CockpitPlanning.parse(rawPlan, goal: "Deploy", controls: CockpitControls(), availableAgents: ["Codex"])
        let parsedPrereqs = try XCTUnwrap(parsed.steps.first?.prerequisites)
        XCTAssertEqual(parsedPrereqs.count, 3)
        XCTAssertNil(parsedPrereqs[0].available)
        XCTAssertEqual(parsedPrereqs[1].available, false)
        XCTAssertEqual(parsedPrereqs[2].available, true)
    }

    func testMandatoryLateStepMissingApprovalAccountEnvironmentOrEvidenceIsNamedBeforeLaunch() {
        let early = step("Prepare branch", prerequisite: true)
        let late = step(
            "Broker qualification",
            assignment: "Run read-only broker qualification.",
            condition: "Broker qualification evidence recorded.",
            prerequisite: true,
            prerequisites: [
                CockpitStepPrerequisite(kind: .approval, name: "Read-only broker qualification authorization", available: false, reason: "Requires account owner authorization"),
                CockpitStepPrerequisite(kind: .evidence, name: "Redacted broker export", available: false, reason: "Not attached in workspace")
            ]
        )
        let prStep = step("Open PR", prerequisite: true, kind: .pullRequest)
        let plan = makePlan(steps: [early, late, prStep])
        let report = CockpitFeasibility.evaluate(plan: plan, startingAt: 0, environment: env(ghAuthenticated: false))

        let kinds = Set(report.mandatoryBlockers.map(\.kind))
        XCTAssertTrue(kinds.contains(.missingApproval))
        XCTAssertTrue(kinds.contains(.missingEvidence))
        XCTAssertTrue(kinds.contains(.missingAccount))
        XCTAssertTrue(report.mandatoryBlockers.contains { $0.missingPrerequisite.contains("broker qualification authorization") || $0.missingPrerequisite.contains("Read-only broker qualification authorization") })
        XCTAssertTrue(report.mandatoryBlockers.contains { $0.outcome.contains("Broker qualification evidence recorded") })
    }

    func testSelectedStepLaunchAllowsUnverifiedEarlierPrerequisitesAndRequiresExplicitBlockerConfirmation() throws {
        let step1 = step("Missing early prereq", prerequisite: true, prerequisites: [
            CockpitStepPrerequisite(kind: .environment, name: "Early staging DB", available: false)
        ])
        let step2 = step("Late blocked step", prerequisite: true, prerequisites: [
            CockpitStepPrerequisite(kind: .account, name: "External sandbox account", available: false)
        ])
        let plan = makePlan(steps: [step1, step2], criteria: ["Criterion A"])

        // Starting from step 0 sees both step 1 and step 2 blockers and cannot launch even if confirmed.
        let fromStart = CockpitFeasibility.evaluate(plan: plan, startingAt: 0, environment: env())
        XCTAssertEqual(fromStart.mandatoryBlockers.count, 2)
        XCTAssertNil(CockpitApproval(plan: plan, productionConfirmed: false, feasibility: fromStart, startingStep: 0, blockersConfirmed: true))

        // Starting from step 2 (index 1) leaves step 1 unverified, discloses step 2 blocker, blocks without confirmation,
        // and allows launch after explicit confirmation with completion criteria and permissions unchanged (DEC-031).
        let fromSelected = CockpitFeasibility.evaluate(plan: plan, startingAt: 1, environment: env())
        XCTAssertEqual(fromSelected.mandatoryBlockers.count, 1)
        XCTAssertEqual(fromSelected.mandatoryBlockers.first?.stepID, step2.id)
        XCTAssertTrue(fromSelected.isBlocked(startingAt: 1, blockersConfirmed: false))
        XCTAssertNil(CockpitApproval(plan: plan, productionConfirmed: false, feasibility: fromSelected, startingStep: 1, blockersConfirmed: false))

        let confirmed = try XCTUnwrap(
            CockpitApproval(plan: plan, productionConfirmed: false, feasibility: fromSelected, startingStep: 1, blockersConfirmed: true)
        )
        XCTAssertTrue(confirmed.blockersConfirmed)
        XCTAssertEqual(confirmed.disclosedBlockers.map(\.stepID), [step2.id])
        XCTAssertTrue(confirmed.permits(plan))

        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: confirmed, at: 1))
        XCTAssertEqual(run.disclosedBlockers?.map(\.stepID), [step2.id])
        XCTAssertEqual(run.plan.successCriteria, ["Criterion A"])
        XCTAssertEqual(run.plan.controls, plan.controls)
    }

    func testDelegationScopeLimitsAndExplicitOptInAtPlanApproval() throws {
        XCTAssertFalse(CockpitSubstitutionDelegation.scopeSummary.isEmpty)
        XCTAssertGreaterThanOrEqual(CockpitSubstitutionDelegation.limitsSummary.count, 4)

        let plan = makePlan(steps: [step("Implement", prerequisite: true), step("Verify")])
        let defaultApproval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
        XCTAssertFalse(defaultApproval.delegatedSubstitutions, "delegation must default to off unless explicitly granted")

        let delegatedApproval = try XCTUnwrap(
            CockpitApproval(plan: plan, productionConfirmed: false, delegatedSubstitutions: true, substitutionLimit: 2)
        )
        XCTAssertTrue(delegatedApproval.delegatedSubstitutions)
        XCTAssertEqual(delegatedApproval.substitutionLimit, 2)
    }

    // MARK: REQ-002 — Recover autonomously within approved limits (DEC-027)

    func testRecoveryDiagnosisProposesDifferentAuthorizedRemedyWithinLimitsAndStopsOnExternalAuth() {
        var controls = CockpitControls()
        controls.fixBugs = true
        let ciStep = step(
            "CI is green",
            assignment: "Verify CI passes.",
            condition: "CI checks pass.",
            prerequisite: true,
            kind: .checks,
            recovery: CockpitStepRecovery(
                assignment: "Fix failing unit test on feature branch",
                maxAttempts: 2,
                alternateAssignments: ["Run architecture lint locally and repair lint violations on feature branch"]
            )
        )
        let plan = makePlan(steps: [ciStep], controls: controls)

        let first = CockpitRecoveryPlanner.diagnose(
            step: ciStep, plan: plan, failureDetail: "architecture-lint failed", neededInput: nil,
            attemptsUsed: 1, maxAttempts: 2, triedRemedies: ["Fix failing unit test on feature branch"]
        )
        guard case .tryRemedy(let assignment, _) = first else {
            return XCTFail("Expected alternate authorized remedy, got \(first)")
        }
        XCTAssertTrue(assignment.contains("lint"))

        // Already tried that alternate remedy and attempts exhausted -> pause for owner.
        let exhausted = CockpitRecoveryPlanner.diagnose(
            step: ciStep, plan: plan, failureDetail: "lint still fails", neededInput: "Check lint baseline",
            attemptsUsed: 2, maxAttempts: 2, triedRemedies: ["Fix failing unit test on feature branch", assignment]
        )
        guard case .pauseForOwner(let cause, _, let externalAuth) = exhausted else {
            return XCTFail("Expected pauseForOwner when attempts exhausted")
        }
        XCTAssertEqual(cause, .needsInput)
        XCTAssertFalse(externalAuth)

        // External authorization stays with the authorized person even with attempts remaining.
        let extAuth = CockpitRecoveryPlanner.diagnose(
            step: ciStep, plan: plan, failureDetail: "Broker qualification requires read-only authorization", neededInput: "Approve broker access",
            attemptsUsed: 0, maxAttempts: 2, triedRemedies: []
        )
        guard case .pauseForOwner(let authCause, _, let isExternal) = extAuth else {
            return XCTFail("Expected externalAuthorization pause")
        }
        XCTAssertEqual(authCause, .externalAuthorization)
        XCTAssertTrue(isExternal)
    }

    func testDelegatedSubstitutionValidatorEnforcesDelegationPermissionsCriteriaAndProductionQAGates() throws {
        var controls = CockpitControls()
        controls.fileBugs = false
        controls.fixBugs = false
        let s1 = step("Implement", agent: "Codex", prerequisite: true)
        let s2 = step("Verify", agent: "Claude Code")
        let approvedPlan = makePlan(steps: [s1, s2], controls: controls, criteria: ["Tests pass"])

        // Without explicit delegation: rejected.
        let noDelegation = try XCTUnwrap(CockpitApproval(plan: approvedPlan, productionConfirmed: false, delegatedSubstitutions: false))
        let candidate = CockpitRecoveryPlanner.substituteAgent(in: approvedPlan, stepIndex: 0, newAgent: "Claude Code")
        let rejectedNoDelegation = CockpitSubstitutionValidator.validate(
            candidate: candidate, replacing: approvedPlan, approval: noDelegation,
            fromStepIndex: 0, reason: "Codex unavailable", evidence: "Binary missing", environment: env()
        )
        XCTAssertEqual(rejectedNoDelegation, .failure(.delegationNotGranted))

        // With explicit delegation: valid equivalent substitute is accepted.
        let withDelegation = try XCTUnwrap(CockpitApproval(plan: approvedPlan, productionConfirmed: false, delegatedSubstitutions: true, substitutionLimit: 2))
        let accepted = CockpitSubstitutionValidator.validate(
            candidate: candidate, replacing: approvedPlan, approval: withDelegation,
            fromStepIndex: 0, reason: "Codex unavailable", evidence: "Binary missing", environment: env()
        )
        guard case .success(let newApproval) = accepted else {
            return XCTFail("Expected valid equivalent substitution to pass: \(accepted)")
        }
        XCTAssertTrue(newApproval.permits(candidate))

        // Widening permissions (enabling fileBugs) is rejected.
        var widened = candidate
        widened.controls.fileBugs = true
        let rejectedWiden = CockpitSubstitutionValidator.validate(
            candidate: widened, replacing: approvedPlan, approval: withDelegation,
            fromStepIndex: 0, reason: "Enable bugs", evidence: "Needed", environment: env()
        )
        guard case .failure(.permissionsWidened) = rejectedWiden else {
            return XCTFail("Expected permissionsWidened rejection, got \(rejectedWiden)")
        }

        // Changing completion criteria is rejected.
        var alteredCriteria = candidate
        alteredCriteria.successCriteria = ["Weaker check"]
        let rejectedCriteria = CockpitSubstitutionValidator.validate(
            candidate: alteredCriteria, replacing: approvedPlan, approval: withDelegation,
            fromStepIndex: 0, reason: "Relax", evidence: "Too hard", environment: env()
        )
        XCTAssertEqual(rejectedCriteria, .failure(.criteriaChanged))

        // Introducing/altering production QA requires separate owner approval.
        var prodQA = candidate
        prodQA.productionQA = CockpitProductionQA(exactPlan: "Run prod", dataChangingActions: ["Delete"])
        let rejectedProdQA = CockpitSubstitutionValidator.validate(
            candidate: prodQA, replacing: approvedPlan, approval: withDelegation,
            fromStepIndex: 0, reason: "Add prod QA", evidence: "Extra check", environment: env()
        )
        guard case .failure(.qaOrProductionConfirmationRequired) = rejectedProdQA else {
            return XCTFail("Expected qaOrProductionConfirmationRequired rejection, got \(rejectedProdQA)")
        }

        // Applying the accepted substitution records what changed and why in the same run, keeping prior results intact.
        var run = CockpitRun(plan: approvedPlan)
        XCTAssertTrue(run.start(approval: withDelegation, at: 0))
        XCTAssertTrue(run.completeCurrent(passed: true, detail: "Step 1 done", build: "b1"))
        let record = CockpitSubstitutionRecord(
            at: Date(),
            replacedStepIDs: [s2.id],
            replacedStepTitles: [s2.title],
            newStepIDs: [candidate.steps[1].id],
            newStepTitles: [candidate.steps[1].title],
            reason: "Switched agent after outage",
            evidence: "CLI exited with status 1",
            fromStepIndex: 1,
            priorFingerprint: "old",
            newFingerprint: "new"
        )
        XCTAssertTrue(run.applyDelegatedSubstitution(record, plan: candidate, approval: newApproval, at: 1, explanation: "Continuing at step 2 with substitute."))
        XCTAssertEqual(run.substitutions?.count, 1)
        XCTAssertEqual(run.results.first?.plan, approvedPlan, "prior results keep original plan association")
        XCTAssertEqual(run.results.first?.build, "b1", "prior results keep original build association")
        XCTAssertEqual(run.steps[0].status, .passed, "supported prior step is preserved")
        XCTAssertTrue(run.events?.contains(where: { $0.kind == .substituted }) == true)
    }

    // MARK: REQ-003 — Make pauses actionable

    func testPauseHandoffIdentifiesStepCauseTriedActionsNeededActionAndPreservedWork() throws {
        let s1 = step("Prepare checkout", prerequisite: true)
        let s2 = step(
            "Broker qualification",
            prerequisite: true,
            recovery: CockpitStepRecovery(assignment: "Attempt automatic credential lookup", maxAttempts: 1)
        )
        let plan = makePlan(steps: [s1, s2])
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: approval, at: 0))
        XCTAssertTrue(run.completeCurrent(passed: true, detail: "Checkout ready", build: "rev1"))
        XCTAssertTrue(run.completeCurrent(passed: false, detail: "Missing read-only broker qualification authorization", build: "", neededInput: "Grant read-only broker authorization or attach redacted evidence"))
        XCTAssertTrue(run.completeCurrent(passed: false, detail: "No cached authorization token found", build: "", neededInput: "Grant read-only broker authorization or attach redacted evidence", recoveryAttempt: 1))

        XCTAssertEqual(run.status, .paused)
        let handoff = run.effectivePauseHandoff
        XCTAssertEqual(handoff.stepID, s2.id)
        XCTAssertEqual(handoff.stepNumber, 2)
        XCTAssertEqual(handoff.stepTitle, "Broker qualification")
        XCTAssertEqual(handoff.cause, .externalAuthorization)
        XCTAssertTrue(handoff.externalAuthorizationRequired)
        XCTAssertEqual(handoff.preservedPassedSteps, 1)
        XCTAssertTrue(handoff.triedActions.contains { $0.contains("Step attempt 1") })
        XCTAssertTrue(handoff.triedActions.contains { $0.contains("Recovery attempt 1") })
        XCTAssertTrue(handoff.neededAction.contains("broker authorization"))
        XCTAssertTrue(handoff.recommendedActions.contains(.supplyInputAndRetry) || handoff.recommendedActions.contains(.retryStep))
        XCTAssertTrue(handoff.recommendedActions.contains(.openPlanForReview))
    }

    // MARK: REQ-004 — Resume from valid evidence (DEC-032)

    func testWorktreeAwareDeliveryProbeEvaluatesFeatureWorktreeInsteadOfMainCheckout() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("cockpit-worktree-\(UUID().uuidString)", isDirectory: true)
        let mainRepo = base.appendingPathComponent("main-repo", isDirectory: true)
        let worktree = base.appendingPathComponent("feat-worktree", isDirectory: true)
        try FileManager.default.createDirectory(at: mainRepo, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        func git(_ args: [String], in dir: URL) async throws -> String {
            let res = await GitHubClient.execute(args, in: dir, git: true, timeout: 15)
            XCTAssertEqual(res.status, 0, "git \(args.joined(separator: " ")) failed: \(res.stderr)")
            return res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        _ = try await git(["init", "-b", "main"], in: mainRepo)
        _ = try await git(["config", "user.name", "Test"], in: mainRepo)
        _ = try await git(["config", "user.email", "test@example.com"], in: mainRepo)
        try "hello".write(to: mainRepo.appendingPathComponent("file.txt"), atomically: true, encoding: .utf8)
        _ = try await git(["add", "."], in: mainRepo)
        _ = try await git(["commit", "-m", "Initial"], in: mainRepo)
        _ = try await git(["worktree", "add", "-b", "feat/worktree-sample", worktree.path], in: mainRepo)
        try "feature work".write(to: worktree.appendingPathComponent("feature.txt"), atomically: true, encoding: .utf8)
        _ = try await git(["add", "."], in: worktree)
        _ = try await git(["commit", "-m", "Feature commit"], in: worktree)
        let worktreeHead = try await git(["rev-parse", "HEAD"], in: worktree)
        let mainBranch = try await git(["rev-parse", "--abbrev-ref", "HEAD"], in: mainRepo)
        XCTAssertEqual(mainBranch, "main", "main checkout stays on main")

        // Probe from mainRepo for branch feat/worktree-sample: must resolve the linked worktree!
        let delivery = await CockpitDeliveryProbe.probe(root: mainRepo, branch: "feat/worktree-sample")
        XCTAssertEqual(delivery.currentBranch, "feat/worktree-sample")
        XCTAssertEqual(delivery.head, worktreeHead)
        XCTAssertEqual(URL(fileURLWithPath: delivery.checkoutPath ?? "").standardizedFileURL.resolvingSymlinksInPath().path,
                       worktree.standardizedFileURL.resolvingSymlinksInPath().path)

        // Build a managed run where steps 0..1 already passed at worktreeHead: continuation must NOT rewind to step 0!
        var checklist = DefinitionOfDone(items: DefinitionOfDone.builtIn)
        for i in checklist.items.indices { checklist.items[i].mode = .skip }
        if let idx = checklist.items.firstIndex(where: { $0.id == "branch" }) { checklist.items[idx].mode = .require }
        if let idx = checklist.items.firstIndex(where: { $0.id == "tests" }) { checklist.items[idx].mode = .require }
        let feature = CockpitFeatureContext(
            slug: "worktree-sample", title: "Worktree Sample", folder: "docs/features/worktree-sample",
            branch: "feat/worktree-sample", done: checklist, mandatory: [], worktreePath: worktree.path
        )
        let composed = CockpitManagedRun.compose(
            work: [step("Implement work")], criteria: ["Done"], feature: feature,
            implementer: "Codex", reviewer: "Claude Code", delegation: []
        )
        let plan = makePlan(steps: composed.steps, criteria: composed.criteria, feature: feature)
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: approval, at: 0))
        XCTAssertTrue(run.completeCurrent(passed: true, detail: "On branch", build: worktreeHead))
        XCTAssertTrue(run.completeCurrent(passed: true, detail: "Implemented", build: worktreeHead))
        run.updateManaged({ $0.revisions[plan.steps[0].id.uuidString] = worktreeHead; $0.revisions[plan.steps[1].id.uuidString] = worktreeHead })

        let continuation = CockpitContinuationPlan.make(run: run, delivery: delivery)
        XCTAssertEqual(continuation.continuationIndex, 2, "must resume at tests (step 3), NOT rewind to step 1 (branch)")
        XCTAssertTrue(continuation.explanation.contains("feat/worktree-sample"))
        XCTAssertEqual(continuation.preservedSteps.count, 2)
    }

    func testInterruptionReconciliationAutoContinuesWhileOpenAndRequiresOwnerDecisionAfterAppCloseOrUnknownOutcome() throws {
        var checklist = DefinitionOfDone(items: DefinitionOfDone.builtIn)
        for i in checklist.items.indices { checklist.items[i].mode = .skip }
        let feature = CockpitFeatureContext(slug: "recon", title: "Recon", folder: "docs/features/recon", branch: "feat/recon", done: checklist, mandatory: [])
        let prStep = step("Open PR", prerequisite: true, kind: .pullRequest)
        let finalStep = step("Final check", prerequisite: true, kind: .final)
        let plan = makePlan(steps: [prStep, finalStep], feature: feature)
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))

        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: approval, at: 0))
        run.prepareAfterRestart(reason: "Transient disconnect", appClosed: false)

        // Case 1: External evidence confirms interrupted PR step actually completed -> auto-continue while MarkView stays open (DEC-032).
        var completedDelivery = CockpitDeliveryEvidence(head: "abc123", currentBranch: "feat/recon", branchExists: true, github: true)
        completedDelivery.pullRequest = .init(number: 42, url: "https://example.invalid/42", state: "OPEN", headSHA: "abc123", mergeCommit: nil)
        let completedOutcome = CockpitReconciliation.reconcile(
            step: prStep, stepIndex: 0, run: run, beforeSnapshot: nil, afterSnapshot: nil, delivery: completedDelivery
        )
        guard case .completedVerified(let ev, _) = completedOutcome else {
            return XCTFail("Expected completedVerified, got \(completedOutcome)")
        }
        XCTAssertTrue(ev.contains("#42"))

        let openDecision = CockpitReconciliation.decide(
            outcome: completedOutcome, run: run, stepIndex: 0, appClosed: false, approval: approval
        )
        guard case .autoContinueCompleted(let nextIndex, _, _) = openDecision else {
            return XCTFail("Expected autoContinueCompleted while MarkView stays open, got \(openDecision)")
        }
        XCTAssertEqual(nextIndex, 1)

        // Case 2: Same verified outcome, EXCEPT MarkView closed -> MUST require explicit owner decision (DEC-032 AC #8)!
        let closedDecision = CockpitReconciliation.decide(
            outcome: completedOutcome, run: run, stepIndex: 0, appClosed: true, approval: approval
        )
        guard case .requireOwnerDecision(let closedReason, _) = closedDecision else {
            return XCTFail("Expected requireOwnerDecision when MarkView closed, got \(closedDecision)")
        }
        XCTAssertTrue(closedReason.contains("MarkView closed"))

        // Case 3: Interrupted operation left NO local/external effects -> auto-retry once while open (AC #6).
        let cleanSnap = CockpitStepAudit.Snapshot(isGitRepository: true, head: "abc123", files: ["a.swift": "h1"], scenarios: [])
        let noPRDelivery = CockpitDeliveryEvidence(head: "abc123", currentBranch: "feat/recon", branchExists: true, github: true)
        let cleanOutcome = CockpitReconciliation.reconcile(
            step: prStep, stepIndex: 0, run: run, beforeSnapshot: cleanSnap, afterSnapshot: cleanSnap, delivery: noPRDelivery, preStepDelivery: noPRDelivery
        )
        guard case .noEffectsVerified = cleanOutcome else {
            return XCTFail("Expected noEffectsVerified, got \(cleanOutcome)")
        }
        let retryDecision = CockpitReconciliation.decide(
            outcome: cleanOutcome, run: run, stepIndex: 0, appClosed: false, approval: approval, reconciliationRetriesUsed: 0
        )
        guard case .autoContinueRetry(let retryIndex, _) = retryDecision else {
            return XCTFail("Expected autoContinueRetry for verified clean slate, got \(retryDecision)")
        }
        XCTAssertEqual(retryIndex, 0)

        // Case 4: Dirty files / moved HEAD -> outcome unknown -> MUST pause and require owner decision (AC #7).
        let dirtySnap = CockpitStepAudit.Snapshot(isGitRepository: true, head: "def456", files: ["a.swift": "h2"], scenarios: [])
        let unknownOutcome = CockpitReconciliation.reconcile(
            step: prStep, stepIndex: 0, run: run, beforeSnapshot: cleanSnap, afterSnapshot: dirtySnap, delivery: noPRDelivery
        )
        guard case .unknown(_, let effects) = unknownOutcome else {
            return XCTFail("Expected unknown when HEAD and files changed, got \(unknownOutcome)")
        }
        XCTAssertFalse(effects.isEmpty)
        let unknownDecision = CockpitReconciliation.decide(
            outcome: unknownOutcome, run: run, stepIndex: 0, appClosed: false, approval: approval
        )
        guard case .requireOwnerDecision = unknownDecision else {
            return XCTFail("Expected requireOwnerDecision for unknown outcome, got \(unknownDecision)")
        }
    }

    // MARK: REQ-005 — Verify completion (DEC-030)

    func testVerifiedRecoveryAfterContinuingIndependentWorkFinishesSuccessfullyAndRetainsHistory() throws {
        let qa = step("Discovery QA", prerequisite: false)
        let independent = step("Docs audit", prerequisite: false)
        let fix = step("Fix QA finding", prerequisite: false)
        let finalCheck = step("Final verification", prerequisite: true)
        let plan = makePlan(steps: [qa, independent, fix, finalCheck], criteria: ["Checkout works", "Docs accurate"])
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))

        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: approval, at: 0))

        // Step 1 fails (non-prerequisite), run records failure and continues independent work (Step 2).
        let qaProgress = CockpitProgress(passNumber: 1, activity: "QA failed", scenarioCoverage: [], bugs: ["BUG-901"], fixes: [], latestChange: "", blockers: [], buildLogPath: nil)
        XCTAssertTrue(run.completeCurrent(passed: false, detail: "Checkout failed: BUG-901", build: "b1", progress: qaProgress, continuedAfterFailure: true))
        XCTAssertTrue(run.completeCurrent(passed: true, detail: "Docs audited", build: "b1"))
        XCTAssertTrue(run.completeCurrent(passed: true, detail: "Fixed BUG-901", build: "b2"))

        // Final verification confirms all criteria with evidence AND explicitly confirms resolution of Step 1 / BUG-901.
        let finalProgress = CockpitProgress(
            passNumber: 1,
            activity: "All criteria verified",
            scenarioCoverage: [],
            bugs: [],
            fixes: ["BUG-901"],
            latestChange: "Verified fix",
            blockers: [],
            buildLogPath: nil,
            criteriaResults: [
                CockpitCriterionResult(criterion: "Checkout works", met: true, evidence: "E2E checkout test passed on b2"),
                CockpitCriterionResult(criterion: "Docs accurate", met: true, evidence: "Docs audit passed")
            ],
            resolvedFailures: ["Discovery QA", "BUG-901"]
        )
        XCTAssertTrue(run.recordProgress(finalProgress, stepID: finalCheck.id))
        XCTAssertTrue(run.completeCurrent(passed: true, detail: "Verified complete", build: "b2", progress: finalProgress))

        XCTAssertEqual(run.status, .finished)
        let verdict = run.completionVerdict
        XCTAssertEqual(verdict.status, .succeeded, "verified recovery must finish successfully even after continuing independent work (DEC-030)")
        XCTAssertTrue(verdict.unresolvedFailures.isEmpty)
        XCTAssertEqual(verdict.resolvedFailures.count, 1)
        XCTAssertEqual(verdict.resolvedFailures.first?.stepTitle, "Discovery QA")
        XCTAssertEqual(CockpitRunPhase(run: run, coordinator: nil), .finished)
        // History retains both original failure and recovery.
        XCTAssertTrue(run.results.contains { $0.stepID == qa.id && !$0.passed })
        XCTAssertTrue(run.results.contains { $0.stepID == finalCheck.id && $0.passed })
    }

    func testUnmetCriterionOrUnresolvedFailureShowsIncompleteOrFailedOutcomeAndIdentifiesRemainingItems() throws {
        let qa = step("Discovery QA", prerequisite: false)
        let finalCheck = step("Final verification", prerequisite: true)
        let plan = makePlan(steps: [qa, finalCheck], criteria: ["Checkout works", "Performance target met"])
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))

        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: approval, at: 0))
        XCTAssertTrue(run.completeCurrent(passed: false, detail: "Checkout broken", build: "b1", continuedAfterFailure: true))
        let partialProgress = CockpitProgress(
            passNumber: 1, activity: "Checked", scenarioCoverage: [], bugs: [], fixes: [], latestChange: "", blockers: [], buildLogPath: nil,
            criteriaResults: [
                CockpitCriterionResult(criterion: "Checkout works", met: false, evidence: "Still broken"),
                CockpitCriterionResult(criterion: "Performance target met", met: true, evidence: "")
            ]
        )
        XCTAssertTrue(run.recordProgress(partialProgress, stepID: finalCheck.id))
        XCTAssertTrue(run.completeCurrent(passed: true, detail: "Ended", build: "b1", progress: partialProgress))

        let verdict = run.completionVerdict
        XCTAssertEqual(verdict.status, .failed)
        XCTAssertEqual(verdict.unresolvedFailures.count, 1)
        XCTAssertFalse(verdict.unmetCriteria.isEmpty)
        XCTAssertFalse(verdict.missingEvidence.isEmpty)
        XCTAssertFalse(verdict.remainingItems.isEmpty)
        XCTAssertEqual(CockpitRunPhase(run: run, coordinator: nil), .finishedWithFailures)
    }

    // MARK: Live & Historical Run Telemetry

    func testTelemetryClassifiesWorkCategoriesAggregatesTokensRequestsCostAndPersistsPerStep() throws {
        let designStep = step("Architecture & spec design", agent: "Claude Code")
        let codingStep = step("Implement checkout service", agent: "Codex")
        let testStep = step("Run automated tests", agent: "Codex", kind: .tests)
        let reviewStep = step("Independent review", agent: "Claude Code", kind: .review)
        let fixStep = step("Fix review findings", agent: "Codex", kind: .fix)
        let deployStep = step("Release and deploy", agent: "Codex", kind: .release)

        XCTAssertEqual(CockpitWorkCategory.classify(designStep), .design)
        XCTAssertEqual(CockpitWorkCategory.classify(codingStep), .coding)
        XCTAssertEqual(CockpitWorkCategory.classify(testStep), .testing)
        XCTAssertEqual(CockpitWorkCategory.classify(reviewStep), .review)
        XCTAssertEqual(CockpitWorkCategory.classify(fixStep), .fixing)
        XCTAssertEqual(CockpitWorkCategory.classify(deployStep), .delivery)

        let plan = makePlan(steps: [designStep, codingStep, testStep, reviewStep, fixStep, deployStep])
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: approval, at: 0, now: t0))
        XCTAssertTrue(run.completeCurrent(passed: true, detail: "Designed", build: "b1", now: t0.addingTimeInterval(120)))
        XCTAssertTrue(run.completeCurrent(passed: true, detail: "Coded", build: "b2", now: t0.addingTimeInterval(420)))

        let eventsByAgent: [String: [UsageEvent]] = [
            "Claude Code": [
                UsageEvent(date: t0.addingTimeInterval(30), tokens: 12_000, costUSD: 0.18, inputTokens: 8_000, outputTokens: 2_000, cachedTokens: 2_000),
                UsageEvent(date: t0.addingTimeInterval(90), tokens: 8_000, costUSD: 0.12, inputTokens: 5_000, outputTokens: 1_500, cachedTokens: 1_500)
            ],
            "Codex": [
                UsageEvent(date: t0.addingTimeInterval(200), tokens: 50_000, costUSD: nil, inputTokens: 30_000, outputTokens: 10_000, cachedTokens: 10_000),
                UsageEvent(date: t0.addingTimeInterval(350), tokens: 30_000, costUSD: nil, inputTokens: 20_000, outputTokens: 5_000, cachedTokens: 5_000),
                // Live running step (step 3: testStep, running at t0+420..t0+480)
                UsageEvent(date: t0.addingTimeInterval(450), tokens: 10_000, costUSD: nil, inputTokens: 7_000, outputTokens: 2_000, cachedTokens: 1_000)
            ]
        ]

        let liveTelemetry = CockpitRunTelemetry.build(
            run: run,
            live: true,
            now: t0.addingTimeInterval(480),
            eventsByAgent: eventsByAgent,
            logSupportedAgents: ["Claude Code", "Codex"]
        )

        XCTAssertEqual(liveTelemetry.modelRequests, 5)
        XCTAssertEqual(liveTelemetry.totalTokens, 110_000)
        XCTAssertEqual(liveTelemetry.inputTokens, 70_000)
        XCTAssertEqual(liveTelemetry.outputTokens, 20_500)
        XCTAssertEqual(liveTelemetry.cachedTokens, 19_500)
        XCTAssertEqual(liveTelemetry.totalCostUSD ?? 0, 0.30, accuracy: 0.0001)
        XCTAssertTrue(liveTelemetry.untrackedAgents.isEmpty)

        let codingRow = try XCTUnwrap(liveTelemetry.byCategory.first { $0.category == .coding })
        XCTAssertEqual(codingRow.tokens, 80_000)
        XCTAssertEqual(codingRow.requests, 2)
        XCTAssertEqual(codingRow.durationSeconds, 300, accuracy: 0.1)

        let designRow = try XCTUnwrap(liveTelemetry.byCategory.first { $0.category == .design })
        XCTAssertEqual(designRow.tokens, 20_000)
        XCTAssertEqual(designRow.requests, 2)

        // Persisting step telemetry keeps historical numbers even when live logs are no longer passed.
        for stepTelemetry in liveTelemetry.byStep.values {
            run.recordStepTelemetry(stepTelemetry)
        }
        let encoded = try JSONEncoder().encode(run)
        let decoded = try JSONDecoder().decode(CockpitRun.self, from: encoded)
        let historical = CockpitRunTelemetry.build(run: decoded, live: false, now: t0.addingTimeInterval(900), eventsByAgent: [:])
        XCTAssertEqual(historical.modelRequests, 5)
        XCTAssertEqual(historical.totalTokens, 110_000)
        XCTAssertEqual(CockpitRunTelemetry.formatTokens(1_420_000), "1.42M")
        XCTAssertEqual(CockpitRunTelemetry.formatTokens(48_500), "48.5K")
        XCTAssertEqual(CockpitRunTelemetry.formatCost(0.3), "$0.30")
    }

    func testInterruptedRunPreservesRealReasonPassedStepsAndIgnoresQASummaryDrift() throws {
        let step1 = CockpitStep(title: "Inventory issues", agent: "Claude Code", assignment: "Inventory", completionCondition: "Done")
        let step2 = CockpitStep(title: "Run dev scenario", agent: "Claude Code", assignment: "Run QA", completionCondition: "Done")
        let step3 = CockpitStep(title: "Fix issues", agent: "Claude Code", assignment: "Fix", completionCondition: "Done")
        let plan = CockpitPlan(
            goal: "Resolve issues on dev",
            controls: CockpitControls(),
            scenarios: [],
            steps: [step1, step2, step3],
            successCriteria: ["Done"],
            unavailableOutcomes: [],
            alternatives: []
        )
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: approval, at: 0))
        XCTAssertTrue(run.complete(stepID: step1.id, passed: true, detail: "Inventory complete", build: ""))

        let actualCause = "The approved QA plan changed; review and approve the new plan."
        run.prepareAfterRestart(reason: actualCause, appClosed: false)

        XCTAssertEqual(run.waitingReason, actualCause)
        XCTAssertEqual(run.steps[1].status, .interrupted)
        XCTAssertEqual(run.steps[1].detail, actualCause)
        let handoff = run.effectivePauseHandoff
        XCTAssertEqual(handoff.causeSummary, actualCause)
        XCTAssertTrue(handoff.recommendedActions.contains(.retryStep))
        XCTAssertTrue(handoff.recommendedActions.contains(.openPlanForReview))
        XCTAssertTrue(handoff.recommendedActions.contains(.endRun))

        // Continuing from step 2 (retry) or step 3 (skip) keeps previously passed step 1 as passed.
        var retried = run
        XCTAssertTrue(retried.continueAfterInterruption(plan: plan, approval: approval, at: 1))
        XCTAssertEqual(retried.steps[0].status, .passed)
        XCTAssertEqual(retried.steps[1].status, .running)

        var skipped = run
        XCTAssertTrue(skipped.continueAfterInterruption(plan: plan, approval: approval, at: 2))
        XCTAssertEqual(skipped.steps[0].status, .passed)
        XCTAssertEqual(skipped.steps[1].status, .skipped)
        XCTAssertEqual(skipped.steps[2].status, .running)

        // QA executable plan match ignores non-executable summary/timestamp drift in exactPlan.
        let approvedReview = CockpitQAReview(
            scenarioID: "scenario", targetID: "development", fingerprint: "abc123",
            production: false, exactPlan: "{\"updated\":1}", dataChangingActions: [], productionConfirmationRequired: false
        )
        let refreshedSummaryReview = CockpitQAReview(
            scenarioID: "scenario", targetID: "development", fingerprint: "abc123",
            production: false, exactPlan: "{\"updated\":2,\"summary\":\"new\"}", dataChangingActions: [], productionConfirmationRequired: false
        )
        let changedFingerprintReview = CockpitQAReview(
            scenarioID: "scenario", targetID: "development", fingerprint: "def456",
            production: false, exactPlan: "{\"updated\":2}", dataChangingActions: [], productionConfirmationRequired: false
        )
        XCTAssertTrue(approvedReview.matchesApprovedExecutablePlan(refreshedSummaryReview))
        XCTAssertFalse(approvedReview.matchesApprovedExecutablePlan(changedFingerprintReview))
    }

    func testCockpitMarkdownParserHandlesHeadingsListsTablesCodeBlocksAndEscapedPipes() {
        let report = """
        STEP RESULT: PASSED. Read-only inventory.

        ## ACCESS CHECKS
        - `gh auth status`: YES
        - Working tree: clean

        ## A. OPEN MARKVIEW BUGS (2)
        | ID | Title | Classification |
        |---|---|---|
        | BUG-741 | Test packages (`a | b`) | needs data change |
        | BUG-750 | Category \\| locale | wont-fix |

        1. First action
        2. Second action

        > Supervisor note

        ```bash
        git status --short
        ```
        """

        let blocks = CockpitMarkdownBlock.parse(report)
        XCTAssertEqual(blocks.count, 8)
        XCTAssertEqual(blocks[0], .paragraph("STEP RESULT: PASSED. Read-only inventory."))
        XCTAssertEqual(blocks[1], .heading(level: 2, text: "ACCESS CHECKS"))
        XCTAssertEqual(blocks[2], .bulletList(["`gh auth status`: YES", "Working tree: clean"]))
        XCTAssertEqual(blocks[3], .heading(level: 2, text: "A. OPEN MARKVIEW BUGS (2)"))
        XCTAssertEqual(blocks[4], .table(
            headers: ["ID", "Title", "Classification"],
            rows: [
                ["BUG-741", "Test packages (`a | b`)", "needs data change"],
                ["BUG-750", "Category | locale", "wont-fix"],
            ]
        ))
        XCTAssertEqual(blocks[5], .orderedList([
            .init(number: "1", text: "First action"),
            .init(number: "2", text: "Second action"),
        ]))
        XCTAssertEqual(blocks[6], .blockquote("Supervisor note"))
        XCTAssertEqual(blocks[7], .codeBlock(language: "bash", code: "git status --short"))
    }

    @MainActor func testHumanReadableTemporalReasonRunContextNoteAndQAPreflight() async throws {
        let raw = "activity error (type: cockpit.run-step, scheduledEventID: 15, startedEventID: 16, identity: 17627@Boris-Studio.local@): host: The approved QA plan changed; review and approve the new plan."
        XCTAssertEqual(
            CockpitExecution.humanReadableReason(raw),
            "The approved QA plan changed; review and approve the new plan."
        )
        XCTAssertEqual(CockpitExecution.humanReadableReason("Simple reason"), "Simple reason")

        let startedAt = Date(timeIntervalSince1970: 1_796_279_056) // 2026-12-03T06:24:16Z
        let contextNote = CockpitAgentAttempt.runContextNote(
            startedAt: startedAt,
            skippedSteps: ["Step 2: Run package scenario on dev as baseline"],
            isFinalStep: true
        )
        XCTAssertTrue(contextNote.contains("Run started at (UTC): 2026-12-03T06:24:16Z"))
        XCTAssertTrue(contextNote.contains("Steps explicitly skipped by the owner: Step 2: Run package scenario on dev as baseline"))
        XCTAssertTrue(contextNote.contains("already fixed on the default branch"))

        // QA preflight check catches stale scenario.json on disk before running the step agent.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cockpit-preflight-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let node = QANode(id: "check", kind: .check, title: "Check", detail: "Check", changesData: .no, api: QAAPIRequest(path: "/health"))
        var scenario = QAScenario(
            id: "dev-smoke", title: "Dev Smoke", goal: "Check dev", appKind: .api,
            apps: [QAApp(id: "app", name: "App")],
            targets: [QATarget(id: "dev", kind: .development, name: "Dev", locations: ["app": QALocation(url: "https://dev.example.com")])],
            actors: [QAActor(id: "client", name: "Client", app: "app", createTestAccount: false)],
            nodes: [node], start: node.id,
            created: startedAt, updated: startedAt
        )
        scenario.selected = scenario.enumerateBranches().branches.map(\.id)
        try QAStore.saveScenario(scenario, root: root)

        let review = try CockpitQAReviewBuilder.make(scenario: scenario, targetID: "dev", savedLogins: [])
        let qaStep = CockpitStep(title: "Run QA", agent: "Claude Code", assignment: "Run QA", completionCondition: "Done", qaScenarioID: scenario.id)
        let verifyStep = CockpitStep(title: "Verify", agent: "Claude Code", assignment: "Verify", completionCondition: "Done")
        var plan = CockpitPlan(
            goal: "Test", controls: CockpitControls(), scenarios: [scenario.id], steps: [qaStep, verifyStep],
            successCriteria: ["Done"], unavailableOutcomes: [], alternatives: []
        )
        plan.qaReviews = [review]

        let cleanResult = await CockpitQAAttempt.preflightCheck(root: root, plan: plan, scenarioID: scenario.id, productionConfirmed: false, savedLogins: [])
        XCTAssertNil(cleanResult)

        // Mutate executable node on disk and confirm preflight catches it immediately.
        scenario.nodes[0].detail = "Updated health check assertion"
        try QAStore.saveScenario(scenario, root: root)
        let staleResult = await CockpitQAAttempt.preflightCheck(root: root, plan: plan, scenarioID: scenario.id, productionConfirmed: false, savedLogins: [])
        XCTAssertNotNil(staleResult)
        XCTAssertTrue(staleResult?.contains("changed on disk") == true, staleResult ?? "")

        // Planner system prompt keeps plans proportional and QA opt-in without self-contradictory QA assignments.
        XCTAssertTrue(CockpitPlanning.systemPrompt.contains("Keep the plan minimal and proportional"))
        XCTAssertTrue(CockpitPlanning.systemPrompt.contains("never attach a QA scenario merely because one exists"))
        XCTAssertTrue(CockpitPlanning.systemPrompt.contains("do not instruct the agent to manually run the scenario steps"))
    }
}
