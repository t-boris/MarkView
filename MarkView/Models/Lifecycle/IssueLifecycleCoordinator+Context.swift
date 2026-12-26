
/// What people and agents are shown about items.
extension IssueLifecycleCoordinator {
    // MARK: - Context for people and agents

    func discrepancies(_ kind: IssueKind, _ issue: String, reportPath: String? = nil, status: String, delivery: DeliveryVerdict?) -> [Discrepancy] {
        guard let history = history(kind, issue, reportPath: reportPath) else { return [] }
        return IssueReconciler.discrepancies(ReconcileInput(kind: kind, issue: issue, storedStatus: status, history: history, delivery: delivery,
                                                            regressionBug: regressionBug(kind, issue), workflow: workflow))
    }

    /// What the Lifecycle section of the window shows for one item (REQ-004). Reads the journal, so callers keep the result
    /// instead of asking on every redraw. `delivery` is the verdict of an explicit evidence check, when one was made.
    func display(_ kind: IssueKind, _ issue: String, reportPath: String? = nil, delivery: DeliveryVerdict? = nil) -> IssueLifecycleDisplay? {
        let path = resolvedReportPath(kind, issue, reportPath: reportPath)
        guard let parts, let status = parts.statuses.status(kind: kind, issue: issue, reportPath: path),
              let history = history(kind, issue, reportPath: path) else { return nil }
        let state = IssueCompletion.state(kind: kind, status: status, history: history, deliveryNow: delivery, workflow: workflow)
        var notes = discrepancies(kind, issue, reportPath: path, status: status, delivery: delivery).map(\.message)
        if let problem = workflowProblem { notes.append(problem) }
        return IssueLifecycleDisplay.make(IssueLifecycleDisplay.Input(kind: kind, issue: issue, status: status, history: history,
                                                                      completion: Self.label(state), discrepancies: notes,
                                                                      workflow: workflow, variantID: history.assignedVariant))
    }

    /// The person asked to check the delivery evidence of one item: git and GitHub are read now (GitHub only when the integration
    /// is on), a completed status that the evidence backs is confirmed (DEC-015), and the verdict is returned for the section.
    func checkEvidence(_ kind: IssueKind, _ issue: String, reportPath: String? = nil) async -> (verdict: DeliveryVerdict, confirmed: Bool) {
        let confirmed = await reconcileEvidence(only: [(kind, issue)], reportPath: reportPath).contains(issue)
        return (await deliveryVerdict(kind, issue, reportPath: reportPath), confirmed)
    }

    /// The text `markview_issue_context` returns for one item.
    func contextText(_ kind: IssueKind, _ issue: String, actor: LifecycleActorKind) async -> String? {
        guard let parts, let status = parts.statuses.status(kind: kind, issue: issue), let history = history(kind, issue) else { return nil }
        let delivery = await deliveryVerdict(kind, issue)
        let state = IssueCompletion.state(kind: kind, status: status, history: history, deliveryNow: delivery, workflow: workflow)
        let title: String
        var criteria: Bool?
        var links: [String] = []
        switch kind {
        case .feature:
            let feature = store.feature(issue)
            title = feature?.title ?? issue
            let all = (feature?.activeRequirements ?? []).flatMap(\.acceptanceCriteria)
            criteria = !all.isEmpty && all.allSatisfy(\.done)
            links = (feature?.issueNumbers ?? []).map { "#\($0)" }
        case .bug:
            let bug = store.bugs.first { $0.key.uppercased() == issue.uppercased() }
            title = bug?.title ?? issue
            links = (bug?.issueNumbers ?? []).map { "#\($0)" }
        }
        let notes = discrepancies(kind, issue, status: status, delivery: delivery).map(\.message)
        return IssueLifecycleContext.text(IssueContextInput(kind: kind, issue: issue, title: title, status: status, history: history, delivery: delivery,
                                                            completionLabel: Self.label(state), discrepancies: notes,
                                                            attached: parts.sessions.attachments(for: issue), actor: actor, criteriaTicked: criteria,
                                                            githubLinks: links, workflow: workflow, variantID: history.assignedVariant,
                                                            workflowProblem: workflowProblem,
                                                            preview: previewEvidence(kind, issue, status: status)))
    }

    /// Items under way or with an attached session, one line each (`markview_issue_context` without an issue).
    func listText() -> String {
        guard let parts else { return "This window has no project folder open." }
        // Both logs are read and grouped once: reading them again for every issue froze the app with a thousand features.
        let records = Dictionary(grouping: parts.service.records()) { $0.issue }
        let links = parts.sessions.attachmentsByIssue()
        var lines: [IssueSummaryLine] = []
        for item in items() {
            let attached = links[item.issue.lowercased()] ?? []
            guard LifecycleVocabulary.isActiveStatus(item.kind, item.status, in: workflow) || !attached.isEmpty else { continue }
            let state = IssueCompletion.state(kind: item.kind, status: item.status,
                                              history: parts.service.makeHistory(item.kind, item.issue, reportPath: item.reportPath, all: records[item.issue] ?? []),
                                              deliveryNow: nil, workflow: workflow)
            let title = item.kind == .feature ? (store.feature(item.issue)?.title ?? item.issue)
                                              : ((item.reportPath.flatMap { path in store.bugs.first { store.relativePath($0.url) == path } }
                                                  ?? store.bugs.first { $0.key == item.issue })?.title ?? item.issue)
            lines.append(IssueSummaryLine(kind: item.kind, issue: item.issue, title: title, status: item.status,
                                          completionLabel: Self.label(state), sessions: attached))
        }
        return IssueLifecycleContext.listText(lines)
    }
}
