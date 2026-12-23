import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The policy reads the workflow and the variant, not status names.
struct WorkflowPolicyChecks: ProjectWorkflowChecking {
    func run() {
        var manual = standard
        manual.variants.append(VariantTemplate.manualWork.variant(kind: .feature, id: "by-hand"))
        check("the workflow with a manual variant is valid", manual.validate().isEmpty)
        startEvidencePerVariant(manual)
        acceptancePerVariant(manual)
        renamedStatuses()
    }

    private func startEvidencePerVariant(_ manual: ProjectWorkflow) {
        let startByNote = decide(manual, .feature, .init(from: "ready", to: "implementing"), actor: person,
                                 attempt: .init(variant: "by-hand", evidence: LifecycleEvidence(start: note)))
        check("a person's note starts work under a variant that accepts one", allowed(startByNote) && basis(startByNote) == .start)
        let startByNoteStandard = decide(manual, .feature, .init(from: "ready", to: "implementing"), actor: person,
                                         attempt: .init(evidence: LifecycleEvidence(start: note)))
        check("the same note does not start work under the standard variant", rejected(startByNoteStandard)?.missing == [.startEvidence])
        let startByHandoff = decide(manual, .feature, .init(from: "ready", to: "implementing"), actor: agent,
                                    attempt: .init(variant: "by-hand", evidence: LifecycleEvidence(start: handedOff)))
        check("a handoff still starts work under a variant that also accepts a note", allowed(startByHandoff))
    }

    private func acceptancePerVariant(_ manual: ProjectWorkflow) {
        let aiAccept = decide(manual, .feature, .init(from: "implemented", to: "verified"), actor: agent,
                              attempt: .init(variant: "by-hand", evidence: LifecycleEvidence(acceptance: accepted)))
        check("an AI cannot accept under a variant that lets only a person accept", rejected(aiAccept)?.missing.contains(.humanAcceptance) == true)
        let humanAccept = decide(manual, .feature, .init(from: "implemented", to: "verified"), actor: person, attempt: .init(variant: "by-hand"))
        check("a person accepts under that variant", allowed(humanAccept) && basis(humanAccept) == .acceptance)
        let aiAcceptStandard = decide(manual, .feature, .init(from: "implemented", to: "verified"), actor: agent,
                                      attempt: .init(evidence: LifecycleEvidence(acceptance: accepted)))
        check("an AI still accepts with evidence under the standard variant", allowed(aiAcceptStandard))
        let aiAcceptNoEvidence = decide(manual, .feature, .init(from: "implemented", to: "verified"), actor: agent)
        check("an AI without evidence is refused under the standard variant", rejected(aiAcceptNoEvidence)?.missing.contains(.acceptanceEvidence) == true)
        let forcedByPerson = decide(manual, .feature, .init(from: "implemented", to: "draft"), actor: person,
                                    attempt: .init(variant: "by-hand", reason: "Back to the specification", force: true))
        if case .overridden = forcedByPerson { check("a person may still override with a reason", true) } else { check("a person may still override with a reason", false) }
    }

    // A workflow whose statuses are named differently and sit in a different order: the policy follows roles and rules, not names.
    func renamed(_ definition: IssueLifecycleDefinition, _ names: [String: String]) -> IssueLifecycleDefinition {
        IssueLifecycleDefinition(
            statuses: definition.statuses.map { WorkflowStatus(id: names[$0.id] ?? $0.id, role: $0.role) },
            rules: definition.rules.map { LifecycleRule(from: Set($0.from.map { names[$0] ?? $0 }), to: names[$0.to] ?? $0.to, kind: $0.kind, needs: $0.needs) })
    }

    private func renamedStatuses() {
        var custom = standard
        custom.bug = renamed(standard.bug, ["open": "todo", "fixing": "doing", "fixed": "done", "closed": "accepted"])
        renamedRoles(custom)
        renamedSteps(custom)
        renamedVocabulary(custom)
    }

    private func renamedRoles(_ custom: ProjectWorkflow) {
        check("a bug workflow with other status names is valid", custom.validate().isEmpty)
        check("roles carry over to the renamed statuses", custom.role(.bug, "doing") == .active && custom.role(.bug, "done") == .completed && custom.role(.bug, "open") == nil)
    }

    private func renamedSteps(_ custom: ProjectWorkflow) {
        check("the renamed start is allowed with evidence",
              allowed(decide(custom, .bug, .init(from: "todo", to: "doing"), actor: agent, attempt: .init(evidence: LifecycleEvidence(start: handedOff)))))
        check("the renamed start is refused without evidence", rejected(decide(custom, .bug, .init(from: "todo", to: "doing"), actor: agent))?.missing == [.startEvidence])
        check("the old status names are unknown to the policy of the renamed workflow",
              rejected(decide(custom, .bug, .init(from: "open", to: "fixing"), actor: agent, attempt: .init(evidence: LifecycleEvidence(start: handedOff)))) != nil)
        check("the renamed completion needs delivery evidence",
              rejected(decide(custom, .bug, .init(from: "doing", to: "done"), actor: app))?.missing == [.deliveryEvidence]
              && allowed(decide(custom, .bug, .init(from: "doing", to: "done"), actor: app, attempt: .init(evidence: LifecycleEvidence(delivery: delivered)))))
        check("accepting the renamed completion is an acceptance", basis(decide(custom, .bug, .init(from: "done", to: "accepted"), actor: person)) == .acceptance)
    }

    private func renamedVocabulary(_ custom: ProjectWorkflow) {
        check("the renamed vocabulary knows its statuses", LifecycleVocabulary.isKnown(.bug, "doing", in: custom) && !LifecycleVocabulary.isKnown(.bug, "fixing", in: custom))
        check("completed and active statuses come from roles",
              LifecycleVocabulary.isCompletedStatus(.bug, "done", in: custom) && LifecycleVocabulary.isActiveStatus(.bug, "doing", in: custom)
              && !LifecycleVocabulary.isCompletedStatus(.bug, "fixed", in: custom))

        // The next steps open to an actor are the rules of the workflow.
        let nextFromTodo = LifecyclePolicy.nextSteps(.init(kind: .bug, status: "todo", actor: .ai, evidence: .none, workflow: custom, variantID: nil)).map(\.to)
        check("the next steps from the first renamed status are read from the workflow", nextFromTodo.contains("doing") && !nextFromTodo.contains("fixing"))
    }
}
