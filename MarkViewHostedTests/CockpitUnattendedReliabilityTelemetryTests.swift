import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The statistics of a Cockpit run are the sum of its attempts (BUG-200): each time a step's agent ran is kept with its own agent,
/// time and usage, and its usage is what its own sessions used, as the usage ledger has it.
extension CockpitUnattendedReliabilityHostTests {
    func testTelemetryAddsUpAttemptsByCategoryAgentAndStepAndOutlivesTheLogs() async throws {
        let steps = checkWorkCategories()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let ledger = try telemetryLedger(startedAt: t0, steps: steps)
        let run = try makeTelemetryRun(steps: steps, startedAt: t0, ledger: ledger)
        let liveTelemetry = try await checkLiveTelemetry(run, startedAt: t0, ledger: ledger)

        // The two ended attempts carry what they used: the figures read back the same when nothing of the ledger is given. The
        // running attempt has no saved figure yet, so without the ledger only its time is known.
        let decoded = try JSONDecoder().decode(CockpitRun.self, from: JSONEncoder().encode(run))
        let historical = CockpitRunTelemetry.build(run: decoded, live: false, now: t0.addingTimeInterval(900))
        XCTAssertEqual(historical.modelRequests, 4)
        XCTAssertEqual(historical.totalTokens, 100_000)
        XCTAssertEqual(historical.byStep[steps[1].id], liveTelemetry.byStep[steps[1].id])
        XCTAssertEqual(CockpitRunTelemetry.formatTokens(1_420_000), "1.42M")
        XCTAssertEqual(CockpitRunTelemetry.formatTokens(48_500), "48.5K")
    }

    func testWhatTheSupervisorAndThePlannerUsedForARunIsInItsTotals() async throws {
        let steps = checkWorkCategories()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let ledger = try telemetryLedger(startedAt: t0, steps: steps)
        let run = try makeTelemetryRun(steps: steps, startedAt: t0, ledger: ledger)
        // MarkView's own calls: the planner's proposal of the run's plan, two answers to a step's agent and a decision, each
        // filed under the run; a call for another run and one for no run are not this run's.
        func own(_ key: String, _ operation: AssistantOperation, for task: UsageTask?, input: Int, output: Int, seconds: Double,
                 requests: Int = 1, project: String = "/p/shop") -> UsageEntry {
            UsageEntry(key: key, started: t0.addingTimeInterval(100), seconds: seconds, project: project, operation: operation.rawValue,
                       work: .review, task: task, assistant: "claude", model: "m", tokens: UsageTokens(input: input, output: output),
                       requests: requests, source: .call)
        }
        let mine = UsageTask.cockpit(run: run.id.uuidString, step: steps[0].id.uuidString)
        try ledger.addNow([
            own("plan", .cockpitPlan, for: .cockpit(run: run.id.uuidString), input: 4_000, output: 1_000, seconds: 90, requests: 2),
            own("answer-1", .cockpitSupervisor, for: mine, input: 600, output: 100, seconds: 20),
            own("answer-2", .cockpitSupervisor, for: mine, input: 500, output: 100, seconds: 10),
            own("decision", .cockpitSupervisorDecision, for: .cockpit(run: run.id.uuidString), input: 900, output: 100, seconds: 30),
            own("other-run", .cockpitSupervisor, for: .cockpit(run: UUID().uuidString), input: 70_000, output: 0, seconds: 5),
            own("no-run", .cockpitPlan, for: nil, input: 80_000, output: 0, seconds: 5),
            own("other-project", .cockpitSupervisor, for: .cockpit(run: run.id.uuidString), input: 90_000, output: 0, seconds: 5, project: "/p/blog")
        ])

        let figures = await CockpitLedgerQuestion(run: run, project: "/p/shop", version: 0).read(from: ledger)
        XCTAssertEqual([figures.calls.supervisor.calls, figures.calls.supervisor.usage.requests, figures.calls.supervisor.usage.tokens], [3, 3, 2_300])
        XCTAssertEqual(figures.calls.supervisor.seconds, 60, accuracy: 0.01)
        XCTAssertEqual([figures.calls.planner.calls, figures.calls.planner.usage.requests, figures.calls.planner.usage.tokens], [1, 2, 5_000])
        XCTAssertEqual(figures.calls.other, CockpitRunCalls.Figure())

        let telemetry = CockpitRunTelemetry.build(run: run, live: true, now: t0.addingTimeInterval(480), ledger: figures,
                                                  logSupportedAgents: ["Claude Code", "Codex"])
        XCTAssertEqual([telemetry.modelRequests, telemetry.totalRequests], [5, 10], "the agents' requests, and with MarkView's own")
        XCTAssertEqual(telemetry.totalTokens, 110_000 + 7_300)
        XCTAssertEqual([telemetry.inputTokens, telemetry.outputTokens, telemetry.cachedTokens], [70_000 + 6_000, 20_500 + 1_300, 19_500])
        XCTAssertEqual(telemetry.byCategory.reduce(0) { $0 + $1.tokens }, 110_000, "the breakdown by type of work is the steps' own")
        XCTAssertEqual(telemetry.byAgent.reduce(0) { $0 + $1.tokens }, 110_000)

        // A run filed under its feature keeps its own calls: they are found by the run all the same.
        ledger.file(.cockpit(run: run.id.uuidString), of: "/p/shop", under: .feature("checkout"))
        ledger.waitForWrites()
        let filed = await CockpitLedgerQuestion(run: run, project: "/p/shop", version: 1).read(from: ledger)
        XCTAssertEqual(filed.calls, figures.calls)
        XCTAssertEqual(ledger.total(UsageFilter(matching: [.project: "/p/shop", .task: "feature:checkout"])).tokens, 7_300)
    }

