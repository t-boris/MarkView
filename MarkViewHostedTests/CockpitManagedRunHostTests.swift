import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// Managed implementation runs (agent-aware-implementation-runs): the launch advice of Build, the plan MarkView composes from the
/// Definition of Done, where evidence starts a run, the review-finding and delegation rules, the feature drafts, and the rule of one
/// unfinished run per project.
@MainActor
final class CockpitManagedRunHostTests: XCTestCase {
    private func done(_ modes: [String: DoneMode] = [:]) -> DefinitionOfDone {
        var checklist = DefinitionOfDone(items: DefinitionOfDone.builtIn)
        for index in checklist.items.indices { if let mode = modes[checklist.items[index].id] { checklist.items[index].mode = mode } }
        return checklist
    }

    private func feature(_ done: DefinitionOfDone, mandatory: [String] = ["pr", "ci", "merge"]) -> CockpitFeatureContext {
        CockpitFeatureContext(slug: "sample", title: "Sample", folder: "docs/features/sample", branch: "feat/sample", done: done, mandatory: mandatory)
    }

    private func rules(pr: Bool = true, checks: Bool = true, release: Bool = false) -> DeliveryRules {
        DeliveryRules(integration: pr ? .pullRequest : .directToMain, checksRequired: checks, event: release ? .githubRelease : .none)
    }

    private func work(_ title: String = "Implement", agent: String = "Codex", delegate: Bool? = nil) -> CockpitStep {
        CockpitStep(title: title, agent: agent, assignment: "Do \(title)", completionCondition: "\(title) done", delegate: delegate)
    }

    private func managedPlan(_ checklist: DefinitionOfDone, work steps: [CockpitStep]? = nil) -> CockpitPlan {
        let context = feature(checklist)
        let composed = CockpitManagedRun.compose(work: steps ?? [work()], criteria: ["The feature works"], feature: context,
                                                 agents: CockpitManagedAgents(implementer: "Codex", reviewer: "Claude Code", delegation: ["Codex"]))
        var plan = CockpitPlan(goal: "Implement", controls: CockpitControls(), scenarios: [], steps: composed.steps,
                               successCriteria: composed.criteria, unavailableOutcomes: [], alternatives: [], productionQA: nil)
        plan.feature = context
        return plan
    }

    // MARK: Build: the recommended mode and the conflicts with the project's rules

    func testBuildRecommendsCockpitForStagedWorkOrAReleaseAndTheTerminalOtherwise() {
        let staged = ImplementationLaunchAdvice.recommend(.init(planIssues: ["I-1", "I-2", "I-3"], approvedRequirements: 2), done: done())
        XCTAssertEqual(staged.recommended, .cockpit)
        XCTAssertTrue(staged.reasons.first?.contains("I-1, I-2, I-3") == true, staged.reasons.joined(separator: " | "))
        let release = ImplementationLaunchAdvice.recommend(.init(planIssues: [], approvedRequirements: 1), done: done(["deploy": .require]))
        XCTAssertEqual(release.recommended, .cockpit)
        XCTAssertTrue(release.reasons.contains { $0.contains("release") })
        let small = ImplementationLaunchAdvice.recommend(.init(planIssues: ["I-1"], approvedRequirements: 1), done: done())
        XCTAssertEqual(small.recommended, .direct)
        XCTAssertFalse(small.reasons.isEmpty)
    }

    func testChecklistThatSkipsWhatTheProjectRequiresIsAConflict() {
        let found = ImplementationDeliveryRules.conflicts(done: done(["pr": .skip, "ci": .skip, "merge": .skip, "deploy": .skip]),
                                                          rules: rules(release: true))
        XCTAssertEqual(found.map(\.itemID), ["pr", "ci", "merge", "deploy"])
        XCTAssertTrue(ImplementationDeliveryRules.conflicts(done: done(["deploy": .require]), rules: rules(release: true)).isEmpty)
        XCTAssertEqual(ImplementationDeliveryRules.mandatory(rules: rules(pr: false, checks: false)), ["merge"])
        // An unacknowledged conflict keeps the plan from being approved; acknowledging it lets it through.
        var plan = managedPlan(done())
        plan.feature?.conflicts = found
        XCTAssertNil(CockpitApproval(plan: plan, productionConfirmed: false))
        plan.feature?.conflictsAcknowledged = true
        XCTAssertNotNil(CockpitApproval(plan: plan, productionConfirmed: false))
    }

    // MARK: The plan MarkView composes

