import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Loading a change and keeping what it shows up to date.
extension ChangeReviewStore {
    // MARK: - Loading a change

    /// Show which files a change touches (no AI).
    func showPR(_ sourceId: String, root: URL, db: SemanticDatabase? = nil) {
        // The wishes of the caller belong to this request: taken now, so that a failed or replaced load cannot leave
        // them behind for the next, unrelated one.
        let review = reviewWhenLoaded, analyze = analyzeWhenLoaded
        reviewWhenLoaded = false
        analyzeWhenLoaded = false
        // Any pull request by number, also one not in the list (older, merged, closed).
        if sourceId.hasPrefix("gh:"), !prSources.contains(where: { $0.id == sourceId }), Int(sourceId.dropFirst(3)) != nil {
            prSources.append(PRSource(id: sourceId, title: "#" + sourceId.dropFirst(3)))
        }
        guard let source = prSources.first(where: { $0.id == sourceId }) else {
            prOverlay = nil
            host.bump()
            return
        }
        host.setError(nil)
        tasks.store(Task {
            guard await loadPR(source, root: root) else { return }
            if review { reviewPR(root: root, db: db) }
            if analyze { analyzePR(root: root, db: nil) }
        }, for: "load")
    }

    /// Read the change as it is now: diff, files, links. Questions asked so far are kept
    /// when it is the change already shown.
    @discardableResult
    func loadPR(_ source: PRSource, root: URL, keepReview: Bool = false) async -> Bool {
        // Loads can overlap (a comparison with an old commit takes seconds to read): every caller runs it as the store's "load" work,
        // so the last one started is the one that shows. A replaced or reset load is cancelled and returns false without writing anything.
        prRoot = root
        host.setStatus("Loading \(source.title)…")
        // A reload keeps the repository the pull request came from.
        let repo = prOverlay?.source.id == source.id && prRepo != nil ? prRepo : gitHubRepo
        let gitHub = GitHubSettings.enabled
        let (diff, checkout, base) = await Task.detached { ChangeSource.read(source, root: root, repo: repo, gitHub: gitHub) }.value
        guard !Task.isCancelled else { return false }
        guard let diff else {
            host.setError(Self.loadFailureMessage(source, gitHub: gitHub))
            host.setStatus(nil)
            return false
        }
        prCheckout = checkout
        prBase = base
        prRepo = source.id.hasPrefix("gh:") ? repo : nil
        let inputs = workflowImpactInputs(diff: diff, base: base, head: checkout?.head, root: root)
        // A diff against an old commit can be tens of megabytes: read it off the main thread.
        let change = await Task.detached { LoadedChange(inputs) }.value
        guard !Task.isCancelled else { return false }
        show(change, of: source, diff: diff, keepReview: keepReview)
        host.setStatus(nil)
        if source.id.hasPrefix("gh:"), let number = Int(source.id.dropFirst(3)) { loadPRInfo(number, root: root) }
        return true
    }

    private static func loadFailureMessage(_ source: PRSource, gitHub: Bool) -> String {
        if HistoricalBaseline.commitHash(fromSourceId: source.id) != nil {
            return "Could not read the changes since that commit. It may no longer be in this repository."
        }
        if !source.id.hasPrefix("gh:") { return "Could not read the changes from git." }
        return gitHub
            ? "Could not load the pull request. Check that GitHub CLI (gh) is installed and signed in."
            : "Could not load the pull request: the GitHub integration is turned off in Settings."
    }

    /// Puts a freshly read change on screen, keeping what was asked (and, on a reload, what was judged) about the same one.
    private func show(_ change: LoadedChange, of source: PRSource, diff: String, keepReview: Bool) {
        tasks.cancel(key: "workflow-impact")
        tasks.cancel(key: "workflow-qa-links")
        let previous = prOverlay?.source.id == source.id ? prOverlay : nil
        let changed = diff != prDiffText
        prDiffText = diff
        prFileDiffs = change.fileDiffs
        var overlay = PROverlay(source: source, files: change.files, reviewed: false, dependencies: change.dependencies)
        overlay.workflowImpact = change.workflowImpact
        overlay.chat = previous?.chat ?? []
        // A reload after the code changed keeps the review, marked outdated.
        if keepReview, let previous { overlay.keepReview(of: previous, diffChanged: changed) }
        if let previous, previous.info != nil { overlay.info = previous.info }
        prOverlay = overlay
    }

    /// The loaded change and the X-Ray's structure, as the workflow impact reads them.
    private func workflowImpactInputs(diff: String, base: String?, head: String?, root: URL) -> WorkflowImpactInputs {
        let modulesNodes = host.snapshot?.view("modules")?.nodes ?? []
        let signatures = Dictionary(
            modulesNodes.compactMap { node in node.path.flatMap { path in node.signature.map { (path, $0) } } },
            uniquingKeysWith: { first, _ in first }
        )
        return WorkflowImpactInputs(diff: diff, scenarios: host.snapshot?.processGraphs ?? [], base: base, head: head,
                                    files: modulesNodes.filter { $0.kind == "file" }.compactMap(\.path),
                                    signatures: signatures, root: root, projectRoot: host.project ?? root)
    }