    func testAStepNobodyStatedACategoryForIsCountedUnderNoneWhateverItsTitleSays() async throws {
        // A step added by hand, with a title full of telling words, beside a step the planner named a category for.
        let byHand = step("Fix the review findings, test and deploy the release", detail: StepDetail(agent: "Claude Code"))
        var planned = step("Implement checkout service", detail: StepDetail(agent: "Codex"))
        planned.category = .coding
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let steps = [byHand, planned, step("Run automated tests", kind: .tests)]
        let ledger = try telemetryLedger(startedAt: t0, steps: steps)
        let run = try makeTelemetryRun(steps: steps, startedAt: t0, ledger: ledger)
        let telemetry = CockpitRunTelemetry.build(run: run, live: true, now: t0.addingTimeInterval(480),
                                                  ledger: await CockpitLedgerQuestion(run: run, project: "/p/shop", version: 0).read(from: ledger),
                                                  logSupportedAgents: ["Claude Code", "Codex"])

        XCTAssertNil(telemetry.byStep[byHand.id]?.category)
        XCTAssertEqual(telemetry.byStep[planned.id]?.category, .coding)
        XCTAssertEqual(telemetry.byCategory.map(\.category), [.coding, .testing, nil], "the work with no category is a row of its own, last")
        let unstated = try XCTUnwrap(telemetry.byCategory.last)
        XCTAssertNil(unstated.category, "counted under Not stated")
        XCTAssertEqual([unstated.stepCount, unstated.tokens, unstated.requests], [1, 20_000, 2])

        // What a run measured is kept as it was: it reads back the same, with and without a category.
        let read = try JSONDecoder().decode(CockpitRun.self, from: JSONEncoder().encode(run))
        let later = CockpitRunTelemetry.build(run: read, live: false, now: t0.addingTimeInterval(900))
        XCTAssertNil(try XCTUnwrap(later.byStep[byHand.id]).category)
        XCTAssertEqual(later.byStep[planned.id]?.category, .coding)
    }

