import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

private let person = LifecycleActor.human("Boris"), agent = LifecycleActor.ai("claude-code"), app = LifecycleActor.system("Quick feature")
private let broken = PreviewEvidence.broken("The overview has no link to an HTML preview.")
private let working = PreviewEvidence.working(link: "preview/index.html")
private let handoff = StartEvidence.handoff(tool: "Claude Code", at: Date())

/// One attempted status step, as the policy is asked about it.
private struct PolicyAttempt {
    var kind: IssueKind = .feature
    var from: String
    var to: String
    var actor: LifecycleActor
    var preview: PreviewEvidence?
    var start: StartEvidence? = nil
    var reason: String? = nil
    var force = false
    var workflow: ProjectWorkflow = .standard
}

private func decide(_ attempt: PolicyAttempt) -> TransitionDecision {
    LifecyclePolicy.decide(TransitionRequest(kind: attempt.kind, issue: attempt.kind == .feature ? "f" : "BUG-001",
                                             from: attempt.from, to: attempt.to, actor: attempt.actor,
                                             reason: attempt.reason, force: attempt.force,
                                             evidence: LifecycleEvidence(start: attempt.start, preview: attempt.preview),
                                             workflow: attempt.workflow))
}

private func missing(_ decision: TransitionDecision) -> [LifecycleCondition]? { if case .rejected(let r) = decision { return r.missing } else { return nil } }
private func met(_ decision: TransitionDecision) -> [LifecycleCondition]? { if case .allowed(let b) = decision { return b.met } else { return nil } }

extension FeaturePreviewHostTests {
    // MARK: The lifecycle condition

    func testPreviewConditionInThePolicy() {
        XCTAssertEqual(LifecyclePolicy.readyStatus(.feature, in: .standard), "ready")
        assertEveryStepToReadyNeedsAPreview()
        assertEveryStartNeedsAPreview()
        assertAPersonMayOverrideTheCondition()
        assertOtherStepsNeedNoPreview()
        assertABoardWithoutReadyUsesItsLastNotStartedStatus()
        assertTheNextStepsNameThePreview()
    }

    private func assertEveryStepToReadyNeedsAPreview() {
        // Every actor's step to Ready.
        for actor in [person, agent, app] {
            XCTAssertEqual(missing(decide(.init(from: "draft", to: "ready", actor: actor, preview: broken))), [.htmlPreview], actor.name)
            XCTAssertEqual(met(decide(.init(from: "draft", to: "ready", actor: actor, preview: working))), [.htmlPreview], actor.name)
            XCTAssertEqual(met(decide(.init(from: "draft", to: "ready", actor: actor, preview: .notRequired("no UI change")))), [], actor.name)
        }
        if case .rejected(let rejection) = decide(.init(from: "review", to: "ready", actor: agent, preview: broken)) {
            XCTAssertTrue(rejection.message.contains("a working HTML preview"))
            XCTAssertTrue(rejection.hints.contains("The overview has no link to an HTML preview."), "the refusal names the problem")
        } else { XCTFail("ready without a preview must be refused") }
        // The other specification stages stay free: a UI feature can be saved and discussed as a draft.
        XCTAssertEqual(met(decide(.init(from: "exploring", to: "draft", actor: agent, preview: broken))), [])
        XCTAssertEqual(met(decide(.init(from: "draft", to: "review", actor: person, preview: broken))), [])
    }

    private func assertEveryStartNeedsAPreview() {
        XCTAssertEqual(missing(decide(.init(from: "ready", to: "implementing", actor: person, preview: broken, start: handoff))), [.htmlPreview])
        XCTAssertEqual(missing(decide(.init(from: "draft", to: "implementing", actor: agent, preview: broken, start: handoff))), [.htmlPreview])
        XCTAssertEqual(missing(decide(.init(from: "ready", to: "implementing", actor: agent, preview: broken))), [.startEvidence, .htmlPreview])
        XCTAssertEqual(met(decide(.init(from: "ready", to: "implementing", actor: person, preview: working, start: handoff))), [.startEvidence, .htmlPreview])
        XCTAssertEqual(met(decide(.init(from: "ready", to: "implementing", actor: person, preview: .notRequired("exempt"), start: handoff))), [.startEvidence])
    }

    // A person may override it like any other condition, with a reason; nobody else can (DEC-007).
    private func assertAPersonMayOverrideTheCondition() {
        if case .overridden(_, let bypassed) = decide(.init(from: "draft", to: "ready", actor: person, preview: broken, reason: "Preview follows tomorrow", force: true)) {
            XCTAssertEqual(bypassed, [.htmlPreview])
        } else { XCTFail("a person forces the step with a reason") }
        XCTAssertNotNil(missing(decide(.init(from: "draft", to: "ready", actor: person, preview: broken, force: true))), "not without a reason")
        XCTAssertNotNil(missing(decide(.init(from: "draft", to: "ready", actor: agent, preview: broken, reason: "please", force: true))), "an AI never forces")
    }

    // Steps that are neither Ready nor a start do not ask for a preview.
    private func assertOtherStepsNeedNoPreview() {
        XCTAssertEqual(met(decide(.init(from: "implementing", to: "ready", actor: person, preview: broken, reason: "Back to the specification"))), [.reason])
        XCTAssertEqual(met(decide(.init(from: "draft", to: "archived", actor: person, preview: broken))), [])
        // A bug has no preview, and a request nobody looked at the preview for asks for none.
        XCTAssertNotNil(met(decide(.init(kind: .bug, from: "open", to: "fixing", actor: person, preview: broken, start: handoff))))
        XCTAssertEqual(met(decide(.init(from: "draft", to: "ready", actor: person, preview: nil))), [])
    }

    // A board without a status named ready: its last not-started status is the one before implementation.
    private func assertABoardWithoutReadyUsesItsLastNotStartedStatus() {
        var board = ProjectWorkflow.standard
        board.feature = WorkflowFlow.scrum.feature
        XCTAssertEqual(LifecyclePolicy.readyStatus(.feature, in: board), "sprint-backlog")
        XCTAssertEqual(missing(decide(.init(from: "product-backlog", to: "sprint-backlog", actor: person, preview: broken, workflow: board))), [.htmlPreview])
        XCTAssertNotNil(met(decide(.init(from: "product-backlog", to: "sprint-backlog", actor: person, preview: working, workflow: board))))
    }

    // What the next steps tell an agent.
    private func assertTheNextStepsNameThePreview() {
        let steps = LifecyclePolicy.nextSteps(.init(kind: .feature, status: "draft", actor: .ai, evidence: LifecycleEvidence(preview: broken)))
        XCTAssertEqual(steps.first { $0.to == "ready" }?.unmet, [.htmlPreview])
        XCTAssertEqual(steps.first { $0.to == "review" }?.unmet, [])
        let context = IssueLifecycleContext.text(IssueContextInput(kind: .feature, issue: "f", title: "F", status: "draft",
                                                                   history: IssueHistory(kind: .feature, issue: "f", all: []),
                                                                   delivery: .notCollected, preview: broken))
        XCTAssertTrue(context.contains("draft → ready"), context)
        XCTAssertTrue(context.contains("The overview has no link to an HTML preview."), context)
        XCTAssertEqual(LifecycleEvidence(preview: working).lines(for: [.htmlPreview]), ["preview: preview/index.html"])
    }
}
