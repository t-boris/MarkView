import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension CockpitUnattendedReliabilityHostTests {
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
        XCTAssertTrue(run.completeCurrent(.init(passed: false, detail: "Missing read-only broker qualification authorization", build: "", neededInput: "Grant read-only broker authorization or attach redacted evidence", failureCause: .authenticationRequired)))
        XCTAssertTrue(run.completeCurrent(.init(passed: false, detail: "No cached authorization token found", build: "", neededInput: "Grant read-only broker authorization or attach redacted evidence", recoveryAttempt: 1, failureCause: .authenticationRequired)))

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

        let worktreeHead = try await makeFeatureWorktree(of: mainRepo, at: worktree)
        // Probe from mainRepo for branch feat/worktree-sample: must resolve the linked worktree!
        let delivery = await CockpitDeliveryProbe.probe(root: mainRepo, branch: "feat/worktree-sample")
        XCTAssertEqual(delivery.currentBranch, "feat/worktree-sample")
        XCTAssertEqual(delivery.head, worktreeHead)
        XCTAssertEqual(URL(fileURLWithPath: delivery.checkoutPath ?? "").standardizedFileURL.resolvingSymlinksInPath().path,
                       worktree.standardizedFileURL.resolvingSymlinksInPath().path)

        try checkContinuationKeepsPassedSteps(worktree: worktree, head: worktreeHead, delivery: delivery)
    }

    /// A repository on `main` with a linked worktree that has one commit on its feature branch; returns that commit.
    private func makeFeatureWorktree(of mainRepo: URL, at worktree: URL) async throws -> String {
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
        return worktreeHead
    }

    private func checkContinuationKeepsPassedSteps(worktree: URL, head worktreeHead: String, delivery: CockpitDeliveryEvidence) throws {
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
}
