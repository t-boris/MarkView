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

    /// A step that never started stood for 2 h 24 min until its terminal was closed by hand (BUG-148). An attempt's quiet time
    /// counts from the later of its last call and its last output; an agent that took its step and then goes quiet, with a
    /// silent terminal as well, is asked first and interrupted only when the question brings no call (DEC-041).
    func testAStepThatWentQuietIsAskedAndThenInterrupted() {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        func minutes(_ value: Double) -> Date { start.addingTimeInterval(value * 60) }
        let untouched = CockpitStepPulse(started: start)
        XCTAssertEqual(untouched.quiet(now: minutes(144), lastOutput: nil), 144 * 60, "the 2 h 24 min of the real run")
        // Output older than the attempt (the shell's banner before the agent was given the step) does not make it older.
        XCTAssertEqual(untouched.quiet(now: minutes(5), lastOutput: minutes(-3)), 5 * 60)

        var working = CockpitStepPulse(started: start)
        working.noteCall(at: start)
        // Nothing printed, no further call: not ended at the threshold, asked.
        XCTAssertNil(working.interruption(now: minutes(20), lastOutput: nil))
        XCTAssertTrue(working.reminderDue(now: minutes(20)))
        working.noteReminder(at: minutes(20))
        XCTAssertNil(working.interruption(now: minutes(39.9), lastOutput: minutes(20)))
        XCTAssertEqual(working.interruption(now: minutes(40), lastOutput: minutes(20)),
                       "The agent stopped reporting: it made no call to MarkView for 40 minutes, 20 of them after Cockpit asked for a report in its terminal.")
        // A long step that reports is never interrupted.
        var reporting = CockpitStepPulse(started: start)
        for minute in stride(from: 0.0, through: 600, by: 15) {
            reporting.noteCall(at: minutes(minute))
            XCTAssertFalse(reporting.reminderDue(now: minutes(minute + 14)))
            XCTAssertNil(reporting.interruption(now: minutes(minute + 14), lastOutput: nil))
        }
        XCTAssertEqual(CockpitRun.silenceThreshold, 20 * 60)
    }

    /// An agent that never took its assignment (it was pasted into a start-up question and lost) has made no call to
    /// MarkView. With a silent terminal it is restarted after 3 minutes; with a terminal that keeps printing (an idle Codex
    /// repaints its screen) after 20, because a screen is no evidence of work before the first call (BUG-150).
    func testAnAgentThatNeverTookItsAssignmentIsRestarted() {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        func minutes(_ value: Double) -> Date { start.addingTimeInterval(value * 60) }
        let idle = CockpitStepPulse(started: start)

        // Silent terminal (Claude Code at an empty prompt): the last thing printed was the CLI's start-up screen.
        XCTAssertNil(idle.interruption(now: minutes(3.4), lastOutput: minutes(0.5)))
        XCTAssertEqual(idle.interruption(now: minutes(3.5), lastOutput: minutes(0.5)),
                       "The agent did not start on its assignment: 3 minutes after it was given the step it had made no call to MarkView and nothing was printed in its terminal.")
        XCTAssertNotNil(idle.interruption(now: minutes(3), lastOutput: nil))

        // Repainting terminal (an idle Codex): output a second ago, still no call.
        XCTAssertNil(idle.interruption(now: minutes(19.9), lastOutput: minutes(19.89)))
        XCTAssertEqual(idle.interruption(now: minutes(20), lastOutput: minutes(19.99)),
                       "The agent did not start on its assignment: it made no call to MarkView in the 20 minutes since it was given the step.")

        // The slowest real first call (17 minutes, terminal at work) is left alone, and so is everything after a first call.
        XCTAssertNil(idle.interruption(now: minutes(17.1), lastOutput: minutes(17.09)))
        var started = idle
        started.noteCall(at: minutes(17.1))
        XCTAssertNil(started.interruption(now: minutes(25), lastOutput: minutes(24.9)))
        XCTAssertNil(started.interruption(now: minutes(30), lastOutput: minutes(17.2)), "13 minutes of quiet after a call is under the limit")
        XCTAssertEqual(CockpitRun.startSilenceThreshold, 3 * 60)
    }

    /// An agent that took its step and then makes no call to MarkView is asked once in its terminal for a report, whatever
    /// its screen prints (an idle Codex repaints for ever); it is interrupted only when the question brings no call either,
    /// and a call clears the question so a later silence is asked about again (DEC-041).
    func testAnAgentThatStoppedReportingIsAskedBeforeItIsInterrupted() throws {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        func minutes(_ value: Double) -> Date { start.addingTimeInterval(value * 60) }
        var pulse = CockpitStepPulse(started: start)

        // Before the first call the question is never asked: that case is restarted (BUG-150).
        XCTAssertFalse(pulse.reminderDue(now: minutes(19)))
        pulse.noteCall(at: minutes(1))
        XCTAssertFalse(pulse.reminderDue(now: minutes(20.9)))
        XCTAssertTrue(pulse.reminderDue(now: minutes(21)), "20 minutes after its last call")
        // A repainting screen keeps the attempt alive, and does not stand for a report.
        XCTAssertNil(pulse.interruption(now: minutes(21), lastOutput: minutes(20.99)))

        pulse.noteReminder(at: minutes(21))
        XCTAssertFalse(pulse.reminderDue(now: minutes(30)), "asked once per silence")
        XCTAssertNil(pulse.interruption(now: minutes(40.9), lastOutput: minutes(40.89)))
        XCTAssertEqual(pulse.interruption(now: minutes(41), lastOutput: minutes(40.99)),
                       "The agent stopped reporting: it made no call to MarkView for 40 minutes, 20 of them after Cockpit asked for a report in its terminal.")

        // An agent at work answers with a report: the question is settled, and the next silence is asked about again.
        pulse.noteCall(at: minutes(24))
        XCTAssertNil(pulse.remindedAt)
        XCTAssertNil(pulse.interruption(now: minutes(43), lastOutput: minutes(42.99)))
        XCTAssertTrue(pulse.reminderDue(now: minutes(44)))

        // A command that ended is not asked anything: its terminal is a shell.
        pulse.noteShell(inForeground: true)
        pulse.noteShell(inForeground: true)
        XCTAssertFalse(pulse.reminderDue(now: minutes(60)))
        XCTAssertEqual(CockpitRun.reminderAnswerThreshold, 20 * 60)

        // The run's timeline says that the agent was asked; a run that is not running notes nothing.
        let plan = makePlan(steps: [step("One")])
        var run = CockpitRun(plan: plan)
        run.noteReminder(minutes: 20)
        XCTAssertFalse((run.events ?? []).contains { $0.kind == .note })
        XCTAssertTrue(run.start(approval: try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false)), at: 0))
        run.noteReminder(minutes: 20, stepID: plan.steps[0].id)
        let events: [CockpitRunEvent] = run.events ?? []
        let noted: CockpitRunEvent = try XCTUnwrap(events.last)
        XCTAssertEqual(noted.kind, .note)
        XCTAssertEqual(noted.stepID, plan.steps[0].id.uuidString)
        XCTAssertEqual(noted.text, "No call to MarkView from the step's agent for 20 minutes: Cockpit asked it in its terminal to report or to complete the step.")
    }

    /// An agent command that ended without a report (its CLI refused to start, its update failed, a start-up question was
    /// answered "exit") is noticed by its terminal being back at the shell, and the pause quotes the screen (BUG-149).
    func testAnAgentCommandThatEndedIsInterruptedWithWhatItsTerminalShowed() {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var pulse = CockpitStepPulse(started: start)
        let soon = start.addingTimeInterval(40)

        // Not known (command or assignment still on its way) and a program in the foreground: nothing.
        pulse.noteShell(inForeground: nil)
        pulse.noteShell(inForeground: false)
        XCTAssertNil(pulse.interruption(now: soon, lastOutput: soon))
        // One check at the shell is the moment before the typed command starts; a program after it resets the count.
        pulse.noteShell(inForeground: true)
        XCTAssertFalse(pulse.agentEnded)
        pulse.noteShell(inForeground: false)
        pulse.noteShell(inForeground: true)
        XCTAssertNil(pulse.interruption(now: soon, lastOutput: soon))
        // Two in a row: the command is gone, whatever the terminal printed a moment ago.
        pulse.noteShell(inForeground: true)
        let reason = pulse.interruption(now: soon, lastOutput: soon)
        XCTAssertEqual(reason, "The agent's command ended and left its terminal at the shell prompt without reporting a result.")

        let screen = "\n  Trust this folder?  \n\n /tmp/new-project\n❯ No, exit\n  Yes, I trust this folder\n" + String(repeating: "x", count: 400) + "\n%  \n"
        let quoted = CockpitStepPulse.reason(reason ?? "", screen: screen)
        XCTAssertTrue(quoted.hasPrefix((reason ?? "") + " The terminal's last lines:\nTrust this folder?\n/tmp/new-project\n❯ No, exit\nYes, I trust this folder\n"))
        XCTAssertTrue(quoted.hasSuffix(String(repeating: "x", count: 160) + "\n%"), "long lines are cut, empty ones dropped")
        XCTAssertEqual(CockpitStepPulse.reason("Reason.", screen: nil), "Reason.", "a terminal that was never shown has no screen")
        XCTAssertEqual(CockpitStepPulse.reason("Reason.", screen: " \n\n"), "Reason.")
        let many = (1...20).map { "line \($0)" }.joined(separator: "\n")
        XCTAssertEqual(CockpitStepPulse.reason("R.", screen: many).components(separatedBy: "\n").count, 9, "the reason and the last eight lines")
    }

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
        XCTAssertNil(CockpitApproval(plan: plan, productionConfirmed: false, review: CockpitLaunchReview(blockersConfirmed: true, feasibility: report)))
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
        XCTAssertNil(CockpitApproval(plan: plan, productionConfirmed: false, review: CockpitLaunchReview(blockersConfirmed: true, feasibility: fromStart)))

        // Starting from step 2 (index 1) leaves step 1 unverified, discloses step 2 blocker, blocks without confirmation,
        // and allows launch after explicit confirmation with completion criteria and permissions unchanged (DEC-031).
        let fromSelected = CockpitFeasibility.evaluate(plan: plan, startingAt: 1, environment: env())
        XCTAssertEqual(fromSelected.mandatoryBlockers.count, 1)
        XCTAssertEqual(fromSelected.mandatoryBlockers.first?.stepID, step2.id)
        XCTAssertTrue(fromSelected.isBlocked(startingAt: 1, blockersConfirmed: false))
        XCTAssertNil(CockpitApproval(plan: plan, productionConfirmed: false, review: CockpitLaunchReview(startingStep: 1, feasibility: fromSelected)))

        let confirmed = try XCTUnwrap(
            CockpitApproval(plan: plan, productionConfirmed: false, review: CockpitLaunchReview(startingStep: 1, blockersConfirmed: true, feasibility: fromSelected))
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
            CockpitApproval(plan: plan, productionConfirmed: false, delegation: CockpitSubstitutionDelegation(allowed: true, maxSubstitutions: 2))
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

        let first = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: ciStep,
            plan: plan,
            failure: CockpitFailureReport(detail: "architecture-lint failed", neededInput: nil),
            attempts: CockpitAttemptBudget(used: 1, max: 2, tried: ["Fix failing unit test on feature branch"])
        ))
        guard case .tryRemedy(let assignment, _) = first else {
            return XCTFail("Expected alternate authorized remedy, got \(first)")
        }
        XCTAssertTrue(assignment.contains("lint"))

        // Already tried that alternate remedy and attempts exhausted -> pause for owner.
        let exhausted = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: ciStep,
            plan: plan,
            failure: CockpitFailureReport(detail: "lint still fails", neededInput: "Check lint baseline"),
            attempts: CockpitAttemptBudget(used: 2, max: 2, tried: ["Fix failing unit test on feature branch", assignment])
        ))
        guard case .pauseForOwner(let cause, _, let externalAuth) = exhausted else {
            return XCTFail("Expected pauseForOwner when attempts exhausted")
        }
        XCTAssertEqual(cause, .needsInput)
        XCTAssertFalse(externalAuth)

        // External authorization stays with the authorized person even with attempts remaining.
        let extAuth = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: ciStep,
            plan: plan,
            failure: CockpitFailureReport(detail: "Broker qualification requires read-only authorization", neededInput: "Approve broker access"),
            attempts: CockpitAttemptBudget(used: 0, max: 2, tried: [])
        ))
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
        let noDelegation = try XCTUnwrap(CockpitApproval(plan: approvedPlan, productionConfirmed: false, delegation: CockpitSubstitutionDelegation(allowed: false)))
        let candidate = CockpitRecoveryPlanner.substituteAgent(in: approvedPlan, stepIndex: 0, newAgent: "Claude Code")
        let rejectedNoDelegation = CockpitSubstitutionValidator.validate(CockpitSubstitutionProposal(
            candidate: candidate,
            approvedPlan: approvedPlan,
            approval: noDelegation,
            fromStepIndex: 0,
            reason: "Codex unavailable",
            evidence: "Binary missing",
            environment: env()
        ))
        XCTAssertEqual(rejectedNoDelegation, .failure(.delegationNotGranted))

        // With explicit delegation: valid equivalent substitute is accepted.
        let withDelegation = try XCTUnwrap(CockpitApproval(plan: approvedPlan, productionConfirmed: false, delegation: CockpitSubstitutionDelegation(allowed: true, maxSubstitutions: 2)))
        let accepted = CockpitSubstitutionValidator.validate(CockpitSubstitutionProposal(
            candidate: candidate,
            approvedPlan: approvedPlan,
            approval: withDelegation,
            fromStepIndex: 0,
            reason: "Codex unavailable",
            evidence: "Binary missing",
            environment: env()
        ))
        guard case .success(let newApproval) = accepted else {
            return XCTFail("Expected valid equivalent substitution to pass: \(accepted)")
        }
        XCTAssertTrue(newApproval.permits(candidate))

        // Widening permissions (enabling fileBugs) is rejected.
        var widened = candidate
        widened.controls.fileBugs = true
        let rejectedWiden = CockpitSubstitutionValidator.validate(CockpitSubstitutionProposal(
            candidate: widened,
            approvedPlan: approvedPlan,
            approval: withDelegation,
            fromStepIndex: 0,
            reason: "Enable bugs",
            evidence: "Needed",
            environment: env()
        ))
        guard case .failure(.permissionsWidened) = rejectedWiden else {
            return XCTFail("Expected permissionsWidened rejection, got \(rejectedWiden)")
        }

        // Changing completion criteria is rejected.
        var alteredCriteria = candidate
        alteredCriteria.successCriteria = ["Weaker check"]
        let rejectedCriteria = CockpitSubstitutionValidator.validate(CockpitSubstitutionProposal(
            candidate: alteredCriteria,
            approvedPlan: approvedPlan,
            approval: withDelegation,
            fromStepIndex: 0,
            reason: "Relax",
            evidence: "Too hard",
            environment: env()
        ))
        XCTAssertEqual(rejectedCriteria, .failure(.criteriaChanged))

        // Introducing/altering production QA requires separate owner approval.
        var prodQA = candidate
        prodQA.productionQA = CockpitProductionQA(exactPlan: "Run prod", dataChangingActions: ["Delete"])
        let rejectedProdQA = CockpitSubstitutionValidator.validate(CockpitSubstitutionProposal(
            candidate: prodQA,
            approvedPlan: approvedPlan,
            approval: withDelegation,
            fromStepIndex: 0,
            reason: "Add prod QA",
            evidence: "Extra check",
            environment: env()
        ))
        guard case .failure(.qaOrProductionConfirmationRequired) = rejectedProdQA else {
            return XCTFail("Expected qaOrProductionConfirmationRequired rejection, got \(rejectedProdQA)")
        }

        // Applying the accepted substitution records what changed and why in the same run, keeping prior results intact.
        var run = CockpitRun(plan: approvedPlan)
        XCTAssertTrue(run.start(approval: withDelegation, at: 0))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Step 1 done", build: "b1")))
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
        XCTAssertTrue(run.applyDelegatedSubstitution(.init(record: record, plan: candidate, approval: newApproval, step: 1, explanation: "Continuing at step 2 with substitute.")))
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
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Checkout ready", build: "rev1")))
        XCTAssertTrue(run.completeCurrent(.init(passed: false, detail: "Missing read-only broker qualification authorization", build: "", neededInput: "Grant read-only broker authorization or attach redacted evidence")))
        XCTAssertTrue(run.completeCurrent(.init(passed: false, detail: "No cached authorization token found", build: "", neededInput: "Grant read-only broker authorization or attach redacted evidence", recoveryAttempt: 1)))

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
        XCTAssertTrue(handoff.recommendedActions.contains(.retryStep))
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
            agents: CockpitManagedAgents(implementer: "Codex", reviewer: "Claude Code", delegation: [])
        )
        let plan = makePlan(steps: composed.steps, criteria: composed.criteria, feature: feature)
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: approval, at: 0))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "On branch", build: worktreeHead)))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Implemented", build: worktreeHead)))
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
        let completedOutcome = CockpitReconciliation.reconcile(CockpitInterruption(
            step: prStep,
            stepIndex: 0,
            run: run,
            beforeSnapshot: nil,
            afterSnapshot: nil,
            delivery: completedDelivery
        ))
        guard case .completedVerified(let ev, _) = completedOutcome else {
            return XCTFail("Expected completedVerified, got \(completedOutcome)")
        }
        XCTAssertTrue(ev.contains("#42"))

        let openDecision = CockpitReconciliation.decide(
            outcome: completedOutcome,
            resumption: CockpitResumption(run: run, stepIndex: 0, appClosed: false, approval: approval)
        )
        guard case .autoContinueCompleted(let nextIndex, _, _) = openDecision else {
            return XCTFail("Expected autoContinueCompleted while MarkView stays open, got \(openDecision)")
        }
        XCTAssertEqual(nextIndex, 1)

        // Case 2: Same verified outcome, EXCEPT MarkView closed -> MUST require explicit owner decision (DEC-032 AC #8)!
        let closedDecision = CockpitReconciliation.decide(
            outcome: completedOutcome,
            resumption: CockpitResumption(run: run, stepIndex: 0, appClosed: true, approval: approval)
        )
        guard case .requireOwnerDecision(let closedReason, _) = closedDecision else {
            return XCTFail("Expected requireOwnerDecision when MarkView closed, got \(closedDecision)")
        }
        XCTAssertTrue(closedReason.contains("MarkView closed"))

        // Case 3: Interrupted operation left NO local/external effects -> auto-retry once while open (AC #6).
        let cleanSnap = CockpitStepAudit.Snapshot(isGitRepository: true, head: "abc123", files: ["a.swift": "h1"], scenarios: [])
        let noPRDelivery = CockpitDeliveryEvidence(head: "abc123", currentBranch: "feat/recon", branchExists: true, github: true)
        let cleanOutcome = CockpitReconciliation.reconcile(CockpitInterruption(
            step: prStep,
            stepIndex: 0,
            run: run,
            beforeSnapshot: cleanSnap,
            afterSnapshot: cleanSnap,
            delivery: noPRDelivery,
            preStepDelivery: noPRDelivery
        ))
        guard case .noEffectsVerified = cleanOutcome else {
            return XCTFail("Expected noEffectsVerified, got \(cleanOutcome)")
        }
        let retryDecision = CockpitReconciliation.decide(
            outcome: cleanOutcome,
            resumption: CockpitResumption(run: run, stepIndex: 0, appClosed: false, approval: approval, reconciliationRetriesUsed: 0)
        )
        guard case .autoContinueRetry(let retryIndex, _) = retryDecision else {
            return XCTFail("Expected autoContinueRetry for verified clean slate, got \(retryDecision)")
        }
        XCTAssertEqual(retryIndex, 0)

        // Case 4: Dirty files / moved HEAD -> outcome unknown -> MUST pause and require owner decision (AC #7).
        let dirtySnap = CockpitStepAudit.Snapshot(isGitRepository: true, head: "def456", files: ["a.swift": "h2"], scenarios: [])
        let unknownOutcome = CockpitReconciliation.reconcile(CockpitInterruption(
            step: prStep,
            stepIndex: 0,
            run: run,
            beforeSnapshot: cleanSnap,
            afterSnapshot: dirtySnap,
            delivery: noPRDelivery
        ))
        guard case .unknown(_, let effects) = unknownOutcome else {
            return XCTFail("Expected unknown when HEAD and files changed, got \(unknownOutcome)")
        }
        XCTAssertFalse(effects.isEmpty)
        let unknownDecision = CockpitReconciliation.decide(
            outcome: unknownOutcome,
            resumption: CockpitResumption(run: run, stepIndex: 0, appClosed: false, approval: approval)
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
        XCTAssertTrue(run.completeCurrent(.init(passed: false, detail: "Checkout failed: BUG-901", build: "b1", progress: qaProgress, continuedAfterFailure: true)))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Docs audited", build: "b1")))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Fixed BUG-901", build: "b2")))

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
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Verified complete", build: "b2", progress: finalProgress)))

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
        XCTAssertTrue(run.completeCurrent(.init(passed: false, detail: "Checkout broken", build: "b1", continuedAfterFailure: true)))
        let partialProgress = CockpitProgress(
            passNumber: 1, activity: "Checked", scenarioCoverage: [], bugs: [], fixes: [], latestChange: "", blockers: [], buildLogPath: nil,
            criteriaResults: [
                CockpitCriterionResult(criterion: "Checkout works", met: false, evidence: "Still broken"),
                CockpitCriterionResult(criterion: "Performance target met", met: true, evidence: "")
            ]
        )
        XCTAssertTrue(run.recordProgress(partialProgress, stepID: finalCheck.id))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Ended", build: "b1", progress: partialProgress)))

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
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Designed", build: "b1"), now: t0.addingTimeInterval(120)))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Coded", build: "b2"), now: t0.addingTimeInterval(420)))

        let eventsByAgent: [String: [UsageEvent]] = [
            "Claude Code": [
                UsageEvent(date: t0.addingTimeInterval(30), tokens: 12_000, costUSD: 0.18, split: .init(input: 8_000, output: 2_000, cached: 2_000)),
                UsageEvent(date: t0.addingTimeInterval(90), tokens: 8_000, costUSD: 0.12, split: .init(input: 5_000, output: 1_500, cached: 1_500))
            ],
            "Codex": [
                UsageEvent(date: t0.addingTimeInterval(200), tokens: 50_000, costUSD: nil, split: .init(input: 30_000, output: 10_000, cached: 10_000)),
                UsageEvent(date: t0.addingTimeInterval(350), tokens: 30_000, costUSD: nil, split: .init(input: 20_000, output: 5_000, cached: 5_000)),
                // Live running step (step 3: testStep, running at t0+420..t0+480)
                UsageEvent(date: t0.addingTimeInterval(450), tokens: 10_000, costUSD: nil, split: .init(input: 7_000, output: 2_000, cached: 1_000))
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
        XCTAssertTrue(run.complete(stepID: step1.id, .init(passed: true, detail: "Inventory complete", build: "")))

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

    // MARK: Continue an Approved Run Until Its Success (REQ-001, DEC-038, DEC-039)

    func testThreeAttemptRemedySequenceTriesFallbackBOnceOnlyWithNewEvidence() throws {
        let primary = "Restart local proxy on port 8080"
        let altA = "Switch to fallback staging port 9090"
        let altB = "Clear stale build cache and rebuild artifacts"
        let prereq = step(
            "Prepare build proxy",
            assignment: "Verify the local build proxy serves artifacts.",
            condition: "Build proxy returns HTTP 200.",
            prerequisite: true,
            recovery: CockpitStepRecovery(
                assignment: primary,
                maxAttempts: 3,
                alternateAssignments: [altA, altB]
            )
        )
        let finalStep = step("Final verification", prerequisite: true)
        let plan = makePlan(steps: [prereq, finalStep], criteria: ["Build proxy returns HTTP 200"])
        let priorFailures = [
            "Port 8080 connection refused",
            "Proxy restart failed; staging port 9090 ready"
        ]

        // Case A: WITH new evidence obtained after both failures supporting fallback B.
        let decisionB = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: prereq,
            plan: plan,
            failure: CockpitFailureReport(
                detail: "Staging port 9090 returned HTTP 500: stale build cache checksum mismatch",
                neededInput: nil,
                priorDetails: priorFailures
            ),
            attempts: CockpitAttemptBudget(used: 2, max: 3, tried: [primary, altA])
        ))
        guard case .tryRemedy(let chosenAssignment, _) = decisionB else {
            return XCTFail("Expected fallback B to be selected when supported by new evidence, got \(decisionB)")
        }
        XCTAssertEqual(chosenAssignment, altB)

        // Once fallback B is already tried, it must NOT be tried again even if an attempt appeared available,
        // nor once attemptsUsed reaches maxAttempts (3).
        let alreadyTriedB = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: prereq,
            plan: plan,
            failure: CockpitFailureReport(
                detail: "Staging port 9090 returned HTTP 500: stale build cache checksum mismatch",
                neededInput: nil,
                priorDetails: priorFailures + ["Staging port 9090 returned HTTP 500: stale build cache checksum mismatch"]
            ),
            attempts: CockpitAttemptBudget(used: 2, max: 3, tried: [primary, altA, altB])
        ))
        guard case .pauseForOwner = alreadyTriedB else {
            return XCTFail("Expected pauseForOwner once fallback B is already tried, got \(alreadyTriedB)")
        }

        let budgetExhausted = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: prereq,
            plan: plan,
            failure: CockpitFailureReport(
                detail: "Cache rebuild failed with missing artifact manifest",
                neededInput: nil,
                priorDetails: priorFailures + ["Staging port 9090 returned HTTP 500: stale build cache checksum mismatch"]
            ),
            attempts: CockpitAttemptBudget(used: 3, max: 3, tried: [primary, altA, altB])
        ))
        guard case .pauseForOwner = budgetExhausted else {
            return XCTFail("Expected pauseForOwner once all 3 attempts are used, got \(budgetExhausted)")
        }

        // Verify the run executes fallback B as attempt 3 and then rechecks the original prerequisite before advancing.
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: approval, at: 0))
        XCTAssertTrue(run.completeCurrent(.init(passed: false, detail: "Port 8080 connection refused", build: "", nextRecoveryPlanned: true)))
        XCTAssertEqual(run.status, .running)
        XCTAssertTrue(run.completeCurrent(.init(passed: false, detail: "Proxy restart failed; staging port 9090 ready", build: "", recoveryAttempt: 1, nextRecoveryPlanned: true)))
        XCTAssertEqual(run.status, .running)
        XCTAssertTrue(run.completeCurrent(.init(passed: false, detail: "Staging port 9090 returned HTTP 500: stale build cache checksum mismatch", build: "", recoveryAttempt: 2, nextRecoveryPlanned: true)))
        XCTAssertEqual(run.status, .running)
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Cleared stale build cache and rebuilt artifacts", build: "b1", recoveryAttempt: 3)))
        XCTAssertEqual(run.status, .running)
        XCTAssertEqual(run.currentIndex, 0, "Passing fallback B must recheck the original prerequisite before advancing")
        XCTAssertEqual(run.steps[0].status, .running)
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Build proxy returned HTTP 200 on recheck", build: "b1")))
        XCTAssertEqual(run.steps[0].status, .passed)
        XCTAssertEqual(run.currentIndex, 1)

        // Case B: WITHOUT new evidence supporting B, even with 1 attempt remaining (attemptsUsed: 2 < 3),
        // Cockpit must pause for owner and MUST NOT attempt fallback B.
        let unsupportedDetails = [
            "Port 8080 connection refused",
            "Still failed; no additional diagnostics",
            "Staging port 9090 timed out waiting for upstream",
            "No new evidence supporting stale build cache cleanup"
        ]
        for detail in unsupportedDetails {
            let decision = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
                step: prereq,
                plan: plan,
                failure: CockpitFailureReport(detail: detail, neededInput: nil, priorDetails: priorFailures),
                attempts: CockpitAttemptBudget(used: 2, max: 3, tried: [primary, altA])
            ))
            guard case .pauseForOwner(let cause, _, let externalAuth) = decision else {
                return XCTFail("Must NOT try fallback B for unsupported failure \"\(detail)\", got \(decision)")
            }
            XCTAssertNotEqual(cause, .externalAuthorization)
            XCTAssertFalse(externalAuth)
        }
    }

    func testNoCredentialsLintFailureStaysOnRepairPathAndRealAuthChallengePausesWithTypedCause() throws {
        var repairControls = CockpitControls()
        repairControls.fixBugs = true

        let ciStep = step(
            "CI is green",
            assignment: "Verify pull request checks pass.",
            condition: "All CI checks pass.",
            prerequisite: true,
            kind: .checks,
            recovery: .ciRepair(branch: "feat/demo")
        )
        let verifyStep = step("Final verification", prerequisite: true)
        let ciPlan = makePlan(steps: [ciStep, verifyStep], controls: repairControls, criteria: ["CI checks pass"])

        // Exact reproduced v7.26.0 failure text: negated credentials statement + lint failure.
        let reproducedDetail = "No credentials are required. The lint check failed."
        XCTAssertFalse(CockpitRecoveryPlanner.requiresExternalAuthorization(reproducedDetail))

        let untypedCIDecision = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: ciStep,
            plan: ciPlan,
            failure: CockpitFailureReport(detail: reproducedDetail, neededInput: nil, cause: nil),
            attempts: CockpitAttemptBudget(used: 0, max: 2, tried: [])
        ))
        guard case .tryRemedy(let untypedAssignment, _) = untypedCIDecision else {
            return XCTFail("Expected repair path for untyped no-credentials lint failure, got \(untypedCIDecision)")
        }
        XCTAssertFalse(untypedAssignment.isEmpty)

        let typedCIDecision = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: ciStep,
            plan: ciPlan,
            failure: CockpitFailureReport(detail: reproducedDetail, neededInput: nil, cause: .lintFailure),
            attempts: CockpitAttemptBudget(used: 0, max: 2, tried: [])
        ))
        guard case .tryRemedy(let typedAssignment, _) = typedCIDecision else {
            return XCTFail("Expected repair path for typed lint_failure, got \(typedCIDecision)")
        }
        XCTAssertFalse(typedAssignment.isEmpty)

        // Non-CI prerequisite step with fixBugs enabled also stays on the repair path (both untyped and typed).
        let localLintStep = step(
            "Run local lint",
            assignment: "Run SwiftLint locally.",
            condition: "Zero SwiftLint warnings.",
            prerequisite: true
        )
        let nonCIPlan = makePlan(steps: [localLintStep, verifyStep], controls: repairControls, criteria: ["Lint passes"])
        let untypedNonCIDecision = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: localLintStep,
            plan: nonCIPlan,
            failure: CockpitFailureReport(detail: reproducedDetail, neededInput: nil, cause: nil),
            attempts: CockpitAttemptBudget(used: 0, max: 2, tried: [])
        ))
        guard case .tryRemedy = untypedNonCIDecision else {
            return XCTFail("Expected untyped non-CI prerequisite lint failure to stay on repair path, got \(untypedNonCIDecision)")
        }

        let nonCIDecision = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: localLintStep,
            plan: nonCIPlan,
            failure: CockpitFailureReport(detail: reproducedDetail, neededInput: nil, cause: .lintFailure),
            attempts: CockpitAttemptBudget(used: 0, max: 2, tried: [])
        ))
        guard case .tryRemedy = nonCIDecision else {
            return XCTFail("Expected typed non-CI prerequisite lint failure to stay on repair path, got \(nonCIDecision)")
        }

        // Source-file code diagnostic naming CredentialsManager.swift with negated auth stays on repair path.
        let sourceDiagnostic = "No authorization needed; swiftlint warning in CredentialsManager.swift"
        XCTAssertFalse(CockpitRecoveryPlanner.requiresExternalAuthorization(sourceDiagnostic))
        let sourceDiagDecision = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: ciStep,
            plan: ciPlan,
            failure: CockpitFailureReport(detail: sourceDiagnostic, neededInput: nil, cause: nil),
            attempts: CockpitAttemptBudget(used: 0, max: 2, tried: [])
        ))
        guard case .tryRemedy = sourceDiagDecision else {
            return XCTFail("Expected repair path for swiftlint diagnostic mentioning CredentialsManager.swift, got \(sourceDiagDecision)")
        }

        // Actual authentication challenge: typed failureCause: .authenticationRequired pauses with one specific request.
        let typedAuthDecision = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: ciStep,
            plan: ciPlan,
            failure: CockpitFailureReport(detail: "Registry returned HTTP 401", neededInput: nil, cause: .authenticationRequired),
            attempts: CockpitAttemptBudget(used: 0, max: 2, tried: [])
        ))
        guard case .pauseForOwner(let typedAuthCause, let typedAuthNeed, let typedExternalAuth) = typedAuthDecision else {
            return XCTFail("Expected pauseForOwner for typed authentication_required, got \(typedAuthDecision)")
        }
        XCTAssertEqual(typedAuthCause, .externalAuthorization)
        XCTAssertTrue(typedExternalAuth)
        XCTAssertFalse(typedAuthNeed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        XCTAssertTrue(typedAuthNeed.contains("Registry returned HTTP 401"))

        // Actual authentication challenge: untyped 401 Unauthorized with explicit neededInput.
        let untypedAuthDecision = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: ciStep,
            plan: ciPlan,
            failure: CockpitFailureReport(
                detail: "GitHub API returned 401 Unauthorized; sign-in required",
                neededInput: "Run gh auth login and retry",
                cause: nil
            ),
            attempts: CockpitAttemptBudget(used: 0, max: 2, tried: [])
        ))
        guard case .pauseForOwner(let untypedAuthCause, let untypedAuthNeed, let untypedExternalAuth) = untypedAuthDecision else {
            return XCTFail("Expected pauseForOwner for untyped 401 challenge, got \(untypedAuthDecision)")
        }
        XCTAssertEqual(untypedAuthCause, .externalAuthorization)
        XCTAssertTrue(untypedExternalAuth)
        XCTAssertEqual(untypedAuthNeed, "Run gh auth login and retry")

        // CockpitPauseHandoff.make(for:) respects StepResult.failureCause even when free text is ambiguous.
        let lintApproval = try XCTUnwrap(CockpitApproval(plan: nonCIPlan, productionConfirmed: false))
        var lintPausedRun = CockpitRun(plan: nonCIPlan)
        XCTAssertTrue(lintPausedRun.start(approval: lintApproval, at: 0))
        XCTAssertTrue(lintPausedRun.completeCurrent(
            .init(passed: false,
            detail: "Lint violation in AuthBanner.swift: login required string exceeded line length",
            build: "",
            failureCause: .lintFailure,
            pauseForOwner: true)
        ))
        lintPausedRun.setPauseHandoff(nil)
        let lintHandoff = CockpitPauseHandoff.make(for: lintPausedRun)
        XCTAssertNotEqual(lintHandoff.cause, .externalAuthorization)
        XCTAssertFalse(lintHandoff.externalAuthorizationRequired)

        var authPausedRun = CockpitRun(plan: nonCIPlan)
        XCTAssertTrue(authPausedRun.start(approval: lintApproval, at: 0))
        XCTAssertTrue(authPausedRun.completeCurrent(
            .init(passed: false,
            detail: "Upstream registry rejected request",
            build: "",
            neededInput: "Authenticate with the package registry and retry",
            failureCause: .authenticationRequired,
            pauseForOwner: true)
        ))
        authPausedRun.setPauseHandoff(nil)
        let authHandoff = CockpitPauseHandoff.make(for: authPausedRun)
        XCTAssertEqual(authHandoff.cause, .externalAuthorization)
        XCTAssertTrue(authHandoff.externalAuthorizationRequired)
        XCTAssertEqual(authHandoff.neededAction, "Authenticate with the package registry and retry")

        // Tool schema and argument parser expose and validate typed failureCause values.
        let completeTool = try XCTUnwrap(ProjectAgentTools.tools.first { $0.name == "markview_cockpit_complete_step" })
        let failureCauseSchema = try XCTUnwrap(completeTool.properties["failureCause"])
        XCTAssertEqual(failureCauseSchema["type"] as? String, "string")
        let schemaEnum = try XCTUnwrap(failureCauseSchema["enum"] as? [String])
        XCTAssertEqual(Set(schemaEnum), Set(CockpitFailureCause.allCases.map(\.rawValue)))
        XCTAssertTrue(schemaEnum.contains("lint_failure"))
        XCTAssertTrue(schemaEnum.contains("authentication_required"))

        XCTAssertEqual(try ProjectToolRunner.cockpitFailureCause(["failureCause": "lint_failure"]), .lintFailure)
        XCTAssertEqual(try ProjectToolRunner.cockpitFailureCause(["failureCause": "authentication_required"]), .authenticationRequired)
        XCTAssertNil(try ProjectToolRunner.cockpitFailureCause([:]))
        XCTAssertNil(try ProjectToolRunner.cockpitFailureCause(["failureCause": ""]))
        XCTAssertNil(try ProjectToolRunner.cockpitFailureCause(["failureCause": "   "]))
        XCTAssertThrowsError(try ProjectToolRunner.cockpitFailureCause(["failureCause": "not_a_real_cause"])) { error in
            XCTAssertTrue(error is ProjectAgentTools.Invalid)
        }
        XCTAssertThrowsError(try ProjectToolRunner.cockpitFailureCause(["failureCause": 123])) { error in
            XCTAssertTrue(error is ProjectAgentTools.Invalid)
        }
    }

    func testPostFinalVerificationGathersReadOnlyEvidenceAndInvokesAuthorizedCIRepairWhilePreservingCompletedSteps() throws {
        // Scenario 1: Missing evidence at final verification triggers strictly read-only evidence gathering,
        // does not loop if already tried, and preserves completed steps & builds on recheck.
        let step1 = step("Implement feature", prerequisite: true)
        let step2 = step("Run test suite", prerequisite: true)
        let finalStep = step("Final verification", prerequisite: true)
        let evidencePlan = makePlan(steps: [step1, step2, finalStep], criteria: ["All checks pass"])
        let evidenceApproval = try XCTUnwrap(CockpitApproval(plan: evidencePlan, productionConfirmed: false))

        var evidenceRun = CockpitRun(plan: evidencePlan)
        let evidenceRunID = evidenceRun.id
        XCTAssertTrue(evidenceRun.start(approval: evidenceApproval, at: 0))
        XCTAssertTrue(evidenceRun.completeCurrent(.init(passed: true, detail: "Feature implemented", build: "b1")))
        XCTAssertTrue(evidenceRun.completeCurrent(.init(passed: true, detail: "Tests passed", build: "b2")))

        let missingEvidenceProgress = CockpitProgress(
            passNumber: 1,
            activity: "Evaluated criteria without attaching evidence",
            scenarioCoverage: [],
            bugs: [],
            fixes: [],
            latestChange: "",
            blockers: [],
            buildLogPath: nil,
            criteriaResults: [
                CockpitCriterionResult(criterion: "All checks pass", met: true, evidence: "")
            ]
        )
        let missingPreview = evidenceRun.previewingStepResult(
            stepID: finalStep.id,
            .init(passed: true,
            detail: "Verification ended without criterion evidence",
            build: "b2",
            progress: missingEvidenceProgress)
        )
        let missingVerdict = missingPreview.completionVerdict
        XCTAssertEqual(missingVerdict.status, .incomplete)
        XCTAssertFalse(missingVerdict.missingEvidence.isEmpty)

        let gatherDecision = CockpitCompletionVerifier.planPostVerification(CockpitPostVerificationRequest(
            run: missingPreview,
            finalStep: finalStep,
            verdict: missingVerdict,
            failure: CockpitFailureReport(detail: "Missing evidence for All checks pass", neededInput: nil, cause: .missingEvidence),
            attempts: CockpitAttemptBudget(used: 0, tried: [])
        ))
        guard case .gatherFreshEvidence(let gatherAssignment, let missingCriteria, _) = gatherDecision else {
            return XCTFail("Expected gatherFreshEvidence for missing final evidence, got \(gatherDecision)")
        }
        XCTAssertEqual(missingCriteria, ["All checks pass"])
        XCTAssertTrue(gatherAssignment.lowercased().contains("read-only"))

        // Loop guard: passing the same read-only assignment in triedRemedies must not repeat it endlessly.
        let repeatedGather = CockpitCompletionVerifier.planPostVerification(CockpitPostVerificationRequest(
            run: missingPreview,
            finalStep: finalStep,
            verdict: missingVerdict,
            failure: CockpitFailureReport(detail: "Missing evidence for All checks pass", neededInput: nil, cause: .missingEvidence),
            attempts: CockpitAttemptBudget(used: 1, tried: [gatherAssignment])
        ))
        guard case .pauseForOwner = repeatedGather else {
            return XCTFail("Expected pauseForOwner when identical evidence-gathering remedy was already tried, got \(repeatedGather)")
        }

        // Simulate read-only evidence recovery passing (recoveryAttempt: 1), then final verification recheck.
        XCTAssertTrue(evidenceRun.completeCurrent(
            .init(passed: false,
            detail: "Missing evidence for All checks pass",
            build: "b2",
            progress: missingEvidenceProgress,
            nextRecoveryPlanned: true,
            failureCause: .missingEvidence)
        ))
        XCTAssertEqual(evidenceRun.status, .running)
        XCTAssertTrue(evidenceRun.completeCurrent(
            .init(passed: true,
            detail: "Gathered read-only test log showing all checks passed on b2",
            build: "b2",
            recoveryAttempt: 1)
        ))
        XCTAssertEqual(evidenceRun.status, .running)
        XCTAssertEqual(evidenceRun.currentIndex, 2)

        let verifiedEvidenceProgress = CockpitProgress(
            passNumber: 2,
            activity: "Verified all criteria with fresh evidence",
            scenarioCoverage: [],
            bugs: [],
            fixes: [],
            latestChange: "",
            blockers: [],
            buildLogPath: nil,
            criteriaResults: [
                CockpitCriterionResult(criterion: "All checks pass", met: true, evidence: "Test log confirms 100% pass on build b2")
            ]
        )
        XCTAssertTrue(evidenceRun.recordProgress(verifiedEvidenceProgress, stepID: finalStep.id))
        XCTAssertTrue(evidenceRun.completeCurrent(.init(passed: true, detail: "Verified complete", build: "b2", progress: verifiedEvidenceProgress)))

        XCTAssertEqual(evidenceRun.id, evidenceRunID)
        XCTAssertEqual(evidenceRun.status, .finished)
        XCTAssertEqual(evidenceRun.completionVerdict.status, .succeeded)
        XCTAssertEqual(evidenceRun.steps[0].status, .passed)
        XCTAssertEqual(evidenceRun.steps[1].status, .passed)
        XCTAssertEqual(evidenceRun.results.first { $0.stepID == step1.id }?.build, "b1")
        XCTAssertEqual(evidenceRun.results.first { $0.stepID == step2.id }?.build, "b2")

        // Scenario 2: Recoverable CI gap discovered at final verification invokes the already-authorized CI repair path.
        var repairControls = CockpitControls()
        repairControls.fixBugs = true
        let implStep = step("Implement change", prerequisite: true)
        let ciStep = step(
            "CI is green",
            assignment: "Check pull request CI status.",
            condition: "Every PR check passes.",
            prerequisite: true,
            kind: .checks,
            recovery: .ciRepair(branch: "feat/demo")
        )
        let ciFinalStep = step("Final verification", prerequisite: true, kind: .final)
        let ciPlan = makePlan(
            steps: [implStep, ciStep, ciFinalStep],
            controls: repairControls,
            criteria: ["Feature implemented", "CI checks pass"]
        )
        let ciApproval = try XCTUnwrap(CockpitApproval(plan: ciPlan, productionConfirmed: false))
        var ciRun = CockpitRun(plan: ciPlan)
        let ciRunID = ciRun.id
        XCTAssertTrue(ciRun.start(approval: ciApproval, at: 0))
        XCTAssertTrue(ciRun.completeCurrent(.init(passed: true, detail: "Implemented change", build: "sha-1")))
        XCTAssertTrue(ciRun.completeCurrent(.init(passed: true, detail: "Initial CI check ran", build: "sha-1")))

        let ciGapProgress = CockpitProgress(
            passNumber: 1,
            activity: "Found failing CI check during final verification",
            scenarioCoverage: [],
            bugs: [],
            fixes: [],
            latestChange: "",
            blockers: [],
            buildLogPath: nil,
            criteriaResults: [
                CockpitCriterionResult(criterion: "Feature implemented", met: true, evidence: "Commit sha-1 verified"),
                CockpitCriterionResult(criterion: "CI checks pass", met: false, evidence: "GitHub Actions lint check failed on feat/demo")
            ]
        )
        let ciPreview = ciRun.previewingStepResult(
            stepID: ciFinalStep.id,
            .init(passed: false,
            detail: "CI checks failed on feat/demo",
            build: "sha-1",
            progress: ciGapProgress,
            failureCause: .ciFailure)
        )
        let ciVerdict = ciPreview.completionVerdict
        let ciDecision = CockpitCompletionVerifier.planPostVerification(CockpitPostVerificationRequest(
            run: ciPreview,
            finalStep: ciFinalStep,
            verdict: ciVerdict,
            failure: CockpitFailureReport(detail: "CI checks failed on feat/demo", neededInput: nil, cause: .ciFailure),
            attempts: CockpitAttemptBudget(used: 0, tried: [])
        ))
        guard case .invokeAuthorizedRepair(let repairAssignment, let sourceStepID, _) = ciDecision else {
            return XCTFail("Expected invokeAuthorizedRepair for recoverable CI gap, got \(ciDecision)")
        }
        XCTAssertEqual(sourceStepID, ciStep.id)
        XCTAssertEqual(repairAssignment, ciStep.recovery?.trimmedAssignment)

        // Execute authorized CI repair (recoveryAttempt: 1) and recheck final verification in the same run.
        XCTAssertTrue(ciRun.completeCurrent(
            .init(passed: false,
            detail: "CI checks failed on feat/demo",
            build: "sha-1",
            progress: ciGapProgress,
            nextRecoveryPlanned: true,
            failureCause: .ciFailure)
        ))
        XCTAssertEqual(ciRun.status, .running)
        XCTAssertTrue(ciRun.completeCurrent(
            .init(passed: true,
            detail: "Repaired CI check on feat/demo and pushed sha-2",
            build: "sha-2",
            recoveryAttempt: 1)
        ))
        XCTAssertEqual(ciRun.status, .running)

        let ciVerifiedProgress = CockpitProgress(
            passNumber: 2,
            activity: "Rechecked all criteria after CI repair",
            scenarioCoverage: [],
            bugs: [],
            fixes: [],
            latestChange: "",
            blockers: [],
            buildLogPath: nil,
            criteriaResults: [
                CockpitCriterionResult(criterion: "Feature implemented", met: true, evidence: "Commit sha-2 verified"),
                CockpitCriterionResult(criterion: "CI checks pass", met: true, evidence: "All PR checks green on sha-2")
            ]
        )
        XCTAssertTrue(ciRun.recordProgress(ciVerifiedProgress, stepID: ciFinalStep.id))
        XCTAssertTrue(ciRun.completeCurrent(.init(passed: true, detail: "Verified complete after CI repair", build: "sha-2", progress: ciVerifiedProgress)))

        XCTAssertEqual(ciRun.id, ciRunID)
        XCTAssertEqual(ciRun.status, .finished)
        XCTAssertEqual(ciRun.completionVerdict.status, .succeeded)
        XCTAssertEqual(ciRun.steps[0].status, .passed)
        XCTAssertEqual(ciRun.steps[1].status, .passed)
        XCTAssertEqual(ciRun.results.first { $0.stepID == implStep.id }?.build, "sha-1")
        XCTAssertEqual(ciRun.results.first { $0.stepID == ciStep.id }?.build, "sha-1")
    }

    func testPostFinalVerificationGatesNewWriteWithOwnerApprovalAndResumesSameRunPreservingState() throws {
        let s1 = step("Implement export UI", agent: "Codex", prerequisite: true)
        let s2 = step("Run UI smoke check", agent: "Codex", prerequisite: true)
        let s3 = step("Final verification", agent: "Claude Code", prerequisite: true)
        let plan = makePlan(
            steps: [s1, s2, s3],
            criteria: ["Export UI renders", "Export button persists JSON"]
        )
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))

        var run = CockpitRun(plan: plan)
        let originalRunID = run.id
        XCTAssertTrue(run.start(approval: approval, at: 0))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Export UI built", build: "b1")))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Smoke check passed", build: "b2")))

        let unmetProgress = CockpitProgress(
            passNumber: 1,
            activity: "Checked export criteria",
            scenarioCoverage: [],
            bugs: [],
            fixes: [],
            latestChange: "",
            blockers: [],
            buildLogPath: nil,
            criteriaResults: [
                CockpitCriterionResult(criterion: "Export UI renders", met: true, evidence: "UI snapshot clean on b2"),
                CockpitCriterionResult(criterion: "Export button persists JSON", met: false, evidence: "Export button did not write JSON file")
            ]
        )
        let preview = run.previewingStepResult(
            stepID: s3.id,
            .init(passed: false,
            detail: "Export button does not persist JSON",
            build: "b2",
            progress: unmetProgress)
        )
        let verdict = preview.completionVerdict
        let decision = CockpitCompletionVerifier.planPostVerification(CockpitPostVerificationRequest(
            run: preview,
            finalStep: s3,
            verdict: verdict,
            failure: CockpitFailureReport(detail: "Export button does not persist JSON", neededInput: nil),
            attempts: CockpitAttemptBudget(used: 0)
        ))
        guard case .requestOwnerWriteApproval(let proposedAction, let missingCriteria, let reason) = decision else {
            return XCTFail("Expected requestOwnerWriteApproval for unmet criterion without authorized repair, got \(decision)")
        }
        XCTAssertFalse(proposedAction.isEmpty)
        XCTAssertTrue(missingCriteria.contains("Export button persists JSON"))
        XCTAssertFalse(reason.isEmpty)

        // Pause the run with pendingWriteApproval rather than auto-writing or finishing incomplete.
        let pendingWrite = CockpitPendingWriteApproval(
            stepID: s3.id,
            missingCriteria: missingCriteria,
            proposedAction: proposedAction,
            reason: reason
        )
        run.setPendingWriteApproval(pendingWrite)
        XCTAssertTrue(run.recordProgress(unmetProgress, stepID: s3.id))
        XCTAssertTrue(run.completeCurrent(
            .init(passed: false,
            detail: "Owner approval required before writing JSON export fix",
            build: "b2",
            progress: unmetProgress,
            pauseForOwner: true)
        ))

        XCTAssertEqual(run.status, .paused, "Run must pause for owner approval rather than finishing")
        let handoff = run.effectivePauseHandoff
        XCTAssertEqual(handoff.cause, .needsApproval)
        XCTAssertTrue(handoff.recommendedActions.contains(.approveWriteAction))
        XCTAssertEqual(handoff.preservedPassedSteps, 2)
        XCTAssertFalse(handoff.externalAuthorizationRequired)

        // Owner approves the new write action; revised plan inserts the approved write step before read-only final verification.
        run.decidePendingWriteApproval(approved: true)
        let approvedWrite = try XCTUnwrap(run.pendingWriteApproval)
        XCTAssertEqual(approvedWrite.approved, true)

        let revisedPlan = CockpitCompletionVerifier.revisedPlanForApprovedWrite(
            plan: run.plan,
            approvedWrite: approvedWrite,
            finalStepIndex: 2
        )
        XCTAssertEqual(revisedPlan.steps.count, 4)
        XCTAssertEqual(revisedPlan.steps[0].id, s1.id)
        XCTAssertEqual(revisedPlan.steps[1].id, s2.id)
        XCTAssertEqual(revisedPlan.steps[2].ownerApprovedWrite, true)
        XCTAssertEqual(revisedPlan.steps[3].id, s3.id)

        let revisedApproval = try XCTUnwrap(CockpitApproval(plan: revisedPlan, productionConfirmed: false))
        let priorResultCount = run.results.count
        XCTAssertTrue(run.resumeWithApprovedWrite(
            plan: revisedPlan,
            approval: revisedApproval,
            at: 2,
            actionSummary: approvedWrite.proposedAction
        ))

        XCTAssertEqual(run.id, originalRunID, "Resuming after owner write approval must keep the exact same run ID")
        XCTAssertEqual(run.results.count, priorResultCount, "All prior step results must be retained")
        XCTAssertEqual(run.results[0].plan, plan)
        XCTAssertEqual(run.results[0].build, "b1")
        XCTAssertEqual(run.results[1].plan, plan)
        XCTAssertEqual(run.results[1].build, "b2")
        XCTAssertEqual(run.steps[0].status, .passed)
        XCTAssertEqual(run.steps[1].status, .passed)
        XCTAssertEqual(run.steps[2].status, .running)
        XCTAssertEqual(run.steps[3].status, .waiting)
        XCTAssertNil(run.pendingWriteApproval)

        // Complete the approved write step and re-run read-only final verification.
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Implemented JSON persistence for Export button", build: "b3")))
        XCTAssertEqual(run.currentIndex, 3)
        XCTAssertEqual(run.steps[2].status, .passed)
        XCTAssertEqual(run.steps[3].status, .running)

        let finalVerifiedProgress = CockpitProgress(
            passNumber: 2,
            activity: "Re-verified all criteria after owner-approved write",
            scenarioCoverage: [],
            bugs: [],
            fixes: [],
            latestChange: "",
            blockers: [],
            buildLogPath: nil,
            criteriaResults: [
                CockpitCriterionResult(criterion: "Export UI renders", met: true, evidence: "UI snapshot clean on b3"),
                CockpitCriterionResult(criterion: "Export button persists JSON", met: true, evidence: "Exported JSON verified on disk on b3")
            ]
        )
        XCTAssertTrue(run.recordProgress(finalVerifiedProgress, stepID: s3.id))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Verified complete", build: "b3", progress: finalVerifiedProgress)))

        XCTAssertEqual(run.id, originalRunID)
        XCTAssertEqual(run.status, .finished)
        XCTAssertEqual(run.completionVerdict.status, .succeeded)
        XCTAssertEqual(run.steps.map(\.status), [.passed, .passed, .passed, .passed])

        // AC 8 handoff triggers: exhausted time limit, exhausted fix cycle limit, exhausted attempt budget, and unknown side effects.
        let timeLimitDecision = CockpitCompletionVerifier.planPostVerification(CockpitPostVerificationRequest(
            run: preview,
            finalStep: s3,
            verdict: verdict,
            failure: CockpitFailureReport(detail: "Export button does not persist JSON", neededInput: nil),
            attempts: CockpitAttemptBudget(used: 0),
            conditions: CockpitRecoveryConditions(limits: CockpitRunLimits(remainingTimeSeconds: 0))
        ))
        guard case .pauseForOwner(let timeCause, let timeNeed, let timeExtAuth) = timeLimitDecision else {
            return XCTFail("Expected pauseForOwner on exhausted time limit, got \(timeLimitDecision)")
        }
        XCTAssertEqual(timeCause, .limitReached)
        XCTAssertFalse(timeNeed.isEmpty)
        XCTAssertFalse(timeExtAuth)

        let fixCycleLimitDecision = CockpitCompletionVerifier.planPostVerification(CockpitPostVerificationRequest(
            run: preview,
            finalStep: s3,
            verdict: verdict,
            failure: CockpitFailureReport(detail: "Export button does not persist JSON", neededInput: nil),
            attempts: CockpitAttemptBudget(used: 0),
            conditions: CockpitRecoveryConditions(limits: CockpitRunLimits(remainingFixCycles: 0))
        ))
        guard case .pauseForOwner(let cycleCause, let cycleNeed, let cycleExtAuth) = fixCycleLimitDecision else {
            return XCTFail("Expected pauseForOwner on exhausted fix cycle limit, got \(fixCycleLimitDecision)")
        }
        XCTAssertEqual(cycleCause, .limitReached)
        XCTAssertFalse(cycleNeed.isEmpty)
        XCTAssertFalse(cycleExtAuth)

        let attemptBudgetDecision = CockpitCompletionVerifier.planPostVerification(CockpitPostVerificationRequest(
            run: preview,
            finalStep: s3,
            verdict: verdict,
            failure: CockpitFailureReport(detail: "Export button does not persist JSON", neededInput: nil),
            attempts: CockpitAttemptBudget(used: 3, max: 3)
        ))
        guard case .pauseForOwner(let budgetCause, let budgetNeed, let budgetExtAuth) = attemptBudgetDecision else {
            return XCTFail("Expected pauseForOwner on exhausted attempt budget, got \(attemptBudgetDecision)")
        }
        XCTAssertEqual(budgetCause, .limitReached)
        XCTAssertFalse(budgetNeed.isEmpty)
        XCTAssertFalse(budgetExtAuth)

        let unknownSideEffectsPostDecision = CockpitCompletionVerifier.planPostVerification(CockpitPostVerificationRequest(
            run: preview,
            finalStep: s3,
            verdict: verdict,
            failure: CockpitFailureReport(detail: "Remote deploy command dropped connection mid-flight", neededInput: nil, cause: .unknownSideEffects),
            attempts: CockpitAttemptBudget(used: 0)
        ))
        guard case .pauseForOwner(let unknownPostCause, let unknownPostNeed, let unknownPostExtAuth) = unknownSideEffectsPostDecision else {
            return XCTFail("Expected pauseForOwner for unknown side effects, got \(unknownSideEffectsPostDecision)")
        }
        XCTAssertEqual(unknownPostCause, .reconciliationUnknown)
        XCTAssertFalse(unknownPostNeed.isEmpty)
        XCTAssertFalse(unknownPostExtAuth)

        let unknownSideEffectsDiag = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: s1,
            plan: plan,
            failure: CockpitFailureReport(detail: "Remote command dropped connection mid-flight", neededInput: nil, cause: .unknownSideEffects),
            attempts: CockpitAttemptBudget(used: 0, max: 3, tried: [])
        ))
        guard case .pauseForOwner(let unknownDiagCause, let unknownDiagNeed, let unknownDiagExtAuth) = unknownSideEffectsDiag else {
            return XCTFail("Expected pauseForOwner for unknown side effects in planner diagnosis, got \(unknownSideEffectsDiag)")
        }
        XCTAssertEqual(unknownDiagCause, .reconciliationUnknown)
        XCTAssertFalse(unknownDiagNeed.isEmpty)
        XCTAssertFalse(unknownDiagExtAuth)

        let timeLimitDiag = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: s1,
            plan: plan,
            failure: CockpitFailureReport(detail: "Still failing", neededInput: nil),
            attempts: CockpitAttemptBudget(used: 0, max: 3, tried: []),
            conditions: CockpitRecoveryConditions(limits: CockpitRunLimits(remainingTimeSeconds: 0))
        ))
        guard case .pauseForOwner(let timeDiagCause, _, let timeDiagExtAuth) = timeLimitDiag else {
            return XCTFail("Expected pauseForOwner on exhausted time limit in planner diagnosis, got \(timeLimitDiag)")
        }
        XCTAssertEqual(timeDiagCause, .limitReached)
        XCTAssertFalse(timeDiagExtAuth)

        let fixCycleLimitDiag = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: s1,
            plan: plan,
            failure: CockpitFailureReport(detail: "Still failing", neededInput: nil),
            attempts: CockpitAttemptBudget(used: 0, max: 3, tried: []),
            conditions: CockpitRecoveryConditions(limits: CockpitRunLimits(remainingFixCycles: 0))
        ))
        guard case .pauseForOwner(let cycleDiagCause, _, let cycleDiagExtAuth) = fixCycleLimitDiag else {
            return XCTFail("Expected pauseForOwner on exhausted fix cycle limit in planner diagnosis, got \(fixCycleLimitDiag)")
        }
        XCTAssertEqual(cycleDiagCause, .limitReached)
        XCTAssertFalse(cycleDiagExtAuth)

        var unknownPausedRun = CockpitRun(plan: plan)
        XCTAssertTrue(unknownPausedRun.start(approval: approval, at: 0))
        XCTAssertTrue(unknownPausedRun.completeCurrent(
            .init(passed: false,
            detail: "Remote mutation timed out with unknown side effects",
            build: "",
            failureCause: .unknownSideEffects,
            pauseForOwner: true)
        ))
        let unknownHandoff = CockpitPauseHandoff.make(for: unknownPausedRun)
        XCTAssertEqual(unknownHandoff.cause, .reconciliationUnknown)
        XCTAssertFalse(unknownHandoff.neededAction.isEmpty)
        XCTAssertFalse(unknownHandoff.recommendedActions.isEmpty)
    }

    func testReliabilityMetricsMeasureVerifiedUnattendedCompletionsAndRetryOnlyPausesAgainstBaseline() throws {
        let t0 = Date(timeIntervalSince1970: 1_800_100_000)

        func verifiedProgress(_ criteria: [String], evidence: String = "Verified with evidence") -> CockpitProgress {
            CockpitProgress(
                passNumber: 1,
                activity: "Verified all criteria",
                scenarioCoverage: [],
                bugs: [],
                fixes: [],
                latestChange: "",
                blockers: [],
                buildLogPath: nil,
                criteriaResults: criteria.map { CockpitCriterionResult(criterion: $0, met: true, evidence: evidence) }
            )
        }

        // Scenario 1: Fallback B recovery.
        func makeFallbackBRun(autonomous: Bool) throws -> CockpitRun {
            let prereq = step(
                "Prepare proxy",
                prerequisite: true,
                recovery: CockpitStepRecovery(
                    assignment: "Restart proxy on port 8080",
                    maxAttempts: 3,
                    alternateAssignments: ["Switch to port 9090", "Clear stale build cache"]
                )
            )
            let verify = step("Final verification", prerequisite: true)
            let plan = makePlan(steps: [prereq, verify], criteria: ["Proxy ready"])
            let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
            var run = CockpitRun(plan: plan)
            XCTAssertTrue(run.start(approval: approval, at: 0, now: t0))
            XCTAssertTrue(run.completeCurrent(.init(passed: false, detail: "Port 8080 refused", build: "", nextRecoveryPlanned: true), now: t0.addingTimeInterval(10)))
            XCTAssertTrue(run.completeCurrent(.init(passed: false, detail: "Port 8080 restart failed", build: "", recoveryAttempt: 1, nextRecoveryPlanned: true), now: t0.addingTimeInterval(20)))
            if autonomous {
                XCTAssertTrue(run.completeCurrent(.init(passed: false, detail: "Port 9090 stale build cache mismatch", build: "", recoveryAttempt: 2, nextRecoveryPlanned: true), now: t0.addingTimeInterval(30)))
                XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Cleared stale build cache", build: "b1", recoveryAttempt: 3), now: t0.addingTimeInterval(40)))
            } else {
                XCTAssertTrue(run.completeCurrent(.init(passed: false, detail: "Port 9090 failed after A", build: "", recoveryAttempt: 2, pauseForOwner: true), now: t0.addingTimeInterval(30)))
                run.notePauseState(paused: false, reason: "", now: t0.addingTimeInterval(40))
                XCTAssertTrue(run.retryFailedStep())
            }
            XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Proxy ready", build: "b1"), now: t0.addingTimeInterval(50)))
            let prog = verifiedProgress(["Proxy ready"])
            XCTAssertTrue(run.recordProgress(prog, stepID: verify.id, now: t0.addingTimeInterval(55)))
            XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Verified", build: "b1", progress: prog), now: t0.addingTimeInterval(60)))
            return run
        }

        // Scenario 2: No-credentials lint failure.
        func makeNoCredsLintRun(autonomous: Bool) throws -> CockpitRun {
            var controls = CockpitControls()
            controls.fixBugs = true
            let ci = step("CI is green", prerequisite: true, kind: .checks, recovery: .ciRepair(branch: "feat/demo"))
            let verify = step("Final verification", prerequisite: true)
            let plan = makePlan(steps: [ci, verify], controls: controls, criteria: ["CI checks pass"])
            let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
            var run = CockpitRun(plan: plan)
            XCTAssertTrue(run.start(approval: approval, at: 0, now: t0))
            if autonomous {
                XCTAssertTrue(run.completeCurrent(
                    .init(passed: false,
                    detail: "No credentials are required. The lint check failed.",
                    build: "",
                    nextRecoveryPlanned: true,
                    failureCause: .lintFailure),
                    now: t0.addingTimeInterval(10)
                ))
                XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Fixed lint violation", build: "b2", recoveryAttempt: 1), now: t0.addingTimeInterval(20)))
            } else {
                XCTAssertTrue(run.completeCurrent(
                    .init(passed: false,
                    detail: "No credentials are required. The lint check failed.",
                    build: "",
                    pauseForOwner: true),
                    now: t0.addingTimeInterval(10)
                ))
                run.notePauseState(paused: false, reason: "", now: t0.addingTimeInterval(20))
                XCTAssertTrue(run.retryFailedStep())
            }
            XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "CI checks green", build: "b2"), now: t0.addingTimeInterval(30)))
            let prog = verifiedProgress(["CI checks pass"])
            XCTAssertTrue(run.recordProgress(prog, stepID: verify.id, now: t0.addingTimeInterval(35)))
            XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Verified", build: "b2", progress: prog), now: t0.addingTimeInterval(40)))
            return run
        }

        // Scenario 3: Final verification missing evidence.
        func makeMissingEvidenceRun(autonomous: Bool) throws -> CockpitRun {
            let work = step("Implement work", prerequisite: true)
            let verify = step("Final verification", prerequisite: true)
            let plan = makePlan(steps: [work, verify], criteria: ["All checks pass"])
            let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
            var run = CockpitRun(plan: plan)
            XCTAssertTrue(run.start(approval: approval, at: 0, now: t0))
            XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Implemented", build: "b1"), now: t0.addingTimeInterval(10)))
            if autonomous {
                XCTAssertTrue(run.completeCurrent(
                    .init(passed: false,
                    detail: "Missing evidence for All checks pass",
                    build: "b1",
                    nextRecoveryPlanned: true,
                    failureCause: .missingEvidence),
                    now: t0.addingTimeInterval(20)
                ))
                XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Gathered read-only test output", build: "b1", recoveryAttempt: 1), now: t0.addingTimeInterval(30)))
            } else {
                XCTAssertTrue(run.completeCurrent(
                    .init(passed: false,
                    detail: "Missing evidence for All checks pass",
                    build: "b1",
                    failureCause: .missingEvidence,
                    pauseForOwner: true),
                    now: t0.addingTimeInterval(20)
                ))
                run.notePauseState(paused: false, reason: "", now: t0.addingTimeInterval(30))
                XCTAssertTrue(run.retryFailedStep())
            }
            let prog = verifiedProgress(["All checks pass"])
            XCTAssertTrue(run.recordProgress(prog, stepID: verify.id, now: t0.addingTimeInterval(35)))
            XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Verified", build: "b1", progress: prog), now: t0.addingTimeInterval(40)))
            return run
        }

        // Scenario 4: Genuine authentication challenge (both baseline and candidate pause until owner responds).
        func makeGenuineAuthRun() throws -> CockpitRun {
            let authStep = step("Verify registry access", prerequisite: true)
            let verify = step("Final verification", prerequisite: true)
            let plan = makePlan(steps: [authStep, verify], criteria: ["Registry verified"])
            let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
            var run = CockpitRun(plan: plan)
            XCTAssertTrue(run.start(approval: approval, at: 0, now: t0))
            XCTAssertTrue(run.completeCurrent(
                .init(passed: false,
                detail: "Registry returned HTTP 401 Unauthorized",
                build: "",
                neededInput: "Complete registry login and retry",
                failureCause: .authenticationRequired,
                pauseForOwner: true),
                now: t0.addingTimeInterval(10)
            ))
            run.addNote(CockpitCuratorNote(at: t0.addingTimeInterval(20), text: "Completed registry login", kind: .stepResponse))
            run.notePauseState(paused: false, reason: "", now: t0.addingTimeInterval(25))
            XCTAssertTrue(run.retryFailedStep())
            XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Registry access confirmed", build: "b1"), now: t0.addingTimeInterval(35)))
            let prog = verifiedProgress(["Registry verified"])
            XCTAssertTrue(run.recordProgress(prog, stepID: verify.id, now: t0.addingTimeInterval(40)))
            XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Verified", build: "b1", progress: prog), now: t0.addingTimeInterval(45)))
            return run
        }

        // Scenario 5: New write approval after final verification (both baseline and candidate obtain owner approval).
        func makeWriteApprovalRun() throws -> CockpitRun {
            let work = step("Implement export", prerequisite: true)
            let verify = step("Final verification", prerequisite: true)
            let plan = makePlan(steps: [work, verify], criteria: ["Export persists JSON"])
            let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
            var run = CockpitRun(plan: plan)
            XCTAssertTrue(run.start(approval: approval, at: 0, now: t0))
            XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Implemented", build: "b1"), now: t0.addingTimeInterval(10)))
            let pending = CockpitPendingWriteApproval(
                stepID: verify.id,
                missingCriteria: ["Export persists JSON"],
                proposedAction: "Write JSON persistence fix",
                reason: "New write outside authorized repair path",
                requestedAt: t0.addingTimeInterval(20)
            )
            run.setPendingWriteApproval(pending, now: t0.addingTimeInterval(20))
            XCTAssertTrue(run.completeCurrent(
                .init(passed: false,
                detail: "Owner approval required before writing fix",
                build: "b1",
                pauseForOwner: true),
                now: t0.addingTimeInterval(20)
            ))
            run.decidePendingWriteApproval(approved: true, now: t0.addingTimeInterval(30))
            let approved = try XCTUnwrap(run.pendingWriteApproval)
            let revised = CockpitCompletionVerifier.revisedPlanForApprovedWrite(plan: run.plan, approvedWrite: approved, finalStepIndex: 1)
            let revisedApproval = try XCTUnwrap(CockpitApproval(plan: revised, productionConfirmed: false))
            XCTAssertTrue(run.resumeWithApprovedWrite(
                plan: revised,
                approval: revisedApproval,
                at: 1,
                actionSummary: approved.proposedAction,
                now: t0.addingTimeInterval(35)
            ))
            XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Wrote JSON persistence fix", build: "b2"), now: t0.addingTimeInterval(45)))
            let prog = verifiedProgress(["Export persists JSON"])
            XCTAssertTrue(run.recordProgress(prog, stepID: verify.id, now: t0.addingTimeInterval(50)))
            XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Verified", build: "b2", progress: prog), now: t0.addingTimeInterval(55)))
            return run
        }

        let baselineRuns = [
            try makeFallbackBRun(autonomous: false),
            try makeNoCredsLintRun(autonomous: false),
            try makeMissingEvidenceRun(autonomous: false),
            try makeGenuineAuthRun(),
            try makeWriteApprovalRun()
        ]
        let candidateRuns = [
            try makeFallbackBRun(autonomous: true),
            try makeNoCredsLintRun(autonomous: true),
            try makeMissingEvidenceRun(autonomous: true),
            try makeGenuineAuthRun(),
            try makeWriteApprovalRun()
        ]

        let baseline = CockpitReliabilityMetrics.evaluate(baselineRuns)
        let candidate = CockpitReliabilityMetrics.evaluate(candidateRuns)
        let comparison = CockpitReliabilityMetrics.compare(baseline: baseline, candidate: candidate)

        XCTAssertEqual(baseline.totalRuns, 5)
        XCTAssertEqual(baseline.finishedRuns, 5)
        XCTAssertEqual(baseline.verifiedCompletions, 5)
        XCTAssertEqual(baseline.verifiedUnattendedCompletions, 0)
        XCTAssertEqual(baseline.pausesResolvedByRetryAlone, 3)

        XCTAssertEqual(candidate.totalRuns, 5)
        XCTAssertEqual(candidate.finishedRuns, 5)
        XCTAssertEqual(candidate.verifiedCompletions, 5)
        XCTAssertEqual(candidate.verifiedUnattendedCompletions, 3)
        XCTAssertEqual(candidate.pausesResolvedByRetryAlone, 0)

        XCTAssertEqual(comparison.verifiedUnattendedDelta, 3)
        XCTAssertEqual(comparison.retryOnlyPausesDelta, -3)
        XCTAssertEqual(comparison.verifiedUnattendedRateDelta, 0.6, accuracy: 0.0001)
        XCTAssertTrue(comparison.improved)

        // Verify CockpitRunTelemetry.build(...) surfaces per-run reliability fields accurately.
        let baselineRetryTelemetry = CockpitRunTelemetry.build(run: baselineRuns[0], live: false, now: t0.addingTimeInterval(600))
        XCTAssertFalse(baselineRetryTelemetry.verifiedUnattendedCompletion)
        XCTAssertEqual(baselineRetryTelemetry.pausesResolvedByRetryAlone, 1)

        let candidateUnattendedTelemetry = CockpitRunTelemetry.build(run: candidateRuns[0], live: false, now: t0.addingTimeInterval(600))
        XCTAssertTrue(candidateUnattendedTelemetry.verifiedUnattendedCompletion)
        XCTAssertEqual(candidateUnattendedTelemetry.pausesResolvedByRetryAlone, 0)

        let genuineAuthTelemetry = CockpitRunTelemetry.build(run: candidateRuns[3], live: false, now: t0.addingTimeInterval(600))
        XCTAssertFalse(genuineAuthTelemetry.verifiedUnattendedCompletion)
        XCTAssertEqual(genuineAuthTelemetry.pausesResolvedByRetryAlone, 0)

        let writeApprovalTelemetry = CockpitRunTelemetry.build(run: candidateRuns[4], live: false, now: t0.addingTimeInterval(600))
        XCTAssertFalse(writeApprovalTelemetry.verifiedUnattendedCompletion)
        XCTAssertEqual(writeApprovalTelemetry.pausesResolvedByRetryAlone, 0)
    }
}
