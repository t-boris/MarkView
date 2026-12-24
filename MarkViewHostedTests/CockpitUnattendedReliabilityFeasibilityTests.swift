import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension CockpitUnattendedReliabilityHostTests {
    func testBugFilingDisabledWithBugRecordStepIdentifiesBlockerAndPermittedAlternative() {
        var controls = CockpitControls()
        controls.fileBugs = false
        let bugStep = step(
            "Audit and file bugs",
            prerequisite: true,
            detail: StepDetail(assignment: "Inspect checkout and call markview_create_bug for every defect found.", condition: "Every defect has a MarkView bug record.")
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
        let executablePlan = makeConditionalPlan()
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
        let infeasibleOnly = makePlan(steps: [], disclosed: PlanDisclosures(unavailable: ["Nothing can run"], alternatives: ["Enable controls"]))
        let infeasibleReport = CockpitFeasibility.evaluate(plan: infeasibleOnly, startingAt: 0, environment: env())
        XCTAssertEqual(infeasibleReport.mandatoryBlockers.count, 1)
        XCTAssertEqual(infeasibleReport.mandatoryBlockers.first?.kind, .unavailableOutcome)

        try checkParserMapsPrerequisiteStatus()
    }

    private func makeConditionalPlan() -> CockpitPlan {
        let conditionalStep = step(
            "Release and deploy",
            prerequisite: true,
            detail: StepDetail(prerequisites: [
                CockpitStepPrerequisite(kind: .approval, name: "ACH verification", available: nil, reason: "Will be checked in step 1"),
                CockpitStepPrerequisite(kind: .account, name: "Confirmed missing prod token", available: false, reason: "Token absent")
            ])
        )
        return makePlan(
            steps: [step("Inventory", prerequisite: true), conditionalStep],
            disclosed: PlanDisclosures(unavailable: ["Deployment outside prod is disabled", "New QA scenarios are disabled"],
                                       alternatives: ["Use existing scenarios"])
        )
    }

    private func checkParserMapsPrerequisiteStatus() throws {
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
            prerequisite: true,
            detail: StepDetail(assignment: "Run read-only broker qualification.", condition: "Broker qualification evidence recorded.", prerequisites: [
                CockpitStepPrerequisite(kind: .approval, name: "Read-only broker qualification authorization", available: false, reason: "Requires account owner authorization"),
                CockpitStepPrerequisite(kind: .evidence, name: "Redacted broker export", available: false, reason: "Not attached in workspace")
            ])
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
        let step1 = step(
            "Missing early prereq",
            prerequisite: true,
            detail: StepDetail(prerequisites: [
            CockpitStepPrerequisite(kind: .environment, name: "Early staging DB", available: false)
        ])
        )
        let step2 = step(
            "Late blocked step",
            prerequisite: true,
            detail: StepDetail(prerequisites: [
            CockpitStepPrerequisite(kind: .account, name: "External sandbox account", available: false)
        ])
        )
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
}
