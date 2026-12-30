import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// A project remembers the switches of the Cockpit plan the person last approved in it: a new plan, a new feature's draft and a
/// window opened later start with them, where each used to start with the defaults.
@MainActor
final class CockpitControlsMemoryHostTests: XCTestCase {
    override func tearDown() {
        AIAssistantRunner.setTestRunner(nil)
        super.tearDown()
    }

    private func feature(_ slug: String) -> CockpitFeatureContext {
        CockpitFeatureContext(slug: slug, title: slug.capitalized, folder: "docs/features/" + slug, branch: "feat/" + slug,
                              done: DefinitionOfDone(items: []), mandatory: [])
    }

    /// A feature's draft with a plan the person has not approved yet, as Build leaves it.
    private func draft(_ slug: String) -> CockpitDraft {
        let context = feature(slug)
        let steps = [CockpitStep(title: "Write the importer", agent: "Codex", assignment: "Write it", completionCondition: "It imports", kind: .work),
                     CockpitStep(title: "Verify", agent: "Codex", assignment: "Verify it", completionCondition: "Verified", kind: .work)]
        var plan = CockpitPlan(goal: "Import the orders", controls: .newPlan, scenarios: [], steps: steps, successCriteria: ["Orders are imported"],
                               unavailableOutcomes: [], alternatives: [], productionQA: nil)
        plan.feature = context
        return CockpitDraft(feature: context, goal: plan.goal, controls: plan.controls, plan: plan, preparation: .ready, blocker: nil,
                            approved: nil, runID: nil, updated: Date(timeIntervalSince1970: 1_800_000_000))
    }

    private func project() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("markview-cockpit-switches-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    /// A window of the project in `root` and its Cockpit session, once the session has read what the project keeps.
    private func window(_ root: URL) async throws -> CockpitSession {
        let workspace = WorkspaceManager(prompts: NoPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        addTeardownBlock { @MainActor in workspace.windowWillClose() }
        let host = CockpitHost(window: workspace, tabs: workspace.tabs, tools: workspace.toolTabs,
                               services: CockpitServices(qa: workspace.toolTabs.qa, features: workspace.flow.features,
                                                         assistants: workspace.terminals))
        let session = CockpitSession(root: root, workspace: host, modelChoices: CockpitModelChoicesStore(file: root.appendingPathComponent("model-choices.json")))
        try await wait("the session reads the project") { session.choseInitialScreen }
        return session
    }

    private func wait(_ what: String, _ reached: () -> Bool) async throws {
        for _ in 0..<250 where !reached() { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(reached(), what)
    }

    private func chosen() -> CockpitControls {
        var controls = CockpitControls.newPlan
        controls.fixBugs = true
        controls.build = true
        controls.deployment = "staging"
        controls.parallelSteps = false
        controls.timeLimitMinutes = 90
        return controls
    }

    func testANewPlanStartsWithTheSwitchesOfThePlanLastApprovedInTheProject() async throws {
        let root = try project()
        try CockpitDraftStore.save(draft("orders"), root: root)
        let session = try await window(root)
        XCTAssertNil(session.rememberedControls, "nothing was approved in this project yet")
        XCTAssertEqual(session.controls, .newPlan)

        // The person opens the feature's plan, sets the switches and approves it.
        session.openDraft("orders")
        session.controls = chosen()
        session.goalOrControlsChanged()
        let reviewed = try session.preparedPlan(startingAt: 0)
        XCTAssertEqual(reviewed.controls, chosen())
        session.approveDraft(reviewed: reviewed, productionConfirmed: false)
        XCTAssertNil(session.error)
        XCTAssertNotNil(session.draft?.approved, "the plan was approved")
        XCTAssertEqual(session.rememberedControls, chosen())
        try await wait("the switches are kept in the project") { CockpitControlsMemory.read(root) == self.chosen() }

        // "New plan" in the same window: the switches are the approved ones, not the defaults.
        session.leaveDraft()
        XCTAssertNil(session.plan)
        XCTAssertEqual(session.controls, chosen())

        // Another feature handed to Cockpit: its draft starts with them too. The planner is not reached here.
        AIAssistantRunner.setTestRunner { _, _, _ in throw CockpitSupervisor.Failure.unusable }
        session.prepareFeature(feature("invoices"), goal: "Send the invoices")
        XCTAssertEqual(session.draft?.slug, "invoices")
        XCTAssertEqual(session.draft?.controls, chosen())
        XCTAssertEqual(session.controls, chosen())
        // The draft of the first feature keeps its own.
        XCTAssertEqual(session.drafts.first { $0.slug == "orders" }?.controls, chosen())
        session.cancel()

        // A window opened later.
        let later = try await window(root)
        try await wait("the later window reads the switches") { later.rememberedControls != nil }
        XCTAssertEqual(later.rememberedControls, chosen())
        XCTAssertEqual(later.controls, chosen())
    }

    /// A plan approved with other switches replaces what is remembered; a draft made before keeps the switches it was made with.
    func testTheLastApprovalWinsAndADraftKeepsItsOwnSwitches() async throws {
        let root = try project()
        try CockpitControlsMemory.write(chosen(), root: root)
        try CockpitDraftStore.save(draft("orders"), root: root)
        let session = try await window(root)
        try await wait("the window reads the switches") { session.rememberedControls != nil }
        XCTAssertEqual(session.controls, chosen(), "no plan and no draft on screen: the remembered switches")

        session.openDraft("orders")
        XCTAssertEqual(session.controls, .newPlan, "the draft was made with the defaults and keeps them")
        var other = CockpitControls.newPlan
        other.fileBugs = false
        session.controls = other
        session.goalOrControlsChanged()
        session.approveDraft(reviewed: try session.preparedPlan(startingAt: 0), productionConfirmed: false)
        XCTAssertNotNil(session.draft?.approved)
        XCTAssertEqual(session.rememberedControls, other)
        try await wait("the newer switches replace the older ones") { CockpitControlsMemory.read(root) == other }
    }

    /// Switches that cannot be read leave the defaults, and the next approval writes them anew.
    func testSwitchesThatCannotBeReadLeaveTheDefaults() async throws {
        let root = try project()
        let file = ProjectPaths.cockpitControlsFile(root)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: file)
        try CockpitDraftStore.save(draft("orders"), root: root)
        let session = try await window(root)
        XCTAssertNil(session.rememberedControls)
        XCTAssertEqual(session.controls, .newPlan)

        session.openDraft("orders")
        session.controls = chosen()
        session.goalOrControlsChanged()
        session.approveDraft(reviewed: try session.preparedPlan(startingAt: 0), productionConfirmed: false)
        XCTAssertNotNil(session.draft?.approved)
        try await wait("the approval writes the switches") { CockpitControlsMemory.read(root) == self.chosen() }
    }
}
