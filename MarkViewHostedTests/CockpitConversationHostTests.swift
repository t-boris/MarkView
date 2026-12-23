import Foundation
import XCTest
@testable import MarkView

/// The conversation with the supervisor of a paused run (talk-to-the-supervisor-of-a-paused-cockpit): when the card offers it, what the
/// supervisor is told, its answer with and without a change of the remaining plan, the refusals, the secret filter, the decisions given
/// to the retried step, the continuation of a run nothing runs any more, and old records. Then the supervisor deciding in the owner's
/// place (cockpit-runs-to-the-end-the-supervisor-decides): which stops it decides, what it is asked, which answers are carried out,
/// what waits for the owner, a change while a step runs, a change withdrawn by a failure, and a stop it cannot decide.
@MainActor
final class CockpitConversationHostTests: XCTestCase {
    override func tearDown() {
        AIAssistantRunner.setTestRunner(nil)
        super.tearDown()
    }

    private func step(_ title: String, prerequisite: Bool = false) -> CockpitStep {
        CockpitStep(title: title, agent: "Codex", assignment: "Do: \(title)", completionCondition: "\(title) done", isPrerequisite: prerequisite)
    }

    /// A four-step launch paused on its second step, a prerequisite that waits for the owner's decisions; the first step passed.
    private func pausedRun(cause: CockpitPauseHandoff.Cause = .needsApproval, supervisor: Bool = true) throws -> CockpitRun {
        let steps = [step("Write the notes app"), step("Prepare the hosting project", prerequisite: true), step("Publish"), step("Verify the live site")]
        var controls = CockpitControls()
        controls.supervisor = supervisor
        let plan = CockpitPlan(goal: "Launch the notes app", controls: controls, scenarios: [], steps: steps, successCriteria: ["The site is live"],
                               unavailableOutcomes: [], alternatives: [], productionQA: nil)
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
        var run = CockpitRun(plan: plan)
        XCTAssertTrue(run.start(approval: approval, at: 0))
        XCTAssertTrue(run.completeCurrent(.init(passed: true, detail: "Notes app written", build: "b1")))
        XCTAssertTrue(run.completeCurrent(.init(passed: false, detail: "The owner must choose billing, region and plan", build: "",
                                          neededInput: "Choose the billing account, the region and the plan")))
        XCTAssertEqual(run.status, .paused)
        run.setPauseHandoff(CockpitPauseHandoff(stepID: steps[1].id, stepNumber: 2, stepTitle: steps[1].title, cause: cause,
                                                causeSummary: "The step waits for the owner's decisions.", triedActions: [],
                                                neededAction: "Choose the billing account, the region and the plan",
                                                externalAuthorizationRequired: cause == .externalAuthorization,
                                                recommendedActions: [.retryStep, .openPlanForReview], preservedPassedSteps: 1))
        return run
    }

    /// The record of `run` after its stopped step was retried and stopped again: a new stop.
    private func stoppedAgain(_ run: CockpitRun) throws -> CockpitRun {
        var again = run
        XCTAssertTrue(again.retryFailedStep())
        XCTAssertTrue(again.completeCurrent(.init(passed: false, detail: "Still waiting for the owner", build: "", neededInput: "Choose the plan")))
        again.setPauseHandoff(try XCTUnwrap(run.pauseHandoff))
        return again
    }

    private func answer(_ object: [String: Any]) -> [String: Any] {
        ["answer": "Recorded.", "decided": [String](), "open": [String](), "proposesChange": false, "proposalSummary": "",
         "steps": [[String: Any]]()].merging(object) { $1 }
    }

    // MARK: When the card offers it

