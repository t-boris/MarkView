import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// Review findings: they block merge and release, and every report of a step is judged.
extension CockpitManagedRunHostTests {
    // MARK: Review findings block merge and release

    func testFindingsBlockDeliveryUntilVerifiedOrAcceptedForTheRevision() throws {
        var state = CockpitManagedState()
        state.addFindings([CockpitReportedFinding(title: "Missing check", detail: "d", basis: .criterion, reference: "REQ-001 criterion 3"),
                           CockpitReportedFinding(title: "Commits to main", detail: "d", basis: .rule, reference: "Never commit to main")], revision: "r1")
        XCTAssertEqual(state.findings.map(\.id), ["R1", "R2"])
        XCTAssertEqual(state.blockingFindings(at: "r1").count, 2)
        // DEC-032: risk acceptance only for a finding against an acceptance criterion, with a rationale and a revision.
        XCTAssertThrowsError(try state.acceptRisk("R2", rationale: "Fine", revision: "r1")) { XCTAssertEqual($0 as? CockpitManagedState.AcceptanceFailure, .notPermitted) }
        XCTAssertThrowsError(try state.acceptRisk("R1", rationale: "  ", revision: "r1")) { XCTAssertEqual($0 as? CockpitManagedState.AcceptanceFailure, .noRationale) }
        try state.acceptRisk("R1", rationale: "Covered by the follow-up", revision: "r1")
        XCTAssertEqual(state.findings[0].acceptance?.revision, "r1")
        // A fix counts once a re-verification checked it at the revision delivered.
        state.apply([CockpitFindingCheck(id: "R2", fixed: true, evidence: "Branch used")], revision: "r1", verified: false)
        XCTAssertEqual(state.blockingFindings(at: "r1").map(\.id), ["R2"])
        state.apply([CockpitFindingCheck(id: "R2", fixed: true, evidence: "Branch used")], revision: "r1", verified: true)
        XCTAssertTrue(state.blockingFindings(at: "r1").isEmpty)
        // A later revision needs re-verification: the acceptance and the verified fix were for r1 only.
        XCTAssertEqual(state.blockingFindings(at: "r2").map(\.id), ["R1", "R2"])
    }

    func testStepReportsAreAbsorbedAndOutstandingDelegatedWorkFailsTheStep() {
        let plan = managedPlan(done())
        let review = plan.steps.first { $0.kind == .review }!
        var state = CockpitManagedState()
        var reviewed = CockpitHostResult(passed: true, detail: "Reviewed", build: "",
                                         findings: [CockpitReportedFinding(title: "Gap", detail: "", basis: .criterion, reference: "AC 1")])
        CockpitManagedRun.absorb(&reviewed, step: review, revision: "r1", managed: &state)
        XCTAssertTrue(reviewed.passed)
        XCTAssertEqual(state.findings.first?.revision, "r1")
        XCTAssertEqual(state.revisions[review.id.uuidString], "r1")
        // Every plan, managed or not, judges what a step says it delegated.
        var outstanding = CockpitHostResult(passed: true, detail: "Done", build: "", delegates: [CockpitDelegatedWork(work: "Tests", outcome: .outstanding)])
        CockpitManagedRun.checkDelegates(&outstanding, allowed: true)
        XCTAssertFalse(outstanding.passed)
        XCTAssertTrue(outstanding.detail.contains("still outstanding"))
        var unasked = CockpitHostResult(passed: true, detail: "Done", build: "", delegates: [CockpitDelegatedWork(work: "Docs", outcome: .finished)])
        CockpitManagedRun.checkDelegates(&unasked, allowed: false)
        XCTAssertFalse(unasked.passed, "a step that may not delegate cannot succeed with delegated work")
        // The MCP tool reads the same report from the agent's call.
        let report = ProjectToolRunner.cockpitReport(["findings": [["title": "T", "detail": "D", "basis": "rule", "reference": "R"]],
                                                      "delegates": [["work": "W", "outcome": "stopped"]]])
        XCTAssertEqual(report?.findings?.first?.basis, .rule)
        XCTAssertEqual(report?.delegates?.first?.outcome, .stopped)
        XCTAssertNil(ProjectToolRunner.cockpitReport(["findings": [["title": "T", "basis": "maybe"]]]))
    }

