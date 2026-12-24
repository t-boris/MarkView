import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// A workflow with a manual process, the items on it, and the change that removes what two of them use.
struct WorkflowImpactScenario {
    let manual: ProjectWorkflow
    let items: [WorkflowItem]
    let smaller: ProjectWorkflow
    let impact: WorkflowImpact
    /// The plan a save writes before the file changes (DEC-021): one entry per affected item, in the name of the person who chose it.
    let plan: PendingReplacements

    init() {
        var manual = ProjectWorkflow.standard
        manual.variants.append(VariantTemplate.manualWork.variant(kind: .feature, id: "by-hand"))
        let items = [
            WorkflowItem(kind: .feature, issue: "a", status: "implemented", variant: nil),
            WorkflowItem(kind: .feature, issue: "b", status: "draft", variant: "by-hand"),
            WorkflowItem(kind: .bug, issue: "BUG-001", status: "fixing", variant: nil),
            WorkflowItem(kind: .bug, issue: "BUG-002", status: "closed", variant: nil),
        ]
        var smaller = manual
        smaller.feature.statuses.removeAll { $0.id == "implemented" }
        smaller.feature.rules = smaller.feature.rules.compactMap { rule in
            guard rule.to != "implemented" else { return nil }
            var rule = rule; rule.from.remove("implemented"); return rule.from.isEmpty ? nil : rule
        }
        smaller.variants.removeAll { $0.id == "by-hand" }
        let impact = WorkflowChange.impact(from: manual, to: smaller, items: items)
        self.manual = manual
        self.items = items
        self.smaller = smaller
        self.impact = impact
        plan = WorkflowChange.plan(of: impact, old: manual, revision: 3, actor: "Boris",
                                   replacements: .init(statuses: [.feature: ["implemented": "implementing"]],
                                                       variants: ["by-hand": StandardWorkflow.featureVariantID]))
    }
}

/// What a change of the workflow does to work items.
struct WorkflowImpactChecks: ProjectWorkflowChecking {
    let scenario = WorkflowImpactScenario()

    func run() {
        impactOfRemovals()
        replacementProblems()
        replacementPlan()
    }

    private func impactOfRemovals() {
        let (manual, items, impact) = (scenario.manual, scenario.items, scenario.impact)
        check("a change that removes nothing used has no impact", WorkflowChange.impact(from: manual, to: manual, items: items).isEmpty)
        check("the removed status is listed with the items that have it", impact.statuses[.feature]?["implemented"] == ["a"])
        check("the removed variant is listed with the items that use it", impact.variants["by-hand"] == ["b"])
        check("an item on a default variant that still exists is not in the impact", impact.variants[StandardWorkflow.bugVariantID] == nil)
    }

    private func replacementProblems() {
        let (manual, smaller, impact) = (scenario.manual, scenario.smaller, scenario.impact)
        let unanswered = WorkflowChange.problems(of: impact, in: smaller, statusReplacements: [:], variantReplacements: [:], old: manual)
        check("an impact without replacements is a problem for each status and variant", unanswered.count == 2)
        let answered = WorkflowChange.problems(of: impact, in: smaller, statusReplacements: [.feature: ["implemented": "implementing"]],
                                               variantReplacements: ["by-hand": StandardWorkflow.featureVariantID], old: manual)
        check("replacements that exist in the new workflow answer the impact", answered.isEmpty)
        let wrongKind = WorkflowChange.problems(of: impact, in: smaller, statusReplacements: [.feature: ["implemented": "implementing"]],
                                                variantReplacements: ["by-hand": StandardWorkflow.bugVariantID], old: manual)
        check("a variant replacement of the other type is refused", wrongKind.count == 1)
        let unknownStatus = WorkflowChange.problems(of: impact, in: smaller, statusReplacements: [.feature: ["implemented": "shipped"]],
                                                    variantReplacements: ["by-hand": StandardWorkflow.featureVariantID], old: manual)
        check("a status replacement the new workflow lacks is refused", unknownStatus.count == 1)
    }

    private func replacementPlan() {
        let (manual, impact, plan) = (scenario.manual, scenario.impact, scenario.plan)
        check("the plan has one entry for each item that needs a replacement",
              plan.statuses == [PendingReplacements.Entry(kind: .feature, issue: "a", from: "implemented", to: "implementing")]
              && plan.variants == [PendingReplacements.Entry(kind: .feature, issue: "b", from: "by-hand", to: StandardWorkflow.featureVariantID)])
        check("the plan names the revision the save produces and the person", plan.revision == 3 && plan.actor == "Boris" && !plan.isEmpty)
        check("a replacement nobody chose gives no entry",
              WorkflowChange.plan(of: impact, old: manual, revision: 3, actor: "Boris", replacements: .init(statuses: [:], variants: [:])).isEmpty)
        check("the plan survives being written and read", (try? JSONDecoder().decode(PendingReplacements.self, from: JSONEncoder().encode(plan))) == plan)
    }
}
