import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension EditorHostTests {
    func testProjectWorkflowValidationAndStore() {
        StandardWorkflowChecks().run()
        WorkflowValidationChecks().run()
        DeliveryConfirmationChecks().run()
        WorkflowRuleEventChecks().run()
        WorkflowTemplateRuleChecks().run()
        WorkflowPolicyChecks().run()
        WorkflowImpactChecks().run()

        let projects = TemporaryWorkflowProjects()
        defer { projects.removeAll() }
        WorkflowStorageChecks(projects: projects).run()
        WorkflowBoardAdoptionChecks(projects: projects).run()
        WorkflowProcessChecks().run()
    }
}

/// The actors, evidence and helpers the project workflow checks share.
protocol ProjectWorkflowChecking {}

enum ProjectWorkflowEvidence {
    static let handedOff = StartEvidence.handoff(tool: "Claude Code", at: Date())
    static let note = StartEvidence.note(text: "Started by hand on the other Mac", by: "Boris", at: Date())
    static let delivered = DeliveryVerdict.complete(summary: ["merged"])
    static let accepted = AcceptanceEvidence(text: "Checked the result by hand", criteriaAllTicked: true)
}

/// The status an item leaves and the one it should reach.
struct WorkflowMove {
    let from: String
    let to: String
}

/// One step an actor asks for, as the checks describe it to `LifecyclePolicy`.
struct WorkflowStepAttempt {
    var variant: String? = nil
    var reason: String? = nil
    var force = false
    var evidence: LifecycleEvidence = .none
}

extension ProjectWorkflowChecking {
    var person: LifecycleActor { LifecycleActor.human("Boris") }
    var agent: LifecycleActor { LifecycleActor.ai("claude-code", session: "s1") }
    var app: LifecycleActor { LifecycleActor.system("MarkView") }
    var handedOff: StartEvidence { ProjectWorkflowEvidence.handedOff }
    var note: StartEvidence { ProjectWorkflowEvidence.note }
    var delivered: DeliveryVerdict { ProjectWorkflowEvidence.delivered }
    var accepted: AcceptanceEvidence { ProjectWorkflowEvidence.accepted }
    var standard: ProjectWorkflow { ProjectWorkflow.standard }
    var standardFeatureRules: DeliveryRules { standard.variant(StandardWorkflow.featureVariantID)!.deliveryRules }
    var standardBugRules: DeliveryRules { standard.variant(StandardWorkflow.bugVariantID)!.deliveryRules }

    var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    func check(_ message: String, _ condition: Bool, line: UInt = #line) {
        XCTAssertTrue(condition, message, line: line)
    }

    func decide(_ workflow: ProjectWorkflow, _ kind: IssueKind, _ move: WorkflowMove, actor: LifecycleActor,
                attempt: WorkflowStepAttempt = WorkflowStepAttempt()) -> TransitionDecision {
        LifecyclePolicy.decide(TransitionRequest(kind: kind, issue: kind == .feature ? "f" : "BUG-001", from: move.from, to: move.to, actor: actor,
                                                 reason: attempt.reason, force: attempt.force, evidence: attempt.evidence, workflow: workflow,
                                                 variantID: attempt.variant))
    }
    func allowed(_ d: TransitionDecision) -> Bool { if case .allowed = d { return true } else { return false } }
    func rejected(_ d: TransitionDecision) -> Rejection? { if case .rejected(let r) = d { return r } else { return nil } }
    func basis(_ d: TransitionDecision) -> TransitionKind? { if case .allowed(let b) = d { return b.kind } else { return nil } }

    func problems(_ change: (inout ProjectWorkflow) -> Void) -> [String] {
        var workflow = standard
        change(&workflow)
        return workflow.validate().map(\.message)
    }
    func mentions(_ list: [String], _ text: String) -> Bool { list.contains { $0.contains(text) } }

    /// A Definition of Done file as the app wrote it before the envelope: every item with its title, instruction, mode and custom flag.
    func dod(_ items: [(String, String)]) -> Data {
        let list = items.map { #"{"custom":false,"id":"\#($0.0)","instruction":"Do \#($0.0).","mode":"\#($0.1)","title":"\#($0.0)"}"# }.joined(separator: ",")
        return Data(#"{"items":[\#(list)]}"#.utf8)
    }
}
