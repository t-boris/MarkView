import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// Steps made on an event rule, replaced statuses and old records.
extension TransitionLogChecks {
    /// The standard workflow with a rule that lets MarkView step a feature to review once work has started.
    private func workflowWithAnEventStep() -> ProjectWorkflow {
        var workflow = ProjectWorkflow.standard
        workflow.feature.rules.append(LifecycleRule(from: ["implementing"], to: "review", kind: .spec, needs: [.system: []], event: .workStarted))
        return workflow
    }

    private func eventStep(_ rig: Rig, cause: String, workflow: ProjectWorkflow, to: String = "review", from: String = "implementing") -> ApplyResult {
        rig.service.apply(TransitionRequest(command: RuleEventPlanner.command(.workStarted, kind: .feature, issue: "f", cause: cause), kind: .feature,
                                            issue: "f", from: from, to: to, actor: markview, reason: "After the event", workflow: workflow))
    }

    // The step of an event on a rule (REQ-004 of the feature assistants-confirm-delivery-with-evidence-and-propose-workflow): made by
    // MarkView under the rule's own conditions, once for the event and its cause.
    func ruleEventMakesItsStepOnce() {
        let workflow = workflowWithAnEventStep()
        let rig = Rig("implementing")
        check("MarkView makes the step of an event rule", eventStep(rig, cause: "c1", workflow: workflow).isApplied && rig.status() == "review")
        check("the record is MarkView's, with the event in its reason", rig.service.history(.feature, "f").lastChange?.actor == markview
              && rig.service.history(.feature, "f").lastChange?.reason == "After the event")
        _ = rig.service.apply(request("review", "implementing", boris, .init(reason: "back to work", force: true)))
        check("a person moves the item back", rig.status() == "implementing")
        let again = eventStep(rig, cause: "c1", workflow: workflow)
        check("the same event answers the same command and does not override the person", { if case .duplicate = again { return rig.status() == "implementing" } else { return false } }())
        check("a new event with a new cause makes the step again", eventStep(rig, cause: "c2", workflow: workflow).isApplied && rig.status() == "review")
    }

    func ruleEventKeepsTheRuleConditions() {
        var closed = ProjectWorkflow.standard
        closed.feature.rules.append(LifecycleRule(from: ["implementing"], to: "review", kind: .spec, needs: [.human: []], event: .workStarted))
        let refused = Rig("implementing")
        check("a rule without a system entry does not let MarkView make the step", eventStep(refused, cause: "c1", workflow: closed).isApplied == false && refused.status() == "implementing")

        var conditional = ProjectWorkflow.standard
        conditional.feature.rules.append(LifecycleRule(from: ["implementing"], to: "review", kind: .spec, needs: [.system: [.startEvidence]], event: .workStarted))
        let unmet = Rig("implementing")
        check("an event step still needs the conditions the rule asks of MarkView", eventStep(unmet, cause: "c1", workflow: conditional).isApplied == false && unmet.status() == "implementing")

        let workflow = workflowWithAnEventStep()
        let elsewhere = Rig("ready")
        check("an item in another status than the step's is not moved", eventStep(elsewhere, cause: "c1", workflow: workflow).isApplied == false && elsewhere.status() == "ready")
    }

    func personReplacesAStatus() {
        var workflow = ProjectWorkflow.standard
        workflow.revision = 6
        let rig = Rig("implemented")
        let blocked = rig.service.applyReplacement(.feature, "f", .init(from: "implemented", to: "verified", reason: "workflow changed", workflowRevision: 6), actor: claude)
        check("only a person replaces a status", !blocked.isApplied && rig.status() == "implemented")
        let stale = rig.service.applyReplacement(.feature, "f", .init(from: "draft", to: "verified", reason: "workflow changed", workflowRevision: 6), actor: boris)
        if case .stale = stale { check("a replacement from a status the item no longer has is stale", true) } else { check("a replacement from a status the item no longer has is stale", false) }
        let replaced = rig.service.applyReplacement(.feature, "f", .init(from: "implemented", to: "verified", reason: "The workflow no longer has implemented", workflowRevision: 6), actor: boris)
        check("a replacement moves the item", replaced.isApplied && rig.status() == "verified")
        let record = rig.service.history(.feature, "f").lastChange
        check("it is recorded as a replacement, not an override", record?.transitionKind == .replacement && record?.override == false && record?.workflowRevision == 6)
        check("it keeps the person's reason", record?.reason == "The workflow no longer has implemented")
    }

    func recordsFromBeforeWorkflowsDecode() {
        // Records written before workflows existed have none of the new fields and must still be read.
        let old = #"{"id":"00000000-0000-0000-0000-000000000001","phase":"applied","command":"c","kind":"feature","issue":"f","from":"ready","to":"implementing","actor":{"kind":"human","name":"Boris"},"at":"2026-11-05T10:00:00Z","override":false,"bypassed":[],"evidence":[],"missing":[]}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let record = try? decoder.decode(TransitionRecord.self, from: Data(old.utf8))
        check("a record from before workflows decodes without the new fields", record?.workflowRevision == nil && record?.variant == nil && record?.humanEvidence == nil && record?.to == "implementing")
    }
}
