import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// Cockpit counts the agents and models the person puts on the steps of the plans they approve, and puts a choice they keep
/// making into the next plan: the planner's proposal is kept beside the plan, the difference is recorded at approval, and a rule
/// that holds is applied to a new proposal by MarkView itself.
@MainActor
final class CockpitModelChoicesHostTests: XCTestCase {
    private let opus = CockpitAssignment(agent: "Claude Code", model: "opus")
    private let sonnet = CockpitAssignment(agent: "Claude Code", model: "sonnet")
    private let haiku = CockpitAssignment(agent: "Claude Code", model: "haiku")
    private let astra = CockpitAssignment(agent: "Codex", model: "astra")
    private let codexDefault = CockpitAssignment(agent: "Codex", model: nil)
    private let offer: CockpitOffer = ["Claude Code": ["opus", "sonnet", "haiku"], "Codex": ["astra"]]

    override func tearDown() {
        AIAssistantRunner.setTestRunner(nil)
        super.tearDown()
    }

    // MARK: The rules, counted

    private func plan(_ steps: [(UsageWork, CockpitAssignment)]) -> CockpitPlan {
        CockpitPlan(goal: "Goal", controls: .newPlan, scenarios: [],
                    steps: steps.enumerated().map { index, step in
                        CockpitStep(title: "Step \(index + 1)", agent: step.1.agent, assignment: "Do \(index + 1)", completionCondition: "Done",
                                    model: step.1.usesDefaultModel ? nil : step.1.model, category: step.0)
                    },
                    successCriteria: ["Done"], unavailableOutcomes: [], alternatives: [], productionQA: nil)
    }

    /// The person is shown `proposed` and approves it with `approved` on its steps, in order.
    @discardableResult
    private func approve(_ proposed: [(UsageWork, CockpitAssignment)], as approved: [CockpitAssignment],
                         in choices: inout CockpitModelChoices) -> CockpitPlan {
        var plan = plan(proposed)
        let proposal = choices.apply(to: &plan, offer: offer)
        for (index, choice) in approved.enumerated() {
            plan.setAgent(choice.agent, forStep: plan.steps[index].id)
            plan.setModel(choice.model, forStep: plan.steps[index].id)
        }
        choices.record(plan, proposal: proposal)
        return plan
    }

    private func key(_ category: UsageWork, from: CockpitAssignment? = nil) -> CockpitModelRule.Key {
        CockpitModelRule.Key(nature: .planned(category), from: from)
    }

    func testAChoiceMadeInTwoPlansBecomesARuleAndIsPutIntoTheNextProposal() {
        var choices = CockpitModelChoices()
        let proposed: [(UsageWork, CockpitAssignment)] = [(.coding, opus), (.coding, opus), (.coding, opus), (.delivery, codexDefault)]
        approve(proposed, as: [astra, astra, astra, sonnet], in: &choices)

        // One plan: the replacements are listed, and nothing is applied by itself yet.
        var rules = choices.rules(offer: offer)
        XCTAssertEqual(rules.map(\.key), [key(.coding, from: opus), key(.delivery, from: codexDefault)])
        XCTAssertEqual(rules.map(\.state), [.seen, .seen])
        XCTAssertEqual(rules.first.map { [$0.held, $0.of, $0.plans] }, [3, 3, 1])
        var next = plan([(.coding, sonnet), (.delivery, opus)])
        XCTAssertTrue(choices.apply(to: &next, offer: offer).changes.isEmpty, "a choice made once changes no proposal")
        XCTAssertEqual(next.steps.map(CockpitAssignment.init), [sonnet, opus])

        // The same choices in a second plan: they are what the person puts on such steps, whatever was proposed.
        approve(proposed, as: [astra, astra, astra, sonnet], in: &choices)
        rules = choices.rules(offer: offer)
        XCTAssertEqual(rules.map(\.key), [key(.coding), key(.delivery)], "the exact replacements are covered by the general rules")
        XCTAssertEqual(rules.map(\.to), [[astra], [sonnet]])
        XCTAssertEqual(rules.map(\.state), [.applied, .applied])
        XCTAssertEqual(rules.first.map { [$0.held, $0.of, $0.plans] }, [6, 6, 2])

        next = plan([(.coding, sonnet), (.delivery, opus), (.review, opus)])
        let proposal = choices.apply(to: &next, offer: offer)
        XCTAssertEqual(next.steps.map(CockpitAssignment.init), [astra, sonnet, opus], "a step of a nature with no rule stays as proposed")
        XCTAssertEqual(proposal.changes.map(\.planner), [sonnet, opus])
        XCTAssertTrue(proposal.changes.allSatisfy(\.byRule))
        XCTAssertEqual(proposal.replacedByRule(next.steps[0]), sonnet, "the step says what the planner had proposed")
        XCTAssertNil(proposal.replacedByRule(next.steps[2]))
        // Once the person chooses another model on the step, it is theirs and carries no mark.
        next.setModel("", forStep: next.steps[0].id)
        XCTAssertNil(proposal.replacedByRule(next.steps[0]))
    }

