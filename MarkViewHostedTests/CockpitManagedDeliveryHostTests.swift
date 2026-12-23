import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// Partial delivery, drafts, the admission of one run per project and the processes of a step.
extension CockpitManagedRunHostTests {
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
