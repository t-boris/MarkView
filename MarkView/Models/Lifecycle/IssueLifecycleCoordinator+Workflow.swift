import Foundation
import MarkViewCore

/// Changing the project workflow: what a change takes away, saving it, proposals and the items a save owes a replacement.
extension IssueLifecycleCoordinator {
    private func workflowItems() -> [WorkflowItem] {
        guard let service = parts?.service else { return [] }
        let all = service.records()
        return items().map {
            WorkflowItem(kind: $0.kind, issue: $0.issue, status: $0.status,
                         variant: service.makeHistory($0.kind, $0.issue, reportPath: $0.reportPath, all: all).assignedVariant)
        }
    }

    /// Gives sync items the role their status has in the project's workflow, so that "done" follows roles (REQ-006).
    func withRoles(_ items: [IssueSyncItem]) -> [IssueSyncItem] {
        let workflow = workflow
        return items.map { item in
            var copy = item
            copy.role = workflow.role(item.kind == .feature ? .feature : .bug, IssueStatus.normalize(item.status))
            return copy
        }
    }

    /// What saving `changed` would take away from items that use it: the statuses and variants they have that `changed` lacks.
    func workflowImpact(of changed: ProjectWorkflow) -> WorkflowImpact {
        WorkflowChange.impact(from: workflow, to: changed, items: workflowItems())
    }

    struct WorkflowSaveReport: Equatable {
        var workflow: ProjectWorkflow
        var statusesReplaced = 0
        var variantsReplaced = 0
        /// Items that could not be moved; each line says which and why. The workflow itself is saved.
        var failures: [String] = []
    }

    /// Saves a changed workflow (REQ-001, DEC-021, DEC-029). A person must have chosen a replacement for every in-use status and
    /// variant the change removes. The file is saved first; then the items are re-assigned and moved, each by a record of its own
    /// kind that keeps the earlier history. Only a person changes the workflow.
    func saveWorkflow(_ changed: ProjectWorkflow, statusReplacements: [IssueKind: [String: String]] = [:],
                      variantReplacements: [String: String] = [:], by actor: LifecycleActor) -> Result<WorkflowSaveReport, WorkflowStoreError> {
        guard let parts, store.recordsLifecycle else { return .failure(.notEditable("This window has no project folder open.")) }
        if let refusal = saveRefusal(of: changed, by: actor, parts: parts) { return .failure(refusal) }
        let current = workflow
        let impact = WorkflowChange.impact(from: current, to: changed, items: workflowItems())
        let missing = WorkflowChange.problems(of: impact, in: changed, statusReplacements: statusReplacements,
                                              variantReplacements: variantReplacements, old: current)
        guard missing.isEmpty else { return .failure(.invalid(missing.map(\.message))) }

        // What the save owes the items is written before the file changes, so a save that is interrupted, or an item that cannot be
        // moved now, is finished at the next start instead of leaving the item on a status the workflow no longer has.
        let plan = WorkflowChange.plan(of: impact, old: current, revision: changed.revision + 1, actor: actor.name,
                                       replacements: WorkflowReplacements(statuses: statusReplacements, variants: variantReplacements))
        let saved: ProjectWorkflow
        switch write(changed, owing: plan, parts: parts) {
        case .success(let written): saved = written
        case .failure(let error): return .failure(error)
        }
        cached?.workflow = .loaded(saved)
        // Any save moves the revision on, so a proposal made on the earlier one is outdated.
        workflowProposal = nil

        var report = WorkflowSaveReport(workflow: saved)
        let outcome = Self.carryOut(plan, workflow: saved, parts: parts)
        if outcome.statusesReplaced > 0 { store.reloadSync() } else { store.reconcileArchivedIssues() }
        report.statusesReplaced = outcome.statusesReplaced
        report.variantsReplaced = outcome.variantsReplaced
        report.failures = outcome.failures
        store.objectWillChange.send()
        return .success(report)
    }

    /// Why this save cannot be made at all, whatever it would change; nil when it can.
    private func saveRefusal(of changed: ProjectWorkflow, by actor: LifecycleActor, parts: Parts) -> WorkflowStoreError? {
        if Self.recoveringProjects.contains(parts.root) { return .notEditable("The workflow is finishing a previous change. Try saving again shortly.") }
        if actor.kind != .human { return .notEditable("Only a person changes the workflow.") }
        if !parts.workflow.isEditable { return .notEditable(parts.workflow.problem ?? "The workflow file cannot be edited.") }
        let invalid = changed.validate()
        return invalid.isEmpty ? nil : .invalid(invalid.map(\.message))
    }

    /// Writes what the items are owed and then the workflow file.
    private func write(_ changed: ProjectWorkflow, owing plan: PendingReplacements, parts: Parts) -> Result<ProjectWorkflow, WorkflowStoreError> {
        if !plan.isEmpty {
            do { try parts.workflowStore.savePending(plan) } catch { return .failure(.writeFailed(error.localizedDescription)) }
        }
        // The change is made on top of the revision the person edited: if the file moved on meanwhile (another window, an edit by hand),
        // the save is refused instead of overwriting that change.
        do {
            return .success(try parts.workflowStore.save(changed, expectedRevision: changed.revision))
        } catch let error as WorkflowStoreError {
            parts.workflowStore.clearPending()
            return .failure(error)
        } catch {
            parts.workflowStore.clearPending()
            return .failure(.writeFailed(error.localizedDescription))
        }
    }

