/// Making one step of an item: as asked, on a rule event, or with the evidence the target status needs.
extension IssueLifecycleCoordinator {
    // MARK: - One transition, no evidence collection

    /// Applies one transition now. For the steps that need no delivery evidence (specification stages, start by hand-off,
    /// rollback, cancellation, acceptance with its evidence in `evidence`). `options.seen` is the status the caller saw; a different
    /// stored status makes the request stale instead of overwriting someone else's change.
    @discardableResult
    func transition(_ kind: IssueKind, _ issue: String, to status: String, actor: LifecycleActor,
                    with options: TransitionOptions = TransitionOptions()) -> ApplyResult {
        let reportPath = resolvedReportPath(kind, issue, reportPath: options.reportPath)
        guard let parts, let stored = parts.statuses.status(kind: kind, issue: issue, reportPath: reportPath) else {
            return finish(.failed("\(issue) was not found in this project."), surface: options.surface)
        }
        parts.service.recordBaseline(kind, issue, reportPath: reportPath, status: stored)
        // Every step of a feature is judged with its preview in view, so no path to Ready or to a start goes around the check.
        var evidence = options.evidence
        if evidence.preview == nil { evidence.preview = previewEvidence(kind, issue, status: stored) }
        let request = TransitionRequest(command: options.command, kind: kind, issue: issue, from: options.seen ?? stored, to: status, actor: actor,
                                        reason: options.reason, force: options.force, evidence: evidence, workflow: workflow,
                                        variantID: parts.service.history(kind, issue, reportPath: reportPath).assignedVariant,
                                        reportPath: reportPath)
        let result = parts.service.apply(request)
        if result.reachedStatus && options.reload { store.reloadSync(kind == .feature ? issue : nil) }
        // A start of any kind (a hand-off, an agent, a person) is the event work-started.
        if case .applied(let record) = result, record.transitionKind == .start {
            fire(.workStarted, kind, issue, reportPath: reportPath, cause: record.command, reload: options.reload)
        }
        return finish(result, surface: options.surface)
    }

    // MARK: - Events on rules

    /// An event happened to an item: MarkView makes the step of the first rule of the item's process that names the event, starts at
    /// the item's status and lets MarkView make it (feature assistants-confirm-delivery-with-evidence-and-propose-workflow, REQ-004,
    /// DEC-006). The step is made as MarkView under the rule's own conditions, once for the event and its cause; an event that no
    /// rule names, or that happens to an item in another status, changes nothing. Returns nil when no rule asks for a step.
    @discardableResult
    func fire(_ event: RuleEvent, _ kind: IssueKind, _ issue: String, reportPath: String? = nil, cause: String, reload: Bool = true) -> ApplyResult? {
        guard parts != nil, !makingEventStep, let stored = storedStatus(kind, issue, reportPath: reportPath),
              let rule = RuleEventPlanner.step(for: event, in: lifecycle(kind, of: issue, reportPath: reportPath), status: stored) else { return nil }
        makingEventStep = true
        defer { makingEventStep = false }
        return transition(kind, issue, to: rule.to, actor: .system("MarkView"), with: TransitionOptions(
            reason: RuleEventPlanner.reason(event, rule: rule, cause: cause), seen: stored,
            command: RuleEventPlanner.command(event, kind: kind, issue: issue, cause: cause), surface: false,
            reportPath: reportPath, reload: reload))
    }

    /// The pull requests of `units` that have been merged since the last look at the item raise pull-request-merged, one event each.
    func observeMergedPullRequests(_ kind: IssueKind, _ issue: String, reportPath: String? = nil, units: [WorkUnit]) {
        let merged = Set(units.compactMap { unit -> Int? in
            guard case .pullRequest(let number) = unit.ref, unit.mergedAt != nil, unit.pullRequestVerified != false else { return nil }
            return number
        })
        let itemKey = reportPath.map { "\(kind.rawValue):\($0)" } ?? "\(kind.rawValue):\(issue)"
        for number in mergedWatcher.newlyMerged(item: itemKey, merged: merged) {
            fire(.pullRequestMerged, kind, issue, reportPath: reportPath, cause: "PR #\(number)")
        }
    }

    func finish(_ result: ApplyResult, surface: Bool) -> ApplyResult {
        switch result {
        case .rejected, .stale, .failed, .unrecorded:
            if surface { store.lastError = result.explanation }
        default: break
        }
        return result
    }

    // MARK: - One transition with its evidence

    /// Applies a transition and gathers what the target status needs: the delivery evidence for `implemented` and `fixed`
    /// (git and GitHub are read off the main thread), acceptance and cancellation evidence from what the caller gives, the
    /// start evidence of attached sessions, and a regression report that names the issue.
    func request(_ kind: IssueKind, _ issue: String, to status: String, actor: LifecycleActor,
                 with options: TransitionRequestOptions = TransitionRequestOptions()) async -> ApplyResult {
        let reportPath = resolvedReportPath(kind, issue, reportPath: options.reportPath)
        guard let parts, let stored = parts.statuses.status(kind: kind, issue: issue, reportPath: reportPath) else {
            return finish(.failed("\(issue) was not found in this project."), surface: options.surface)
        }
        let seen = options.seen ?? stored
        let target = LifecycleVocabulary.normalize(status)
        var evidence = LifecycleEvidence(start: startEvidence(kind, issue, reportPath: reportPath, parts: parts),
                                         acceptance: acceptanceEvidence(kind, issue, text: options.acceptance),
                                         regression: regressionEvidence(kind, issue),
                                         cancellation: options.cancellation)
        let normalizedStored = LifecycleVocabulary.normalize(stored)
        let completes = lifecycle(kind, of: issue, reportPath: reportPath).rules.contains {
            $0.kind == .completion && $0.to == target && $0.from.contains(normalizedStored)
        }
        if completes, normalizedStored == LifecycleVocabulary.normalize(seen), normalizedStored != target {
            evidence.delivery = await deliveryVerdict(kind, issue, reportPath: reportPath)
        }
        return transition(kind, issue, to: status, actor: actor, with: TransitionOptions(
            reason: options.reason, force: options.force, evidence: evidence, seen: seen, command: options.command,
            surface: options.surface, reportPath: reportPath, reload: options.reload))
    }
}