    /// Recomputes deterministic workflow impact for the currently loaded PR when saved process workflows change.
    func recomputeWorkflowImpact(root: URL) {
        guard let sourceID = prOverlay?.source.id else { return }
        let diff = prDiffText
        let inputs = workflowImpactInputs(diff: diff, base: prBase, head: prCheckout?.head, root: root)
        tasks.store(Task {
            let report = await Task.detached { inputs.report() }.value
            guard !Task.isCancelled, prOverlay?.source.id == sourceID, prDiffText == diff else { return }
            prOverlay?.workflowImpact = report
            host.bump()
        }, for: "workflow-impact")
    }

    /// Re-resolves QA scenario links on the loaded workflow impact report without recomputing diff/dependency analysis.
    func refreshWorkflowImpactQALinks(root: URL) {
        guard let sourceID = prOverlay?.source.id, prOverlay?.workflowImpact != nil else { return }
        let qaRoot = host.project ?? root
        tasks.store(Task {
            let (links, scenarios) = await Task.detached {
                (WorkflowQALinkStore.links(root: qaRoot), WorkflowQALinkStore.loadScenarios(root: qaRoot))
            }.value
            guard !Task.isCancelled, prOverlay?.source.id == sourceID, let current = prOverlay?.workflowImpact else { return }
            prOverlay?.workflowImpact = current.applyingQALinks(links, scenarios: scenarios)
            host.bump()
        }, for: "workflow-qa-links")
    }

    /// The code changed, or the review should be redone: read the change again, then
    /// review it (and repeat the architectural analysis if there was one) without the
    /// cached answers.
    func reviewAgain(root: URL, db: SemanticDatabase?) {
        guard !host.isBusy, let source = prOverlay?.source else { return }
        let hadAnalysis = prOverlay?.analysis != nil
        tasks.store(Task {
            guard await loadPR(source, root: root) else { return }
            reviewPR(root: root, db: db, fresh: true)
            if hadAnalysis { analyzePR(root: root, db: db, fresh: true) }
        }, for: "load")
    }

    /// The review's findings and the analysis's checks as a task list — to paste into the
    /// AI terminal or the clipboard. Nil when there is nothing to do.
    func prTasksText() -> String? { prOverlay?.tasksText() }
}

/// What the workflow impact of a change is computed from, taken on the main actor and read off it.
private struct WorkflowImpactInputs: Sendable {
    let diff: String
    let scenarios: [ProcessScenario]
    let base: String?
    let head: String?
    /// Project-relative paths of the files the X-Ray knows, and their signatures.
    let files: [String]
    let signatures: [String: String]
    let root: URL
    let projectRoot: URL

    func report() -> PRWorkflowImpactReport {
        PRWorkflowImpactRunner.run(PRWorkflowImpactRunner.Request(
            diffText: diff,
            scenarios: scenarios,
            baseCommit: base,
            headCommit: head,
            modulesFiles: files,
            currentSignatures: signatures,
            root: root,
            projectRoot: projectRoot
        ))
    }
}

/// What is read from a change's diff before it is shown.
private struct LoadedChange: Sendable {
    let dependencies: [PRDependency]
    let files: [PRFileChange]
    let fileDiffs: [String: String]
    let workflowImpact: PRWorkflowImpactReport

    init(_ inputs: WorkflowImpactInputs) {
        dependencies = ArchitectureScanner.dependencyChanges(lines: ChangeDiff.lines(inputs.diff), projectFiles: inputs.files,
                                                              configurations: SourceImportIndex.configurations(root: inputs.projectRoot, files: inputs.files))
            .map { PRDependency(source: $0.source, target: $0.target, change: $0.added ? "added" : "removed") }
        workflowImpact = inputs.report()
        files = ChangeDiff.files(inputs.diff)
        fileDiffs = ChangeDiff.split(inputs.diff)
    }
}

private extension PROverlay {
    /// Carries the review and analysis of `previous`, the same change read earlier, marked outdated when the diff moved on.
    mutating func keepReview(of previous: PROverlay, diffChanged: Bool) {
        let judged = Dictionary(previous.files.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        for i in files.indices {
            guard let old = judged[files[i].path] else { continue }
            files[i].verdict = old.verdict
            files[i].risk = old.risk
            files[i].summary = old.summary
            files[i].findings = old.findings
        }
        reviewed = previous.reviewed
        reviewSummary = previous.reviewSummary
        analysis = previous.analysis
        if diffChanged && (previous.reviewed || previous.analysis != nil) { reviewOutdated = true }
        else { reviewOutdated = previous.reviewOutdated }
    }
}
