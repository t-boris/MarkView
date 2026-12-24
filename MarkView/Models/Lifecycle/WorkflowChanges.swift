import Foundation

// Editing a workflow without stranding work items: removing statuses, and what a saved change owes the items (Q-009, DEC-021).

// MARK: - Editing

extension ProjectWorkflow {
    /// Removes a status of a type with the transitions that ended there or started only there, in the table of the type and in the
    /// own tables of its processes. Returns how many transitions went with it.
    @discardableResult
    mutating func removeStatus(_ id: String, kind: IssueKind) -> Int {
        func without(_ rules: [LifecycleRule]) -> [LifecycleRule] {
            rules.compactMap { rule in
                guard rule.to != id else { return nil }
                var rule = rule
                rule.from.remove(id)
                return rule.from.isEmpty ? nil : rule
            }
        }
        var current = lifecycle(kind)
        var dropped = current.rules.count
        current.statuses.removeAll { $0.id == id }
        current.rules = without(current.rules)
        dropped -= current.rules.count
        setLifecycle(kind, current)
        for index in variants.indices where variants[index].kind == kind {
            guard let own = variants[index].rules else { continue }
            let kept = without(own)
            dropped += own.count - kept.count
            variants[index].rules = kept
        }
        return dropped
    }

    /// `base`, or `base-2`, `base-3`… when a process already has that id.
    func freshVariantID(_ base: String) -> String {
        var id = base
        var suffix = 2
        while variant(id) != nil { id = base + "-\(suffix)"; suffix += 1 }
        return id
    }
}

// MARK: - Changes and their impact

/// An item the editor and the store ask about: where it stands in the workflow.
struct WorkflowItem: Equatable, Sendable {
    var kind: IssueKind
    var issue: String
    var status: String
    var variant: String?
}

/// What saving a changed workflow would remove from under work items (Q-009, DEC-021).
struct WorkflowImpact: Equatable, Sendable {
    /// Statuses that the old workflow had, the new one lacks and some item has, with the items.
    var statuses: [IssueKind: [String: [String]]] = [:]
    /// Variants that the old workflow had, the new one lacks and some item uses, with the items.
    var variants: [String: [String]] = [:]

    var isEmpty: Bool { statuses.values.allSatisfy(\.isEmpty) && variants.isEmpty }
}

/// What a save of the workflow still owes the work items it takes a status or a variant away from (DEC-021). It is written before the
/// workflow file and removed when every item is moved, so a save that was interrupted, or an item that could not be moved, is
/// finished at the next start. `revision` is the workflow revision the save produces: a plan whose revision the file never reached
/// belongs to a save that did not happen and is dropped.
struct PendingReplacements: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        var kind: IssueKind
        var issue: String
        var from: String
        var to: String
    }

    var revision: Int
    /// The person who chose the replacements; the moves are made in their name.
    var actor: String
    var statuses: [Entry] = []
    var variants: [Entry] = []

    var isEmpty: Bool { statuses.isEmpty && variants.isEmpty }
}

/// What a person chose to put in place of the statuses and variants a change removes.
struct WorkflowReplacements: Equatable, Sendable {
    var statuses: [IssueKind: [String: String]]
    var variants: [String: String]
}

enum WorkflowChange {
    /// The moves a person's replacements ask for: one entry per affected item.
    static func plan(of impact: WorkflowImpact, old: ProjectWorkflow, revision: Int, actor: String,
                     replacements: WorkflowReplacements) -> PendingReplacements {
        var plan = PendingReplacements(revision: revision, actor: actor)
        for (kind, removed) in impact.statuses.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            for (status, issues) in removed.sorted(by: { $0.key < $1.key }) {
                guard let replacement = replacements.statuses[kind]?[status] else { continue }
                plan.statuses += issues.map { PendingReplacements.Entry(kind: kind, issue: $0, from: status, to: replacement) }
            }
        }
        for (variant, issues) in impact.variants.sorted(by: { $0.key < $1.key }) {
            guard let kind = old.variant(variant)?.kind, let replacement = replacements.variants[variant] else { continue }
            plan.variants += issues.map { PendingReplacements.Entry(kind: kind, issue: $0, from: variant, to: replacement) }
        }
        return plan
    }

    /// The statuses and variants a change removes that work items still use. `assignments` maps an item (`kind:issue`) to the id of
    /// its assigned variant, when it has one.
    static func impact(from old: ProjectWorkflow, to new: ProjectWorkflow, items: [WorkflowItem]) -> WorkflowImpact {
        var impact = WorkflowImpact()
        for item in items {
            let status = IssueStatus.normalize(item.status)
            if old.lifecycle(item.kind).isKnown(status), !new.lifecycle(item.kind).isKnown(status) {
                impact.statuses[item.kind, default: [:]][status, default: []].append(item.issue)
            }
            let assigned = old.resolvedVariant(item.kind, assigned: item.variant)?.id
            if let assigned, new.variant(assigned) == nil {
                impact.variants[assigned, default: []].append(item.issue)
            }
        }
        return impact
    }

    /// Why a set of replacements does not cover an impact; empty when it does. A replacement for a status must be a status of the new
    /// workflow, for a variant a variant of the same type.
    static func problems(of impact: WorkflowImpact, in new: ProjectWorkflow, statusReplacements: [IssueKind: [String: String]],
                         variantReplacements: [String: String], old: ProjectWorkflow) -> [WorkflowProblem] {
        var out: [WorkflowProblem] = []
        for (kind, removed) in impact.statuses {
            for (status, issues) in removed {
                guard let replacement = statusReplacements[kind]?[status], new.lifecycle(kind).isKnown(replacement) else {
                    out.append(WorkflowProblem(message: "Choose a \(kind.rawValue) status to replace \"\(status)\", used by \(issues.count) item\(issues.count == 1 ? "" : "s")."))
                    continue
                }
            }
        }
        for (variant, issues) in impact.variants {
            let kind = old.variant(variant)?.kind
            guard let replacement = variantReplacements[variant], let found = new.variant(replacement), found.kind == kind else {
                out.append(WorkflowProblem(message: "Choose a rule variant to replace \"\(variant)\", used by \(issues.count) item\(issues.count == 1 ? "" : "s")."))
                continue
            }
        }
        return out
    }
}