    func testWhatThePersonDoesWithOneProposalWinsOverTheirUsualChoice() {
        var choices = CockpitModelChoices()
        let proposed: [(UsageWork, CockpitAssignment)] = [(.coding, opus), (.coding, opus), (.coding, opus), (.coding, opus), (.coding, haiku)]
        for _ in 0..<2 { approve(proposed, as: [astra, astra, astra, astra, haiku], in: &choices) }
        XCTAssertEqual(choices.rules(offer: offer).map(\.key), [key(.coding)], "keeping a proposal is not a rule to list")

        var next = plan([(.coding, haiku), (.coding, sonnet)])
        choices.apply(to: &next, offer: offer)
        XCTAssertEqual(next.steps.map(CockpitAssignment.init), [haiku, astra], "the proposal the person always keeps stays; another gets the usual choice")

        // Choices spread over several models make no general rule; what is done with one exact proposal still does.
        var spread = CockpitModelChoices()
        let mixed: [(UsageWork, CockpitAssignment)] = [(.coding, opus), (.coding, sonnet), (.coding, haiku)]
        for _ in 0..<2 { approve(mixed, as: [astra, sonnet, opus], in: &spread) }
        let rules = spread.rules(offer: offer)
        XCTAssertEqual(rules.map(\.key), [key(.coding), key(.coding, from: opus), key(.coding, from: haiku)])
        XCTAssertEqual(rules.map(\.to), [[astra, sonnet, opus], [astra], [opus]])
        XCTAssertEqual(rules.map(\.state), [.suggested, .applied, .applied], "taking them in turn is offered, never done by itself")
        next = plan([(.coding, opus), (.coding, sonnet), (.coding, haiku), (.coding, astra)])
        spread.apply(to: &next, offer: offer)
        XCTAssertEqual(next.steps.map(CockpitAssignment.init), [astra, sonnet, opus, astra])
    }

    func testARuleIsNotAppliedWhenItsModelIsNotOfferedOrItsStepsMostlyFailed() {
        var choices = CockpitModelChoices()
        let proposed: [(UsageWork, CockpitAssignment)] = [(.coding, opus), (.coding, opus)]
        let first = approve(proposed, as: [astra, astra], in: &choices)
        let second = approve(proposed, as: [astra, astra], in: &choices)
        XCTAssertEqual(choices.rules(offer: offer).map(\.state), [.applied])

        // The model left the list: the rule stays in the table and changes nothing.
        let without: CockpitOffer = ["Claude Code": ["opus", "sonnet"], "Codex": []]
        XCTAssertEqual(choices.rules(offer: without).map(\.state), [.unavailable])
        var next = plan([(.coding, opus)])
        XCTAssertTrue(choices.apply(to: &next, offer: without).changes.isEmpty)
        XCTAssertEqual(CockpitAssignment(next.steps[0]), opus)

        // Three of the four steps that ran with the choice failed.
        var failing = CockpitRun(plan: first), mixedRun = CockpitRun(plan: second)
        for index in 0..<2 { failing.steps[index].status = .failed }
        mixedRun.steps[0].status = .failed
        mixedRun.steps[1].status = .passed
        mixedRun.results = [CockpitRun.StepResult(plan: second, stepID: second.steps[1].id, passed: true, detail: "", build: "")]
        XCTAssertTrue(choices.noteResults(of: [failing, mixedRun]))
        XCTAssertFalse(choices.noteResults(of: [failing, mixedRun]), "the same results change nothing")
        let held = choices.rules(offer: offer).first
        XCTAssertEqual(held?.state, .heldBack)
        XCTAssertEqual(held.map { [$0.results.atOnce, $0.results.retried, $0.results.failed] }, [1, 0, 3])
        next = plan([(.coding, opus)])
        XCTAssertTrue(choices.apply(to: &next, offer: offer).changes.isEmpty, "a choice that mostly failed is not made for the person")

        // The person switches it on: it is theirs and applies whatever the results say.
        choices.setRule(key(.coding), to: [astra], on: true)
        XCTAssertEqual(choices.rules(offer: offer).map(\.origin), [.own])
        XCTAssertEqual(choices.rules(offer: offer).map(\.state), [.applied])
        choices.apply(to: &next, offer: offer)
        XCTAssertEqual(CockpitAssignment(next.steps[0]), astra)

        // A step that passed after a second attempt counts as retried.
        var retried = CockpitRun(plan: second)
        retried.steps[0].status = .passed
        retried.results = [false, true].map { CockpitRun.StepResult(plan: second, stepID: second.steps[0].id, passed: $0, detail: "", build: "") }
        choices.noteResults(of: [retried])
        XCTAssertEqual(choices.rules(offer: offer).first?.results.retried, 1)
    }