    func testComposedPlanHasTheDeliveryStepsOfTheChecklistOmitsSkipAndWaitsForAskMe() throws {
        let plan = managedPlan(done(["version": .require, "deploy": .ask, "browser": .skip, "manual": .skip]))
        XCTAssertEqual(plan.steps.map { $0.kind ?? .work },
                       [.branch, .work, .version, .tests, .review, .fix, .reverify, .pullRequest, .checks, .merge, .release, .final])
        XCTAssertEqual(plan.steps.filter { $0.asksFirst == true }.map(\.doneItem), ["merge", "deploy"])
        XCTAssertTrue(plan.steps.filter { $0.kind != .work }.allSatisfy(\.isPrerequisite), "a gate must be retryable")
        // Require items that hold throughout are instructions of every step and success criteria; Skip items appear nowhere.
        XCTAssertTrue(plan.steps.allSatisfy { $0.assignment.contains("Commit all changes") })
        XCTAssertTrue(plan.successCriteria.contains("Definition of Done — Everything committed"))
        XCTAssertFalse(plan.successCriteria.contains { $0.contains("Manual test checklist") || $0.contains("browser tab") })
        XCTAssertFalse(plan.steps.contains { $0.doneItem == "browser" || $0.doneItem == "manual" })
        XCTAssertEqual(plan.steps.first { $0.kind == .review }?.agent, "Claude Code", "the review is independent of the implementer")
        // The plan saves and reloads with everything it carries.
        let data = try JSONEncoder().encode(plan)
        XCTAssertEqual(try JSONDecoder().decode(CockpitPlan.self, from: data), plan)
    }

    func testDelegationIsKeptOnlyForAgentsWhoseProfileSupportsIt() {
        let plan = managedPlan(done(), work: [work("A", agent: "Codex", delegate: true), work("B", agent: "Cline", delegate: true)])
        XCTAssertEqual(plan.steps.filter { $0.kind == .work }.map(\.delegate), [true, nil])
        // The review, the fixes and the re-verification are lists of independent checks: their agent delegates when it can (Codex
        // here), never when it cannot (Claude Code is left out of the delegation set of this plan).
        XCTAssertEqual(plan.steps.first { $0.kind == .fix }?.delegate, true)
        XCTAssertNil(plan.steps.first { $0.kind == .review }?.delegate)
        XCTAssertNil(plan.steps.first { $0.kind == .reverify }?.delegate)
        XCTAssertNotNil(CLITool.allCases.first { $0.displayName == "Claude Code" }?.provider.parallelWork)
        XCTAssertNil(CLITool.allCases.first { $0.displayName == "Cline" }?.provider.parallelWork)
    }

    func testAPlainPlanDelegatesAMarkedStepOnlyWhenThePersonAllowsIt() throws {
        let claude = work("A", agent: "Claude Code", delegate: true), cline = work("B", agent: "Cline", delegate: true)
        let unmarked = work("C", agent: "Codex")
        var plan = CockpitPlan(goal: "Review", controls: CockpitControls(), scenarios: [], steps: [claude, cline, unmarked],
                               successCriteria: ["Done"], unavailableOutcomes: [], alternatives: [], productionQA: nil)
        XCTAssertNil(plan.feature)
        XCTAssertNil(plan.delegation(forStep: claude.id.uuidString), "with the switch off a marked step does not delegate")
        XCTAssertFalse(CockpitControls(storedJSON: "").allowDelegation, "controls that cannot be read keep delegation off")
        plan.controls.allowDelegation = true
        let mechanism = try XCTUnwrap(CLITool(rawValue: "claude")?.provider.parallelWork?.mechanism)
        XCTAssertEqual(plan.delegation(forStep: claude.id.uuidString), mechanism)
        XCTAssertTrue(mechanism.contains("the Agent tool"))
        XCTAssertNil(plan.delegation(forStep: cline.id.uuidString), "Cline has no mechanism")
        XCTAssertNil(plan.delegation(forStep: unmarked.id.uuidString), "a step the planner did not mark does not delegate")
        XCTAssertNil(plan.delegation(forStep: UUID().uuidString))
    }

    func testPlansWithoutManagedFieldsSaveAsBefore() throws {
        let plain = CockpitPlan(goal: "Review", controls: CockpitControls(), scenarios: [], steps: [work()], successCriteria: ["Done"],
                                unavailableOutcomes: [], alternatives: [], productionQA: nil)
        let text = String(decoding: try JSONEncoder().encode(plain), as: UTF8.self)
        for key in ["\"kind\"", "\"feature\"", "\"asksFirst\"", "\"delegate\"", "\"allowDelegation\"", "\"doneItem\""] {
            XCTAssertFalse(text.contains(key), "\(key) would change the fingerprint of an existing plan")
        }
    }

    // MARK: Where evidence starts a run