    func testTheConversationIsOfferedOnEveryPauseThatWaitsForThePersonAndNowhereElse() throws {
        for cause in [CockpitPauseHandoff.Cause.needsApproval, .needsInput, .prerequisiteFailed, .externalAuthorization] {
            XCTAssertTrue(CockpitConversation.isOffered(for: try pausedRun(cause: cause)), "\(cause)")
        }
        XCTAssertFalse(CockpitConversation.isOffered(for: try pausedRun(cause: .limitReached)))
        var ended = try pausedRun()
        ended.end()
        XCTAssertFalse(CockpitConversation.isOffered(for: ended), "an ended run")

        var going = try pausedRun()
        XCTAssertTrue(going.retryFailedStep())
        XCTAssertEqual(going.status, .running)
        XCTAssertFalse(CockpitConversation.isOffered(for: going), "a run that is going")
        XCTAssertTrue(going.completeCurrent(.init(passed: true, detail: "Hosting prepared", build: "")))
        XCTAssertTrue(going.completeCurrent(.init(passed: true, detail: "Published", build: "")))
        XCTAssertTrue(going.completeCurrent(.init(passed: true, detail: "Verified", build: "")))
        XCTAssertEqual(going.status, .finished)
        XCTAssertFalse(CockpitConversation.isOffered(for: going), "a finished run")
    }

    // MARK: What the supervisor is told and what it answers

    func testThePromptCarriesTheRunTheStoppedStepAndTheConversation() throws {
        var run = try pausedRun()
        run.changeConversation { $0.add(.init(at: Date(), author: .person, text: "Team billing account and Frankfurt are fine.")) }
        let prompt = CockpitConversation.prompt(run: run, conversation: try XCTUnwrap(run.conversation))
        XCTAssertTrue(prompt.contains("Goal of the run: Launch the notes app"))
        XCTAssertTrue(prompt.contains("1. [passed] Write the notes app"))
        XCTAssertTrue(prompt.contains("Evidence: Notes app written"))
        XCTAssertTrue(prompt.contains("2. [failed, prerequisite] Prepare the hosting project"))
        XCTAssertTrue(prompt.contains("Assignment: Do: Publish"), "the steps not passed carry their assignment")
        XCTAssertTrue(prompt.contains("What it needs from the person: Choose the billing account, the region and the plan"))
        XCTAssertTrue(prompt.contains("Its last report:\nThe owner must choose billing, region and plan"))
        XCTAssertTrue(prompt.hasSuffix("Person: Team billing account and Frankfurt are fine."), "the newest message comes last")
    }

    func testAnAnswerWithoutAProposalKeepsThePlanAndRecordsTheDecisions() throws {
        let parsed = try XCTUnwrap(CockpitConversation.parse(answer([
            "answer": "Recorded two decisions. **Still open:** the database.",
            "decided": ["Billing: the team account", "Region: Frankfurt", "  "], "open": ["One database or two"],
            "steps": [["from": 3, "title": "Publish", "assignment": "x", "completionCondition": "", "isPrerequisite": false]],
        ])))
        XCTAssertNil(parsed.draft, "steps without proposesChange are no proposal")
        XCTAssertEqual(parsed.decided, ["Billing: the team account", "Region: Frankfurt"])
        XCTAssertEqual(parsed.open, ["One database or two"])
        XCTAssertNil(CockpitConversation.parse(answer(["answer": "  "])), "an empty answer is not usable")
    }

