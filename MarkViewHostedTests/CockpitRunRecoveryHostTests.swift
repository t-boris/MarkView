import Foundation
import XCTest
@testable import MarkView

extension EditorHostTests {
    func testCockpitRunRecoveryAndStorage() throws {
        try CockpitRunChecks().run()
    }
}

/// A two-step run (a prerequisite, then the work) through failure, restart, storage, timeline, notices and recovery.
struct CockpitRunChecks: ConditionFirstChecks {
    let first: CockpitStep
    let second: CockpitStep
    let plan: CockpitPlan
    let approved: CockpitApproval
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    init() {
        first = CockpitStep(title: "Prerequisite", agent: "Codex", assignment: "Check", completionCondition: "Available", isPrerequisite: true)
        second = CockpitStep(title: "Work", agent: "Claude Code", assignment: "Implement", completionCondition: "Done")
        plan = CockpitPlan(goal: "Work", controls: CockpitControls(), scenarios: [], steps: [first, second], successCriteria: ["Done"], unavailableOutcomes: [], alternatives: [], productionQA: nil)
        approved = CockpitApproval(plan: plan, productionConfirmed: false)!
    }

    func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    var report: CockpitProgress { CockpitProgress(passNumber: 1, activity: "Reading the code", scenarioCoverage: [], bugs: [], fixes: [], latestChange: "", blockers: [], buildLogPath: nil) }

    func run() throws {
        let run = checkStartAndAdvance()
        try checkRestartRecovery(run)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try checkDiskRecovery(run, root: root)
        let stopping = checkStopInterrupts()
        try checkEarlierStoppedRun(stopping, root: root)
        try checkStoredRunFile(run)
        checkRevision()
        try checkTimeline()
        try checkNotifications()
        try checkLeversAndNotes()
        checkPrerequisiteBlockers()
        checkBoundedRecovery()
        try checkStepResponses()
        checkRouteOverflow()
    }

    private func checkStartAndAdvance() -> CockpitRun {
        var run = CockpitRun(plan: plan)
        checkPassingToFinish(&run)
        checkRestartAndPause(&run)
        return run
    }

    private func checkPassingToFinish(_ run: inout CockpitRun) {
        check(!run.start(approval: approved, at: 9), "an invalid selected step is refused")
        check(run.start(approval: approved, at: 0), "the approved plan starts")
        check(run.completeCurrent(.init(passed: false, detail: "Unavailable", build: "build-1")) && run.status == .paused && run.currentIndex == 0, "a failed prerequisite pauses before the next step")
        check(run.retryPrerequisite() && run.status == .running, "the prerequisite can be retried")
        check(run.completeCurrent(.init(passed: true, detail: "Available", build: "build-1")) && run.currentIndex == 1, "passing advances to the next step")
        check(run.completeCurrent(.init(passed: true, detail: "Done", build: "build-2")) && run.status == .finished, "the final result finishes the run")
        check(run.results.count == 3 && run.results.first?.plan == plan && run.results.last?.build == "build-2", "results retain their plan and build")
    }

    private func checkRestartAndPause(_ run: inout CockpitRun) {
        check(run.start(approval: approved, at: 1) && run.steps[0].status == .skipped, "a user can start at any selected step")
        run.pauseAtBoundary(reason: "Paused by user")
        check(run.status == .paused && run.resumeAtBoundary() && run.status == .running, "a user can pause and resume at a safe boundary")
        var changed = plan; changed.goal = "Different"
        var other = CockpitRun(plan: changed)
        check(!other.start(approval: approved, at: 0), "an approval cannot start a changed plan")
    }

    private func checkRestartRecovery(_ run: CockpitRun) throws {
        let restored = try JSONDecoder().decode(CockpitRun.self, from: JSONEncoder().encode(run))
        check(restored == run, "run state and historical results round-trip")
        var recovered = restored
        recovered.prepareAfterRestart()
        check(recovered.status == .paused && recovered.steps[1].status == .interrupted && !recovered.resumeAtBoundary(),
              "recovery pauses an interrupted step without replaying it")
        var withEvidence = run
        let evidence = CockpitProgress(passNumber: 1, activity: "Partial work", scenarioCoverage: [], bugs: [], fixes: [], latestChange: "File changed", blockers: [], buildLogPath: nil)
        check(withEvidence.recordProgress(evidence, stepID: second.id), "partial step evidence is recorded while running")
        withEvidence.prepareAfterRestart()
        var chooseOther = withEvidence
        check(chooseOther.continueAfterInterruption(plan: plan, approval: approved, at: 0) && chooseOther.currentIndex == 0,
              "the person may choose a different step instead of repeating the interrupted one")
        check(withEvidence.steps[1].progress == evidence && withEvidence.continueAfterInterruption(plan: plan, approval: approved, at: 1),
              "the person can explicitly choose to repeat an interrupted step after seeing its evidence")
        check(withEvidence.results.last?.interrupted == true && withEvidence.results.last?.progress == evidence,
              "the continued run retains the interrupted step's evidence without treating it as completed")
    }
}

