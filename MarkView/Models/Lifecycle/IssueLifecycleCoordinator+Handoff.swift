import Foundation
import MarkViewCore

/// Hand-offs to an agent, manual starts, delivery confirmations and the questions asked before work that cannot be undone.
extension IssueLifecycleCoordinator {
    /// The handoff to an agent (Implement with AI, Fix with AI): the session is recorded and is the start evidence. Call it
    /// only after the prompt went out; a handoff that failed leaves nothing marked (REQ-003).
    @discardableResult
    func startByHandoff(_ kind: IssueKind, _ issue: String, tool: String, actor: LifecycleActor, surface: Bool = true) -> ApplyResult {
        guard let parts else { return finish(.failed("This window has no project folder open."), surface: surface) }
        guard let stored = storedStatus(kind, issue), let target = startTarget(kind, from: stored, issue: issue) else {
            return finish(.failed("\(issue) cannot be started from its status in this project's workflow."), surface: surface)
        }
        let now = Date()
        let stamp = ISO8601DateFormatter().string(from: now)
        do {
            try parts.sessions.attach(issue: issue, kind: kind, session: "\(tool)@\(stamp)", tool: tool, via: .handoff)
        } catch {
            // The hand-off itself is the start evidence of this step; only the session link is missing from the issue's context.
            AppLog.store.error("The session link of a hand-off could not be written: error \((error as NSError).code)")
        }
        return transition(kind, issue, to: target, actor: actor,
                          with: TransitionOptions(evidence: LifecycleEvidence(start: .handoff(tool: tool, at: now)), surface: surface))
    }

    /// A person says that manual work on an item has started (REQ-004, DEC-018). The note is the start evidence only under a variant
    /// that accepts one; the start itself is then an ordinary transition decided by the policy.
    @discardableResult
    func startManually(_ kind: IssueKind, _ issue: String, reportPath: String? = nil, note: String,
                       by actor: LifecycleActor, surface: Bool = true) -> ApplyResult {
        let path = resolvedReportPath(kind, issue, reportPath: reportPath)
        guard let parts, let stored = parts.statuses.status(kind: kind, issue: issue, reportPath: path) else {
            return finish(.failed("\(issue) was not found in this project."), surface: surface)
        }
        guard variant(kind, issue, reportPath: path)?.start == .agentOrNote else {
            return finish(.failed("The rule variant of \(issue) starts only with an agent session. Choose another variant to start by a note."), surface: surface)
        }
        guard let target = startTarget(kind, from: stored, issue: issue, reportPath: path) else {
            return finish(.failed("\(issue) cannot be started from its status in this project's workflow."), surface: surface)
        }
        let startNote = EvidenceNote(kind: .start, text: note, variant: variant(kind, issue, reportPath: path)?.id, workflowRevision: workflow.revision)
        guard parts.service.recordHumanEvidence(kind, issue, reportPath: path, startNote, actor: actor) != nil else {
            return finish(.failed("Write what has been started: a note is the evidence."), surface: surface)
        }
        let evidence = LifecycleEvidence(start: startEvidence(kind, issue, reportPath: path, parts: parts))
        return transition(kind, issue, to: target, actor: actor,
                          with: TransitionOptions(evidence: evidence, seen: stored, surface: surface, reportPath: path))
    }

    /// What came of a confirmation of a delivery event.
    enum DeliveryConfirmationResult: Equatable {
        case confirmed(event: String)
        /// The reason, written for whoever asked.
        case refused(String)

        var isConfirmed: Bool { if case .confirmed = self { return true } else { return false } }
    }

    /// A person, or an AI where the process lets one, confirms the delivery event the variant names ("installed", "deployed to
    /// production"). It is evidence; the completion itself is still made by MarkView when the rest of the delivery is there
    /// (REQ-004, DEC-018; feature assistants-confirm-delivery-with-evidence-and-propose-workflow, REQ-001, DEC-004). An AI is refused
    /// when the process wants a person, and needs a text of what it verified.
    @discardableResult
    func confirmDelivery(_ kind: IssueKind, _ issue: String, reportPath: String? = nil, note: String,
                         by actor: LifecycleActor) -> DeliveryConfirmationResult {
        let path = resolvedReportPath(kind, issue, reportPath: reportPath)
        guard let parts, let stored = storedStatus(kind, issue, reportPath: path) else { return .refused("\(issue) was not found in this project.") }
        let process = variant(kind, issue, reportPath: path)
        let item = DeliveryConfirmationPolicy.Item(issue: issue, status: stored, role: workflow.lifecycle(kind).role(of: stored))
        if let reason = DeliveryConfirmationPolicy.refusal(item: item, actor: actor, process: process, note: note) {
            return .refused(reason)
        }
        // The policy has just found the process and its event; this only unwraps them.
        guard let process, let event = process.deliveryRules.confirmedEventName else { return .refused("Nothing to confirm for \(issue).") }
        let confirmation = EvidenceNote(kind: .delivery, text: note, event: event, variant: process.id, workflowRevision: workflow.revision)
        let wrote = actor.kind == .ai
            ? parts.service.recordAIDeliveryConfirmation(kind, issue, reportPath: path, confirmation, actor: actor)
            : parts.service.recordHumanEvidence(kind, issue, reportPath: path, confirmation, actor: actor)
        guard wrote != nil else { return .refused("The confirmation could not be written to the history of \(issue).") }
        store.objectWillChange.send()
        return .confirmed(event: event)
    }

