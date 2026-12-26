
/// The evidence MarkView gathers itself: acceptance, regression reports, linked GitHub numbers and delivery.
extension IssueLifecycleCoordinator {
    // MARK: - Evidence

    func acceptanceEvidence(_ kind: IssueKind, _ issue: String, text: String?) -> AcceptanceEvidence? {
        let trimmed = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard kind == .feature else { return AcceptanceEvidence(text: trimmed, criteriaAllTicked: true) }
        let criteria = (store.feature(issue)?.activeRequirements ?? []).flatMap(\.acceptanceCriteria)
        return AcceptanceEvidence(text: trimmed, criteriaAllTicked: !criteria.isEmpty && criteria.allSatisfy(\.done))
    }

    /// A bug report with `regression_of` naming the issue that is still open (not a duplicate, not closed): DEC-009.
    func regressionBug(_ kind: IssueKind, _ issue: String) -> String? {
        let wanted = issue.uppercased()
        return store.bugs.first { bug in
            bug.regressionOf.uppercased() == wanted && bug.duplicateOf.isEmpty && bug.key.uppercased() != wanted
                && [.notStarted, .active].contains(workflow.role(.bug, IssueStatus.normalize(bug.status)))
        }?.key
    }

    func regressionEvidence(_ kind: IssueKind, _ issue: String) -> RegressionEvidence? {
        regressionBug(kind, issue).map { RegressionEvidence.bug(id: $0) }
    }

    /// The GitHub issue numbers an item links, and the numbers some other item also links.
    private func numbers(_ kind: IssueKind, _ issue: String, reportPath: String? = nil) -> (own: Set<Int>, others: Set<Int>) {
        var own = Set<Int>(), others = Set<Int>()
        for feature in store.features {
            if kind == .feature && feature.slug == issue { own.formUnion(feature.issueNumbers) } else { others.formUnion(feature.issueNumbers) }
        }
        for bug in store.bugs {
            let isSelf = kind == .bug && (reportPath != nil ? store.relativePath(bug.url) == reportPath : bug.key.uppercased() == issue.uppercased())
            if isSelf { own.formUnion(bug.issueNumbers) } else { others.formUnion(bug.issueNumbers) }
        }
        return (own, others)
    }

    /// The delivery conditions of an item's process (DEC-027): its assigned variant, else the type's default, else the standard one.
    func deliveryRules(_ kind: IssueKind, _ issue: String, reportPath: String? = nil) -> DeliveryRules {
        deliveryRules(kind, assigned: history(kind, issue, reportPath: reportPath)?.assignedVariant)
    }

    private func deliveryRules(_ kind: IssueKind, assigned: String?) -> DeliveryRules {
        (workflow.resolvedVariant(kind, assigned: assigned) ?? workflow.resolvedVariant(kind, assigned: nil))?.deliveryRules
            ?? ProjectWorkflow.standardVariant(kind).deliveryRules
    }

    /// Delivery evidence of an item now (DEC-007, DEC-012). Runs git and gh off the main thread.
    func deliveryVerdict(_ kind: IssueKind, _ issue: String, reportPath: String? = nil) async -> DeliveryVerdict {
        await deliveryObservation(kind, issue, reportPath: reportPath).verdict
    }

    /// The evidence and the work units it was judged on.
    func deliveryObservation(_ kind: IssueKind, _ issue: String, reportPath: String? = nil) async -> (verdict: DeliveryVerdict, work: [WorkUnit]) {
        guard let root = store.root, let history = history(kind, issue, reportPath: reportPath) else { return (.notCollected, []) }
        let linked = numbers(kind, issue, reportPath: reportPath)
        let since = history.deliveryRoundStart
        let rules = deliveryRules(kind, assigned: history.assignedVariant)
        let confirmation = rules.confirmedEventName.flatMap { history.deliveryConfirmation(event: $0, confirmer: rules.confirmedBy)?.reason }
        let subject = IssueEvidenceCollector.Subject(kind: kind, issue: issue, exclusiveNumbers: linked.own.subtracting(linked.others),
                                                     sharedNumbers: linked.own.intersection(linked.others), since: since,
                                                     rules: rules, eventConfirmation: confirmation)
        return await IssueEvidenceCollector.collectObserving(subject, root: root, githubEnabled: GitHubSettings.enabled)
    }
}