// MARK: Storage

extension CockpitRunChecks {

    private func checkDiskRecovery(_ run: CockpitRun, root: URL) throws {
        try CockpitRunStore.save(run, root: root)
        let diskRun = try CockpitRunStore.load(run.id, root: root)
        check(diskRun.status == .paused && diskRun.steps[1].status == .interrupted && diskRun.results == run.results,
              "disk recovery preserves results and presents an interrupted run paused")
        let listed = try CockpitRunStore.loadAll(root: root)
        check(listed.count == 1 && listed[0].id == run.id && listed[0].status == .paused && listed[0].waitingReason.contains("background processes"),
              "listing saved runs warns about interruption and detached processes without resuming")
    }

    private func checkStopInterrupts() -> CockpitRun {
        // A stop interrupts the step that was running, so the stopped run can go on from it (BUG-143); a run stopped by an earlier
        // version, saved with its step still running, loads with that step interrupted.
        var stopping = CockpitRun(plan: plan)
        check(stopping.start(approval: approved, at: 0) && stopping.completeCurrent(.init(passed: true, detail: "Available", build: "b"))
              && stopping.currentIndex == 1 && stopping.steps[1].status == .running, "a run reaches its second step")
        stopping.stop()
        check(stopping.status == .stopped && stopping.steps[1].status == .interrupted && stopping.steps[1].endedAt != nil
              && stopping.waitingReason == CockpitRun.stoppedStepReason, "a stop interrupts the running step and says why")
        checkStoppedRunGoesOn(stopping)
        return stopping
    }

    private func checkStoppedRunGoesOn(_ stopping: CockpitRun) {
        check(CockpitRunPhase(run: stopping, coordinator: nil) == .interrupted && !stopping.isUnfinished,
              "a stopped run with an interrupted step can go on, and it no longer holds the project")
        let stoppedHandoff = stopping.effectivePauseHandoff
        check(stoppedHandoff.causeSummary == CockpitRun.stoppedStepReason && stoppedHandoff.neededAction.contains("Retry the interrupted step")
              && !stoppedHandoff.neededAction.contains("end this run"), "the stopped run says why it stopped and offers no End, as it has ended")
        var goingOn = stopping
        check(goingOn.continueAfterInterruption(plan: plan, approval: approved, at: 1) && goingOn.status == .running
              && goingOn.steps[0].status == .passed && goingOn.steps[1].status == .running,
              "the stopped run goes on from the interrupted step and keeps the one that passed")
    }