    func testAProposalIsShownAsBeforeAndAfterOfTheRemainingSteps() throws {
        let run = try pausedRun()
        let draft = try XCTUnwrap(CockpitConversation.parse(answer([
            "proposesChange": true, "proposalSummary": "Add a budget alert; the operator sets the secret.",
            "steps": [
                ["from": 2, "title": "Prepare the hosting project", "assignment": "Team billing, Frankfurt, one database",
                 "completionCondition": "", "isPrerequisite": true],
                ["from": 0, "title": "Set a budget alert", "assignment": "Alert at $40 a month", "completionCondition": "Alert set", "isPrerequisite": false],
                ["from": 4, "title": "Verify the live site", "assignment": "", "completionCondition": "", "isPrerequisite": false],
            ],
        ]))?.draft)
        let proposal = try XCTUnwrap(CockpitConversation.proposal(draft, for: run))
        XCTAssertNil(proposal.refusal)
        XCTAssertEqual(proposal.from, 1)
        let rows = proposal.rows
        XCTAssertEqual(rows.map(\.change), [.changed, .added, .unchanged, .removed])
        XCTAssertEqual(rows.map(\.number), [2, 3, 4, nil])
        XCTAssertEqual(rows.map(\.was), [nil, nil, nil, 3])
        XCTAssertEqual(rows[0].details, ["Assignment: Team billing, Frankfurt, one database"])
        XCTAssertEqual(rows[3].title, "Publish")

        let revised = try XCTUnwrap(CockpitConversation.revisedPlan(proposal, run: run))
        XCTAssertEqual(revised.steps.map(\.title), ["Write the notes app", "Prepare the hosting project", "Set a budget alert", "Verify the live site"])
        XCTAssertEqual(revised.steps[0], run.plan.steps[0], "the passed step stays as it is")
        XCTAssertEqual(revised.steps[1].id, run.plan.steps[1].id, "a changed step keeps its identity")
        XCTAssertEqual(revised.steps[2].agent, "Codex", "a new step gets the stopped step's agent")
        XCTAssertNotNil(CockpitApproval(plan: revised, productionConfirmed: false, review: CockpitLaunchReview(startingStep: 1)), "the revised plan passes the plan's checks")
        XCTAssertNil(run.revisionPrerequisiteBlocker(plan: revised, startingAt: 1))

        var pausedAgain = run
        XCTAssertTrue(pausedAgain.retryFailedStep())
        XCTAssertTrue(pausedAgain.completeCurrent(.init(passed: false, detail: "Still waiting", build: "")))
        XCTAssertNotNil(CockpitConversation.revisedPlan(proposal, run: pausedAgain), "the same plan, paused again: the proposal still fits")
        var edited = run
        var plan = run.plan
        plan.steps[2].title = "Publish twice"
        guard let selected = plan.selectingStart(1), let approval = CockpitApproval(plan: selected, productionConfirmed: false, review: CockpitLaunchReview(startingStep: 1)) else {
            return XCTFail("the edited plan is approvable")
        }
        XCTAssertTrue(edited.continueAfterInterruption(plan: selected, approval: approval, at: 1))
        XCTAssertNil(CockpitConversation.revisedPlan(proposal, run: edited), "a proposal made before the plan changed no longer fits")
        let draftNoChange = CockpitConversation.Draft(summary: "", steps: run.plan.steps.dropFirst().enumerated().map { offset, step in
            .init(from: offset + 2, title: step.title, assignment: step.assignment, completionCondition: step.completionCondition,
                  isPrerequisite: step.isPrerequisite)
        })
        XCTAssertNil(CockpitConversation.proposal(draftNoChange, for: run), "a draft that changes nothing is no proposal")
    }

    func testAProposalThatTouchesAPassedStepIsRefused() throws {
        let run = try pausedRun()
        func refusal(_ steps: [CockpitConversation.Draft.Step]) throws -> String? {
            try XCTUnwrap(CockpitConversation.proposal(.init(summary: "", steps: steps), for: run)).refusal
        }
        let keep = (2...4).map { CockpitConversation.Draft.Step(from: $0, title: "", assignment: "", completionCondition: "", isPrerequisite: $0 == 2) }
        XCTAssertEqual(try refusal([.init(from: 1, title: "Rewrite the app", assignment: "Again", completionCondition: "", isPrerequisite: false)] + keep),
                       "It changes step 1, which already passed. Steps that passed stay as they are.")
        XCTAssertEqual(try refusal(keep + [keep[1]]), "It uses step 3 twice.")
        XCTAssertEqual(try refusal(keep + [.init(from: 9, title: "", assignment: "", completionCondition: "", isPrerequisite: false)]),
                       "It names step 9, which the plan does not have.")
        XCTAssertEqual(try refusal([]), "It leaves no step to run from step 2.")
    }

    // MARK: Secrets

