import Foundation

/// The Sync action of the Issues list (issue #36, issue-lifecycle-management REQ-006): closes the GitHub issues whose linked
/// Features and Bugs all have verified completion, reopens one when linked work was reopened after it was closed, records how each
/// write ended, then keeps the report until the next run. One-way: GitHub is never read back into the docs, and no Markdown
/// file is written (REQ-001); a difference between GitHub and the local status is only reported (Q-004).
@MainActor
final class IssueSyncRun: ObservableObject {
    /// "Checking GitHub…", "Reading documents…", "Issue 3 of 12"; nil when no run is active.
    @Published private(set) var phase: String?
    /// The last run's report (DEC-009): replaced by the next run, dropped with the store.
    @Published var report: IssueSyncReport?

    var isRunning: Bool { phase != nil }

    /// Projects with a run under way, across windows: one run per project (DEC-009).
    private static var activeProjects: Set<String> = []
    /// Bumped by `clear()`: a run that finishes after the project was closed drops its report.
    private var generation = 0

    /// Start a run over the listed features and bugs; ignored while one runs for this project.
    func start(root: URL, features: [URL], bugs: [URL], lifecycle: IssueLifecycleCoordinator) {
        let project = root.standardizedFileURL.path
        guard GitHubSettings.enabled, !isRunning, !Self.activeProjects.contains(project) else { return }
        Self.activeProjects.insert(project)
        report = nil
        phase = "Checking GitHub…"
        let started = generation
        // A run that began ends on its own whatever the window does (DEC-009): GitHub issues it already closed are not taken back, and the
        // project stays marked as running until `activeProjects.remove` below; closing the project only drops the report (`clear`).
        // task: runs to its end and then unmarks the project; cancelling it would leave the mark set
        Task {
            let result = await run(root: root, features: features, bugs: bugs, lifecycle: lifecycle)
            Self.activeProjects.remove(project)
            guard started == generation else { return }
            report = result
            phase = nil
        }
    }

    /// The project was closed: forget the report (a run in progress still completes on GitHub).
    func clear() {
        generation += 1
        report = nil
        phase = nil
    }

    private func run(root: URL, features: [URL], bugs: [URL], lifecycle: IssueLifecycleCoordinator) async -> IssueSyncReport {
        let started = generation
        let client: GitHubClient
        switch await Self.preflight(root: root) {
        case .failure(let error): return IssueSyncReport(origin: "", error: error.message)
        case .success(let ready): client = ready
        }
        let origin = client.repo.slug
        if started == generation { phase = "Reading documents…" }
        let items = lifecycle.withRoles(await Self.load(features: features, bugs: bugs))

        // GitHub is asked first: only the items linked to an issue that is open now can close anything, so only they are worth
        // the evidence of git and GitHub (a project can hold hundreds of old done items).
        let plan = IssueSyncPlan(items: items, origin: origin)
        let answers = await ask(plan, client: client, started: started)
        await verifyCompletions(plan, answers: answers, lifecycle: lifecycle, started: started)

        // Completing or confirming changed statuses on disk: read the documents again for the plan.
        let current = lifecycle.withRoles(await Self.load(features: features, bugs: bugs))
        let context = SyncContext(client: client, lifecycle: lifecycle, plan: plan, features: features, bugs: bugs,
                                  answers: answers, linked: Self.linked(current, lifecycle: lifecycle))

        // One lookup and at most one change per issue (DEC-008); a failure does not stop the rest. A change is read back
        // afterwards, so a lost answer is told apart from a failure (REQ-004 criterion 4).
        var outcomes = plan.known
        for action in IssueGitHubPlanner.plan(items: context.linked, origin: origin, remotes: answers.remotes, closedAt: answers.closedAt) {
            await Self.apply(action, context: context, outcomes: &outcomes)
        }
        return IssueSyncReport(plan: plan, outcomes: outcomes)
    }