    func testRunStartsAtTheFirstStepEvidenceDoesNotSupport() {
        let plan = managedPlan(done())
        var delivery = CockpitDeliveryEvidence(head: "abc", currentBranch: "feat/sample", branchExists: true, github: true)
        XCTAssertEqual(CockpitManagedRun.firstUnsupported(plan: plan, results: [], managed: .init(), delivery: delivery).index, 1,
                       "the branch is checked out already")
        // Every step before the pull request passed at this revision, and the pull request exists: CI comes next.
        var managed = CockpitManagedState()
        let prIndex = plan.steps.firstIndex { $0.kind == .pullRequest }!
        let results = plan.steps.prefix(prIndex).map { CockpitRun.StepResult(plan: plan, stepID: $0.id, passed: true, detail: "", build: "") }
        for step in plan.steps.prefix(prIndex) { managed.revisions[step.id.uuidString] = "abc" }
        delivery.pullRequest = .init(number: 7, url: "https://example.invalid/7", state: "OPEN", headSHA: "abc", mergeCommit: nil)
        delivery.checks = .pending
        let next = CockpitManagedRun.firstUnsupported(plan: plan, results: Array(results), managed: managed, delivery: delivery)
        XCTAssertEqual(plan.steps[next.index].kind, .checks)
        XCTAssertTrue(next.skipped.contains { $0.contains("Pull request #7") })
        // A later commit means the tests and the re-verification no longer hold at the current revision.
        delivery.head = "def"
        XCTAssertEqual(plan.steps[CockpitManagedRun.firstUnsupported(plan: plan, results: Array(results), managed: managed, delivery: delivery).index].kind, .tests)
        // Without an answer from GitHub, the pull request's state is uncertain: the run does not skip it.
        delivery.head = "abc"
        delivery.github = false
        XCTAssertEqual(plan.steps[CockpitManagedRun.firstUnsupported(plan: plan, results: Array(results), managed: managed, delivery: delivery).index].kind, .pullRequest)
        guard case .uncertain = CockpitManagedRun.support(for: plan.steps[prIndex], feature: plan.feature!, evidence: .init(results: [], managed: managed, delivery: delivery)) else {
            return XCTFail("an unknown pull request must stay pending")
        }
    }

    func testStepsThatWriteTheChangeMayChangeSourceAndVerifiersMayNot() {
        let before = CockpitStepAudit.Snapshot(isGitRepository: true, head: "aaa", files: [:], scenarios: [])
        let after = CockpitStepAudit.Snapshot(isGitRepository: true, head: "bbb", files: ["src/app.py": "h1"], scenarios: [])
        let controls = CockpitControls()
        XCTAssertFalse(controls.fixBugs)
        XCTAssertEqual(CockpitStepAudit.violations(before: before, after: after, controls: controls).count, 2, "a source change and a commit")
        XCTAssertTrue(CockpitStepAudit.violations(before: before, after: after, controls: controls, changes: .allowed).isEmpty)
        let kinds = Set(managedPlan(done()).steps.map { $0.kind ?? .work })
        for kind in kinds { XCTAssertEqual(kind.isVerification, [.tests, .review, .reverify, .checks, .final].contains(kind), kind.rawValue) }
        XCTAssertTrue(kinds.contains(.review) && kinds.contains(.work) && kinds.contains(.merge))
    }

    // BUG-132: a verification step's brief says MarkView fails it when it changes source or commits; Fix bugs must not switch that off.
    func testVerificationStepsAreAuditedWhateverFixBugsSays() {
        let before = CockpitStepAudit.Snapshot(isGitRepository: true, head: "aaa", files: [:], scenarios: [])
        let after = CockpitStepAudit.Snapshot(isGitRepository: true, head: "bbb", files: ["src/app.py": "h1"], scenarios: [])
        for fixBugs in [false, true] {
            var controls = CockpitControls()
            controls.fixBugs = fixBugs
            for step in managedPlan(done()).steps {
                let kind = step.kind ?? .work
                let found = CockpitStepAudit.violations(before: before, after: after, controls: controls,
                                                        changes: CockpitManagedRun.changeRule(for: kind, recoveryAttempt: nil))
                let label = "\(kind.rawValue), Fix bugs \(fixBugs)"
                if kind.isVerification {
                    XCTAssertEqual(found.count, 2, label)
                    XCTAssertTrue(found.allSatisfy { $0.hasPrefix("This step only checks the change") }, label)
                } else {
                    XCTAssertTrue(found.isEmpty, label)
                }
                let repair = CockpitManagedRun.changeRule(for: kind, recoveryAttempt: 1)
                XCTAssertTrue(CockpitStepAudit.violations(before: before, after: after, controls: controls, changes: repair).isEmpty,
                              "a repair attempt may write (\(label))")
            }
            let plain = CockpitStepAudit.violations(before: before, after: after, controls: controls)
            XCTAssertEqual(plain.isEmpty, fixBugs, "a plain plan's step follows Fix bugs")
        }
        var fixing = CockpitControls()
        fixing.fixBugs = true
        let outsideGit = CockpitStepAudit.Snapshot(isGitRepository: false, head: nil, files: [:], scenarios: [])
        XCTAssertEqual(CockpitStepAudit.limits(of: outsideGit, controls: fixing, changes: .forbidden).count, 1,
                       "outside git a verification step says what it could not check")
        XCTAssertTrue(CockpitStepAudit.limits(of: outsideGit, controls: fixing).isEmpty)
    }

