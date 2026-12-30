import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

private struct CockpitCILintFixture {
    let controls: CockpitControls
    let ciStep: CockpitStep
    let verifyStep: CockpitStep
    let plan: CockpitPlan
    let detail: String
}

extension CockpitUnattendedReliabilityHostTests {
    func testTheCauseOfAFailureIsTheOneTheStepNamesNeverTheWordsOfItsReport() throws {
        let ci = makeCILintFixture()
        checkCILintStaysOnRepairPath(ci)
        let nonCIPlan = try checkLocalLintStaysOnRepairPath(ci)
        checkSourceDiagnosticStaysOnRepairPath(ci)
        checkTypedAuthChallengePauses(ci)
        checkWordsAreNotReadForAuthentication(ci)
        try checkPauseHandoffFollowsTypedCause(nonCIPlan)
        try checkFailureCauseToolContract()
    }

    /// BUG-194: a control that stands in the way, a limit that is used up and an agent that cannot work are a cause the step names or
    /// a number of the run. A report that only mentions them changes nothing.
    func testAControlALimitAndAnUnavailableAgentAreFactsOfTheRunNotWordsOfAReport() throws {
        let ci = makeCILintFixture()
        let work = step("Check the export", prerequisite: true)
        var strict = ci.controls
        strict.fileBugs = false
        strict.fixCycleLimit = 3
        let plan = makePlan(steps: [work, ci.verifyStep], controls: strict, criteria: ["The export works"])
        let words = "markview_create_bug was not called. The MCP server answered; no rate limit, no quota problem. "
            + "Fix bugs is off in another project, deployment is disabled there. The export still writes an empty file."
        let delegated = CockpitRecoveryConditions(substitution: CockpitSubstitutionAllowance(
            availableAgents: [work.agent, "Another agent"], agentFullAccessArgs: ["Another agent": ["--full-access"]], delegated: true))
        func decision(_ cause: CockpitFailureCause?) -> CockpitRecoveryDecision {
            CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
                step: work, plan: plan, failure: CockpitFailureReport(detail: words, neededInput: nil, cause: cause),
                attempts: CockpitAttemptBudget(used: 0, max: 2, tried: []), conditions: delegated))
        }
        guard case .pauseForOwner(.prerequisiteFailed, _, false) = decision(nil) else {
            return XCTFail("Expected the words of the report to decide nothing, got \(decision(nil))")
        }
        guard case .proposeSubstitution = decision(.agentUnavailable) else {
            return XCTFail("Expected another agent for a step whose agent says it cannot work, got \(decision(.agentUnavailable))")
        }
        // BUG-199: the same holds for a step that is not a prerequisite (a review, a check): the run would go on after its failure,
        // and the step is still another agent's to do. Without the delegation nothing is proposed for it.
        let review = step("Review the export", prerequisite: false)
        let reviewed = makePlan(steps: [review, ci.verifyStep], controls: strict, criteria: ["The export works"])
        func handOver(_ conditions: CockpitRecoveryConditions) -> CockpitRecoveryDecision {
            CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
                step: review, plan: reviewed,
                failure: CockpitFailureReport(detail: "The agent's own program ended its turn with an error", neededInput: nil, cause: .agentUnavailable),
                attempts: CockpitAttemptBudget(used: 0, max: 2, tried: []), conditions: conditions))
        }
        guard case .proposeSubstitution = handOver(delegated) else {
            return XCTFail("Expected another agent for an ordinary step whose agent cannot work, got \(handOver(delegated))")
        }
        if case .proposeSubstitution = handOver(CockpitRecoveryConditions()) {
            return XCTFail("A substitution that was not delegated must not be proposed")
        }
        guard case .pauseForOwner(.controlBlocked, _, false) = decision(.controlBlocked) else {
            return XCTFail("Expected the named control block to pause for the plan, got \(decision(.controlBlocked))")
        }

        // The pause card of a run that kept no handoff: the same words, then the cause the step named, then the used-up limit.
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
        func card(cause: CockpitFailureCause?, fixCycles: Int) -> CockpitPauseHandoff {
            var run = CockpitRun(plan: plan)
            XCTAssertTrue(run.start(approval: approval, at: 0))
            XCTAssertTrue(run.completeCurrent(.init(passed: false, detail: words, build: "", failureCause: cause, pauseForOwner: true)))
            run.addUsage(seconds: 0, fixCycles: fixCycles)
            run.setPauseHandoff(nil)
            return CockpitPauseHandoff.make(for: run)
        }
        XCTAssertEqual(card(cause: nil, fixCycles: 0).cause, .prerequisiteFailed)
        XCTAssertEqual(card(cause: .controlBlocked, fixCycles: 0).cause, .controlBlocked)
        XCTAssertEqual(card(cause: nil, fixCycles: 3).cause, .limitReached)
    }

    private func makeCILintFixture() -> CockpitCILintFixture {
        var repairControls = CockpitControls()
        repairControls.fixBugs = true

        let ciStep = step(
            "CI is green",
            prerequisite: true,
            kind: .checks,
            recovery: .ciRepair(branch: "feat/demo"),
            detail: StepDetail(assignment: "Verify pull request checks pass.", condition: "All CI checks pass.")
        )
        let verifyStep = step("Final verification", prerequisite: true)
        let ciPlan = makePlan(steps: [ciStep, verifyStep], controls: repairControls, criteria: ["CI checks pass"])

        // Exact reproduced v7.26.0 failure text: negated credentials statement + lint failure.
        let reproducedDetail = "No credentials are required. The lint check failed."
        return CockpitCILintFixture(controls: repairControls, ciStep: ciStep, verifyStep: verifyStep, plan: ciPlan, detail: reproducedDetail)
    }

    private func checkCILintStaysOnRepairPath(_ ci: CockpitCILintFixture) {
        let (ciStep, ciPlan) = (ci.ciStep, ci.plan)
        let reproducedDetail = ci.detail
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
    }

    /// Returns the plan whose only prerequisite is a local lint step.
    private func checkLocalLintStaysOnRepairPath(_ ci: CockpitCILintFixture) throws -> CockpitPlan {
        let (verifyStep, repairControls, reproducedDetail) = (ci.verifyStep, ci.controls, ci.detail)
        // A non-CI prerequisite step with fixBugs enabled is repaired when the step names a lint failure.
        let localLintStep = step(
            "Run local lint",
            prerequisite: true,
            detail: StepDetail(assignment: "Run SwiftLint locally.", condition: "Zero SwiftLint warnings.")
        )
        let nonCIPlan = makePlan(steps: [localLintStep, verifyStep], controls: repairControls, criteria: ["Lint passes"])
        // BUG-194: a failure that names no cause is not repaired by a guess from its words. It goes to the owner as it is.
        let untypedNonCIDecision = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: localLintStep,
            plan: nonCIPlan,
            failure: CockpitFailureReport(detail: reproducedDetail, neededInput: nil, cause: nil),
            attempts: CockpitAttemptBudget(used: 0, max: 2, tried: [])
        ))
        guard case .pauseForOwner(let untypedCause, _, let untypedExternal) = untypedNonCIDecision else {
            XCTFail("Expected an untyped failure of a step without its own recovery to go to the owner, got \(untypedNonCIDecision)")
            throw CockpitFixtureFailure("the expected outcome was not reached")
        }
        XCTAssertEqual(untypedCause, .prerequisiteFailed)
        XCTAssertFalse(untypedExternal)

        let nonCIDecision = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: localLintStep,
            plan: nonCIPlan,
            failure: CockpitFailureReport(detail: reproducedDetail, neededInput: nil, cause: .lintFailure),
            attempts: CockpitAttemptBudget(used: 0, max: 2, tried: [])
        ))
        guard case .tryRemedy = nonCIDecision else {
            XCTFail("Expected typed non-CI prerequisite lint failure to stay on repair path, got \(nonCIDecision)")
            throw CockpitFixtureFailure("the expected outcome was not reached")
        }
        return nonCIPlan
    }

    private func checkSourceDiagnosticStaysOnRepairPath(_ ci: CockpitCILintFixture) {
        let (ciStep, ciPlan) = (ci.ciStep, ci.plan)
        // Source-file code diagnostic naming CredentialsManager.swift with negated auth stays on repair path.
        let sourceDiagnostic = "No authorization needed; swiftlint warning in CredentialsManager.swift"
        let sourceDiagDecision = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: ciStep,
            plan: ciPlan,
            failure: CockpitFailureReport(detail: sourceDiagnostic, neededInput: nil, cause: nil),
            attempts: CockpitAttemptBudget(used: 0, max: 2, tried: [])
        ))
        guard case .tryRemedy = sourceDiagDecision else {
            return XCTFail("Expected repair path for swiftlint diagnostic mentioning CredentialsManager.swift, got \(sourceDiagDecision)")
        }
    }

    private func checkTypedAuthChallengePauses(_ ci: CockpitCILintFixture) {
        let (ciStep, ciPlan) = (ci.ciStep, ci.plan)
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
    }

    /// BUG-194: the words of a report are not read for an authentication. A report that mentions a sign-in, a token or a confirmation
    /// and names no cause is an ordinary failure, shown with what the step asked for; a step that needs the person says `needs_input`.
    private func checkWordsAreNotReadForAuthentication(_ ci: CockpitCILintFixture) {
        let verifyStep = ci.verifyStep
        let plan = makePlan(steps: [verifyStep], controls: ci.controls, criteria: ["The owner confirmed the delivery"])
        func decision(_ cause: CockpitFailureCause?) -> CockpitRecoveryDecision {
            CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
                step: verifyStep,
                plan: plan,
                failure: CockpitFailureReport(
                    detail: "GitHub API returned 401 Unauthorized; sign-in required. The delivery needs the owner's confirmation and a token.",
                    neededInput: "Confirm the delivery in MarkView",
                    cause: cause
                ),
                attempts: CockpitAttemptBudget(used: 0, max: 2, tried: [])
            ))
        }
        for cause in [nil, CockpitFailureCause.other, .needsInput] {
            guard case .pauseForOwner(let pauseCause, let need, let external) = decision(cause) else {
                return XCTFail("Expected a pause for the owner, got \(decision(cause))")
            }
            XCTAssertEqual(pauseCause, .needsInput)
            XCTAssertFalse(external, "only a step that names authentication_required asks for an outside login")
            XCTAssertEqual(need, "Confirm the delivery in MarkView")
        }
        guard case .pauseForOwner(.externalAuthorization, _, true) = decision(.authenticationRequired) else {
            return XCTFail("Expected the named cause to ask for the outside login, got \(decision(.authenticationRequired))")
        }
    }

    private func checkPauseHandoffFollowsTypedCause(_ nonCIPlan: CockpitPlan) throws {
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

        // An untyped failure whose text mentions a login is no external authorization either: the card shows what the step asked for.
        var untypedPausedRun = CockpitRun(plan: nonCIPlan)
        XCTAssertTrue(untypedPausedRun.start(approval: lintApproval, at: 0))
        XCTAssertTrue(untypedPausedRun.completeCurrent(
            .init(passed: false,
            detail: "The owner's confirmation is required: sign in and confirm the token rotation",
            build: "",
            neededInput: "Confirm the delivery in MarkView",
            pauseForOwner: true)
        ))
        untypedPausedRun.setPauseHandoff(nil)
        let untypedHandoff = CockpitPauseHandoff.make(for: untypedPausedRun)
        XCTAssertEqual(untypedHandoff.cause, .needsInput)
        XCTAssertFalse(untypedHandoff.externalAuthorizationRequired)
        XCTAssertEqual(untypedHandoff.neededAction, "Confirm the delivery in MarkView")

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
    }

    private func checkFailureCauseToolContract() throws {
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
}