    /// What GitHub answered about the issues of one run.
    private struct RemoteAnswers {
        var remotes: [IssueSyncTarget: IssueSyncRemote] = [:]
        var closedAt: [IssueSyncTarget: Date] = [:]
    }

    /// What every change to GitHub in one run is decided from.
    private struct SyncContext {
        let client: GitHubClient
        let lifecycle: IssueLifecycleCoordinator
        let plan: IssueSyncPlan
        let features: [URL]
        let bugs: [URL]
        let answers: RemoteAnswers
        let linked: [LinkedItem]
    }

    private static func load(features: [URL], bugs: [URL]) async -> [IssueSyncItem] {
        await Task.detached(priority: .userInitiated) { IssueSyncLoader.items(features: features, bugs: bugs) }.value
    }

    private func ask(_ plan: IssueSyncPlan, client: GitHubClient, started: Int) async -> RemoteAnswers {
        var answers = RemoteAnswers()
        for (index, target) in plan.lookups.enumerated() {
            if started == generation { phase = "Issue \(index + 1) of \(plan.lookups.count)" }
            let answer = await Self.lookup(target, client: client)
            answers.remotes[target] = answer.remote
            if let date = answer.closedAt { answers.closedAt[target] = date }
        }
        return answers
    }

    /// An issue closes only for verified completion (DEC-010). Work under way whose evidence is now complete is completed
    /// first, and a done item that is not yet verified is checked against the evidence, so a completion that the evidence
    /// backs is confirmed (DEC-015).
    private func verifyCompletions(_ plan: IssueSyncPlan, answers: RemoteAnswers, lifecycle: IssueLifecycleCoordinator,
                                   started: Int) async {
        let (underWay, unverified) = Self.unproven(plan, answers: answers, lifecycle: lifecycle)
        if !underWay.isEmpty || !unverified.isEmpty, started == generation {
            let count = underWay.count + unverified.count
            phase = "Checking the evidence of \(count) item\(count == 1 ? "" : "s")…"
        }
        if !underWay.isEmpty { await lifecycle.completeFinishedWork(only: underWay) }
        if !unverified.isEmpty { await lifecycle.reconcileEvidence(only: unverified) }
    }

    private typealias ItemKey = (kind: IssueKind, issue: String)

    /// The items linked to open issues whose completion still has to be made, or to be backed by evidence.
    private static func unproven(_ plan: IssueSyncPlan, answers: RemoteAnswers,
                                 lifecycle: IssueLifecycleCoordinator) -> (underWay: [ItemKey], unverified: [ItemKey]) {
        var seen = Set<String>()
        var underWay: [ItemKey] = []
        var unverified: [ItemKey] = []
        for target in plan.lookups where answers.remotes[target] == .issue(open: true) {
            for item in plan.linkedItems(target) {
                let kind = issueKind(item)
                guard seen.insert("\(kind.rawValue):\(item.id)").inserted else { continue }
                if IssueReconciler.completionTarget(kind: kind, status: item.status, workflow: lifecycle.workflow,
                                                    variantID: lifecycle.assignedVariantID(kind, item.id)) != nil {
                    underWay.append((kind: kind, issue: item.id))
                } else if item.isDone, isUnproven(kind, item, lifecycle: lifecycle) {
                    unverified.append((kind: kind, issue: item.id))
                }
            }
        }
        return (underWay, unverified)
    }

    private static func isUnproven(_ kind: IssueKind, _ item: IssueSyncItem, lifecycle: IssueLifecycleCoordinator) -> Bool {
        switch lifecycle.completion(kind, item.id, status: item.status) {
        case .overridden, .unverifiedEdit: return true
        default: return false
        }
    }

    private static func issueKind(_ item: IssueSyncItem) -> IssueKind { item.kind == .feature ? .feature : .bug }