    func testARuleOfThePersonsOwnAppliesAtOnceAndCanBeSwitchedOffChangedAndForgotten() throws {
        var choices = CockpitModelChoices()
        choices.setRule(key(.review), to: [opus])
        var next = plan([(.review, sonnet), (.coding, sonnet)])
        choices.apply(to: &next, offer: offer)
        XCTAssertEqual(next.steps.map(CockpitAssignment.init), [opus, sonnet], "written by hand, it needs no plans to be counted")

        // Switched off: listed, applied to nothing.
        choices.setRule(key(.review), to: [opus], on: false)
        XCTAssertEqual(choices.rules(offer: offer).map(\.state), [.off])
        next = plan([(.review, sonnet)])
        XCTAssertTrue(choices.apply(to: &next, offer: offer).changes.isEmpty)

        // A learned rule the person switches off stays off however often the choice is made again.
        let proposed: [(UsageWork, CockpitAssignment)] = [(.coding, opus)]
        for _ in 0..<2 { approve(proposed, as: [astra], in: &choices) }
        XCTAssertEqual(choices.rules(offer: offer).first { $0.key == key(.coding) }?.state, .applied)
        choices.setRule(key(.coding), to: [astra], on: false)
        approve(proposed, as: [astra], in: &choices)
        XCTAssertEqual(choices.rules(offer: offer).first { $0.key == key(.coding) }?.state, .off)
        next = plan([(.coding, opus)])
        XCTAssertTrue(choices.apply(to: &next, offer: offer).changes.isEmpty)

        // Removing the person's rule shows what was learned again; forgetting that one drops what it was counted from.
        choices.forget(try XCTUnwrap(choices.rules(offer: offer).first { $0.key == key(.coding) }))
        let learned = try XCTUnwrap(choices.rules(offer: offer).first { $0.key == key(.coding) })
        XCTAssertEqual(learned.origin, .learned)
        XCTAssertEqual(learned.state, .applied)
        choices.forget(learned)
        XCTAssertNil(choices.rules(offer: offer).first { $0.key.nature == .planned(.coding) })
    }

    func testARuleWithSeveralModelsGivesThemToTheStepsInTurnAndGoesOnInTheNextPlan() {
        var choices = CockpitModelChoices()
        choices.setRule(key(.coding), to: [astra, sonnet])
        XCTAssertEqual(choices.rules(offer: offer).map(\.takesTurns), [true])

        // Four coding steps and a review between them: the coding steps get the two models one after another.
        var first = plan([(.coding, opus), (.coding, opus), (.review, opus), (.coding, opus)])
        var proposal = choices.apply(to: &first, offer: offer)
        XCTAssertEqual(first.steps.map(CockpitAssignment.init), [astra, sonnet, opus, astra])
        XCTAssertEqual(proposal.changes.count, 3)
        choices.record(first, proposal: proposal)

        // The next plan goes on where that one stopped: after three steps it is the second model's turn.
        var second = plan([(.coding, opus), (.coding, opus)])
        proposal = choices.apply(to: &second, offer: offer)
        XCTAssertEqual(second.steps.map(CockpitAssignment.init), [sonnet, astra])
        // Proposing it again before it is approved gives the same, and approving it twice moves the turn once.
        var again = plan([(.coding, opus), (.coding, opus)])
        choices.apply(to: &again, offer: offer)
        XCTAssertEqual(again.steps.map(CockpitAssignment.init), [sonnet, astra])
        choices.record(second, proposal: proposal)
        choices.record(second, proposal: proposal)
        var third = plan([(.coding, opus)])
        choices.apply(to: &third, offer: offer)
        XCTAssertEqual(CockpitAssignment(third.steps[0]), sonnet)

        // A model that is not offered now is passed over; the rule goes on with the others.
        var narrow = plan([(.coding, opus), (.coding, opus)])
        choices.apply(to: &narrow, offer: ["Claude Code": ["opus", "sonnet"]])
        XCTAssertEqual(narrow.steps.map(CockpitAssignment.init), [sonnet, sonnet])

        // A step whose turn gives it what was proposed anyway is not marked as changed.
        var same = plan([(.coding, sonnet), (.coding, sonnet)])
        proposal = choices.apply(to: &same, offer: offer)
        XCTAssertEqual(same.steps.map(CockpitAssignment.init), [sonnet, astra])
        XCTAssertEqual(proposal.changes.map(\.stepID), [same.steps[1].id])

        // At most four take turns, and one named twice is taken once.
        choices.setRule(key(.review), to: [opus, opus, sonnet, haiku, astra, codexDefault])
        XCTAssertEqual(choices.rules(offer: offer).first { $0.key == key(.review) }?.to, [opus, sonnet, haiku, astra])
    }