    // BUG-129: the CI step of a managed run repairs a failing check through a bounded recovery that may write; the step itself only checks.
    func testCIStepRepairsFailedChecksThroughABoundedRecoveryThatMayWrite() {
        let plan = managedPlan(done())
        guard let ci = plan.steps.first(where: { $0.kind == .checks }) else { return XCTFail("the checklist asks for CI") }
        XCTAssertEqual(ci.recovery?.boundedAttempts, 2, "a failed CI step is repaired and re-checked before the run pauses")
        XCTAssertTrue(ci.recovery?.assignment.contains("feat/sample") == true, "the repair is on the feature branch")
        XCTAssertTrue(ci.assignment.contains("do not change files in this step"), "the step's instruction no longer says to fix inside a verification")
        XCTAssertTrue(plan.structuralBlockers.isEmpty, "the composed plan is valid with the recovery")
        XCTAssertEqual(CockpitManagedRun.changeRule(for: .checks, recoveryAttempt: nil), .forbidden, "the check itself stays independent (DEC-036)")
        XCTAssertEqual(CockpitManagedRun.changeRule(for: .checks, recoveryAttempt: 1), .allowed, "its recovery attempt is the repair")
        XCTAssertEqual(CockpitManagedRun.changeRule(for: .work, recoveryAttempt: nil), .allowed)
        XCTAssertEqual(CockpitManagedRun.changeRule(for: .review, recoveryAttempt: nil), .forbidden)
        XCTAssertEqual(plan.steps.filter { $0.recovery != nil }.count, 1, "no other managed step gets a recovery")
    }

    func testMergeDoneOutsideCockpitIsEvidenceAndIsNotRepeated() {
        let plan = managedPlan(done())
        let merge = plan.steps.first { $0.kind == .merge }!
        var delivery = CockpitDeliveryEvidence(head: "abc", currentBranch: "feat/sample", branchExists: true, github: true)
        delivery.pullRequest = .init(number: 9, url: "https://example.invalid/9", state: "OPEN", headSHA: "abc", mergeCommit: nil)
        guard case .unsupported = CockpitManagedRun.support(for: merge, feature: plan.feature!, evidence: .init(results: [], managed: .init(), delivery: delivery)) else {
            return XCTFail("an open pull request is not merged")
        }
        // An agent merged it through its terminal: the merge step is supported by GitHub's answer, so the gate skips the action.
        delivery.pullRequest = .init(number: 9, url: "https://example.invalid/9", state: "MERGED", headSHA: "abc", mergeCommit: "0123456789abcdef")
        guard case .supported(let evidence) = CockpitManagedRun.support(for: merge, feature: plan.feature!, evidence: .init(results: [], managed: .init(), delivery: delivery)) else {
            return XCTFail("a merged pull request is evidence of the merge")
        }
        XCTAssertEqual(evidence, "Pull request #9 is merged as 012345678.")
    }

    func testPullRequestAndChecksAreReadFromGitHub() throws {
        let json = """
        [{"number": 12, "url": "https://example.invalid/12", "state": "MERGED", "headRefOid": "abc", "mergeCommit": {"oid": "m1"},
          "statusCheckRollup": [{"status": "COMPLETED", "conclusion": "SUCCESS"}, {"state": "SUCCESS"}]},
         {"number": 9, "url": "https://example.invalid/9", "state": "CLOSED", "headRefOid": "old", "statusCheckRollup": []}]
        """
        let read = try XCTUnwrap(CockpitDeliveryProbe.pullRequest(fromJSON: json))
        XCTAssertEqual(read.pullRequest.number, 12)
        XCTAssertEqual(read.pullRequest.mergeCommit, "m1")
        XCTAssertEqual(read.checks, .passed)
        XCTAssertEqual(CockpitDeliveryProbe.checks([["status": "IN_PROGRESS"], ["conclusion": "SUCCESS"]]), .pending)
        XCTAssertEqual(CockpitDeliveryProbe.checks([["conclusion": "FAILURE"], ["status": "QUEUED"]]), .failed)
        XCTAssertEqual(CockpitDeliveryProbe.checks([]), .none)
    }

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

    // MARK: A run reaches delivery (BUG-146)

    private func passed(_ plan: CockpitPlan, _ step: CockpitStep, recovery: Int? = nil) -> CockpitRun.StepResult {
        CockpitRun.StepResult(plan: plan, stepID: step.id, passed: true, detail: "", build: "", recoveryAttempt: recovery)
    }

    func testNoStepOfThePlanCommitsBetweenTheLastVerificationAndDelivery() throws {
        // The version used to be bumped after the re-verification: its commit made a new revision, at which no finding had a check, so
        // merge and release were blocked in every run that had a finding.
        let plan = managedPlan(done(["version": .require, "deploy": .require]))
        let kinds = plan.steps.map { $0.kind ?? .work }
        let reverify = try XCTUnwrap(kinds.firstIndex(of: .reverify)), version = try XCTUnwrap(kinds.firstIndex(of: .version))
        XCTAssertLessThan(version, try XCTUnwrap(kinds.firstIndex(of: .tests)), "the tests and the reviews examine the revision that is delivered")
        XCTAssertTrue(kinds[(reverify + 1)...].allSatisfy { $0.isExternalDelivery || $0 == .final || $0 == .checklist },
                      "after the re-verification the plan only delivers")
    }

