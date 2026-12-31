import Foundation
import MarkViewCore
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

    func step(_ title: String, prerequisite: Bool = false) -> CockpitStep {
        CockpitStep(title: title, agent: "Codex", assignment: "Do: \(title)", completionCondition: "\(title) done", isPrerequisite: prerequisite)
    }

    /// A four-step launch paused on its second step, a prerequisite that waits for the owner's decisions; the first step passed.
    func pausedRun(cause: CockpitPauseHandoff.Cause = .needsApproval, supervisor: Bool = true) throws -> CockpitRun {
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

    /// The window's notice of a finished run: how many items the supervisor parked for the owner, and nothing when it parked none.
    func testAFinishedRunTellsTheOwnerHowManyItemsWait() throws {
        var run = try pausedRun()
        run.conversation = CockpitConversation(waiting: [.init(title: "Billing", need: "Choose the billing account", kind: .money),
                                                         .init(title: "Region", need: "Choose the region", kind: .other)])
        XCTAssertNil(CockpitParkedItems(finished: run), "a paused run has a notice of its own")

        let plan = CockpitPlan(goal: "Launch the notes app", controls: CockpitControls(), scenarios: [], steps: [step("Write the notes app")],
                               successCriteria: ["The site is live"], unavailableOutcomes: [], alternatives: [], productionQA: nil)
        var finished = CockpitRun(plan: plan)
        XCTAssertTrue(finished.start(approval: try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false)), at: 0))
        XCTAssertTrue(finished.completeCurrent(.init(passed: true, detail: "Written", build: "b1")))
        XCTAssertEqual(finished.status, .finished)
        XCTAssertNil(CockpitParkedItems(finished: finished), "nothing waits")
        finished.conversation = run.conversation
        let parked = try XCTUnwrap(CockpitParkedItems(finished: finished))
        XCTAssertEqual(parked.count, 2)
        XCTAssertTrue(parked.summary.hasSuffix("1 of 1 steps done \u{00B7} 2 parked by autopilot for the owner"), parked.summary)
    }

    /// The record of `run` after its stopped step was retried and stopped again: a new stop.
    func stoppedAgain(_ run: CockpitRun) throws -> CockpitRun {
        var again = run
        XCTAssertTrue(again.retryFailedStep())
        XCTAssertTrue(again.completeCurrent(.init(passed: false, detail: "Still waiting for the owner", build: "", neededInput: "Choose the plan")))
        again.setPauseHandoff(try XCTUnwrap(run.pauseHandoff))
        return again
    }

    func answer(_ object: [String: Any]) -> [String: Any] {
        ["answer": "Recorded.", "decided": [String](), "open": [String](), "proposesChange": false, "proposalSummary": "",
         "steps": [[String: Any]]()].merging(object) { $1 }
    }

    /// The window, its Cockpit host and the session of the project in `root`, once the session has read the saved run. The caller
    /// closes the window.
    func savedRunSession(root: URL) async throws -> (workspace: WorkspaceManager, host: CockpitHost, session: CockpitSession) {
        let workspace = WorkspaceManager(prompts: NoPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        let host = CockpitHost(window: workspace, tabs: workspace.tabs, tools: workspace.toolTabs,
                               services: CockpitServices(qa: workspace.toolTabs.qa, features: workspace.flow.features,
                                                         assistants: workspace.terminals))
        let session = CockpitSession(root: root, workspace: host, modelChoices: CockpitModelChoicesStore(file: root.appendingPathComponent("model-choices.json")))
        for _ in 0..<100 where session.savedRuns.isEmpty { try await Task.sleep(nanoseconds: 20_000_000) }
        return (workspace, host, session)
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
        let (workspace, host, session) = try await savedRunSession(root: root)
        defer { workspace.windowWillClose() }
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

        try await assertProposalIsSavedAndRejectable(session: session, root: root, run: run, requests: requests)
        withExtendedLifetime(host) {}
    }

    private func assertProposalIsSavedAndRejectable(session: CockpitSession, root: URL, run: CockpitRun, requests: RequestLog) async throws {
        let first = await requests.first
        let request = try XCTUnwrap(first)
        XCTAssertEqual(request.systemPrompt, CockpitConversation.systemPrompt)
        XCTAssertEqual(request.readableFolder, root, "the supervisor may read the project")
        XCTAssertTrue(request.prompt.hasSuffix("Person: Frankfurt. Can we publish in the hosting step?"))
        XCTAssertEqual(request.task, .cockpit(run: run.id.uuidString), "the answer is a call made for the run")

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
}

actor RequestLog {
    private var requests: [CLICompletion.Request] = []
    func add(_ request: CLICompletion.Request) { requests.append(request) }
    var count: Int { requests.count }
    var first: CLICompletion.Request? { requests.first }
    var all: [CLICompletion.Request] { requests }
}

extension CockpitRun {
    /// This run after `change`.
    func with(_ change: (inout CockpitRun) -> Void) -> CockpitRun {
        var copy = self
        change(&copy)
        return copy
    }
}