    /// The start evidence of an item: the earliest attached session, else a person's note when the variant accepts one.
    func startEvidence(_ kind: IssueKind, _ issue: String, reportPath: String? = nil, parts: Parts) -> StartEvidence? {
        if let session = SessionAttachment.startEvidence(parts.sessions.attachments(for: issue)) { return session }
        guard variant(kind, issue, reportPath: reportPath)?.start == .agentOrNote,
              let note = parts.service.history(kind, issue, reportPath: reportPath).pendingStartNote else { return nil }
        return .note(text: note.reason ?? "", by: note.actor.name, at: note.at)
    }

    /// Whether the lifecycle lets a hand-off start the item now (asked before a prompt is sent, so the prompt names only items
    /// that can really be marked).
    func canStartByHandoff(_ kind: IssueKind, _ issue: String) -> Bool { handoffRefusal(kind, issue) == nil }

    /// Why a hand-off cannot start the item now, in the words of the policy; nil when it can. Asked before the prompt goes out:
    /// a feature whose required HTML preview is missing or broken is refused here and no agent gets the work.
    func handoffRefusal(_ kind: IssueKind, _ issue: String) -> String? {
        guard let stored = storedStatus(kind, issue), let target = startTarget(kind, from: stored, issue: issue) else {
            return "\(issue) cannot be started from its status in this project's workflow."
        }
        let evidence = LifecycleEvidence(start: .handoff(tool: "probe", at: Date()), preview: previewEvidence(kind, issue, status: stored))
        let probe = TransitionRequest(kind: kind, issue: issue, from: stored, to: target, actor: .human("person"), evidence: evidence,
                                      workflow: workflow, variantID: assignedVariantID(kind, issue))
        switch LifecyclePolicy.decide(probe) {
        case .allowed, .noChange, .overridden: return nil
        case .rejected(let rejection): return ([rejection.message] + rejection.hints).joined(separator: " ")
        }
    }

    /// Why a person's step of a feature to `status` would be refused for its HTML preview alone; nil when the preview does not
    /// stand in the way. For the paths that have work to do before the status is written (the hand-off revision, a generated
    /// feature), so that they stop first and name the problem.
    func previewRefusal(_ slug: String, to status: String) -> String? {
        guard let stored = storedStatus(.feature, slug) else { return nil }
        let probe = TransitionRequest(kind: .feature, issue: slug, from: stored, to: status, actor: .human("person"),
                                      evidence: LifecycleEvidence(start: .handoff(tool: "probe", at: Date()),
                                                                  preview: previewEvidence(.feature, slug, status: stored)),
                                      workflow: workflow, variantID: assignedVariantID(.feature, slug))
        guard case .rejected(let rejection) = LifecyclePolicy.decide(probe), rejection.missing.contains(.htmlPreview) else { return nil }
        return ([rejection.message] + rejection.hints).joined(separator: " ")
    }

    /// Why implementation of a feature cannot start for its HTML preview alone; nil when the preview does not stand in the way
    /// (also for a feature that is already being implemented). Every hand-off asks before a prompt or a plan goes out.
    func previewStartRefusal(_ slug: String) -> String? {
        guard let stored = storedStatus(.feature, slug), let target = startTarget(.feature, from: stored, issue: slug) else { return nil }
        return previewRefusal(slug, to: target)
    }

    /// What the HTML preview of a feature looks like now (`LifecycleCondition.htmlPreview`); nil for a bug or an unknown feature.
    /// `status` is the stored status: a feature in the Ready status or past it with no record of a UI change keeps the exemption
    /// of the features that were ready before the rule (DEC-003).
    func previewEvidence(_ kind: IssueKind, _ issue: String, status: String? = nil) -> PreviewEvidence? {
        guard kind == .feature, let feature = store.feature(issue), feature.isStructured else { return nil }
        let stored = LifecycleVocabulary.normalize(status ?? storedStatus(kind, issue) ?? feature.status)
        let definition = workflow.lifecycle(.feature)
        let atReadyOrLater = definition.role(of: stored) != .notStarted || stored == LifecyclePolicy.readyStatus(.feature, in: workflow)
        return FeaturePreview.evidence(front: feature.front, overview: feature.overviewBody, folder: feature.folder,
                                       atReadyOrLater: atReadyOrLater)
    }

    /// Whether the rules let `actor` move the item to `status` now with nothing but the request itself (no evidence, no reason):
    /// asked before work that cannot be undone (trashing files, sending a prompt) so it is not done for a move that will be refused.
    func canMove(_ kind: IssueKind, _ issue: String, to status: String, actor: LifecycleActor) -> Bool {
        guard let stored = storedStatus(kind, issue) else { return false }
        switch LifecyclePolicy.decide(TransitionRequest(kind: kind, issue: issue, from: stored, to: status, actor: actor,
                                                        workflow: workflow, variantID: assignedVariantID(kind, issue))) {
        case .allowed, .noChange: return true
        case .overridden, .rejected: return false
        }
    }

    /// The lifecycle paragraph appended to the prompt that hands an item (or, for a batch, several bugs) to an agent.
    func handoffBlock(_ kind: IssueKind, _ issues: [String]) -> String {
        guard let first = issues.first, let status = storedStatus(kind, first) else { return "" }
        let evidence = LifecycleEvidence(start: .handoff(tool: "handoff", at: Date()), preview: previewEvidence(kind, first, status: status))
        let steps = LifecyclePolicy.nextSteps(LifecyclePolicy.StepQuery(kind: kind, status: status, actor: .ai, evidence: evidence,
                                                                        workflow: workflow, variantID: assignedVariantID(kind, first)))
        return IssueLifecycleContext.handoffBlock(kind: kind, issue: issues.joined(separator: ", "), status: status, nextSteps: steps,
                                                  workflow: workflow)
    }
}