    func testAVerifiedFixHoldsAtARevisionThatChangedOnlyTheRecords() {
        var state = CockpitManagedState()
        state.addFindings([CockpitReportedFinding(title: "Gap", detail: "d", basis: .rule, reference: "Rule")], revision: "r1")
        state.apply([CockpitFindingCheck(id: "R1", fixed: true, evidence: "Checked")], revision: "r2", verified: true)
        XCTAssertEqual(state.blockingFindings(at: "r3").map(\.id), ["R1"], "a source change needs a new check")
        XCTAssertTrue(state.blockingFindings(at: "r3", sameSource: ["r2"]).isEmpty, "a commit of the feature's records does not")
        XCTAssertTrue(state.findings[0].isStale(at: "r3"))
        XCTAssertEqual(state.evidenceRevisions, ["r2"])
        // Which commits change only the records.
        let context = feature(done())
        let folders = CockpitDeliveryProbe.recordFolders(feature: context)
        XCTAssertEqual(folders, ["docs/features", "docs/bugs"])
        XCTAssertTrue(CockpitDeliveryProbe.isRecordOnly(["docs/features/sample/requirements/REQ-001.md", "docs/bugs/BUG-001-x.md"], folders: folders))
        XCTAssertTrue(CockpitDeliveryProbe.isRecordOnly([], folders: folders))
        XCTAssertFalse(CockpitDeliveryProbe.isRecordOnly(["docs/features/sample/overview.md", "package.json"], folders: folders))
        XCTAssertFalse(CockpitDeliveryProbe.isRecordOnly(["docs/featuresX/a.md"], folders: folders))
    }