    /// Boris, 2026-12-30: "restarts must only accumulate: we must know exactly what we spent and how much on what". A step is
    /// stopped while its first agent works, given to another agent and finished; a later change of the plan removes a step that
    /// already worked. Nothing leaves the figures, and each part keeps the agent that spent it.
    func testARestartAndAChangedPlanOnlyAddToWhatTheRunSpent() throws {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }
        let design = step("Design", detail: StepDetail(agent: "Claude Code"))
        let review = step("Review", kind: .review, detail: StepDetail(agent: "Codex"))
        let ship = step("Ship", kind: .release, detail: StepDetail(agent: "Codex"))
        let plan = makePlan(steps: [design, review, ship])
        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false)), at: 0, now: t0))
        work(&run, on: design, from: at(0), to: at(600), used: usage(requests: 10, tokens: 1_000))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Designed", build: ""), now: at(600)))

        // The review's first agent works for half an hour; the run is stopped under it.
        run.beginAttempt(of: review.id, agent: "Codex", now: at(600))
        run.stop(now: at(2_400))
        run.endAttempt(of: review.id, CockpitAttemptEnd(usage: usage(requests: 40, tokens: 9_000), sessions: ["codex-review"]), now: at(2_400))
        let stopped = CockpitRunTelemetry.build(run: run, live: false, now: at(2_400))
        XCTAssertEqual([stopped.totalDurationSeconds, Double(stopped.totalTokens), Double(stopped.modelRequests)], [2_400, 10_000, 50])

        // The person gives the step to another agent and continues: the step's window in its record begins again.
        var handed = plan
        handed.setAgent("Claude Code", forStep: review.id)
        XCTAssertTrue(run.continueAfterInterruption(plan: handed, approval: try XCTUnwrap(CockpitApproval(plan: handed, productionConfirmed: false)),
                                                    at: 1, now: at(3_000)))
        XCTAssertEqual(run.steps[1].startedAt, at(3_000))
        work(&run, on: handed.steps[1], from: at(3_000), to: at(3_360), used: usage(requests: 5, tokens: 500))
        let continued = CockpitRunTelemetry.build(run: run, live: false, now: at(3_360))
        XCTAssertEqual([continued.totalDurationSeconds, Double(continued.totalTokens), Double(continued.modelRequests)], [2_760, 10_500, 55],
                       "the restart added the second agent's work to the first one's")
        let reviewed = try XCTUnwrap(continued.byStep[review.id])
        XCTAssertEqual([reviewed.durationSeconds, Double(reviewed.tokens), Double(reviewed.attempts)], [2_160, 9_500, 2])
        XCTAssertEqual([reviewed.agent, reviewed.category?.rawValue], ["Claude Code", "review"], "the step's card names who works on it now")
        XCTAssertEqual(continued.attempts.filter { $0.attempt.stepID == review.id }.map { [$0.attempt.agent, "\(Int($0.seconds))", "\($0.usage.tokens)"] },
                       [["Codex", "1800", "9000"], ["Claude Code", "360", "500"]], "each time the step ran keeps its own agent and figures")
        let byAgent = Dictionary(uniqueKeysWithValues: continued.byAgent.map { ($0.agent, [Double($0.stepCount), $0.durationSeconds, Double($0.tokens)]) })
        XCTAssertEqual(byAgent, ["Claude Code": [2, 960, 1_500], "Codex": [1, 1_800, 9_000]], "the first agent keeps what it spent on the step it lost")

        // The step fails and the plan goes on without it: its work stays in every figure of the run.
        XCTAssertTrue(run.completeCurrent(.init(passed: false, detail: "Not reviewed", build: ""), now: at(3_360)))
        let shorter = makePlan(steps: [design, ship])
        XCTAssertTrue(run.continueAfterInterruption(plan: shorter, approval: try XCTUnwrap(CockpitApproval(plan: shorter, productionConfirmed: false)),
                                                    at: 1, now: at(3_600)))
        XCTAssertFalse(run.plan.steps.contains { $0.id == review.id })
        work(&run, on: ship, from: at(3_600), to: at(3_700), used: usage(requests: 1, tokens: 100))
        let changed = CockpitRunTelemetry.build(run: try JSONDecoder().decode(CockpitRun.self, from: JSONEncoder().encode(run)),
                                                live: false, now: at(3_700))
        XCTAssertEqual([changed.totalDurationSeconds, Double(changed.totalTokens), Double(changed.modelRequests), Double(changed.totalAttempts)],
                       [2_860, 10_600, 56, 4])
        XCTAssertEqual(changed.byCategory.first { $0.category == .review }?.tokens, 9_500)
        XCTAssertEqual(changed.byAgent.first { $0.agent == "Codex" }?.tokens, 9_100)
    }

    /// Every terminal of an assistant works in the same minutes. A step counts the calls of its own agent's session, a subagent's
    /// included, inside its own time: not those of another project, of the person's own terminal or of the step beside it.
    func testAStepCountsOnlyTheCallsOfItsOwnAgentsSession() async throws {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let ledger = try temporaryLedger()
        var calls = 0
        func call(_ seconds: TimeInterval, _ tokens: Int, _ session: String) -> UsageEntry {
            calls += 1
            return UsageEntry(key: "claude:call-\(calls)", started: t0.addingTimeInterval(seconds), seconds: 1, project: "/p/shop",
                              operation: SessionLogFold.operation, work: .coding, assistant: "claude", model: "m",
                              tokens: UsageTokens(input: tokens), source: .outside, session: session)
        }
        var first = step("Check the API", detail: StepDetail(agent: "Claude Code"))
        var second = step("Check the UI", detail: StepDetail(agent: "Claude Code"))
        first.parallelGroup = "checks"; second.parallelGroup = "checks"
        let plan = makePlan(steps: [first, second, step("Verify", kind: .final)])
        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false)), at: 0, now: t0))
        let firstAttempt = UUID(), secondAttempt = UUID()
        run.beginAttempt(firstAttempt, of: first.id, agent: "Claude Code", now: t0.addingTimeInterval(10))
        run.beginAttempt(secondAttempt, of: second.id, agent: "Claude Code", now: t0.addingTimeInterval(10))
        try ledger.addNow([
            call(60, 1_000, "api"), call(120, 200, "api"),      // the first step's agent, and its subagent in the same session
            call(90, 30_000, "ui"),                              // the step that runs beside it
            call(100, 500_000, "another-project"),               // the same assistant in another window
            call(110, 70_000, ""),                               // a call that names no session
            call(5, 4_000, "api")                                // the session's call before the attempt began
        ])
        func measured() async -> CockpitRunTelemetry {
            CockpitRunTelemetry.build(run: run, live: true, now: t0.addingTimeInterval(300),
                                      ledger: await CockpitLedgerQuestion(run: run, project: "/p/shop", version: 0).read(from: ledger), logSupportedAgents: ["Claude Code"])
        }
        // Until the agents' programs have named their sessions nothing is counted: nothing is guessed from the time alone.
        let unnamed = await measured()
        XCTAssertEqual([unnamed.totalTokens, unnamed.modelRequests], [0, 0])
        XCTAssertEqual(unnamed.totalDurationSeconds, 580, "the time is the app's own clock")

        run.noteSession("api", ofAttempt: firstAttempt)
        run.noteSession("ui", ofAttempt: secondAttempt)
        run.noteSession("ui", ofAttempt: secondAttempt)
        XCTAssertEqual(run.openAttempt(of: second.id)?.sessions, ["ui"])
        let telemetry = await measured()
        XCTAssertEqual([telemetry.byStep[first.id]?.tokens, telemetry.byStep[first.id]?.requests], [1_200, 2])
        XCTAssertEqual([telemetry.byStep[second.id]?.tokens, telemetry.byStep[second.id]?.requests], [30_000, 1])
        XCTAssertEqual([telemetry.totalTokens, telemetry.modelRequests], [31_200, 3])

        // An agent that was started again inside the attempt has a second session; both are the attempt's.
        run.noteSession("api-again", ofAttempt: firstAttempt)
        try ledger.addNow([call(200, 7, "api-again")])
        let again = await measured()
        XCTAssertEqual(again.byStep[first.id]?.tokens, 1_207)

        // The step ends and runs again with a new agent program. A session of the first attempt that is saved only now is still
        // the first attempt's: it is not counted in the minutes of the second one.
        run.endAttempt(of: first.id, CockpitAttemptEnd(sessions: ["api", "seen-at-the-end"]), now: t0.addingTimeInterval(300))
        run.beginAttempt(of: first.id, agent: "Claude Code", now: t0.addingTimeInterval(400))
        run.noteSession("saved-late", ofAttempt: firstAttempt)
        let attempts = (run.attempts ?? []).filter { $0.stepID == first.id }
        XCTAssertEqual(attempts.map { $0.sessions ?? [] }, [["api", "api-again", "seen-at-the-end", "saved-late"], []])
    }

    /// A bug counts once in the run, for the step that named it first: the step that fixes the bugs of the step before it names
    /// them again in its own reports. Reports, refusals and questions are counted on the attempt as they happen, so the figure
    /// does not stop at what the run's timeline keeps.
    func testBugsCountOnceAndWhatHappenedIsCountedAsItHappens() throws {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let review = step("Review", kind: .review, detail: StepDetail(agent: "Codex"))
        let fix = step("Fix", kind: .fix, detail: StepDetail(agent: "Claude Code"))
        let plan = makePlan(steps: [review, fix, step("Verify", kind: .final)])
        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false)), at: 0, now: t0))
        func progress(_ pass: Int, _ activity: String, bugs: [String], fixes: [String] = []) -> CockpitProgress {
            CockpitProgress(passNumber: pass, activity: activity, scenarioCoverage: [], bugs: bugs, fixes: fixes, latestChange: "", blockers: [],
                            buildLogPath: nil)
        }
        run.beginAttempt(of: review.id, agent: "Codex", now: t0)
        // More reports than the timeline keeps.
        for number in 1...(CockpitRunEvent.capacity + 100) {
            XCTAssertTrue(run.recordProgress(progress(1, "Reading file \(number)", bugs: ["BUG-001", "BUG-002"]), stepID: review.id, now: t0))
        }
        run.noteRefusal("markview_create_feature refused: off", stepID: review.id, now: t0)
        run.addExchange(CockpitSupervisorExchange(stepID: review.id.uuidString, asked: t0, question: "Scope?", answer: "Yes", outOfScope: false, failed: false))
        run.endAttempt(of: review.id, CockpitAttemptEnd(), now: t0.addingTimeInterval(60))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Two bugs", build: "", progress: progress(1, "Done", bugs: ["BUG-001", "BUG-002"])),
                                          now: t0.addingTimeInterval(60)))
        run.beginAttempt(of: fix.id, agent: "Claude Code", now: t0.addingTimeInterval(60))
        XCTAssertTrue(run.recordProgress(progress(1, "Fixing", bugs: ["BUG-001", "BUG-002", "BUG-003"], fixes: ["BUG-001"]), stepID: fix.id,
                                         now: t0.addingTimeInterval(90)))

        let telemetry = CockpitRunTelemetry.build(run: run, live: true, now: t0.addingTimeInterval(120))
        XCTAssertEqual([telemetry.totalBugsFiled, telemetry.totalFixesConfirmed], [3, 1], "three different bugs are named in the run")
        XCTAssertEqual([telemetry.byStep[review.id]?.bugsFiled, telemetry.byStep[fix.id]?.bugsFiled], [2, 1])
        XCTAssertEqual((run.events ?? []).count, CockpitRunEvent.capacity)
        XCTAssertEqual(telemetry.totalProgressReports, CockpitRunEvent.capacity + 101)
        XCTAssertEqual([telemetry.totalRefusals, telemetry.supervisorQuestions, telemetry.byStep[review.id]?.supervisorQuestions], [1, 1, 1])
    }

    /// A run saved before its attempts were kept is read with the figures it saved: one attempt per step from the step's window
    /// and its snapshot, the longer of the two times, and a step the plan no longer has by its snapshot alone.
    func testARunSavedBeforeAttemptsWereKeptIsReadWithItsSavedFigures() throws {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let design = step("Design", detail: StepDetail(agent: "Claude Code"))
        let build = step("Build", detail: StepDetail(agent: "Codex"))
        let plan = makePlan(steps: [design, build])
        var saved = CockpitRun(plan: plan)
        XCTAssertTrue(saved.start(approval: try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false)), at: 0, now: t0))
        XCTAssertTrue(saved.completeCurrent(.init(passed: true, detail: "Designed", build: ""), now: t0.addingTimeInterval(120)))
        let removed = UUID()
        func snapshot(_ id: UUID, agent: String, seconds: Double, tokens: Int, requests: Int) -> CockpitStepTelemetry {
            CockpitStepTelemetry(stepID: id, category: .coding, agent: agent, model: "m", durationSeconds: seconds, requests: requests, tokens: tokens,
                                 inputTokens: tokens, outputTokens: 0, cachedTokens: 0, hasTokenLogs: true, attempts: 1,
                                 recoveryAttempts: 0, supervisorQuestions: 2, progressReports: 3, refusals: 0, bugsFiled: 0, fixesConfirmed: 0)
        }
        // As the earlier version wrote it: no attempts, a snapshot per step. The first step's snapshot remembers a longer window.
        saved.attempts = nil
        saved.stepTelemetry = [design.id.uuidString: snapshot(design.id, agent: "Claude Code", seconds: 300, tokens: 5_000, requests: 9),
                               removed.uuidString: snapshot(removed, agent: "Antigravity", seconds: 50, tokens: 0, requests: 0)]
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cockpit-saved-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try CockpitRunStore.save(saved, root: root)

        // The second step was running when the app closed: its attempt ended when the run was last seen alive.
        let read = try CockpitRunStore.load(saved.id, root: root)
        XCTAssertNil(read.stepTelemetry)
        XCTAssertEqual(read.attempts?.map(\.agent), ["Claude Code", "Codex", "Antigravity"])
        XCTAssertEqual(read.attempts?.allSatisfy { $0.endedAt != nil }, true)
        let telemetry = CockpitRunTelemetry.build(run: read, live: false, now: t0.addingTimeInterval(900))
        XCTAssertEqual([telemetry.byStep[design.id]?.durationSeconds, telemetry.byStep[removed]?.durationSeconds], [300, 50])
        XCTAssertEqual([telemetry.totalTokens, telemetry.modelRequests, telemetry.supervisorQuestions, telemetry.totalProgressReports], [5_000, 9, 4, 6])
        XCTAssertEqual(telemetry.byStep[build.id]?.durationSeconds, 0, "an attempt nobody saw end ended at the run's last sign of life")
        // Read a second time, the converted run is the same run.
        try CockpitRunStore.save(read, root: root)
        XCTAssertEqual(try CockpitRunStore.load(saved.id, root: root).attempts, read.attempts)
    }

    /// The step's clock keeps the seconds its agent waited for the person apart: a wait is no work of the attempt.
    func testTheTimeAStepWaitedForThePersonIsNotItsWork() {
        var clocks = CockpitStepClocks()
        let waiting = UUID(), working = UUID()
        clocks.begin(waiting, cycleLimit: nil, cyclesBefore: 0, at: 100)
        clocks.begin(working, cycleLimit: nil, cyclesBefore: 0, at: 100)
        clocks.setWaiting(true, waiting, at: 110)
        clocks.setWaiting(false, waiting, at: 150)
        clocks.setWaiting(true, waiting, at: 160)
        // The sessions of the agent's program are kept with the running step, so the attempt's end knows every one of them.
        let attemptID = clocks.noteSession("own", of: waiting)
        XCTAssertNotNil(attemptID)
        XCTAssertNil(clocks.noteSession("own", of: waiting), "a session already seen is not saved again")
        XCTAssertNil(clocks.noteSession("own", of: UUID()), "a step that does not run has no attempt")
        let ended = clocks.end(waiting, at: 175)
        XCTAssertEqual(ended?.waited, 55, "two waits, the second still open when the step ended")
        XCTAssertEqual(ended?.attempt.id, attemptID)
        XCTAssertEqual(ended?.attempt.sessions, ["own"])
        XCTAssertEqual(clocks.end(working, at: 200)?.waited, 0)

        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var attempt = CockpitAttemptRecord(stepID: waiting, agent: "Codex", startedAt: t0)
        XCTAssertEqual(attempt.workedSeconds(until: t0.addingTimeInterval(30)), 30, "a running attempt is measured up to now")
        attempt.endedAt = t0.addingTimeInterval(75)
        attempt.waitedSeconds = 55
        XCTAssertEqual(attempt.workedSeconds(until: t0.addingTimeInterval(900)), 20)
    }

    private func checkWorkCategories() -> [CockpitStep] {
        // What a step is for is stated: by the planner for its own steps, by the kind for MarkView's.
        var designStep = step("Architecture & spec design", detail: StepDetail(agent: "Claude Code"))
        designStep.category = .design
        var codingStep = step("Implement checkout service", detail: StepDetail(agent: "Codex"))
        codingStep.category = .coding
        let testStep = step("Run automated tests", kind: .tests, detail: StepDetail(agent: "Codex"))
        let reviewStep = step("Independent review", kind: .review, detail: StepDetail(agent: "Claude Code"))
        let fixStep = step("Fix review findings", kind: .fix, detail: StepDetail(agent: "Codex"))
        let deployStep = step("Release and deploy", kind: .release, detail: StepDetail(agent: "Codex"))

        XCTAssertEqual(UsageWork.stated(for: designStep), .design)
        XCTAssertEqual(UsageWork.stated(for: codingStep), .coding)
        XCTAssertEqual(UsageWork.stated(for: testStep), .testing)
        XCTAssertEqual(UsageWork.stated(for: reviewStep), .review)
        XCTAssertEqual(UsageWork.stated(for: fixStep), .fixing)
        XCTAssertEqual(UsageWork.stated(for: deployStep), .delivery)
        // The words of a title state nothing: such a step has no category, whatever it is called.
        XCTAssertNil(UsageWork.stated(for: step("Fix the review findings, test and deploy the release")))
        return [designStep, codingStep, testStep, reviewStep, fixStep, deployStep]
    }

    /// A run with its design and coding steps done and the test step running, each attempt with its agent's session.
    private func makeTelemetryRun(steps: [CockpitStep], startedAt t0: Date, ledger: UsageLedger) throws -> CockpitRun {
        let plan = makePlan(steps: steps)
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: approval, at: 0, now: t0))
        for (index, end) in [120.0, 420.0].enumerated() {
            let step = steps[index], begin = index == 0 ? 0.0 : 120.0
            let tool = try XCTUnwrap(CLITool.allCases.first { $0.displayName == step.agent })
            let used = CockpitUsage.recorded(tool: tool, sessions: [step.id.uuidString], from: t0.addingTimeInterval(begin),
                                             to: t0.addingTimeInterval(end), in: ledger)
            work(&run, on: step, from: t0.addingTimeInterval(begin), to: t0.addingTimeInterval(end), used: used)
            XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Done", build: "b\(index)"), now: t0.addingTimeInterval(end)))
        }
        let running = UUID()
        run.beginAttempt(running, of: steps[2].id, agent: steps[2].agent, now: t0.addingTimeInterval(420))
        run.noteSession(steps[2].id.uuidString, ofAttempt: running)
        return run
    }

    /// One attempt of `step` that ran and ended, with what the host measured for it.
    private func work(_ run: inout CockpitRun, on step: CockpitStep, from start: Date, to end: Date, used: CockpitUsage) {
        run.beginAttempt(of: step.id, agent: step.agent, now: start)
        run.endAttempt(of: step.id, CockpitAttemptEnd(usage: used, sessions: [step.id.uuidString]), now: end)
    }

    private func usage(requests: Int, tokens: Int) -> CockpitUsage {
        var usage = CockpitUsage()
        usage.requests = requests
        usage.tokens = tokens
        return usage
    }

    private func temporaryLedger() throws -> UsageLedger {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cockpit-usage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return UsageLedger(url: folder.appendingPathComponent("usage.sqlite"))
    }

    /// A ledger with the calls of the three steps of `makeTelemetryRun`, each in the session of its step, and calls of other
    /// sessions of the same assistants in the same minutes.
    private func telemetryLedger(startedAt t0: Date, steps: [CockpitStep]) throws -> UsageLedger {
        let sessions = steps.map(\.id.uuidString)
        var calls = 0
        /// `split`: the input new to the model, the output, and what the model read from its cache.
        func call(_ assistant: String, _ seconds: TimeInterval, _ split: (Int, Int, Int), _ session: String) -> UsageEntry {
            calls += 1
            return UsageEntry(key: "\(assistant):call-\(calls)", started: t0.addingTimeInterval(seconds), seconds: 1, project: "/p/shop",
                              operation: SessionLogFold.operation, work: .coding, assistant: assistant, model: "m",
                              tokens: UsageTokens(input: split.0 + split.2, cacheRead: split.2, output: split.1), source: .outside,
                              session: session)
        }
        let ledger = try temporaryLedger()
        try ledger.addNow([
            call("claude", 30, (8_000, 2_000, 2_000), sessions[0]),
            call("claude", 90, (5_000, 1_500, 1_500), sessions[0]),
            call("claude", 60, (900_000, 0, 0), "the-persons-own-terminal"),
            call("codex", 200, (30_000, 10_000, 10_000), sessions[1]),
            call("codex", 350, (20_000, 5_000, 5_000), sessions[1]),
            // The running step (the third one, from t0+420)
            call("codex", 450, (7_000, 2_000, 1_000), sessions[2]),
            call("codex", 300, (400_000, 0, 0), "another-project")
        ])
        return ledger
    }

    private func checkLiveTelemetry(_ run: CockpitRun, startedAt t0: Date, ledger: UsageLedger) async throws -> CockpitRunTelemetry {
        let liveTelemetry = CockpitRunTelemetry.build(
            run: run,
            live: true,
            now: t0.addingTimeInterval(480),
            ledger: await CockpitLedgerQuestion(run: run, project: "/p/shop", version: 0).read(from: ledger),
            logSupportedAgents: ["Claude Code", "Codex"]
        )

        XCTAssertEqual(liveTelemetry.modelRequests, 5)
        XCTAssertEqual(liveTelemetry.totalTokens, 110_000)
        XCTAssertEqual(liveTelemetry.inputTokens, 70_000)
        XCTAssertEqual(liveTelemetry.outputTokens, 20_500)
        XCTAssertEqual(liveTelemetry.cachedTokens, 19_500)
        XCTAssertTrue(liveTelemetry.untrackedAgents.isEmpty)

        let codingRow = try XCTUnwrap(liveTelemetry.byCategory.first { $0.category == .coding })
        XCTAssertEqual(codingRow.tokens, 80_000)
        XCTAssertEqual(codingRow.requests, 2)
        XCTAssertEqual(codingRow.durationSeconds, 300, accuracy: 0.1)

        let designRow = try XCTUnwrap(liveTelemetry.byCategory.first { $0.category == .design })
        XCTAssertEqual(designRow.tokens, 20_000)
        XCTAssertEqual(designRow.requests, 2)
        return liveTelemetry
    }
}
