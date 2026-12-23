import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// A managed run reaches delivery (BUG-146): what the plan does after verification, and where a continued run goes.
extension CockpitManagedRunHostTests {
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
}
