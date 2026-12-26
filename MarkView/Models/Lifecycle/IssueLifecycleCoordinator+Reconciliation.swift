import Foundation

/// Reconciling what the files say with what the history says, and completing work the delivery evidence backs.
extension IssueLifecycleCoordinator {
    // MARK: - Reconciling what the files say with what the history says

    struct ItemSnapshot: Sendable {
        var kind: IssueKind
        var issue: String
        var status: String
        var reportPath: String? = nil
    }

    func items() -> [ItemSnapshot] {
        store.features.map { ItemSnapshot(kind: .feature, issue: $0.slug, status: $0.status) }
            + store.bugs.map { ItemSnapshot(kind: .bug, issue: $0.key, status: $0.status, reportPath: store.relativePath($0.url)) }
    }

    /// What a background pass over the journal needs, copied on the main actor.
    private struct ReconcilePass: Sendable {
        var parts: Parts
        var root: URL
        var items: [(kind: IssueKind, issue: String, reportPath: String?)]
        var revision: Int
        var loaded: Bool
    }

    /// Prime the journal away from the UI before reconciling. Repeated refreshes coalesce and
    /// the current project and current item snapshot are rechecked after the background read.
    func requestReconciliation() {
        reconcileRequested = true
        guard !preloading, store.recordsLifecycle, let parts, let root = store.root else { return }
        guard !Self.recoveringProjects.contains(parts.root) else {
            retryReconciliationLater()
            return
        }
        Self.recoveringProjects.insert(parts.root)
        // Later requests set this again while the background pass is in progress.
        reconcileRequested = false
        let pass = ReconcilePass(parts: parts, root: root, items: items().map { (kind: $0.kind, issue: $0.issue, reportPath: $0.reportPath) },
                                 revision: workflow.revision, loaded: store.hasLoaded)
        preloading = true
        // The pass over the journal ends by itself and must reach `preloading = false` and the end of `recoveringProjects`; cancelling it
        // would not stop the background read, and it holds the coordinator weakly.
        // task: ends by itself, clears `preloading` and the recovering mark of the project; holds the coordinator weakly
        Task { [weak self] in
            let (outcome, records) = await Task.detached(priority: .utility) { Self.readJournal(pass) }.value
            Self.recoveringProjects.remove(pass.parts.root)
            self?.finishReconciliation(pass, outcome: outcome, records: records)
        }
    }