    func testAMessageThatLooksLikeASecretIsNotSentAndAnAnswerKeepsNone() {
        XCTAssertEqual(CockpitConversation.secretFinding(in: "SESSION_SECRET is sk_live_51Hc2vABCDEFGHIJKLMNOP"), "API key prefix")
        XCTAssertEqual(CockpitConversation.secretFinding(in: "the admin password: Hunter2024!"), "Password or token value")
        XCTAssertEqual(CockpitConversation.secretFinding(in: "пароль: Qwerty12345"), "Password or token value")
        XCTAssertNotNil(CockpitConversation.secretFinding(in: "use ghp_abcdefghijklmnopqrstuvwxyz0123456789"))
        XCTAssertNil(CockpitConversation.secretFinding(in: "The operator takes SESSION_SECRET from the team's password manager."))
        XCTAssertNil(CockpitConversation.secretFinding(in: "token: from the vault"))
        XCTAssertTrue(CockpitConversation.notSent("API key prefix").hasPrefix("Not sent: this looks like a secret (API key prefix)."))

        let parsed = CockpitConversation.parse(answer(["answer": "The .env says password=Sup3rSecret99 for the admin.",
                                                        "decided": ["Use key sk_test_51Hc2vABCDEFGHIJKLMNOP"]]))
        XCTAssertEqual(parsed?.text, "The .env says [secret removed] for the admin.")
        XCTAssertEqual(parsed?.decided, ["Use key [secret removed]"])
    }

    // MARK: Decisions

    func testTheDecisionsGoToTheRetriedStepAsThePersonsDirectResponseOnce() throws {
        var run = try pausedRun()
        var conversation = CockpitConversation()
        XCTAssertTrue(conversation.decisionNotes(at: Date()).isEmpty, "no decision, nothing to give")
        conversation.decided = ["Billing: the team account", "Region: Frankfurt"]
        conversation.open = ["One database or two"]
        let notes = conversation.decisionNotes(at: Date())
        XCTAssertEqual(notes.map(\.text), ["Decision: Billing: the team account", "Decision: Region: Frankfurt",
                                           "Not decided yet, do not assume an answer: One database or two"])
        XCTAssertTrue(notes.allSatisfy { $0.kind == .stepResponse })
        for note in notes { run.addNote(note) }
        let block = try XCTUnwrap(CockpitCuratorNote.block(run.notes ?? []))
        XCTAssertTrue(block.contains("- [Direct response to failed step] Decision: Region: Frankfurt"),
                      "the block the step's briefing and the supervisor read")
        conversation.delivered = conversation.decided
        XCTAssertTrue(conversation.decisionNotes(at: Date()).isEmpty, "the same decisions are not given twice")
    }

    func testARunNothingRunsAnyMoreContinuesFromTheFailedStepKeepingItsPassedSteps() throws {
        var run = try pausedRun()
        let approval = try XCTUnwrap(run.approval)
        XCTAssertTrue(run.continueAfterInterruption(plan: run.plan, approval: approval, at: 1))
        XCTAssertEqual(run.status, .running)
        XCTAssertEqual(run.steps.map(\.status), [.passed, .running, .waiting, .waiting])
        XCTAssertEqual(run.steps[0].detail, "Notes app written", "the passed step keeps its evidence")
        XCTAssertEqual(run.results.count, 2, "earlier results stay")
        XCTAssertNil(run.pauseHandoff)

        var revisedRun = try pausedRun()
        var plan = revisedRun.plan
        plan.steps[2].assignment = "Publish with one database"
        guard let selected = plan.selectingStart(1), let revisedApproval = CockpitApproval(plan: selected, productionConfirmed: false, review: CockpitLaunchReview(startingStep: 1)) else {
            return XCTFail("the revised plan is approvable")
        }
        XCTAssertTrue(revisedRun.continueAfterInterruption(plan: selected, approval: revisedApproval, at: 1))
        XCTAssertEqual(revisedRun.plan.steps[2].assignment, "Publish with one database")
        XCTAssertEqual(revisedRun.steps.map(\.status), [.passed, .running, .waiting, .waiting])

        var going = try pausedRun()
        XCTAssertTrue(going.retryFailedStep())
        XCTAssertFalse(going.continueAfterInterruption(plan: going.plan, approval: approval, at: 1), "a run that is going does not restart")
    }