    func testReverificationMustCheckEveryFixAtTheCurrentRevision() {
        let plan = managedPlan(done())
        let fix = plan.steps.first { $0.kind == .fix }!, reverify = plan.steps.first { $0.kind == .reverify }!
        var state = CockpitManagedState()
        state.addFindings([CockpitReportedFinding(title: "Gap", detail: "", basis: .criterion, reference: "AC 1")], revision: "r1")
        var fixed = CockpitHostResult(passed: true, detail: "Fixed", build: "", findingChecks: [CockpitFindingCheck(id: "R1", fixed: true, evidence: "Test added")])
        CockpitManagedRun.absorb(&fixed, step: fix, revision: "r2", managed: &state)
        XCTAssertEqual(state.findings[0].state, .fixed)
        XCTAssertNil(state.findings[0].verifiedRevision, "the implementer's own fix does not count until it is verified")
        var unchecked = CockpitHostResult(passed: true, detail: "Tests pass", build: "")
        CockpitManagedRun.absorb(&unchecked, step: reverify, revision: "r2", managed: &state)
        XCTAssertFalse(unchecked.passed)
        XCTAssertTrue(unchecked.detail.contains("R1"))
        XCTAssertNil(state.revisions[reverify.id.uuidString])
        var checked = CockpitHostResult(passed: true, detail: "Tests pass", build: "", findingChecks: [CockpitFindingCheck(id: "R1", fixed: true, evidence: "Verified")])
        CockpitManagedRun.absorb(&checked, step: reverify, revision: "r2", managed: &state)
        XCTAssertTrue(checked.passed)
        XCTAssertEqual(state.findings[0].verifiedRevision, "r2")
        XCTAssertTrue(state.blockingFindings(at: "r2").isEmpty)
    }

    func testAReportCarriesACheckForEveryFindingAndTheAgentCanReadThemAll() throws {
        // 180 findings could not be checked in one report of at most 50 entries, and a report of a part counted for nothing.
        let checks = (1...180).map { ["id": "R\($0)", "fixed": true, "evidence": "Checked"] as [String: Any] }
        XCTAssertEqual(ProjectToolRunner.cockpitReport(["findingChecks": checks])?.checks?.count, 180)
        XCTAssertNil(ProjectToolRunner.cockpitReport(["findingChecks": Array(repeating: checks[0], count: ProjectToolRunner.cockpitReportListLimit + 1)]))
        let plan = managedPlan(done())
        let reverify = plan.steps.first { $0.kind == .reverify }!
        var state = CockpitManagedState()
        state.addFindings((1...3).map { CockpitReportedFinding(title: "Gap \($0)", detail: "Where \($0)", basis: .criterion, reference: "AC \($0)") }, revision: "r1")
        state.apply(state.findings.map { CockpitFindingCheck(id: $0.id, fixed: true, evidence: "Fixed") }, revision: "r2", verified: false)
        // The first report checks two findings and the tests fail: the checks count, the step does not pass.
        var part = CockpitHostResult(passed: false, detail: "A test fails", build: "",
                                     findingChecks: [CockpitFindingCheck(id: "R1", fixed: true, evidence: "ok"), CockpitFindingCheck(id: "R2", fixed: true, evidence: "ok")])
        CockpitManagedRun.absorb(&part, step: reverify, revision: "r2", managed: &state)
        XCTAssertEqual(state.findings.map(\.verifiedRevision), ["r2", "r2", nil])
        var rest = CockpitHostResult(passed: true, detail: "Tests pass", build: "", findingChecks: [CockpitFindingCheck(id: "R3", fixed: true, evidence: "ok")])
        CockpitManagedRun.absorb(&rest, step: reverify, revision: "r2", managed: &state)
        XCTAssertTrue(rest.passed, rest.detail)
        XCTAssertTrue(state.blockingFindings(at: "r2").isEmpty)
        // The agent reads the findings, with the ids MarkView gave them, through its ticket.
        let list = state.findingsList()
        XCTAssertTrue(list.hasPrefix("3 review finding(s) in this run, 0 open."), list)
        XCTAssertTrue(list.contains("R2 [fixed, verified at r2] Gap 2") && list.contains("AC 2") && list.contains("Where 2"), list)
        XCTAssertEqual(CockpitManagedState().findingsList(), "This run has no review findings.")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mv-findings-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = FeatureStore()
        store.setup(root: folder)
        defer { store.reset() }
        let root = try XCTUnwrap(store.root)
        let ticket = CockpitAgentRegistry.register(root: root, handlers: .init(findings: { state.findingsList() })) { _ in }
        XCTAssertEqual(CockpitAgentRegistry.findings(root: root, token: ticket), list)
        XCTAssertNil(CockpitAgentRegistry.findings(root: root.appendingPathComponent("other"), token: ticket), "a ticket of another project reads nothing")
        // The tool an agent calls answers from the same ticket, in the project it belongs to.
        let viaTool = ProjectToolRunner.run("markview_cockpit_findings", ["ticket": ticket.uuidString], store: store)
        XCTAssertFalse(viaTool.isError, viaTool.text)
        XCTAssertEqual(viaTool.text, list)
        XCTAssertTrue(ProjectToolRunner.run("markview_cockpit_findings", ["ticket": UUID().uuidString], store: store).isError)
        CockpitAgentRegistry.cancel(ticket, reason: "test ended")
        XCTAssertNil(CockpitAgentRegistry.findings(root: root, token: ticket))
        XCTAssertEqual(CockpitStepPolicy.classes["markview_cockpit_findings"], .report)
        XCTAssertTrue(ProjectAgentTools.tools.contains { $0.name == "markview_cockpit_findings" })
    }