    /// Another window is finishing the recovery of this project: ask again shortly.
    private func retryReconciliationLater() {
        guard retryTask == nil else { return }
        retryTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 500_000_000) } catch { return } // cancelled: no retry
            guard let self, !Task.isCancelled else { return }
            self.retryTask = nil
            self.requestReconciliation()
        }
    }

    private nonisolated static func readJournal(_ pass: ReconcilePass) -> (ReplacementOutcome?, [String: [TransitionRecord]]) {
        let parts = pass.parts
        _ = parts.service.records()
        if pass.loaded { assignExistingItems(parts: parts, items: pass.items, revision: pass.revision) }
        let resumed = resumePendingReplacements(parts: parts)
        parts.service.recoverPending()
        let grouped = Dictionary(grouping: parts.service.records()) { historyKey($0.kind, $0.issue) }
        return (resumed, grouped)
    }

    private func finishReconciliation(_ pass: ReconcilePass, outcome: ReplacementOutcome?, records: [String: [TransitionRecord]]) {
        preloading = false
        guard store.root == pass.root else {
            reconcileRequested = false
            requestReconciliation()
            return
        }
        if let outcome, readsStatusesAgain(after: outcome) { return }
        let needsAnotherPass = reconcileRequested
        reconcileRequested = false
        reconcileLocal(records: records)
        if needsAnotherPass || reconcileRequested { requestReconciliation() }
    }

    /// Reports what a resumed save could not move; true when it moved items, so the statuses are read again first.
    private func readsStatusesAgain(after outcome: ReplacementOutcome) -> Bool {
        if !outcome.failures.isEmpty {
            store.lastError = "Some work items could not be moved to the replacement chosen when the workflow was saved: " + outcome.failures.prefix(3).joined(separator: " ")
        }
        guard outcome.statusesReplaced > 0 else { return false }
        reconcileRequested = false
        // Read the changed statuses off the main thread before using the snapshot again.
        store.reload()
        return true
    }

    /// Cheap, no network: closes interrupted operations, records first looks (baseline) and edits made outside MarkView, and
    /// reopens a completed item when a bug report names it as a regression (DEC-009, DEC-015). Runs after every load.
    private nonisolated static func historyKey(_ kind: IssueKind, _ issue: String) -> String {
        kind.rawValue + "\u{0}" + issue
    }

    private func reconcileLocal(records all: [String: [TransitionRecord]]) {
        guard !reconciling, store.recordsLifecycle, parts != nil else { return }
        reconciling = true
        defer { reconciling = false }
        reloadWorkflow()
        guard let parts = self.parts else { return }
        for item in items() {
            let bucket = all[Self.historyKey(item.kind, item.issue)] ?? []
            let history = parts.service.makeHistory(item.kind, item.issue, reportPath: item.reportPath, all: bucket)
            let input = ReconcileInput(kind: item.kind, issue: item.issue, storedStatus: item.status, history: history, delivery: nil,
                                       regressionBug: regressionBug(item.kind, item.issue), workflow: workflow)
            for action in IssueReconciler.actions(input) { perform(action, for: item, parts: parts) }
        }
        scheduleProgressCheck(records: all)
    }

    private func perform(_ action: ReconcileAction, for item: ItemSnapshot, parts: Parts) {
        switch action {
        case .recoverPending:
            parts.service.recoverPending()
        case .baseline(let status):
            parts.service.recordBaseline(item.kind, item.issue, reportPath: item.reportPath, status: status)
        case .externalEdit(let from, let to):
            parts.service.recordExternalEdit(item.kind, item.issue, reportPath: item.reportPath, from: from, to: to)
        case .confirm(let status, let evidence):
            parts.service.recordConfirmation(item.kind, item.issue, reportPath: item.reportPath, status: status, evidence: evidence)
        case .reopen(let bug, _):
            guard let destination = regressionTarget(item.kind, item.issue, reportPath: item.reportPath, from: item.status) else { return }
            let scope = item.reportPath ?? item.issue
            transition(item.kind, item.issue, to: destination, actor: .system("regression report \(bug)"), with: TransitionOptions(
                reason: "Regression reported in \(bug).", evidence: LifecycleEvidence(regression: .bug(id: bug)),
                command: "regression:\(scope):\(bug)", surface: false, reportPath: item.reportPath))
        }
    }

    /// Completes the work that the delivery evidence backs: a feature being implemented or a bug being fixed whose associated work is
    /// merged, whose required checks passed and whose required release exists (REQ-002 criterion 2, DEC-007). The system actor
    /// asks, and the same rules as for anyone decide. It reads git and GitHub, so it runs for the items a person or the GitHub
    /// sync asks about (`only`), and for the whole project at most once per `minimumInterval` per item after a load. Evidence that
    /// is incomplete or unreadable changes and records nothing. Returns the items that were completed.
    @discardableResult
    func completeFinishedWork(only targets: [(kind: IssueKind, issue: String)]? = nil, minimumInterval: TimeInterval = 0) async -> [String] {
        guard let parts, store.recordsLifecycle else { return [] }
        let snapshot = items()
        let candidates: [(kind: IssueKind, issue: String, reportPath: String?, status: String?)]
        if let targets {
            candidates = targets.map { target in
                let matched = snapshot.first { $0.kind == target.kind && $0.issue == target.issue }
                return (target.kind, target.issue, matched?.reportPath, matched?.status)
            }
        } else {
            candidates = snapshot.map { ($0.kind, $0.issue, $0.reportPath, $0.status) }
        }
        var completed: [String] = []
        for target in candidates {
            // The loaded snapshot is enough to select candidates; re-read the chosen item below
            // before changing it. This avoids enumerating and opening every bug on the UI thread.
            guard let status = target.status ?? (targets == nil ? nil : storedStatus(target.kind, target.issue, reportPath: target.reportPath)),
                  let destination = IssueReconciler.completionTarget(kind: target.kind, status: status, workflow: workflow,
                                                                     variantID: assignedVariantID(target.kind, target.issue, reportPath: target.reportPath)) else { continue }
            let key = "\(target.kind.rawValue):\(target.reportPath ?? target.issue)"
            if let last = lastProgressCheck[key], Date().timeIntervalSince(last) < minimumInterval { continue }
            lastProgressCheck[key] = Date()
            let observed = await deliveryObservation(target.kind, target.issue, reportPath: target.reportPath)
            let delivery = observed.verdict
            // A pull request merged since the last look is an event, whether or not the rest of the delivery is there yet.
            observeMergedPullRequests(target.kind, target.issue, reportPath: target.reportPath, units: observed.work)
            guard delivery.isComplete else { continue }
            // The file may have changed while git and GitHub were read (or an event moved the item).
            guard let now = storedStatus(target.kind, target.issue, reportPath: target.reportPath),
                  LifecycleVocabulary.normalize(now) == LifecycleVocabulary.normalize(status) else { continue }
            let step = parts.service.history(target.kind, target.issue, reportPath: target.reportPath).changes.count
            let result = transition(target.kind, target.issue, to: destination, actor: .system("MarkView"), with: TransitionOptions(
                evidence: LifecycleEvidence(delivery: delivery), seen: status, command: "complete:\(key):\(step)", surface: false,
                reportPath: target.reportPath))
            if result.isApplied { completed.append(target.issue) }
        }
        return completed
    }

    /// After a load: looks at the work that is under way, at most every few minutes per item, and only with the GitHub
    /// integration on (without it no check can be read, so nothing could complete).
    private func scheduleProgressCheck(records: [String: [TransitionRecord]]) {
        guard progressTask == nil, GitHubSettings.enabled, let parts,
              items().contains(where: { item in
                  let bucket = records[Self.historyKey(item.kind, item.issue)] ?? []
                  let history = parts.service.makeHistory(item.kind, item.issue, reportPath: item.reportPath, all: bucket)
                  return IssueReconciler.completionTarget(kind: item.kind, status: item.status, workflow: workflow,
                                                         variantID: history.assignedVariant) != nil
              }) else { return }
        progressTask = Task { [weak self] in
            guard let self else { return }
            await self.completeFinishedWork(minimumInterval: Self.progressInterval)
            self.progressTask = nil
        }
    }

    /// Checks completed items whose completion is not verified (a first look at an already completed status, an override, an edit
    /// outside MarkView) against the delivery evidence, and records a confirmation when it backs them (DEC-015). Reads git and
    /// GitHub, so it runs for the items a person or the GitHub sync asks about (`only`), never for the whole project at once.
    /// Returns the items that were confirmed.
    @discardableResult
    func reconcileEvidence(only targets: [(kind: IssueKind, issue: String)], reportPath: String? = nil) async -> [String] {
        guard let parts, store.recordsLifecycle else { return [] }
        var confirmed: [String] = []
        for target in targets {
            let path = targets.count == 1 ? resolvedReportPath(target.kind, target.issue, reportPath: reportPath) : resolvedReportPath(target.kind, target.issue)
            guard let status = storedStatus(target.kind, target.issue, reportPath: path),
                  LifecycleVocabulary.isCompletedStatus(target.kind, status, in: workflow) else { continue }
            let before = parts.service.history(target.kind, target.issue, reportPath: path)
            switch IssueCompletion.state(kind: target.kind, status: status, history: before, deliveryNow: nil, workflow: workflow) {
            case .overridden, .unverifiedEdit: break
            default: continue
            }
            let delivery = await deliveryVerdict(target.kind, target.issue, reportPath: path)
            // The file may have changed while git and GitHub were read.
            guard let now = storedStatus(target.kind, target.issue, reportPath: path),
                  LifecycleVocabulary.normalize(now) == LifecycleVocabulary.normalize(status) else { continue }
            let input = ReconcileInput(kind: target.kind, issue: target.issue, storedStatus: status,
                                       history: parts.service.history(target.kind, target.issue, reportPath: path),
                                       delivery: delivery, regressionBug: nil, workflow: workflow)
            let item = ItemSnapshot(kind: target.kind, issue: target.issue, status: status, reportPath: path)
            for action in IssueReconciler.actions(input) {
                perform(action, for: item, parts: parts)
                if case .confirm = action { confirmed.append(target.issue) }
            }
        }
        return confirmed
    }
}