    /// Carries out one step of the GitHub plan and notes how the issue came out.
    private static func apply(_ action: GitHubAction, context: SyncContext, outcomes: inout [IssueSyncTarget: IssueSyncOutcome]) async {
        switch action {
        case .leave(let target, let outcome):
            outcomes[target] = outcome
        case .discrepancy(let target, let note):
            let held = outcomes[target]
            outcomes[target] = IssueSyncOutcome(kind: .skipped, detail: [held?.detail, note.message].compactMap { $0 }.joined(separator: " — "))
        case .close(let target, _), .reopen(let target, _):
            outcomes[target] = await change(action, target, context: context)
        }
    }

    private static func change(_ action: GitHubAction, _ target: IssueSyncTarget, context: SyncContext) async -> IssueSyncOutcome {
        guard !action.needsConfirmation else {
            return IssueSyncOutcome(kind: .skipped, detail: "this change to GitHub needs your confirmation; Sync does not make it on its own")
        }
        // Links, statuses and history are read once more just before the write (REQ-006 criterion 5): a change made
        // while the evidence was read, or by another window, withdraws the write.
        let fresh = context.lifecycle.withRoles(await load(features: context.features, bugs: context.bugs))
        let freshActions = IssueGitHubPlanner.plan(items: linked(fresh, lifecycle: context.lifecycle), origin: context.client.repo.slug,
                                                   remotes: context.answers.remotes, closedAt: context.answers.closedAt)
        guard freshActions.contains(action) else {
            return IssueSyncOutcome(kind: .skipped, detail: "the linked items changed while Sync was running; run Sync again")
        }
        guard case .reopen(_, let because) = action else { return await write(.close, target, context: context) }
        let outcome = await write(.reopen, target, context: context)
        return outcome.kind == .updated ? IssueSyncOutcome(kind: .updated, detail: "reopened: \(because)") : outcome
    }

    /// The items as the planner sees them: what is on disk, how far each completion is proven, each history.
    private static func linked(_ items: [IssueSyncItem], lifecycle: IssueLifecycleCoordinator) -> [LinkedItem] {
        items.map { item in
            let kind = issueKind(item)
            return LinkedItem(item: item, completion: lifecycle.completion(kind, item.id, status: item.status), history: lifecycle.history(kind, item.id))
        }
    }

    private enum Write {
        case close, reopen
        var verb: String { self == .close ? "close" : "reopen" }
    }

    /// Closes or reopens one issue, reads it back, and records the outcome in the history of every linked item.
    private static func write(_ change: Write, _ target: IssueSyncTarget, context: SyncContext) async -> IssueSyncOutcome {
        let client = context.client
        var arguments = ["issue", change.verb, String(target.number), "-R", client.repo.slug]
        if change == .close { arguments += ["--reason", "completed"] }
        let result = await GitHubClient.execute(arguments, in: client.root, timeout: 30)
        let after = await lookup(target, client: client).remote
        let outcome = GitHubWriteClassifier.classify(writeSucceeded: result.status == 0, remoteAfter: after, expectedOpen: change == .reopen)
        let detail = detail(of: outcome, change, target, stderr: result.stderr)
        let report = GitHubWriteReport(target: "#\(target.number)", outcome: outcome, message: detail)
        for item in context.plan.linkedItems(target) {
            context.lifecycle.service?.recordGitHub(issueKind(item), item.id, write: report)
        }
        switch outcome {
        case .confirmed: return change == .close ? .closed : IssueSyncOutcome(kind: .updated, detail: detail)
        case .failed, .unconfirmed: return IssueSyncOutcome(kind: .failed, detail: detail)
        }
    }