    func testRevisionsWithTheSameSourceAreReadFromGit() async throws {
        let repo = FileManager.default.temporaryDirectory.appendingPathComponent("mv-same-source-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: repo.appendingPathComponent("docs/features/sample"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: repo) }
        func git(_ args: [String]) async -> String {
            let result = await GitHubClient.execute(args, in: repo, git: true, timeout: 15)
            XCTAssertEqual(result.status, 0, "git \(args.joined(separator: " ")): \(result.stderr)")
            return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func commit(_ path: String, _ text: String) async throws -> String {
            try text.write(to: repo.appendingPathComponent(path), atomically: true, encoding: .utf8)
            _ = await git(["add", "."]); _ = await git(["commit", "-q", "-m", path])
            return await git(["rev-parse", "HEAD"])
        }
        _ = await git(["init", "-q", "-b", "main"]); _ = await git(["config", "user.name", "Test"]); _ = await git(["config", "user.email", "test@example.com"])
        let source = try await commit("app.swift", "one")
        let verified = try await commit("app.swift", "two")
        let recorded = try await commit("docs/features/sample/overview.md", "status")
        let same = await CockpitDeliveryProbe.sameSource(as: recorded, candidates: [source, verified, "0000000000000000000000000000000000000000"],
                                                         feature: feature(done()), checkout: repo)
        XCTAssertEqual(same, [verified], "only the revision whose difference is the record file; an unknown revision does not count")
        // The probe of a run carries them, and the gate and the continuation read them from it.
        var managed = CockpitManagedState()
        managed.revisions["step"] = verified
        let delivery = await CockpitDeliveryProbe.probe(root: repo, feature: feature(done()), managed: managed)
        XCTAssertEqual(delivery.head, recorded)
        XCTAssertEqual(delivery.sameSourceAsHead, [verified])
    }

    func testAContinuedRunChecksAgainWithoutReviewingAgain() throws {
        let plan = managedPlan(done())
        let review = try XCTUnwrap(plan.steps.first { $0.kind == .review }), fix = try XCTUnwrap(plan.steps.first { $0.kind == .fix })
        let reverify = try XCTUnwrap(plan.steps.first { $0.kind == .reverify }), tests = try XCTUnwrap(plan.steps.first { $0.kind == .tests })
        let work = try XCTUnwrap(plan.steps.first { ($0.kind ?? .work) == .work })
        var results = plan.steps.prefix { $0.kind != .pullRequest }.map { passed(plan, $0) }
        XCTAssertTrue(CockpitManagedRun.reviewStands(review, plan: plan.steps, results: results), "fixes and checks ran since, no implementation step")
        XCTAssertFalse(CockpitManagedRun.reviewStands(review, plan: plan.steps, results: []), "a review that never ran is made")
        XCTAssertFalse(CockpitManagedRun.reviewStands(fix, plan: plan.steps, results: results), "only a review is kept")
        // A repair attempt of a later step is not an implementation step; new implementation work is.
        results.append(passed(plan, fix, recovery: 1))
        XCTAssertTrue(CockpitManagedRun.reviewStands(review, plan: plan.steps, results: results))
        results.append(passed(plan, work))
        XCTAssertFalse(CockpitManagedRun.reviewStands(review, plan: plan.steps, results: results), "new implementation work is reviewed")

        // The fixes moved the revision on after the tests passed: the re-verification's pass at the new revision stands for them.
        var managed = CockpitManagedState()
        var delivery = CockpitDeliveryEvidence(head: "r2", currentBranch: "feat/sample", branchExists: true, github: true)
        let before = plan.steps.prefix { $0.kind != .pullRequest }
        for step in before { managed.revisions[step.id.uuidString] = "r1" }
        managed.revisions[reverify.id.uuidString] = "r2"
        let ran = before.map { passed(plan, $0) }
        guard case .supported = CockpitManagedRun.support(for: tests, in: plan.steps, feature: plan.feature!, evidence: .init(results: ran, managed: managed, delivery: delivery)) else {
            return XCTFail("the tests ran again in the re-verification at the current revision")
        }
        XCTAssertEqual(plan.steps[CockpitManagedRun.firstUnsupported(plan: plan, results: ran, managed: managed, delivery: delivery).index].kind, .pullRequest)
        // A later source change sends the run back to the tests, and from there to the re-verification, never to a state it cannot leave.
        delivery.head = "r3"
        XCTAssertEqual(plan.steps[CockpitManagedRun.firstUnsupported(plan: plan, results: ran, managed: managed, delivery: delivery).index].kind, .tests)
        // A commit of the records alone changes nothing.
        delivery.sameSourceAsHead = ["r2"]
        XCTAssertEqual(plan.steps[CockpitManagedRun.firstUnsupported(plan: plan, results: ran, managed: managed, delivery: delivery).index].kind, .pullRequest)
        // Once the work is merged, a check of the branch gates nothing more.
        delivery.sameSourceAsHead = []
        delivery.pullRequest = .init(number: 7, url: "https://example.invalid/7", state: "MERGED", headSHA: "r2", mergeCommit: "m1")
        delivery.checks = .passed
        let next = CockpitManagedRun.firstUnsupported(plan: plan, results: ran, managed: managed, delivery: delivery)
        XCTAssertFalse([.tests, .reverify].contains(plan.steps[next.index].kind ?? .work), "\(plan.steps[next.index].title)")
    }

    func testARunNeverGoesBackBeforeTheStepItWasApprovedToStartAt() throws {
        // A second run of the same plan, approved to start at the fix step, holds no result of the implementation steps. Interrupted
        // at the release, it continued from step 1 and began to implement the feature again.
        let plan = managedPlan(done())
        let fix = try XCTUnwrap(plan.steps.firstIndex { $0.kind == .fix })
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false, review: CockpitLaunchReview(startingStep: fix)))
        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: approval, at: fix))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "No open findings", build: "")))
        run.prepareAfterRestart(reason: "Interrupted")
        let delivery = CockpitDeliveryEvidence(head: "r1", currentBranch: "feat/sample", branchExists: true, github: true)
        let continuation = CockpitContinuationPlan.make(run: run, delivery: delivery)
        XCTAssertGreaterThan(continuation.continuationIndex, fix, continuation.explanation)
        XCTAssertEqual(plan.steps[continuation.continuationIndex].kind, .reverify)
        XCTAssertTrue(continuation.preservedSteps.contains { $0.contains("approved to start") })
    }

    func testADeliveryHeldBackByFindingsPausesAtOnceAndSaysWhatComesNext() throws {
        let plan = managedPlan(done(["deploy": .require]))
        let release = plan.steps.first { $0.kind == .release }!
        var state = CockpitManagedState()
        state.addFindings((1...45).map { CockpitReportedFinding(title: "Gap \($0)", detail: "d", basis: .criterion, reference: "AC \($0)") }, revision: "r1")
        state.apply(state.findings.map { CockpitFindingCheck(id: $0.id, fixed: true, evidence: "ok") }, revision: "r2", verified: true)
        let stale = CockpitManagedRun.blockedByFindings(state.blockingFindings(at: "r3"), step: release, revision: "r3", sameSource: [])
        XCTAssertFalse(stale.passed)
        XCTAssertEqual(stale.pauseForOwner, true, "no repair attempt of the release can verify a finding")
        XCTAssertEqual(stale.failureCause, .controlBlocked)
        XCTAssertTrue(stale.detail.contains("source changed after the review findings were verified"), stale.detail)
        XCTAssertTrue(stale.detail.contains("and 5 more"), "a long list is cut")
        XCTAssertTrue(stale.neededInput?.contains("without a new review") == true)
        XCTAssertTrue(stale.neededInput?.hasPrefix("Continue the run") == true)

        // Only the checks are old: the run goes back to the re-verification by itself, once for this delivery step (DEC-040).
        let blocking = state.blockingFindings(at: "r3")
        XCTAssertTrue(CockpitManagedRun.returnsToVerification(blocking, step: release, revision: "r3", sameSource: [], managed: state))
        let returning = CockpitManagedRun.blockedByFindings(blocking, step: release, revision: "r3", sameSource: [], returnsByItself: true)
        XCTAssertEqual(returning.pauseForOwner, true, "the workflow still stops on the step: the run is continued from the re-verification")
        XCTAssertTrue(returning.neededInput?.hasPrefix("Nothing: Cockpit runs the tests and Verify the changes again at r3 by itself") == true, returning.neededInput ?? "")
        var returned = state
        returned.returnedToVerification = [release.id.uuidString]
        XCTAssertFalse(CockpitManagedRun.returnsToVerification(blocking, step: release, revision: "r3", sameSource: [], managed: returned),
                       "a second block of the same step waits for the person")
        let merge = plan.steps.first { $0.kind == .merge } ?? plan.steps[0]
        XCTAssertTrue(CockpitManagedRun.returnsToVerification(blocking, step: merge, revision: "r3", sameSource: [], managed: returned), "each delivery step once")
        XCTAssertFalse(CockpitManagedRun.returnsToVerification([], step: release, revision: "r3", sameSource: [], managed: state))
        // A state saved before this field existed reads as "never returned", and the field survives a save.
        let saved = try JSONEncoder().encode(returned)
        XCTAssertEqual(try JSONDecoder().decode(CockpitManagedState.self, from: saved).returnedToVerification, [release.id.uuidString])
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
        old.removeValue(forKey: "returnedToVerification")
        XCTAssertNil(try JSONDecoder().decode(CockpitManagedState.self, from: JSONSerialization.data(withJSONObject: old)).returnedToVerification)
        state.apply([CockpitFindingCheck(id: "R1", fixed: false, evidence: "still there")], revision: "r3", verified: true)
        let open = CockpitManagedRun.blockedByFindings(state.blockingFindings(at: "r3"), step: release, revision: "r3", sameSource: [])
        XCTAssertTrue(open.detail.contains("without a verified fix or an accepted risk"))
        XCTAssertTrue(open.neededInput?.contains("Fix the review findings") == true)
        XCTAssertFalse(CockpitManagedRun.returnsToVerification(state.blockingFindings(at: "r3"), step: release, revision: "r3", sameSource: [], managed: state),
                       "an open finding is repaired by the person's Continue, not by a return to the checks")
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
        XCTAssertEqual(remedy(nil)?.contains("lint failure"), true, "an untyped failure is still read from its words")
        XCTAssertNotEqual(remedy(.missingEvidence)?.contains("lint failure"), true)
        XCTAssertNotEqual(remedy(.testFailure)?.contains("lint failure"), true)
        XCTAssertEqual(remedy(.lintFailure)?.contains("lint failure"), true)
    }

    // MARK: Partial delivery and success

    func testDeclinedMandatoryActionBlocksDeliveryAndSuccess() throws {
        let plan = managedPlan(done())
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: approval, at: 0))
        let merge = plan.steps.first { $0.kind == .merge }!
        run.updateManaged({ $0.decide(merge.id, approved: false) })
        let line = CockpitManagedRun.deliveryStatus(run).first { $0.stepID == merge.id }
        XCTAssertEqual(line?.state, .declined(blocking: true))
        XCTAssertFalse(CockpitManagedRun.deliveryComplete(run))
        run.updateManaged({ $0.external.append(CockpitExternalCompletion(stepID: merge.id, evidence: "PR #3 is merged", at: Date())) })
        XCTAssertEqual(CockpitManagedRun.deliveryStatus(run).first { $0.stepID == merge.id }?.state, .external("PR #3 is merged"))
    }

    func testPartialDeliveryShowsTheActionAReviewFindingBlocks() throws {
        let plan = managedPlan(done(["deploy": .require]))
        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false)), at: 0))
        let merge = try XCTUnwrap(plan.steps.firstIndex { $0.kind == .merge })
        for _ in 0..<merge { XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Done", build: ""))) }
        XCTAssertTrue(run.completeCurrent(.init(passed: false, detail: "Merge the pull request is blocked by review findings without a verified fix", build: "")))
        let lines = CockpitManagedRun.deliveryStatus(run)
        guard case .blocked(let reason)? = lines.first(where: { $0.stepID == plan.steps[merge].id })?.state else { return XCTFail("merge is not shown as blocked") }
        XCTAssertTrue(reason.contains("review findings"))
        XCTAssertEqual(plan.steps[merge + 1].kind, .release)
        XCTAssertEqual(lines.first { $0.stepID == plan.steps[merge + 1].id }?.state, .pending)
        XCTAssertFalse(CockpitManagedRun.deliveryComplete(run))
    }

    func testContinuationKeepsPassedStepsAndTheInterruptedAttempt() throws {
        let plan = managedPlan(done())
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: approval, at: 0))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "On the branch", build: "")))
        run.prepareAfterRestart(reason: "Time limit reached")
        XCTAssertTrue(run.isUnfinished)
        XCTAssertTrue(run.continueManaged(at: 1))
        XCTAssertEqual(run.steps[0].status, .passed)
        XCTAssertEqual(run.steps[1].status, .running)
        XCTAssertEqual(run.results.last?.interrupted, true)
        run.end()
        XCTAssertFalse(run.isUnfinished)
    }

    // MARK: Drafts and admission

    func testEachFeatureKeepsItsOwnDraft() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cockpit-drafts-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var first = CockpitDraft(feature: feature(done()), goal: "One", controls: CockpitControls(), plan: managedPlan(done()), preparation: .ready,
                                 blocker: nil, approved: nil, runID: UUID(), updated: Date())
        var other = feature(done())
        other.slug = "other"
        let second = CockpitDraft(feature: other, goal: "Two", controls: CockpitControls(), plan: nil, preparation: .blocked,
                                  blocker: "No agent", approved: nil, runID: nil, updated: Date())
        try CockpitDraftStore.save(first, root: root)
        try CockpitDraftStore.save(second, root: root)
        first.goal = "One, revised"
        try CockpitDraftStore.save(first, root: root)
        let loaded = try CockpitDraftStore.loadAll(root: root)
        XCTAssertEqual(loaded.map(\.slug), ["other", "sample"])
        XCTAssertEqual(loaded.first { $0.slug == "other" }?.blocker, "No agent")
        XCTAssertEqual(loaded.first { $0.slug == "sample" }?.goal, "One, revised")
        XCTAssertEqual(loaded.first { $0.slug == "sample" }?.runID, first.runID)
        XCTAssertNil(CockpitDraftStore.url("../escape", root: root))
    }

    func testOneUnfinishedRunPerProject() throws {
        let root = URL(fileURLWithPath: "/tmp/cockpit-admission-" + UUID().uuidString)
        let windowA = NSObject(), windowB = NSObject()
        XCTAssertNil(CockpitAdmission.reserve(root: root, owner: windowA, title: "A", saved: []))
        let blocked = CockpitAdmission.reserve(root: root, owner: windowB, title: "B", saved: [])
        XCTAssertEqual(blocked?.title, "A", "a second start at the same time is refused and names the run")
        CockpitAdmission.release(root: root, owner: windowA)
        // A saved run that is still paused blocks too, unless it is the run being continued.
        let plan = managedPlan(done())
        var paused = CockpitRun(plan: plan)
        XCTAssertTrue(paused.start(approval: try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false)), at: 0))
        paused.prepareAfterRestart()
        XCTAssertEqual(CockpitAdmission.reserve(root: root, owner: windowB, title: "B", saved: [paused])?.runID, paused.id)
        XCTAssertNil(CockpitAdmission.reserve(root: root, owner: windowB, title: "B", saved: [paused], continuing: paused.id))
        CockpitAdmission.release(root: root, owner: windowB)
        paused.end()
        XCTAssertNil(CockpitAdmission.reserve(root: root, owner: windowA, title: "A", saved: [paused]))
        CockpitAdmission.release(root: root, owner: windowA)
    }

    func testCapabilitiesAreCheckedForTheLaunchProfile() throws {
        let plan = managedPlan(done())
        let problem = try XCTUnwrap(CockpitSession.capabilityProblem(plan: plan, agents: []))
        XCTAssertTrue(problem.contains("Codex") && problem.contains("Claude Code"), problem)
        let warning = CockpitSession.permissionWarning(plan: plan)
        XCTAssertTrue(warning.contains("--dangerously-bypass-approvals-and-sandbox"), warning)
        XCTAssertTrue(warning.contains("Merge the pull request"), "the warning names the Ask me actions an agent could still do itself")
    }

    // MARK: Processes of a step

    func testProcessesStartedUnderAShellAreFoundAndStopped() async throws {
        let child = try Subprocess.start(SubprocessSpec(executable: "/bin/sleep", arguments: ["30"], timeout: 60)) { _, _ in }
        defer { child.terminate() }
        var found: [CockpitProcessRecord] = []
        for _ in 0..<50 {
            found = CockpitDelegateWatch.descendants(of: getpid()).filter { $0.pid == child.pid }
            if !found.isEmpty { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(found.first?.command, "sleep")
        XCTAssertEqual(CockpitDelegateWatch.alive(found).count, 1)
        // A record whose start time differs is another process that reused the id.
        XCTAssertTrue(CockpitDelegateWatch.alive(found.map { CockpitProcessRecord(pid: $0.pid, started: $0.started - 100, command: $0.command) }).isEmpty)
        let remaining = await CockpitDelegateWatch.stop(found, grace: 1)
        XCTAssertTrue(remaining.isEmpty)
        XCTAssertTrue(CockpitDelegateWatch.alive(found).isEmpty)
    }
}