    // MARK: The session

    func testTheSessionSavesTheConversationOfASavedRunAndItsAnswerSurvivesInTheRecord() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("markview-supervisor-talk-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let run = try pausedRun()
        try CockpitRunStore.save(run, root: root)
        let workspace = WorkspaceManager(prompts: NoPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { workspace.windowWillClose() }
        let host = CockpitHost(window: workspace, tabs: workspace.tabs, tools: workspace.toolTabs,
                               services: CockpitServices(qa: workspace.toolTabs.qa, features: workspace.flow.features,
                                                         assistants: workspace.terminals))
        let session = CockpitSession(root: root, workspace: host)
        for _ in 0..<100 where session.savedRuns.isEmpty { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(session.savedRuns.map(\.id), [run.id])

        let requests = RequestLog()
        AIAssistantRunner.setTestRunner { request, _, _ in
            await requests.add(request)
            return try CLICompletion.Result(text: "", structured: [
                "answer": "Recorded. I propose to drop the separate publish step.", "decided": ["Region: Frankfurt"], "open": [String](),
                "proposesChange": true, "proposalSummary": "Publish as part of the hosting step.",
                "steps": [["from": 2, "title": "Prepare and publish", "assignment": "Prepare the hosting project and publish", "completionCondition": "Published",
                           "isPrerequisite": true],
                          ["from": 4, "title": "Verify the live site", "assignment": "", "completionCondition": "", "isPrerequisite": false]],
            ], inputTokens: 1, outputTokens: 1, costUSD: nil)
        }

        XCTAssertEqual(session.talkToSupervisor("my key is sk_live_51Hc2vABCDEFGHIJKLMNOP", run: run),
                       CockpitConversation.notSent("API key prefix"))
        XCTAssertNil(try CockpitRunStore.load(run.id, root: root).conversation, "nothing of an unsent message is saved")
        let noRequests = await requests.count
        XCTAssertEqual(noRequests, 0)

        XCTAssertNil(session.talkToSupervisor("Frankfurt. Can we publish in the hosting step?", run: run))
        XCTAssertTrue(session.answeringRuns.contains(run.id), "the card shows the supervisor answering")
        for _ in 0..<200 where session.answeringRuns.contains(run.id) { try await Task.sleep(nanoseconds: 20_000_000) }

        let first = await requests.first
        let request = try XCTUnwrap(first)
        XCTAssertEqual(request.systemPrompt, CockpitConversation.systemPrompt)
        XCTAssertEqual(request.readableFolder, root, "the supervisor may read the project")
        XCTAssertTrue(request.prompt.hasSuffix("Person: Frankfurt. Can we publish in the hosting step?"))

        let saved = try CockpitRunStore.load(run.id, root: root)
        let conversation = try XCTUnwrap(saved.conversation)
        XCTAssertEqual(conversation.messages.map(\.author), [.person, .supervisor])
        XCTAssertEqual(conversation.decided, ["Region: Frankfurt"])
        let proposal = try XCTUnwrap(conversation.messages.last?.proposal)
        XCTAssertNil(proposal.refusal, "the revised plan passes the checks of a revision")
        XCTAssertEqual(proposal.rows.map(\.change), [.changed, .unchanged, .removed])
        XCTAssertEqual(session.savedRuns.first?.conversation, conversation, "the card shows the saved answer")

        session.rejectProposal(try XCTUnwrap(conversation.messages.last?.id), run: saved)
        for _ in 0..<100 where (try? CockpitRunStore.load(run.id, root: root).conversation?.messages.last?.proposal?.outcome) != .rejected {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let rejected = try CockpitRunStore.load(run.id, root: root)
        XCTAssertEqual(rejected.conversation?.messages.last?.proposal?.outcome, .rejected)
        XCTAssertEqual(rejected.plan, run.plan, "Reject keeps the plan")

        AIAssistantRunner.setTestRunner { _, _, _ in throw CockpitSupervisor.Failure.unusable }
        XCTAssertNil(session.talkToSupervisor("And the database?", run: rejected))
        for _ in 0..<200 where session.answeringRuns.contains(run.id) { try await Task.sleep(nanoseconds: 20_000_000) }
        let unanswered = try CockpitRunStore.load(run.id, root: root).conversation?.awaitingAnswer
        XCTAssertEqual(unanswered?.text, "And the database?")
        XCTAssertEqual(unanswered?.unanswered, "the answer could not be read", "a failed answer is shown and can be sent again")
    }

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
                       .refused("It added the step that stopped again back as a new one, which had to be parked."))

        // The answer that parks it forgot to list it: MarkView keeps it for the owner all the same.
        let kept = CockpitAutopilot.parking([], run: run, stepID: stepID, mustPark: true)
        XCTAssertEqual(kept.map(\.title), ["Prepare the hosting project"])
        XCTAssertEqual(kept.first?.kind, .other)
        XCTAssertEqual(kept.first?.step?.id, stepID)
        XCTAssertEqual(kept.first?.need, "It stopped again after 2 decisions of the supervisor: Choose the billing account, the region and the plan")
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
        // Two decisions on step 2 already: the third must park it.
        var run = try pausedRun()
        let stepID = run.plan.steps[1].id
        run.changeConversation { conversation in
            for text in ["Retry with Frankfurt.", "Retry with the team account."] {
                conversation.add(.init(at: Date(), author: .supervisor, text: text, decidedForOwner: true, stepID: stepID))
            }
        }
        try CockpitRunStore.save(run, root: root)
        let workspace = WorkspaceManager(prompts: NoPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { workspace.windowWillClose() }
        let host = CockpitHost(window: workspace, tabs: workspace.tabs, tools: workspace.toolTabs,
                               services: CockpitServices(qa: workspace.toolTabs.qa, features: workspace.flow.features,
                                                         assistants: workspace.terminals))
        let session = CockpitSession(root: root, workspace: host)
        for _ in 0..<100 where session.savedRuns.isEmpty { try await Task.sleep(nanoseconds: 20_000_000) }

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

        let all = await requests.all
        XCTAssertEqual(all.count, CockpitAutopilot.attempts, "asked twice, then the owner decides")
        XCTAssertEqual(all.first?.systemPrompt, CockpitAutopilot.systemPrompt)
        XCTAssertEqual(all.first?.readableFolder, root)
        XCTAssertTrue(all.first?.prompt.contains("Park it now") == true, "the third decision on a step must park it")
        XCTAssertTrue(all.last?.prompt.hasSuffix("Your previous answer could not be carried out: It did not park the step that stopped again. Answer again.") == true)
        let saved = try CockpitRunStore.load(run.id, root: root)
        XCTAssertEqual(saved.status, .paused, "nothing was retried")
        XCTAssertEqual(saved.conversation?.undecided, CockpitConversation.Undecided(pause: try XCTUnwrap(CockpitAutopilot.pauseKey(run)),
                                                                                     reason: "It did not park the step that stopped again."))
        XCTAssertEqual(CockpitAutopilot.decisions(on: stepID, in: saved.conversation), 2, "an answer that was not carried out is not kept")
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

private actor RequestLog {
    private var requests: [CLICompletion.Request] = []
    func add(_ request: CLICompletion.Request) { requests.append(request) }
    var count: Int { requests.count }
    var first: CLICompletion.Request? { requests.first }
    var all: [CLICompletion.Request] { requests }
}

private extension CockpitRun {
    /// This run after `change`.
    func with(_ change: (inout CockpitRun) -> Void) -> CockpitRun {
        var copy = self
        change(&copy)
        return copy
    }
}