    // MARK: - Workflow proposals

    /// An assistant proposes a changed workflow. It is checked like a save, and kept for the person when it is sound and changes
    /// something; the file and every work item stay as they are. A newer proposal replaces the one before it.
    func proposeWorkflow(_ value: Any?, summary: String, by name: String) -> Result<WorkflowProposal, WorkflowProposalChecker.Refusal> {
        guard store.root != nil else { return .failure(.init(problems: ["This window has no project folder open."])) }
        let load = workflowLoad
        guard load.isEditable else {
            return .failure(.init(problems: [load.problem ?? "The workflow file of this project cannot be used, so it cannot be changed."]))
        }
        let result = WorkflowProposalChecker.evaluate(workflow: value, summary: summary, current: workflow, by: name)
        if case .success(let proposal) = result {
            workflowProposal = proposal
            store.objectWillChange.send()
        }
        return result
    }

    /// The person does not want the proposal.
    func dismissWorkflowProposal() {
        guard workflowProposal != nil else { return }
        workflowProposal = nil
        store.objectWillChange.send()
    }

    struct ReplacementOutcome: Equatable {
        var statusesReplaced = 0
        var variantsReplaced = 0
        var failures: [String] = []
    }

    /// Moves the items a save owes a replacement, in the name of the person who chose it (DEC-021). It can be repeated: an item that
    /// already left the removed status or variant is skipped. What could not be done stays in the pending file for the next start.
    private nonisolated static func carryOut(_ plan: PendingReplacements, workflow saved: ProjectWorkflow, parts: Parts) -> ReplacementOutcome {
        var outcome = ReplacementOutcome()
        guard !plan.isEmpty else { return outcome }
        let actor = LifecycleActor.human(plan.actor)
        var remaining = PendingReplacements(revision: plan.revision, actor: plan.actor)
        for entry in plan.variants {
            let assigned = parts.service.history(entry.kind, entry.issue).assignedVariant
            if let assigned, assigned != entry.from { continue }
            let assignment = VariantAssignment(variant: entry.to, previous: entry.from,
                                               reason: "The variant \"\(entry.from)\" was removed from the workflow.",
                                               workflowRevision: saved.revision)
            let wrote = parts.service.recordAssignment(entry.kind, entry.issue, assignment, actor: actor)
            if wrote != nil {
                outcome.variantsReplaced += 1
            } else {
                outcome.failures.append("\(entry.issue): the new variant could not be recorded.")
                remaining.variants.append(entry)
            }
        }
        for entry in plan.statuses {
            // An item that is gone, or already left the removed status, needs nothing.
            guard let stored = parts.statuses.status(kind: entry.kind, issue: entry.issue),
                  LifecycleVocabulary.normalize(stored) == LifecycleVocabulary.normalize(entry.from) else { continue }
            let variant = saved.resolvedVariant(entry.kind, assigned: parts.service.history(entry.kind, entry.issue).assignedVariant)?.id
            let replacement = StatusReplacement(from: entry.from, to: entry.to,
                                                reason: "The status \"\(entry.from)\" was removed from the workflow.",
                                                workflowRevision: saved.revision, variant: variant)
            let result = parts.service.applyReplacement(entry.kind, entry.issue, replacement, actor: actor)
            if result.reachedStatus {
                outcome.statusesReplaced += 1
            } else {
                outcome.failures.append("\(entry.issue): \(result.explanation)")
                remaining.statuses.append(entry)
            }
        }
        if remaining.isEmpty { parts.workflowStore.clearPending() } else { keepPending(remaining, parts: parts) }
        return outcome
    }

    /// Keeps what is still owed for the next start. When it cannot be written the earlier, complete plan stays in place; it can be
    /// carried out again, because items already moved are skipped.
    private nonisolated static func keepPending(_ remaining: PendingReplacements, parts: Parts) {
        do {
            try parts.workflowStore.savePending(remaining)
        } catch {
            AppLog.store.error("The workflow replacements still owed could not be saved: error \((error as NSError).code)")
        }
    }

    /// Finishes a save that was interrupted, or whose items could not all be moved (DEC-021). A plan whose revision the workflow file
    /// never reached belongs to a save that did not happen and is dropped.
    nonisolated static func resumePendingReplacements(parts: Parts) -> ReplacementOutcome? {
        guard let plan = parts.workflowStore.pending() else { return nil }
        guard case .loaded(let saved) = parts.workflowStore.load() else { return nil }
        guard saved.revision >= plan.revision else { parts.workflowStore.clearPending(); return nil }
        return carryOut(plan, workflow: saved, parts: parts)
    }
}