    func testChoicesSpreadOverSeveralModelsAreOfferedAsARuleInTurn() throws {
        var choices = CockpitModelChoices()
        let proposed: [(UsageWork, CockpitAssignment)] = [(.coding, opus), (.coding, opus), (.coding, opus), (.coding, opus)]
        for _ in 0..<2 { approve(proposed, as: [astra, astra, sonnet, opus], in: &choices) }
        let offered = try XCTUnwrap(choices.rules(offer: offer).first { $0.key == key(.coding) })
        XCTAssertEqual(offered.state, .suggested)
        XCTAssertEqual(offered.to, [astra, sonnet, opus], "the most frequent first")
        XCTAssertEqual([offered.held, offered.of, offered.plans], [8, 8, 2])
        var next = plan([(.coding, opus), (.coding, opus), (.coding, opus)])
        XCTAssertTrue(choices.apply(to: &next, offer: offer).changes.isEmpty, "offered, not applied")

        // The person switches it on: it is theirs, and the steps take the models in turn.
        choices.setRule(offered.key, to: offered.to, on: true)
        choices.apply(to: &next, offer: offer)
        XCTAssertEqual(next.steps.map(CockpitAssignment.init), [astra, sonnet, opus])
    }

    func testAnApprovalRecordsWhatThePersonChangedInThePlan() {
        var choices = CockpitModelChoices()
        var shown = plan([(.coding, opus), (.coding, opus), (.testing, sonnet), (.delivery, sonnet)])
        let proposal = choices.apply(to: &shown, offer: offer)
        var approved = shown
        approved.setModel("sonnet", forStep: shown.steps[0].id)          // a model
        approved.setAgent("Codex", forStep: shown.steps[1].id)           // an agent
        approved.steps[2].assignment = "Run every test twice"            // a rewritten step
        approved.steps.remove(at: 3)                                     // a removed step
        approved.steps.append(CockpitStep(title: "Tell the team", agent: "Codex", assignment: "Write", completionCondition: "Sent"))
        choices.record(approved, proposal: proposal)
        XCTAssertEqual(choices.records.first?.edits, CockpitChoiceRecord.Edits(proposed: 4, models: 1, agents: 1, rewritten: 1, removed: 1, added: 1))
        XCTAssertEqual(choices.records.first?.steps.count, 3, "a step added by hand has no stated nature and is not counted")
        XCTAssertEqual(choices.habits(), CockpitModelChoices.Habits(plans: 1, asProposed: 0, models: 1, agents: 1, rewritten: 1, removed: 1, added: 1))

        // A plan approved as it was shown.
        var second = plan([(.coding, opus)])
        let untouched = choices.apply(to: &second, offer: offer)
        choices.record(second, proposal: untouched)
        XCTAssertEqual(choices.habits().asProposed, 1)

        // Approving the same plan again (a start after an approval) replaces its record and keeps what was proposed.
        choices.record(second, proposal: nil)
        XCTAssertEqual(choices.records.count, 2)
        XCTAssertEqual(choices.records.last?.steps.first?.proposed, opus)
        XCTAssertNotNil(choices.records.last?.edits)

        // Only the latest plans are kept.
        for _ in 0..<(CockpitModelChoices.recordLimit + 3) { approve([(.coding, opus)], as: [opus], in: &choices) }
        XCTAssertEqual(choices.records.count, CockpitModelChoices.recordLimit)
    }
}