    private static func detail(of outcome: GitHubWriteOutcome, _ change: Write, _ target: IssueSyncTarget, stderr: String) -> String {
        let verb = change.verb
        switch outcome {
        case .confirmed: return "\(change == .close ? "closed" : "reopened") on GitHub and confirmed"
        case .failed: return "GitHub refused to \(verb) \(target.number): " + String(stderr.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        case .unconfirmed: return "the \(verb) of \(target.number) did not answer and its state could not be read afterwards; run Sync again"
        }
    }

    /// gh installed and signed in, a GitHub origin, and triage access or more; otherwise the
    /// run ends here with nothing changed (DEC-007).
    private static func preflight(root: URL) async -> Result<GitHubClient, GitHubError> {
        guard GitHubClient.ghPath() != nil else {
            return .failure(GitHubError(message: "GitHub CLI (gh) is not installed. Install it with `brew install gh`, then run `gh auth login`."))
        }
        let auth = await GitHubClient.execute(["auth", "status", "--hostname", "github.com"], in: root, timeout: 20)
        guard auth.status == 0 else {
            return .failure(GitHubError(message: "Not signed in to GitHub. Run `gh auth login` in a terminal, then Sync again."))
        }
        let remote = await GitHubClient.execute(["remote", "get-url", "origin"], in: root, git: true)
        guard remote.status == 0,
              let slug = GitHubClient.slug(fromRemoteURL: remote.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return .failure(GitHubError(message: "This project has no GitHub `origin` remote, so there are no issues to sync."))
        }
        let view = await GitHubClient.execute(["repo", "view", slug, "--json", "viewerPermission"], in: root, timeout: 30)
        guard view.status == 0 else {
            let message = view.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return .failure(GitHubError(message: "Cannot reach \(slug) on GitHub: \(message.isEmpty ? "no answer" : String(message.prefix(300)))"))
        }
        if let problem = IssueSyncPreflight.permissionProblem(json: view.stdout, repo: slug) {
            return .failure(GitHubError(message: problem + " Run `gh auth refresh` if your access changed."))
        }
        return .success(GitHubClient(root: root, repo: GitHubRepo(slug: slug, remote: "origin", isUpstream: false)))
    }

    private static func lookup(_ target: IssueSyncTarget, client: GitHubClient) async -> (remote: IssueSyncRemote, closedAt: Date?) {
        let output = await GitHubClient.execute(["api", "repos/\(client.repo.slug)/issues/\(target.number)"], in: client.root, timeout: 30)
        guard output.status == 0 else {
            // gh's one-line summary ("gh: Not Found (HTTP 404)"); the API's JSON body on stdout is never shown.
            return (.failure(message: String(output.stderr.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))), nil)
        }
        return (.parse(json: output.stdout), IssueSyncRemote.closedAt(json: output.stdout))
    }
}

/// Reads Features and Bugs from disk at the time of the run (never a cached copy).
enum IssueSyncLoader {
    static func items(features: [URL], bugs: [URL]) -> [IssueSyncItem] {
        features.compactMap(feature) + bugs.compactMap(bug)
    }

    /// Explicit fields of the overview and the plan; full issue URLs in the overview and the
    /// feature's own documents.
    static func feature(_ folder: URL) -> IssueSyncItem? {
        guard let feature = Feature.load(folder: folder) else { return nil }
        var fields = explicitFields(feature.front)
        fields += (feature.planFront["issues"]?.list ?? []).compactMap { $0["github"]?.string }
        fields.append(feature.planFront.string("epic"))
        let texts = [feature.overviewBody] + feature.documents.compactMap { try? String(contentsOf: $0, encoding: .utf8) }
        return IssueSyncItem(kind: .feature, id: feature.slug, title: feature.title, status: feature.front.string("status"),
                             fieldValues: fields.filter { !$0.isEmpty }, texts: texts)
    }

    static func bug(_ url: URL) -> IssueSyncItem? {
        guard let report = BugReport.load(url), let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let (front, body) = FrontMatter.split(text)
        let texts = BugReport.linkableTexts(in: BugReportLayout.sections(body))
        return IssueSyncItem(kind: .bug, id: report.key, title: report.title, status: front.string("status"),
                             fieldValues: explicitFields(front), texts: texts)
    }

    private static func explicitFields(_ front: FrontMatter) -> [String] {
        front.strings("issue") + front.strings("issues") + front.strings("github")
    }
}
