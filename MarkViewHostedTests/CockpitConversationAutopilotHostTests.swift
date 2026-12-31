import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The supervisor deciding in the owner's place (cockpit-runs-to-the-end-the-supervisor-decides), and records saved before the
/// conversation existed.
extension CockpitConversationHostTests {
    // MARK: The supervisor decides in the owner's place

    func testTheSupervisorDecidesEveryStopThatWaitsForTheOwnerOnceAndNothingElse() throws {
        for cause in [CockpitPauseHandoff.Cause.needsApproval, .needsInput, .prerequisiteFailed, .externalAuthorization, .controlBlocked,
                      .planChangeNeeded, .disclosedBlocker] {
            XCTAssertTrue(CockpitAutopilot.decides(try pausedRun(cause: cause)), "\(cause)")
        }
        for cause in [CockpitPauseHandoff.Cause.limitReached, .pausedByUser, .appRestarted, .reconciliationUnknown, .delegatesRunning] {
            XCTAssertFalse(CockpitAutopilot.decides(try pausedRun(cause: cause)), "\(cause) is not the supervisor's to decide")
        }
        let unsupervised = try pausedRun(supervisor: false)
        XCTAssertTrue(CockpitConversation.isOffered(for: unsupervised), "the owner may still talk to it")
        XCTAssertFalse(CockpitAutopilot.decides(unsupervised), "a run without a supervisor waits for the owner")

        var undecided = try pausedRun()
        let key = try XCTUnwrap(CockpitAutopilot.pauseKey(undecided))
        undecided.changeConversation { $0.undecided = CockpitConversation.Undecided(pause: key, reason: "No answer.") }
        XCTAssertFalse(CockpitAutopilot.decides(undecided), "a stop it could not decide waits for the owner")
        let again = try stoppedAgain(undecided)
        XCTAssertNotEqual(CockpitAutopilot.pauseKey(again), key, "a retry that stops again is a new stop")
        XCTAssertTrue(CockpitAutopilot.decides(again))
        XCTAssertNil(CockpitAutopilot.pauseKey(try pausedRun().with { XCTAssertTrue($0.retryFailedStep()) }), "a running run has no stop")

        var cut = try pausedRun()
        var lever = CockpitLiveSwitches()
        lever.supervisorCut = true
        cut.setSwitches(lever)
        XCTAssertFalse(CockpitAutopilot.decides(cut), "the owner switched the supervisor off while the run went")
        let busy = try pausedRun().with { run in
            run.changeConversation { conversation in
                for index in 0..<CockpitAutopilot.decisionsPerRun {
                    conversation.add(.init(at: Date(), author: .supervisor, text: "Decision \(index)", decidedForOwner: true, stepID: UUID()))
                }
            }
        }
        XCTAssertFalse(CockpitAutopilot.decides(busy), "past the run's bound every stop waits for the owner")
    }

    /// BUG-195: the bound on the supervisor's decisions belongs to the run's place, not to a step's id. A change that replaces the
    /// stopped step by a new one does not start the count again; a step that passes does.
    func testDecisionsThatGetTheRunNoFurtherAreCountedWhateverStepTheyNamed() throws {
        var run = try pausedRun()
        XCTAssertEqual(CockpitAutopilot.decisionsWithoutProgress(in: run), 0)
        XCTAssertFalse(CockpitAutopilot.mustPark(run))
        let first = Date()
        run.changeConversation { $0.add(.init(at: first, author: .supervisor, text: "Rewrite the step.", decidedForOwner: true, stepID: UUID())) }
        XCTAssertFalse(CockpitAutopilot.mustPark(run), "one decision is not the bound")
        run.changeConversation { conversation in
            conversation.add(.init(at: first.addingTimeInterval(1), author: .person, text: "What happened?"))
            conversation.add(.init(at: first.addingTimeInterval(2), author: .supervisor, text: "It stopped on the hosting project."))
            conversation.add(.init(at: first.addingTimeInterval(3), author: .supervisor, text: "Rewrite it again.", decidedForOwner: true, stepID: UUID()))
        }
        XCTAssertEqual(CockpitAutopilot.decisionsWithoutProgress(in: run), 2, "the answers of a conversation are not decisions")
        XCTAssertTrue(CockpitAutopilot.mustPark(run), "two decisions on two replaced steps, and no step passed: the stop must be parked")
        XCTAssertEqual(CockpitAutopilot.decisionsWithoutProgress(in: run, by: first), 1, "the first decision's own place is 1")

        // The step passes: the decisions before it got the run further, and the next stop starts a new count.
        XCTAssertTrue(run.retryFailedStep())
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Prepared on the preview address", build: "b2"), now: first.addingTimeInterval(10)))
        XCTAssertTrue(run.completeCurrent(.init(passed: false, detail: "Publishing needs the domain", build: "", neededInput: "Choose the domain"),
                                          now: first.addingTimeInterval(20)))
        XCTAssertEqual(run.status, .paused)
        XCTAssertEqual(CockpitAutopilot.decisionsWithoutProgress(in: run), 0)
        XCTAssertFalse(CockpitAutopilot.mustPark(run))
        XCTAssertEqual(CockpitAutopilot.decisions(in: run.conversation), 2, "the run's own bound still counts every decision")
    }