// MARK: - The session's path, with the planner scripted

/// What the planner is asked and what it answers: the steps of the plan it proposes, each with the agent and model it names.
private final class PlannerScript: @unchecked Sendable {
    private let lock = NSLock()
    private var asked: [String] = []
    private var made: [UsageTask?] = []
    private var answer: [[String: Any]] = []

    var prompts: [String] { lock.withLock { asked } }
    /// What each plan was asked for.
    var tasks: [UsageTask?] { lock.withLock { made } }

    func propose(_ steps: [(title: String, category: String, agent: String, model: String)]) {
        let answer = steps.map { step in
            ["title": step.title, "agent": step.agent, "model": step.model, "category": step.category, "assignment": "Do: " + step.title,
             "completionCondition": "Done", "isPrerequisite": false, "qaScenarioID": ""] as [String: Any]
        }
        lock.withLock { self.answer = answer }
    }

    func run(_ request: CLICompletion.Request) throws -> CLICompletion.Result {
        guard request.label == "cockpit-plan" else { throw CockpitSupervisor.Failure.unusable }
        let steps = lock.withLock { () -> [[String: Any]] in
            asked.append(request.prompt)
            made.append(request.task)
            return answer
        }
        let plan: [String: Any] = ["title": "Plan", "scenarios": [String](), "steps": steps, "successCriteria": ["It works"],
                                   "unavailableOutcomes": [String](), "alternatives": [String]()]
        var result = try CLICompletion.Result(text: "", structured: plan, inputTokens: 0, outputTokens: 0, costUSD: nil)
        // What the run of an assistant ends with: the call is in the usage ledger, and its result names it.
        let key = "scripted-plan-" + UUID().uuidString
        try AssistantUsage.ledger.addNow([UsageEntry(key: key, started: Date(), seconds: 1, project: AssistantUsage.project(request.project),
                                                     operation: AssistantOperation.cockpitPlan.rawValue, work: .planning, task: request.task,
                                                     assistant: "claude", model: "m", tokens: UsageTokens(input: 100, output: 10),
                                                     source: .call)])
        result.usageKey = key
        return result
    }
}

extension CockpitModelChoicesHostTests {
    private func feature(_ slug: String) -> CockpitFeatureContext {
        CockpitFeatureContext(slug: slug, title: slug.capitalized, folder: "docs/features/" + slug, branch: "feat/" + slug,
                              done: DefinitionOfDone(items: []), mandatory: [])
    }

