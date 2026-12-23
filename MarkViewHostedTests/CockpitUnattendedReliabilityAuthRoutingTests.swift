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
    func testNoCredentialsLintFailureStaysOnRepairPathAndRealAuthChallengePausesWithTypedCause() throws {
        let ci = makeCILintFixture()
        checkCILintStaysOnRepairPath(ci)
        let nonCIPlan = try checkLocalLintStaysOnRepairPath(ci)
        checkSourceDiagnosticStaysOnRepairPath(ci)
        checkTypedAuthChallengePauses(ci)
        checkUntypedAuthChallengePauses(ci)
        try checkPauseHandoffFollowsTypedCause(nonCIPlan)
        try checkFailureCauseToolContract()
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
        XCTAssertFalse(CockpitRecoveryPlanner.requiresExternalAuthorization(reproducedDetail))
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
        // Non-CI prerequisite step with fixBugs enabled also stays on the repair path (both untyped and typed).
        let localLintStep = step(
            "Run local lint",
            prerequisite: true,
            detail: StepDetail(assignment: "Run SwiftLint locally.", condition: "Zero SwiftLint warnings.")
        )
        let nonCIPlan = makePlan(steps: [localLintStep, verifyStep], controls: repairControls, criteria: ["Lint passes"])
        let untypedNonCIDecision = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: localLintStep,
            plan: nonCIPlan,
            failure: CockpitFailureReport(detail: reproducedDetail, neededInput: nil, cause: nil),
            attempts: CockpitAttemptBudget(used: 0, max: 2, tried: [])
        ))
        guard case .tryRemedy = untypedNonCIDecision else {
            XCTFail("Expected untyped non-CI prerequisite lint failure to stay on repair path, got \(untypedNonCIDecision)")
            throw CockpitFixtureFailure("the expected outcome was not reached")
        }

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

    private func checkUntypedAuthChallengePauses(_ ci: CockpitCILintFixture) {
        let (ciStep, ciPlan) = (ci.ciStep, ci.plan)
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
