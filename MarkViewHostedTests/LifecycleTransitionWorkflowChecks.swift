import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// Workflow records (feature-3).
extension TransitionLogChecks {
    func workflowRecordsNameRevisionAndVariant() {
        var workflow = ProjectWorkflow.standard
        workflow.revision = 4
        let rig = Rig("ready")
        let started = TransitionRequest(command: "s1", kind: .feature, issue: "f", from: "ready", to: "implementing", actor: markview,
                                        evidence: LifecycleEvidence(start: hand), workflow: workflow, variantID: StandardWorkflow.featureVariantID)
        check("a transition is applied under a workflow", rig.service.apply(started).isApplied)
        let history = rig.service.history(.feature, "f")
        check("its records name the workflow revision and the variant", history.records.allSatisfy { $0.workflowRevision == 4 && $0.variant == StandardWorkflow.featureVariantID })

        let refused = TransitionRequest(command: "s2", kind: .feature, issue: "f", from: "implementing", to: "verified", actor: claude, workflow: workflow)
        _ = rig.service.apply(refused)
        check("a refusal names them too", rig.service.history(.feature, "f").records.last { $0.phase == .rejected }?.workflowRevision == 4)

        check("an item starts without an assigned variant", history.assignedVariant == nil)
        let first = rig.service.recordAssignment(.feature, "f", .init(variant: "by-hand", reason: "Done by hand", workflowRevision: 4), actor: boris)
        check("a variant assignment is a record", first?.phase == .assignment && first?.to == "by-hand" && first?.reason == "Done by hand")
        check("the last assignment is the variant of the item", rig.service.history(.feature, "f").assignedVariant == "by-hand")
        check("the same variant again writes nothing", rig.service.recordAssignment(.feature, "f", .init(variant: "by-hand", previous: "by-hand", workflowRevision: 4), actor: boris) == nil)
        _ = rig.service.recordAssignment(.feature, "f", .init(variant: "standard-feature", previous: "by-hand", workflowRevision: 5), actor: boris)
        check("a later assignment replaces it", rig.service.history(.feature, "f").assignedVariant == "standard-feature")
        check("an assignment is not a change of status", rig.service.history(.feature, "f").expectedStatus == "implementing" && rig.status() == "implementing")
    }

    func adoptionAssignsEveryItemAVariant() {
        // The adoption of a workflow gives every existing item its variant in one pass over the journal (DEC-024).
        let rig = Rig("ready")
        _ = rig.service.recordAssignment(.bug, "BUG-002", .init(variant: "by-hand-bug", workflowRevision: 1), actor: boris)
        let items: [(kind: IssueKind, issue: String)] = [(.feature, "f"), (.bug, "BUG-001"), (.bug, "BUG-002")]
        let done = rig.service.recordInitialAssignments(items, variantFor: { $0 == .feature ? StandardWorkflow.featureVariantID : StandardWorkflow.bugVariantID },
                                                        actor: .system("MarkView"), reason: "The standard workflow was adopted.", workflowRevision: 1)
        check("the pass reports that every item has a variant", done)
        check("a feature gets the standard feature variant", rig.service.history(.feature, "f").assignedVariant == StandardWorkflow.featureVariantID)
        check("a bug gets the standard bug variant", rig.service.history(.bug, "BUG-001").assignedVariant == StandardWorkflow.bugVariantID)
        check("an item that already has a variant keeps it", rig.service.history(.bug, "BUG-002").assignedVariant == "by-hand-bug")
        check("the records name MarkView and the reason",
              rig.service.history(.bug, "BUG-001").records.last { $0.phase == .assignment }.map { $0.actor.kind == .system && $0.reason == "The standard workflow was adopted." } == true)
        let before = rig.service.records().count
        check("repeating the pass writes nothing", rig.service.recordInitialAssignments(items, variantFor: { _ in "x" }, actor: .system("MarkView"), reason: "again", workflowRevision: 1)
              && rig.service.records().count == before)
    }

    func startNoteIsAPersonsEvidence() {
        let rig = Rig("ready")
        check("no start note is pending at first", rig.service.history(.feature, "f").pendingStartNote == nil)
        check("an AI cannot write a person's note", rig.service.recordHumanEvidence(.feature, "f", .init(kind: .start, text: "I started"), actor: claude) == nil)
        check("an empty note is not evidence", rig.service.recordHumanEvidence(.feature, "f", .init(kind: .start, text: "   "), actor: boris) == nil)
        let written = rig.service.recordHumanEvidence(.feature, "f", .init(kind: .start, text: "  Started by hand  ", variant: "by-hand", workflowRevision: 2), actor: boris)
        check("a person's start note is a record", written?.phase == .evidence && written?.humanEvidence == .start && written?.reason == "Started by hand")
        check("it is pending until work starts", rig.service.history(.feature, "f").pendingStartNote?.reason == "Started by hand")
        check("a note is not a change of status", rig.status() == "ready" && rig.service.history(.feature, "f").expectedStatus == nil)
        var workflow = ProjectWorkflow.standard
        workflow.variants.append(VariantTemplate.manualWork.variant(kind: .feature, id: "by-hand"))
        let noteStart = TransitionRequest(command: "n1", kind: .feature, issue: "f", from: "ready", to: "implementing", actor: boris,
                                          evidence: LifecycleEvidence(start: .note(text: "Started by hand", by: "Boris", at: Date())),
                                          workflow: workflow, variantID: "by-hand")
        check("the standard variant does not take a note",
              !rig.service.apply(TransitionRequest(command: "n0", kind: .feature, issue: "f", from: "ready", to: "implementing", actor: boris,
                                                   evidence: LifecycleEvidence(start: .note(text: "x", by: "Boris", at: Date())))).isApplied)
        let started = rig.service.apply(noteStart)
        check("the note starts work under a variant that accepts one", started.isApplied)
        check("a used note is no longer pending", rig.service.history(.feature, "f").pendingStartNote == nil)
        check("the start record keeps the note in its evidence", rig.service.history(.feature, "f").lastChange?.evidence.contains { $0.contains("note by Boris") } == true)
    }