    private func wait(_ what: String, _ reached: () -> Bool) async throws {
        for _ in 0..<400 where !reached() { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(reached(), what)
    }

    /// A window's Cockpit session on a project of its own, with the person's choices kept in `file`.
    private func openSession(choices file: URL) async throws -> CockpitSession {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("markview-cockpit-choices-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let workspace = WorkspaceManager(prompts: NoPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        addTeardownBlock { @MainActor in workspace.windowWillClose() }
        let host = CockpitHost(window: workspace, tabs: workspace.tabs, tools: workspace.toolTabs,
                               services: CockpitServices(qa: workspace.toolTabs.qa, features: workspace.flow.features,
                                                         assistants: workspace.terminals))
        let session = CockpitSession(root: root, workspace: host, modelChoices: CockpitModelChoicesStore(file: file))
        try await wait("the session reads the project") { session.choseInitialScreen }
        return session
    }

    /// Asks for the plan of a feature and waits for it.
    private func planFeature(_ slug: String, in session: CockpitSession) async throws -> CockpitPlan {
        session.prepareFeature(feature(slug), goal: "Deliver " + slug)
        try await wait("the plan of \(slug) is proposed") { session.plan != nil && !session.busy }
        XCTAssertNil(session.error)
        return try XCTUnwrap(session.plan)
    }

    private func approve(_ session: CockpitSession) async throws {
        session.approveDraft(reviewed: try session.preparedPlan(startingAt: 0), productionConfirmed: false)
        XCTAssertNil(session.error)
        XCTAssertNotNil(session.draft?.approved, "the plan was approved")
        await session.modelChoices.settled()
    }

    func testWhatThePersonPutsOnTheStepsOfTwoPlansIsInTheThirdOneBeforeTheyTouchIt() async throws {
        // The agents are on this Mac whatever the machine of the tests has.
        let before = CLITool.allCases.map { ($0, CLIToolLocator.override(for: $0)) }
        for tool in CLITool.allCases { CLIToolLocator.setOverride("/usr/bin/true", for: tool) }
        defer { for (tool, path) in before { CLIToolLocator.setOverride(path, for: tool) } }
        let script = PlannerScript()
        AIAssistantRunner.setTestRunner { request, _, _ in try script.run(request) }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("markview-choices-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        let session = try await openSession(choices: file)

        // An agent with two models to choose between, as the menus of the plan offer them.
        let agents = await session.loadAgents()
        let agent = try XCTUnwrap(agents.first { $0.models.filter { !$0.id.isEmpty }.count >= 2 }, "an agent with two models is installed")
        let models = agent.models.map(\.id).filter { !$0.isEmpty }
        let proposed = CockpitAssignment(agent: agent.name, model: models[0]), preferred = CockpitAssignment(agent: agent.name, model: models[1])
        script.propose([("Write the importer", "coding", agent.name, models[0]), ("Write the exporter", "coding", agent.name, models[0])])

        // The first plan: the planner's steps carry its category, and its proposal is kept beside the plan.
        var plan = try await planFeature("orders", in: session)
        let work = plan.steps.filter { $0.kind == .work }
        XCTAssertEqual(work.map(\.category), [.coding, .coding])
        XCTAssertEqual(work.map(CockpitAssignment.init), [proposed, proposed])
        XCTAssertEqual(session.proposalOnScreen?.steps, plan.steps)
        XCTAssertEqual(session.proposalOnScreen?.changes, [])
        XCTAssertEqual(script.tasks, [.feature("orders")], "a plan made for a feature is a call made for it")
        XCTAssertFalse(try XCTUnwrap(script.prompts.last).contains("approved lately"), "nothing was approved yet: the planner is told no choices")

        // The person puts another model on the two steps and approves.
        session.editPlan { plan in for step in work { plan.setModel(preferred.model, forStep: step.id) } }
        XCTAssertEqual(session.proposalOnScreen?.planner(for: work[0].id), proposed, "the proposal is not overwritten by the edit")
        try await approve(session)
        var choices = session.modelChoices.choices
        XCTAssertEqual(choices.records.count, 1)
        XCTAssertEqual(choices.records.first?.edits?.models, 2)
        let coding = CockpitModelRule.Key(nature: .planned(.coding), from: proposed)
        XCTAssertEqual(choices.rules().first { $0.key == coding }?.state, .seen)

        // The second plan: proposed as before, nothing is changed for the person yet; they make the same choice again.
        plan = try await planFeature("invoices", in: session)
        XCTAssertEqual(plan.steps.filter { $0.kind == .work }.map(CockpitAssignment.init), [proposed, proposed])
        XCTAssertTrue(try XCTUnwrap(script.prompts.last).contains("\(agent.name) with \(preferred.model) (2 steps)"),
                      "the planner is told what the person put on coding steps")
        session.editPlan { plan in for step in plan.steps where step.kind == .work { plan.setModel(preferred.model, forStep: step.id) } }
        try await approve(session)
        choices = session.modelChoices.choices
        XCTAssertEqual(choices.rules().first { $0.key.nature == .planned(.coding) }?.state, .applied)

        // The third plan: the planner proposes the same again, and the steps already carry the person's model, marked as such.
        plan = try await planFeature("payments", in: session)
        let third = plan.steps.filter { $0.kind == .work }
        XCTAssertEqual(third.map(CockpitAssignment.init), [preferred, preferred])
        XCTAssertEqual(third.map { session.proposalOnScreen?.replacedByRule($0) }, [proposed, proposed])
        XCTAssertEqual(session.draft?.proposal, session.proposalOnScreen, "the proposal is kept with the feature's draft")
        // Approved as it was shown: the record still says what the planner had proposed.
        try await approve(session)
        choices = session.modelChoices.choices
        XCTAssertEqual(choices.records.last?.edits?.isEmpty, true)
        XCTAssertEqual(choices.records.last?.steps.filter { $0.nature == .planned(.coding) }.map(\.proposed), [proposed, proposed])

        // The choices are the person's, not the window's: a Cockpit opened later, in another project, has them.
        let later = try await openSession(choices: file)
        await later.modelChoices.settled()
        // (The file keeps a date to the second, so the records are compared by what they hold.)
        XCTAssertEqual(later.modelChoices.choices.records.map(\.steps), choices.records.map(\.steps))
        XCTAssertEqual(later.modelChoices.choices.records.map(\.edits), choices.records.map(\.edits))
        XCTAssertEqual(later.modelChoices.choices.rules(), choices.rules())
    }

    func testAStepThatComesBackUnchangedFromARefinementKeepsThePersonsChoiceAndItsFirstProposal() async throws {
        let before = CLITool.allCases.map { ($0, CLIToolLocator.override(for: $0)) }
        for tool in CLITool.allCases { CLIToolLocator.setOverride("/usr/bin/true", for: tool) }
        defer { for (tool, path) in before { CLIToolLocator.setOverride(path, for: tool) } }
        let script = PlannerScript()
        AIAssistantRunner.setTestRunner { request, _, _ in try script.run(request) }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("markview-choices-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        let session = try await openSession(choices: file)
        let agents = await session.loadAgents()
        let agent = try XCTUnwrap(agents.first { $0.models.filter { !$0.id.isEmpty }.count >= 2 })
        let models = agent.models.map(\.id).filter { !$0.isEmpty }
        let proposed = CockpitAssignment(agent: agent.name, model: models[0]), preferred = CockpitAssignment(agent: agent.name, model: models[1])

        script.propose([("Write the importer", "coding", agent.name, models[0])])
        let first = try await planFeature("orders", in: session)
        session.editPlan { plan in for step in first.steps where step.kind == .work { plan.setModel(preferred.model, forStep: step.id) } }
        let firstCalls = session.plannerCalls(of: first)
        XCTAssertEqual(firstCalls.count, 1, "the proposal names the planner's call that made the plan")

        // The person asks for one more step. The planner returns their step as they left it, and a new one.
        script.propose([("Write the importer", "coding", agent.name, models[1]), ("Write the exporter", "coding", agent.name, models[0])])
        session.refinement = "Add the exporter"
        session.generate(refining: true)
        try await wait("the refined plan is proposed") { !session.busy && session.plan?.steps.filter { $0.kind == .work }.count == 2 }
        let work = try XCTUnwrap(session.plan).steps.filter { $0.kind == .work }
        XCTAssertEqual(work.map(CockpitAssignment.init), [preferred, proposed])
        XCTAssertEqual(session.proposalOnScreen?.planner(for: work[0].id), proposed, "what the planner proposed at first is still known")
        XCTAssertNil(session.proposalOnScreen?.replacedByRule(work[0]), "the choice is the person's own, not a rule's")

        // The plan took two calls of the planner: both are calls made for the run that takes the plan, and so the feature's.
        let refined = try XCTUnwrap(session.plan)
        let calls = session.plannerCalls(of: refined)
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(calls.first, firstCalls.first, "the refinement keeps the call of the plan it refines")
        let ledger = AssistantUsage.ledger, project = AssistantUsage.project(session.root), run = UUID()
        func filed() -> [UsageTask?] {
            let entries = ledger.calls(UsageFilter(matching: [.project: project, .operation: AssistantOperation.cockpitPlan.rawValue]), limit: 100)
            return calls.map { key in entries.first { $0.key == key }?.task }
        }
        ledger.waitForWrites()
        XCTAssertEqual(filed(), [.feature("orders"), .feature("orders")], "before a run takes the plan they are the feature's")
        ledger.file(.cockpit(run: run.uuidString), of: project, under: .feature("orders"))
        session.filePlanning(calls, under: run)
        ledger.waitForWrites()
        XCTAssertEqual(filed(), [.cockpit(run: run.uuidString), .cockpit(run: run.uuidString)])
        XCTAssertEqual(CockpitRunCalls.recorded(run: run, project: project, in: ledger).planner.calls, 2)
        XCTAssertEqual(ledger.total(UsageFilter(matching: [.project: project, .task: "feature:orders",
                                                           .operation: AssistantOperation.cockpitPlan.rawValue])).entries, 2,
                       "and they stay the feature's, with the run")

        try await approve(session)
        let steps = try XCTUnwrap(session.modelChoices.choices.records.last).steps.filter { $0.nature == .planned(.coding) }
        XCTAssertEqual(steps.map(\.proposed), [proposed, proposed])
        XCTAssertEqual(steps.map(\.approved), [preferred, proposed])
    }
}