    // MARK: The last step is left to the owner (BUG-196)

    /// A two-step run paused on its failed last step, the final verification; the first step passed.
    private func pausedOnLastStep() throws -> CockpitRun {
        let steps = [step("Write the notes app"), step("Final verification", prerequisite: true)]
        var controls = CockpitControls()
        controls.supervisor = true
        let plan = CockpitPlan(goal: "Launch the notes app", controls: controls, scenarios: [], steps: steps, successCriteria: ["The owner confirmed the launch"],
                               unavailableOutcomes: [], alternatives: [], productionQA: nil)
        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false)), at: 0))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Notes app written", build: "b1")))
        XCTAssertTrue(run.completeCurrent(.init(passed: false, detail: "One criterion needs the owner's confirmation", build: "",
                                          neededInput: "Confirm the launch", pauseForOwner: true)))
        XCTAssertEqual(run.status, .paused)
        run.setPauseHandoff(CockpitPauseHandoff(stepID: steps[1].id, stepNumber: 2, stepTitle: steps[1].title, cause: .needsInput,
                                                causeSummary: "One criterion needs the owner's confirmation", triedActions: [],
                                                neededAction: "Confirm the launch", externalAuthorizationRequired: false,
                                                recommendedActions: [.retryStep, .openPlanForReview], preservedPassedSteps: 1))
        return run
    }

    func testTheLastStepIsParkedByEndingTheRunAsFinished() throws {
        var run = try pausedOnLastStep()
        let stepID = run.plan.steps[1].id
        let middle = try pausedRun()
        XCTAssertTrue(run.stoppedOnLastStep)
        XCTAssertFalse(middle.stoppedOnLastStep, "steps follow the stopped one")
        var withStepsLeft = middle
        XCTAssertFalse(withStepsLeft.finishLeavingLastStep(), "a run with steps left is not ended this way")
        XCTAssertEqual(withStepsLeft, middle)

        // The run ends when the answer takes every step out; a last step that must be parked is ended without an answer.
        let retry = try XCTUnwrap(CockpitConversation.parse(answer(["decided": ["Ask once more"]])))
        let empty = try XCTUnwrap(CockpitConversation.parse(answer(["proposesChange": true, "proposalSummary": "Leave it to the owner."])))
        XCTAssertEqual(CockpitAutopilot.outcome(of: retry, proposal: nil, run: run, mustPark: false), .retry)
        XCTAssertFalse(CockpitAutopilot.endsWithoutAsking(run), "the supervisor has decided nothing yet")
        XCTAssertFalse(CockpitAutopilot.endsWithoutAsking(middle))
        let none = try XCTUnwrap(CockpitConversation.proposal(try XCTUnwrap(empty.draft), for: run))
        XCTAssertEqual(none.refusal, "It leaves no step to run from step 2.", "as a change of the plan it cannot be applied")
        XCTAssertEqual(CockpitAutopilot.outcome(of: empty, proposal: none, run: run, mustPark: false), .finish)
        let cut = try XCTUnwrap(CockpitConversation.proposal(try XCTUnwrap(empty.draft), for: middle))
        XCTAssertEqual(CockpitAutopilot.outcome(of: empty, proposal: cut, run: middle, mustPark: false), .refused("It leaves no step to run from step 2."),
                       "a run that still has steps to run is not ended by the supervisor")
        XCTAssertTrue(CockpitAutopilot.request(run: run, mustPark: false, refusal: nil).contains("A change with no steps parks it and ends the run as finished"))
        XCTAssertFalse(CockpitAutopilot.request(run: middle, mustPark: false, refusal: nil).contains("ends the run as finished"))

        // The step is listed for the owner, the run is finished, and the step it left is no failure of the run.
        let left = CockpitAutopilot.parking([], run: run, stepID: stepID, mustPark: false, finishes: true)
        XCTAssertEqual(left.map(\.need), ["The supervisor left it to you: Confirm the launch"])
        XCTAssertEqual(left.first?.step?.id, stepID)
        var unlisted = run
        XCTAssertTrue(unlisted.finishLeavingLastStep())
        XCTAssertEqual(CockpitRunPhase(run: unlisted, coordinator: nil), .finishedWithFailures, "a failed last step nobody was told about is a failure")
        run.changeConversation { $0.waiting = left }
        let before = run
        XCTAssertTrue(run.finishLeavingLastStep())
        XCTAssertEqual(run.status, .finished)
        XCTAssertNil(run.currentIndex)
        XCTAssertNil(run.pauseHandoff)
        XCTAssertEqual(run.steps.map(\.status), [.passed, .failed], "the step stays as it ended, with its report")
        XCTAssertEqual(run.events?.last?.kind, .finished)
        XCTAssertEqual(run.events?.last?.text, "Finished; the last step waits for the owner: Final verification.")
        XCTAssertTrue(run.completionVerdict.unresolvedFailures.isEmpty, "what waits for the owner is no failure of the run")
        XCTAssertEqual(CockpitRunPhase(run: run, coordinator: nil), .finishedWaiting)
        XCTAssertEqual(CockpitRunPhase.finishedWaiting.title, "Finished \u{00B7} waits for you")
        XCTAssertEqual(CockpitNotice.transition(from: before, to: run)?.title, "Cockpit run finished \u{00B7} 1 item waits for you")
        XCTAssertEqual(CockpitParkedItems(finished: run)?.count, 1)
        XCTAssertFalse(run.finishLeavingLastStep(), "a finished run is ended once")
        // The step can still be run later, from what waits for the owner.
        XCTAssertEqual(CockpitAutopilot.waitingPlan(for: run)?.steps.map(\.title), ["Final verification"])
    }

    /// The stop at the last step after two decisions that got the run no further: MarkView ends the run by itself, without asking a model.
    func testALastStepThatMustBeParkedEndsTheRunWithoutAskingTheSupervisor() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("markview-last-step-left-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var run = try pausedOnLastStep()
        let stepID = run.plan.steps[1].id
        run.changeConversation { conversation in
            for text in ["Rewrite the verification.", "Rewrite it again."] {
                conversation.add(.init(at: Date(), author: .supervisor, text: text, decidedForOwner: true, stepID: UUID()))
            }
        }
        XCTAssertTrue(CockpitAutopilot.endsWithoutAsking(run))
        try CockpitRunStore.save(run, root: root)
        let (workspace, host, session) = try await savedRunSession(root: root)
        defer { workspace.windowWillClose() }

        let requests = RequestLog()
        AIAssistantRunner.setTestRunner { request, _, _ in
            await requests.add(request)
            return try CLICompletion.Result(text: "", structured: [
                "answer": "Retry it once more.", "decided": [String](), "open": [String](), "waitingForOwner": [[String: Any]](),
                "proposesChange": false, "proposalSummary": "", "steps": [[String: Any]](),
            ], inputTokens: 1, outputTokens: 1, costUSD: nil)
        }
        XCTAssertTrue(CockpitAutopilot.decides(run))
        session.decideForOwner(run)
        for _ in 0..<200 where (try? CockpitRunStore.load(run.id, root: root).status) != .finished { try await Task.sleep(nanoseconds: 20_000_000) }

        let saved = try CockpitRunStore.load(run.id, root: root)
        XCTAssertEqual(saved.status, .finished, "the run ended at its last step")
        let requested = await requests.count
        XCTAssertEqual(requested, 0, "no model was asked: nothing it could answer changes what must happen")
        XCTAssertEqual(saved.conversation?.waiting?.map(\.step?.id), [stepID])
        XCTAssertEqual(saved.conversation?.waiting?.first?.need, "The run got no further after 2 decisions of the supervisor: Confirm the launch")
        XCTAssertNil(saved.conversation?.undecided)
        XCTAssertEqual(CockpitRunPhase(run: saved, coordinator: nil), .finishedWaiting)
        XCTAssertEqual(session.savedRuns.first { $0.id == run.id }?.status, .finished, "the window shows it finished")
        withExtendedLifetime(host) {}
    }

    func testAStepThatMustBeParkedCannotComeBackAndIsKeptForTheOwner() throws {
        var run = try pausedRun()
        let stepID = run.plan.steps[1].id
        let copy = CockpitConversation.Draft(summary: "Try the hosting project once more", steps: [
            .init(from: 0, title: "prepare the hosting project ", assignment: "Use the free plan", completionCondition: "Prepared", isPrerequisite: true),
            .init(from: 3, title: "", assignment: "", completionCondition: "", isPrerequisite: false),
            .init(from: 4, title: "", assignment: "", completionCondition: "", isPrerequisite: false)])
        let answer = try XCTUnwrap(CockpitConversation.parse(answer(["proposesChange": true, "proposalSummary": "Again."])))
        let proposal = try XCTUnwrap(CockpitConversation.proposal(copy, for: run))
        XCTAssertNil(proposal.refusal)
        XCTAssertEqual(CockpitAutopilot.outcome(of: answer, proposal: proposal, run: run, mustPark: false), .revise)
        XCTAssertEqual(CockpitAutopilot.outcome(of: answer, proposal: proposal, run: run, mustPark: true),
                       .refused("It put a new step in the place of the one that had to be parked."))
        // The same holds for a new step in other words: what the plan did not have is not put there while a stop must be parked.
        let other = CockpitConversation.Draft(summary: "Reconcile the parked step", steps: [
            .init(from: 0, title: "Reconcile the parked hosting step", assignment: "Report what the hosting project still needs", completionCondition: "Reported", isPrerequisite: true),
            .init(from: 3, title: "", assignment: "", completionCondition: "", isPrerequisite: false),
            .init(from: 4, title: "", assignment: "", completionCondition: "", isPrerequisite: false)])
        let reworded = try XCTUnwrap(CockpitConversation.proposal(other, for: run))
        XCTAssertNil(reworded.refusal)
        XCTAssertEqual(CockpitAutopilot.outcome(of: answer, proposal: reworded, run: run, mustPark: true),
                       .refused("It put a new step in the place of the one that had to be parked."))

        // The answer that parks it forgot to list it: MarkView keeps it for the owner all the same.
        let kept = CockpitAutopilot.parking([], run: run, stepID: stepID, mustPark: true)
        XCTAssertEqual(kept.map(\.title), ["Prepare the hosting project"])
        XCTAssertEqual(kept.first?.kind, .other)
        XCTAssertEqual(kept.first?.step?.id, stepID)
        XCTAssertEqual(kept.first?.need, "The run got no further after 2 decisions of the supervisor: Choose the billing account, the region and the plan")
        XCTAssertEqual(CockpitAutopilot.parking(kept, run: run, stepID: stepID, mustPark: true), kept, "listed once")
        XCTAssertTrue(CockpitAutopilot.parking([], run: run, stepID: stepID, mustPark: false).isEmpty)

        // Each decision in the owner's place is on the run's timeline.
        var decided = proposal
        decided.summary = "Park the hosting project; publish on the preview address."
        run.changeConversation { $0.add(.init(at: Date(), author: .supervisor, text: "## What I decided", proposal: decided, decidedForOwner: true, stepID: stepID)) }
        XCTAssertEqual(run.events?.last?.kind, .note)
        XCTAssertEqual(run.events?.last?.text, "The supervisor decided in your place: Park the hosting project; publish on the preview address.")
        XCTAssertEqual(run.events?.last?.stepID, stepID.uuidString)
    }

    func testTheSupervisorIsAskedToDecideWithTheStopAndTheRuleToPark() throws {
        let run = try pausedRun()
        let request = CockpitAutopilot.request(run: run, mustPark: false, refusal: nil)
        let prompt = CockpitConversation.prompt(run: run, conversation: CockpitConversation(), request: request)
        XCTAssertTrue(prompt.contains("What it needs from the person: Choose the billing account, the region and the plan"))
        XCTAssertTrue(prompt.hasSuffix("MarkView asks you to decide now, in the owner's place, how the run goes on from step 2 (Prepare the hosting project)."))
        XCTAssertFalse(prompt.contains("The conversation (oldest first"), "no conversation yet: none is shown")
        XCTAssertTrue(CockpitAutopilot.systemPrompt.contains("spending money"))
        XCTAssertTrue(CockpitAutopilot.systemPrompt.contains("real (non-synthetic) personal data"))
        let parking = CockpitAutopilot.request(run: run, mustPark: true, refusal: "It kept the step.")
        XCTAssertTrue(parking.contains("Park it now"))
        XCTAssertTrue(parking.hasSuffix("Your previous answer could not be carried out: It kept the step. Answer again."))
    }

    func testOnlyAnAnswerMarkViewCanCarryOutIsCarriedOut() throws {
        let run = try pausedRun()
        let retry = try XCTUnwrap(CockpitConversation.parse(answer(["decided": ["Region: Frankfurt"]])))
        XCTAssertEqual(CockpitAutopilot.outcome(of: retry, proposal: nil, run: run, mustPark: false), .retry)
        XCTAssertEqual(CockpitAutopilot.outcome(of: retry, proposal: nil, run: run, mustPark: true),
                       .refused("It did not park the step that stopped again."))

        let parks = try XCTUnwrap(CockpitConversation.parse(answer([
            "proposesChange": true, "proposalSummary": "Park the hosting project.",
            "steps": [["from": 3, "title": "", "assignment": "", "completionCondition": "", "isPrerequisite": false],
                      ["from": 4, "title": "", "assignment": "", "completionCondition": "", "isPrerequisite": false]],
        ])))
        let parked = try XCTUnwrap(CockpitConversation.proposal(try XCTUnwrap(parks.draft), for: run))
        XCTAssertNil(parked.refusal)
        XCTAssertEqual(CockpitAutopilot.outcome(of: parks, proposal: parked, run: run, mustPark: true), .revise, "parking the step is what must happen")

        let keeps = try XCTUnwrap(CockpitConversation.parse(answer([
            "proposesChange": true, "proposalSummary": "Ask again in the step.",
            "steps": [["from": 2, "title": "Prepare the hosting project", "assignment": "Use the free plan", "completionCondition": "", "isPrerequisite": true],
                      ["from": 3, "title": "", "assignment": "", "completionCondition": "", "isPrerequisite": false],
                      ["from": 4, "title": "", "assignment": "", "completionCondition": "", "isPrerequisite": false]],
        ])))
        let kept = try XCTUnwrap(CockpitConversation.proposal(try XCTUnwrap(keeps.draft), for: run))
        XCTAssertEqual(CockpitAutopilot.outcome(of: keeps, proposal: kept, run: run, mustPark: false), .revise)
        XCTAssertEqual(CockpitAutopilot.outcome(of: keeps, proposal: kept, run: run, mustPark: true),
                       .refused("It kept the step that stopped again, which had to be parked."))
        var refused = kept
        refused.refusal = "The revised plan widens a control."
        XCTAssertEqual(CockpitAutopilot.outcome(of: keeps, proposal: refused, run: run, mustPark: false), .refused("The revised plan widens a control."))
    }

    func testWhatWaitsForTheOwnerKeepsItsStepIsNoFailureAndOpensAsANewPlan() throws {
        var run = try pausedRun()
        let parsed = try XCTUnwrap(CockpitConversation.parse(answer([
            "waitingForOwner": [["step": 2, "title": "", "need": "Choose the paid plan on the team account", "kind": "money"],
                                ["step": 0, "title": "Sign the hosting contract", "need": "Sign it", "kind": "outsideLogin"],
                                ["step": 3, "title": "Publish", "need": "  ", "kind": "money"]],
        ])))
        let waiting = CockpitConversation.waiting(parsed.waiting, run: run, earlier: [])
        XCTAssertEqual(waiting.map(\.title), ["Prepare the hosting project", "Sign the hosting contract"], "an item without a need is dropped")
        XCTAssertEqual(waiting.map(\.kind), [.money, .outsideLogin])
        XCTAssertEqual(waiting[0].step?.id, run.plan.steps[1].id, "the item keeps the step it parks")
        XCTAssertNil(waiting[1].step)

        // A later answer that leaves an item out does not lose it; one that names it again, by an old number now held by another step,
        // changes its need and keeps the step it parked.
        let later = try XCTUnwrap(CockpitConversation.parse(answer([
            "waitingForOwner": [["step": 2, "title": "Sign the hosting contract", "need": "Sign it on the provider's site", "kind": "outsideLogin"]],
        ])))
        let kept = CockpitConversation.waiting(later.waiting, run: run, earlier: waiting)
        XCTAssertEqual(kept.map(\.title), ["Prepare the hosting project", "Sign the hosting contract"])
        XCTAssertEqual(kept[1].need, "Sign it on the provider's site")
        XCTAssertNil(kept[1].step, "the old number names another step now: the item keeps what it parked")
        XCTAssertEqual(CockpitConversation.waiting([], run: run, earlier: kept), kept, "an answer without the list keeps it")

        // The supervisor parks step 2: the run goes on without it, and its failure is no failure of the run.
        let draft = CockpitConversation.Draft(summary: "Park the hosting project", steps: [
            .init(from: 3, title: "", assignment: "", completionCondition: "", isPrerequisite: false),
            .init(from: 4, title: "", assignment: "", completionCondition: "", isPrerequisite: false)])
        let proposal = try XCTUnwrap(CockpitConversation.proposal(draft, for: run))
        let revised = try XCTUnwrap(CockpitConversation.revisedPlan(proposal, run: run))
        let approval = try XCTUnwrap(CockpitApproval(plan: revised, productionConfirmed: false, review: CockpitLaunchReview(startingStep: 1)))
        run.changeConversation { $0.waiting = waiting }
        XCTAssertTrue(run.continueAfterInterruption(plan: revised, approval: approval, at: 1))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Published", build: "")))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Verified", build: "")))
        XCTAssertEqual(run.status, .finished)
        XCTAssertTrue(run.completionVerdict.unresolvedFailures.isEmpty, "the parked step waits for the owner, it did not fail the run")
        let notice = try XCTUnwrap(CockpitNotice.transition(from: try pausedRun(), to: run))
        XCTAssertEqual(notice.title, "Cockpit run finished \u{00B7} 2 items wait for you")

        let next = try XCTUnwrap(CockpitAutopilot.waitingPlan(for: run))
        XCTAssertEqual(next.steps.map(\.title), ["Prepare the hosting project"], "only an item with a step becomes a step")
        XCTAssertNotEqual(next.steps[0].id, run.plan.steps.first?.id)
        XCTAssertNil(next.steps[0].dependsOn)
        XCTAssertNil(next.steps[0].parallelGroup)
        XCTAssertEqual(next.controls, run.plan.controls)
        XCTAssertTrue(next.goal.contains("Choose the paid plan on the team account"))
        XCTAssertNotNil(CockpitApproval(plan: next, productionConfirmed: false), "the new plan can be approved and started")
    }

    func testWhileAStepRunsAChangeCoversOnlyTheStepsAfterIt() throws {
        var run = try pausedRun()
        XCTAssertTrue(run.retryFailedStep())
        XCTAssertEqual(run.status, .running)
        XCTAssertEqual(CockpitConversation.firstChangeable(run), 2, "step 2 runs: a change starts at step 3")
        let prompt = CockpitConversation.prompt(run: run, conversation: CockpitConversation())
        XCTAssertTrue(prompt.contains("The run is running step 2. Prepare the hosting project. It goes on while you answer; a change may cover the steps from step 3 on."))
        XCTAssertFalse(prompt.contains("Why it stopped"))

        let touchesRunning = CockpitConversation.Draft(summary: "", steps: [
            .init(from: 2, title: "Prepare hosting again", assignment: "x", completionCondition: "", isPrerequisite: true),
            .init(from: 3, title: "", assignment: "", completionCondition: "", isPrerequisite: false),
            .init(from: 4, title: "", assignment: "", completionCondition: "", isPrerequisite: false)])
        XCTAssertEqual(try XCTUnwrap(CockpitConversation.proposal(touchesRunning, for: run)).refusal,
                       "It changes step 2, which comes before step 3, the first step after the running one.")
        let addsPrivacy = CockpitConversation.Draft(summary: "Add the privacy page", steps: [
            .init(from: 0, title: "Write the privacy page", assignment: "Data kept, region, contact", completionCondition: "Page written", isPrerequisite: false),
            .init(from: 3, title: "", assignment: "", completionCondition: "", isPrerequisite: false),
            .init(from: 4, title: "", assignment: "", completionCondition: "", isPrerequisite: false)])
        let proposal = try XCTUnwrap(CockpitConversation.proposal(addsPrivacy, for: run))
        XCTAssertNil(proposal.refusal)
        XCTAssertEqual(proposal.from, 2)
        let revised = try XCTUnwrap(CockpitConversation.revisedPlan(proposal, run: run))
        XCTAssertEqual(revised.steps.map(\.title), ["Write the notes app", "Prepare the hosting project", "Write the privacy page", "Publish", "Verify the live site"])
        XCTAssertEqual(revised.steps[1], run.plan.steps[1], "the running step stays as it is")

        // The same proposal accepted, but the revision that waits came from the plan screen: it is not the proposal's, which stays.
        var screen = run
        var other = revised
        other.steps.removeLast()
        XCTAssertTrue(screen.queueRevision(plan: other, approval: try XCTUnwrap(CockpitApproval(plan: other, productionConfirmed: false, review: CockpitLaunchReview(startingStep: 2))),
                                           at: 2, fingerprint: "screen"))
        let screenMessage = CockpitConversation.Message(at: Date(), author: .supervisor, text: "Added the privacy page.", proposal: proposal)
        screen.changeConversation { $0.add(screenMessage); $0.decide(screenMessage.id, accepted: true, at: Date()) }
        XCTAssertTrue(screen.completeCurrent(.init(passed: false, detail: "Still no region", build: "")))
        screen.discardPendingRevision(reason: "Withdrawn")
        XCTAssertNil(screen.pendingRevision)
        XCTAssertNil(screen.conversation?.messages.last?.proposal?.withdrawn, "the plan screen's revision matches no proposal")

        // Accepted while step 2 runs, the change waits for the step boundary; step 2 fails first: the change is withdrawn with it.
        let approval = try XCTUnwrap(CockpitApproval(plan: revised, productionConfirmed: false, review: CockpitLaunchReview(startingStep: 2)))
        XCTAssertTrue(run.queueRevision(plan: revised, approval: approval, at: 2, fingerprint: "revised"))
        let message = CockpitConversation.Message(at: Date(), author: .supervisor, text: "Added the privacy page.", proposal: proposal)
        run.changeConversation { $0.add(message); $0.decide(message.id, accepted: true, at: Date()) }
        XCTAssertTrue(run.completeCurrent(.init(passed: false, detail: "Still no region", build: "")))
        XCTAssertTrue(run.isPausedOnFailedStep)
        run.discardPendingRevision(reason: "Withdrawn")
        XCTAssertNil(run.pendingRevision)
        XCTAssertEqual(run.conversation?.messages.last?.proposal?.withdrawn, true)
        XCTAssertTrue(CockpitConversation.prompt(run: run, conversation: try XCTUnwrap(run.conversation))
            .contains("accepted, then withdrawn because the running step failed before it applied"))
    }

    func testAStopTheSupervisorCannotDecideWaitsForTheOwnerWithTheReason() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("markview-supervisor-decides-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        // Two decisions since a step last passed, each on a step the next change replaced (BUG-195): the third must park the stop.
        var run = try pausedRun()
        let stepID = run.plan.steps[1].id
        run.changeConversation { conversation in
            for text in ["Retry with Frankfurt.", "Retry with the team account."] {
                conversation.add(.init(at: Date(), author: .supervisor, text: text, decidedForOwner: true, stepID: UUID()))
            }
        }
        try CockpitRunStore.save(run, root: root)
        let (workspace, host, session) = try await savedRunSession(root: root)
        defer { workspace.windowWillClose() }

        let requests = RequestLog()
        AIAssistantRunner.setTestRunner { request, _, _ in
            await requests.add(request)
            return try CLICompletion.Result(text: "", structured: [
                "answer": "Retry it once more.", "decided": ["Region: Frankfurt"], "open": [String](), "waitingForOwner": [[String: Any]](),
                "proposesChange": false, "proposalSummary": "", "steps": [[String: Any]](),
            ], inputTokens: 1, outputTokens: 1, costUSD: nil)
        }
        XCTAssertTrue(CockpitAutopilot.decides(run))
        session.decideForOwner(run)
        XCTAssertTrue((session.decidingRuns[run.id] != nil), "the run screen shows the supervisor deciding")
        for _ in 0..<200 where (session.decidingRuns[run.id] != nil) { try await Task.sleep(nanoseconds: 20_000_000) }
        for _ in 0..<100 where (try? CockpitRunStore.load(run.id, root: root).conversation?.undecided) == nil { try await Task.sleep(nanoseconds: 20_000_000) }

        try await assertUndecidedStopWaits(run: run, stepID: stepID, root: root, requests: requests)
        withExtendedLifetime(host) {}
    }

    private func assertUndecidedStopWaits(run: CockpitRun, stepID: UUID, root: URL, requests: RequestLog) async throws {
        let all = await requests.all
        XCTAssertEqual(all.count, CockpitAutopilot.attempts, "asked twice, then the owner decides")
        XCTAssertEqual(all.first?.systemPrompt, CockpitAutopilot.systemPrompt)
        XCTAssertEqual(all.first?.readableFolder, root)
        XCTAssertEqual(all.map(\.task), Array(repeating: .cockpit(run: run.id.uuidString, step: stepID.uuidString), count: all.count),
                       "each decision is a call made for the run and the step that stopped")
        XCTAssertTrue(all.first?.prompt.contains("Park it now") == true, "the third decision on a step must park it")
        XCTAssertTrue(all.last?.prompt.hasSuffix("Your previous answer could not be carried out: It did not park the step that stopped again. Answer again.") == true)
        let saved = try CockpitRunStore.load(run.id, root: root)
        XCTAssertEqual(saved.status, .paused, "nothing was retried")
        XCTAssertEqual(saved.conversation?.undecided, CockpitConversation.Undecided(pause: try XCTUnwrap(CockpitAutopilot.pauseKey(run)),
                                                                                     reason: "It did not park the step that stopped again."))
        XCTAssertEqual(CockpitAutopilot.decisionsWithoutProgress(in: saved), 2, "an answer that was not carried out is not kept")
        XCTAssertFalse(CockpitAutopilot.decides(saved), "the owner decides this stop")
    }

    // MARK: Old records

    func testRecordsSavedBeforeTheConversationStillOpen() throws {
        let run = try pausedRun()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .deferredToDate
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(run)) as? [String: Any])
        XCTAssertNil(object["conversation"], "a run with no conversation keeps no key")
        var handoff = try XCTUnwrap(object["pauseHandoff"] as? [String: Any])
        handoff["recommendedActions"] = ["supplyInputAndRetry", "retryStep", "openPlanForReview"]
        object["pauseHandoff"] = handoff
        let old = try JSONDecoder().decode(CockpitRun.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(old.conversation)
        XCTAssertEqual(old.pauseHandoff?.recommendedActions, [.retryStep, .retryStep, .openPlanForReview],
                       "the retired one-shot response reads as the retry it was")
        handoff["recommendedActions"] = ["somethingUnknown"]
        object["pauseHandoff"] = handoff
        XCTAssertThrowsError(try JSONDecoder().decode(CockpitRun.self, from: JSONSerialization.data(withJSONObject: object)))
    }
}
