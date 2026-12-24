import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// Managed implementation runs (agent-aware-implementation-runs): the launch advice of Build, the plan MarkView composes from the
/// Definition of Done, where evidence starts a run, the review-finding and delegation rules, the feature drafts, and the rule of one
/// unfinished run per project.
@MainActor
final class CockpitManagedRunHostTests: XCTestCase {
    func done(_ modes: [String: DoneMode] = [:]) -> DefinitionOfDone {
        var checklist = DefinitionOfDone(items: DefinitionOfDone.builtIn)
        for index in checklist.items.indices { if let mode = modes[checklist.items[index].id] { checklist.items[index].mode = mode } }
        return checklist
    }

    func feature(_ done: DefinitionOfDone, mandatory: [String] = ["pr", "ci", "merge"]) -> CockpitFeatureContext {
        CockpitFeatureContext(slug: "sample", title: "Sample", folder: "docs/features/sample", branch: "feat/sample", done: done, mandatory: mandatory)
    }

    func rules(pr: Bool = true, checks: Bool = true, release: Bool = false) -> DeliveryRules {
        DeliveryRules(integration: pr ? .pullRequest : .directToMain, checksRequired: checks, event: release ? .githubRelease : .none)
    }

    func work(_ title: String = "Implement", agent: String = "Codex", delegate: Bool? = nil) -> CockpitStep {
        CockpitStep(title: title, agent: agent, assignment: "Do \(title)", completionCondition: "\(title) done", delegate: delegate)
    }

    func managedPlan(_ checklist: DefinitionOfDone, work steps: [CockpitStep]? = nil) -> CockpitPlan {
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
                assertAudit(of: step.kind ?? .work, controls: controls, before: before, after: after)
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

    /// A verification step is audited whatever Fix bugs says; any step's recovery attempt may write.
    private func assertAudit(of kind: CockpitStepKind, controls: CockpitControls,
                             before: CockpitStepAudit.Snapshot, after: CockpitStepAudit.Snapshot) {
        let found = CockpitStepAudit.violations(before: before, after: after, controls: controls,
                                                changes: CockpitManagedRun.changeRule(for: kind, recoveryAttempt: nil))
        let label = "\(kind.rawValue), Fix bugs \(controls.fixBugs)"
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
}