    func deliveryConfirmationBelongsToAPerson() {
        let rig = Rig("implementing")
        let history = { rig.service.history(.feature, "f") }
        check("a delivery event is unconfirmed at first", history().deliveryConfirmation(event: "Installed") == nil)
        check("an AI cannot confirm a delivery event", rig.service.recordHumanEvidence(.feature, "f", .init(kind: .delivery, text: "ok", event: "installed"), actor: claude) == nil)
        _ = rig.service.recordHumanEvidence(.feature, "f", .init(kind: .delivery, text: "On the other Mac", event: "installed"), actor: boris)
        check("a person's confirmation is found by the event name, ignoring case and spacing", history().deliveryConfirmation(event: "  INSTALLED ")?.reason == "On the other Mac")
        check("another event is not confirmed", history().deliveryConfirmation(event: "deployed") == nil)
        _ = rig.service.apply(request("implementing", "implemented", boris, .init(reason: "delivered", force: true)))
        check("the confirmation survives completion", history().deliveryConfirmation(event: "installed") != nil)
        _ = rig.service.apply(request("implemented", "implementing", boris, .init(reason: "regression found")))
        check("a reopening starts a new round, so the old confirmation no longer counts", history().deliveryConfirmation(event: "installed") == nil)
    }

    // An AI's confirmation of a delivery event (feature assistants-confirm-delivery-with-evidence-and-propose-workflow, REQ-001)
    func aiDeliveryConfirmationCountsWhereAllowed() {
        let rig = Rig("implementing")
        let history = { rig.service.history(.feature, "f") }
        check("a person cannot write through the AI path", rig.service.recordAIDeliveryConfirmation(.feature, "f", .init(kind: .delivery, text: "ok", event: "installed"), actor: boris) == nil)
        check("MarkView cannot write through the AI path", rig.service.recordAIDeliveryConfirmation(.feature, "f", .init(kind: .delivery, text: "ok", event: "installed"), actor: LifecycleActor.system("MarkView")) == nil)
        check("an empty text is no evidence", rig.service.recordAIDeliveryConfirmation(.feature, "f", .init(kind: .delivery, text: "  ", event: "installed"), actor: claude) == nil)
        let written = rig.service.recordAIDeliveryConfirmation(.feature, "f", .init(kind: .delivery, text: "  Version 5.52.0 installed, codesign valid  ", event: "installed", variant: "standard-feature", workflowRevision: 4), actor: claude)
        check("an AI's confirmation is written with its actor, text and event",
              written?.actor == claude && written?.reason == "Version 5.52.0 installed, codesign valid" && written?.target == "installed" && written?.humanEvidence == .delivery)
        check("it does not count under a process that wants a person", history().deliveryConfirmation(event: "installed") == nil)
        check("it does not count when the reader asks for a person explicitly", history().deliveryConfirmation(event: "installed", confirmer: .person) == nil)
        check("it counts under a process that lets an AI confirm", history().deliveryConfirmation(event: "installed", confirmer: .personOrAI)?.actor == claude)
        check("the evidence text is what the collector reads", history().deliveryConfirmation(event: "installed", confirmer: .personOrAI)?.reason == "Version 5.52.0 installed, codesign valid")
        _ = rig.service.recordHumanEvidence(.feature, "f", .init(kind: .delivery, text: "Seen on the other Mac", event: "installed"), actor: boris)
        check("a person's later confirmation counts under either process", history().deliveryConfirmation(event: "installed")?.actor == boris
              && history().deliveryConfirmation(event: "installed", confirmer: .personOrAI)?.actor == boris)
        _ = rig.service.recordAIDeliveryConfirmation(.feature, "f", .init(kind: .delivery, text: "Checked again", event: "installed"), actor: claude)
        check("under a process that wants a person, an AI's later record does not hide the person's earlier one",
              history().deliveryConfirmation(event: "installed")?.actor == boris)
        check("under a process that lets an AI confirm, the latest record wins", history().deliveryConfirmation(event: "installed", confirmer: .personOrAI)?.reason == "Checked again")
        _ = rig.service.apply(request("implementing", "implemented", boris, .init(reason: "delivered", force: true)))
        _ = rig.service.apply(request("implemented", "implementing", boris, .init(reason: "regression found")))
        check("a reopening ends an AI's confirmation too", history().deliveryConfirmation(event: "installed", confirmer: .personOrAI) == nil)
    }
}