    func testAStepThatNamesItsCauseIsNotRepairedForLint() {
        // "The evidence is missing; lint passes" was answered with three lint repairs.
        var controls = CockpitControls()
        controls.fixBugs = true
        var plan = managedPlan(done())
        plan.controls = controls
        let fix = plan.steps.first { $0.kind == .fix }!
        let detail = "Completion condition unmet (missing_evidence): the individual findings were not delivered. npm run lint exited 0."
        func remedy(_ cause: CockpitFailureCause?) -> String? {
            guard case .tryRemedy(let assignment, _) = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
                step: fix,
                plan: plan,
                failure: CockpitFailureReport(detail: detail, neededInput: nil, cause: cause),
                attempts: CockpitAttemptBudget(used: 0, max: 3, tried: [])
            )) else { return nil }
            return assignment
        }
        XCTAssertNotEqual(remedy(nil)?.contains("lint failure"), true, "a failure that names no cause is not read from its words (BUG-194)")
        XCTAssertNotEqual(remedy(.missingEvidence)?.contains("lint failure"), true)
        XCTAssertNotEqual(remedy(.testFailure)?.contains("lint failure"), true)
        XCTAssertEqual(remedy(.lintFailure)?.contains("lint failure"), true)
    }

    // MARK: Review findings when the run ends

    /// BUG-197: a fix that a re-verification confirmed at the revision of the branch is settled. The run ends at another revision (the
    /// merge commit), where no step verifies findings any more.
    func testAFixVerifiedBeforeTheMergeIsSettledWhenTheRunEnds() throws {
        let plan = managedPlan(done())
        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false)), at: 0))
        let last = try XCTUnwrap(plan.steps.last)
        for step in plan.steps.dropLast() {
            XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Done", build: "")))
            run.updateManaged({ $0.revisions[step.id.uuidString] = step.kind == .merge ? "merge-commit" : "branch-head" })
        }
        let checks = [CockpitFindingCheck(id: "R1", fixed: true, evidence: "Checked"), CockpitFindingCheck(id: "R2", fixed: true, evidence: "Checked")]
        run.updateManaged({ state in
            state.addFindings([CockpitReportedFinding(title: "Gap", detail: "d", basis: .criterion, reference: "AC 1"),
                               CockpitReportedFinding(title: "Rule", detail: "d", basis: .rule, reference: "Rule 1")], revision: "branch-head")
            state.apply(checks, revision: "branch-head", verified: false)
        })
        let met = CockpitProgress(
            passNumber: 1, activity: "Verified", scenarioCoverage: [], bugs: [], fixes: [], latestChange: "", blockers: [], buildLogPath: nil,
            criteriaResults: plan.successCriteria.map { CockpitCriterionResult(criterion: $0, met: true, evidence: "Checked") }
        )
        XCTAssertTrue(run.recordProgress(met, stepID: last.id))
        let outcome = CockpitStepOutcome(passed: true, detail: "Verified", build: "", progress: met)

        // A fix that no re-verification confirmed is still open when the run ends.
        let unverified = CockpitCompletionVerifier.evaluate(run.previewingStepResult(stepID: last.id, outcome))
        XCTAssertEqual(unverified.status, .incomplete)
        XCTAssertEqual(unverified.incompleteDelivery, ["Unresolved review finding R1: Gap", "Unresolved review finding R2: Rule"])

        // Confirmed at the branch's revision, it is settled, whatever revision the run ends at. Merge and release still ask for that revision.
        run.updateManaged({ $0.apply(checks, revision: "branch-head", verified: true) })
        XCTAssertEqual(run.managed?.blockingFindings(at: "merge-commit").map(\.id), ["R1", "R2"])
        XCTAssertEqual(CockpitCompletionVerifier.evaluate(run.previewingStepResult(stepID: last.id, outcome)).status, .succeeded)
        XCTAssertTrue(run.completeCurrent(outcome))
        XCTAssertEqual(run.status, .finished)
        XCTAssertEqual(run.completionVerdict.status, .succeeded)

        // A finding the fix did not hold for is open again, and the run is not complete.
        run.updateManaged({ $0.apply([CockpitFindingCheck(id: "R2", fixed: false, evidence: "Still there")], revision: "merge-commit", verified: true) })
        XCTAssertEqual(run.completionVerdict.incompleteDelivery, ["Unresolved review finding R2: Rule"])
    }
}