    private func checkEarlierStoppedRun(_ stopping: CockpitRun, root: URL) throws {
        var legacyJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(stopping)) as? [String: Any])
        var legacySteps = try XCTUnwrap(legacyJSON["steps"] as? [[String: Any]])
        legacySteps[1]["status"] = "running"
        legacySteps[1]["endedAt"] = nil
        legacyJSON["steps"] = legacySteps
        legacyJSON["waitingReason"] = ""
        let legacyStopped = try JSONDecoder().decode(CockpitRun.self, from: JSONSerialization.data(withJSONObject: legacyJSON))
        check(legacyStopped.status == .stopped && legacyStopped.steps[1].status == .running,
              "fixture: a run stopped by an earlier version kept its step running")
        try CockpitRunStore.save(legacyStopped, root: root)
        let settled = try CockpitRunStore.load(legacyStopped.id, root: root)
        check(settled.status == .stopped && settled.steps[1].status == .interrupted && settled.steps[1].endedAt == legacyStopped.lastKnownActivity
              && CockpitRunPhase(run: settled, coordinator: nil) == .interrupted,
              "a stopped run saved with its step running loads with that step interrupted, as of when it was last seen")
    }

    private func checkStoredRunFile(_ run: CockpitRun) throws {
        // The file of a run is a schema-versioned store (AR-36). The legacy fixture is what the store wrote before the envelope: the run
        // encoded with a plain `JSONEncoder`.
        let storeRoot = StoreFixture.folder("cockpit-run-store")
        defer { try? FileManager.default.removeItem(at: storeRoot) }
        let file = storeRoot.appendingPathComponent(".dde/cockpit/runs/\(run.id.uuidString).json")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let legacyBytes = try JSONEncoder().encode(run)
        try legacyBytes.write(to: file)
        try checkLegacyRunFile(run, file: file, root: storeRoot)
        try checkDamagedRunFile(run, file: file, root: storeRoot)
        try checkNewerRunFile(run, file: file, root: storeRoot)
    }

    private func checkLegacyRunFile(_ run: CockpitRun, file: URL, root storeRoot: URL) throws {
        let upgraded = try CockpitRunStore.load(run.id, root: storeRoot)
        check(upgraded.results == run.results && upgraded.plan == run.plan && upgraded.status == .paused, "legacy run file: it loads intact")
        check(StoreFixture.envelope(file) == nil, "legacy run file: loading leaves it as written")
        try CockpitRunStore.save(run, root: storeRoot)
        check(StoreFixture.envelope(file)?.schema == 1 && StoreFixture.backups(of: file).isEmpty, "legacy run file: the next save writes the envelope, with no backup")
        let reloadedRun = try CockpitRunStore.load(run.id, root: storeRoot)
        check(reloadedRun.results == run.results, "legacy run file: the envelope reloads with the same results")
        let permissions = (try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber)?.intValue
        check(permissions == 0o600, "a run file stays private to the user")
    }

    private func checkDamagedRunFile(_ run: CockpitRun, file: URL, root storeRoot: URL) throws {
        let junk = Data("{ \"plan\": ".utf8)
        try junk.write(to: file)
        var failedToLoad = false
        do { _ = try CockpitRunStore.load(run.id, root: storeRoot) } catch { failedToLoad = true }
        let listedDamaged = try? CockpitRunStore.loadAll(root: storeRoot)
        check(failedToLoad && listedDamaged == nil, "damaged run file: it is an error, never an empty run")
        check(StoreFixture.bytes(file) == junk && StoreFixture.backups(of: file).isEmpty, "damaged run file: loading leaves it as it is")
        try CockpitRunStore.save(run, root: storeRoot)
        check(StoreFixture.backups(of: file).count == 1 && StoreFixture.bytes(StoreFixture.backups(of: file)[0]) == junk,
              "damaged run file: a save keeps the old bytes in a dated backup")
    }

    private func checkNewerRunFile(_ run: CockpitRun, file: URL, root storeRoot: URL) throws {
        let future = Data(StoreFixture.newerFile(payload: "{}").utf8)
        try future.write(to: file)
        var refused = false
        do { try CockpitRunStore.save(run, root: storeRoot) } catch SchemaStoreError.newerSchemaVersion { refused = true }
        check(refused && StoreFixture.bytes(file) == future, "newer run file: a save is refused and the file is untouched")
    }

    private func checkRevision() {
        var revising = CockpitRun(plan: plan)
        check(revising.start(approval: approved, at: 0), "a revisable run starts")
        var revisedPlan = plan; revisedPlan.goal = "Revised goal"
        let revisedApproval = CockpitApproval(plan: revisedPlan, productionConfirmed: false)!
        check(revising.queueRevision(plan: revisedPlan, approval: revisedApproval, at: 1, fingerprint: "revision"), "a reviewed revision is persisted as pending")
        check(!revising.applyRevision(fingerprint: "wrong"), "an unexpected revision cannot be applied")
        check(revising.completeCurrent(.init(passed: true, detail: "Old plan", build: "b1")) && revising.applyRevision(fingerprint: "revision"), "the revision applies after the previous step")
        check(revising.plan == revisedPlan && revising.currentIndex == 1 && revising.results.first?.plan == plan,
              "earlier results retain their original plan after revision")
        // A boundary-paused run (step waiting) produces a resumable handoff and can continue via continueAfterInterruption.
        var boundary = CockpitRun(plan: plan)
        check(boundary.start(approval: approved, at: 0), "boundary run starts")
        boundary.pauseAtBoundary(reason: "Paused by user")
        let boundaryHandoff = CockpitPauseHandoff.make(for: boundary)
        check(boundaryHandoff.cause == .pausedByUser && boundaryHandoff.recommendedActions.contains(.resumeRun),
              "boundary-paused run offers resume handoff")
        check(boundary.continueAfterInterruption(plan: plan, approval: approved, at: 0),
              "boundary-paused run continues after interruption")
        check(boundary.status == .running && boundary.steps[0].status == .running,
              "continued boundary run marks step running")
    }
}
