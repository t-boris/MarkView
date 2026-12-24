import Foundation

/// Delivery evidence of features (feature cycle-time-as-a-view-over-the-workflow): what is recorded on this Mac when
/// implementation starts, and what GitHub and Git show afterwards.
extension FeatureStore {
    /// The delivery evidence recorded on this Mac for a feature, oldest first.
    func lifecycleEvents(_ slug: String) -> [LifecycleEvent] {
        guard let project = lifecycleProject else { return [] }
        return lifecycleLog.events(project: project, feature: slug)
    }

    /// Records whether the feature changes what a user sees (`ui_change`); nil removes the record. A recorded UI change needs an
    /// HTML preview before Ready and before implementation (feature required-html-previews-for-ui-features).
    func setChangesUI(_ slug: String, _ changesUI: Bool?) {
        updateFeature(slug) { front, _ in
            if let changesUI { FeaturePreview.record(changesUI, in: &front) } else { front.set(FeaturePreview.uiChangeKey, nil) }
        }
    }

    /// Records the feature's priority, one of `FeatureVocabulary.featurePriorities`; nil clears it (BUG-152).
    func setPriority(_ slug: String, _ priority: String?) {
        updateFeature(slug) { front, _ in front.set(FeatureVocabulary.priorityKey, priority) }
    }

    /// The feature was handed to implementation by `tool` (an AI assistant, Create issues, UI Studio): a status before
    /// implementation becomes `implementing`, with the hand-off as the start evidence (DEC-011). Call it only after the
    /// hand-off succeeded; a failed one leaves the status alone (REQ-003).
    func markImplementing(_ slug: String, handoff tool: String) {
        guard let status = feature(slug)?.status, lifecycle.startTarget(.feature, from: status, issue: slug) != nil else { return }
        lifecycle.startByHandoff(.feature, slug, tool: tool, actor: .human(lifecycleActor))
    }

    /// "Implement with AI" handed `slug` to `tool` running in `directory` (BUG-008): "implementation
    /// started" is recorded at the click, without waiting for the CLI to reply (a wait could outlive
    /// the app, and the log cannot be amended). The model is what the already running terminal has
    /// answered with (`runningSince`), else the model it was started with or its configured default.
    func recordImplementationStarted(_ slug: String, tool: CLITool, directory: URL, runningSince: Date?) {
        guard let project = lifecycleProject else { return }
        let actor = lifecycleActor, started = Date()
        let log = lifecycleLog
        let fallback = AIAssistantPreferences.model(for: tool, project: root) ?? AIAssistantPreferences.configuredModel(for: tool)
        // The start is recorded once, from values copied above, even when the folder or the window closes right after the click (BUG-008).
        // task: writes one journal record from copied values and touches no store; it must not be dropped by closing the folder
        Task.detached(priority: .userInitiated) {
            let model = Self.answeredModel(tool, directory: directory, since: runningSince) ?? fallback ?? tool.displayName
            await MainActor.run {
                _ = log.record(.workStarted, project: project, feature: slug, actor: actor,
                               detail: EvidenceDetail(model: LifecycleModels.use(model), note: "Implement with AI · \(tool.displayName)",
                                                      at: started))
            }
        }
    }

    /// One read of the CLI's session log for a reply since the terminal started; nil for a
    /// terminal that has not started yet or a CLI without a readable log.
    nonisolated private static func answeredModel(_ tool: CLITool, directory: URL, since: Date?) -> String? {
        guard let since else { return nil }
        return tool.provider.answeredModel(in: directory, since: since)
    }

    /// What is followed of one feature: its folder, the issues it links and when its implementation started.
    private struct LifecycleTarget {
        var slug: String
        var folder: String
        var issues: [Int]
        var since: Date
    }

    /// Features whose GitHub and git history is followed: those with an "implementation
    /// started" event, from that moment on (no backfill, DEC-013).
    private var lifecycleTargets: [LifecycleTarget] {
        features.compactMap { feature in
            guard let since = lifecycleEvents(feature.slug).first(where: { $0.stage == .workStarted })?.timestamp else { return nil }
            let issues = Set(feature.issueNumbers + feature.planIssues.compactMap(\.github) + [feature.epic].compactMap { $0 })
            return LifecycleTarget(slug: feature.slug, folder: relativePath(feature.folder), issues: Array(issues.sorted().prefix(40)), since: since)
        }
    }

    /// Record an automatic capture once: the same stage with the same note (a pull request or a
    /// commit) is never recorded twice, also when two windows look.
    private func recordCapture(_ capture: LifecycleGitHub.Capture, feature slug: String, project: String, actor: String) {
        let seen = lifecycleLog.events(project: project, feature: slug).contains {
            $0.stage == capture.stage && $0.note == capture.note
        }
        if !seen { lifecycleLog.record(capture.stage, project: project, feature: slug, actor: actor,
                                     detail: EvidenceDetail(note: capture.note, at: capture.date)) }
    }

    /// The captures made since implementation of the feature started.
    private func record(_ captures: [LifecycleGitHub.Capture], of target: LifecycleTarget, project: String, actor: String) {
        for capture in captures where capture.date >= target.since {
            recordCapture(capture, feature: target.slug, project: project, actor: actor)
        }
    }

    /// Review, CI, pull requests and merges on GitHub, stamped with GitHub's times: pull requests
    /// that are or close the feature's issues, and Actions runs of the commits recorded as merged
    /// to main. Called on the GitHub integration's poll (so never when it is off), at most every
    /// idle interval, by the store that records the project's automatic events.
    func syncLifecycle(with client: GitHubClient) {
        guard let project = lifecycleProject, let root, lifecycleLog.claim(project, by: self) else { return }
        if let last = lastLifecycleSync, Date().timeIntervalSince(last) < GitHubSettings.idleInterval { return }
        let targets = lifecycleTargets
        guard !targets.isEmpty else { return }
        lastLifecycleSync = Date()
        let actor = lifecycleActor
        tasks.store(Task {
            for target in targets {
                guard !Task.isCancelled else { return }
                await capturePullRequests(of: target, client: client, project: project, actor: actor)
                await captureMergedCommitChecks(of: target, client: client, root: root, project: project, actor: actor)
            }
        }, for: "lifecycle-github")
    }

    /// The pull requests of the feature's issues, and the CI of each pull request's last commit (request, start, re-runs),
    /// until CI passed is recorded.
    private func capturePullRequests(of target: LifecycleTarget, client: GitHubClient, project: String, actor: String) async {
        guard !target.issues.isEmpty, let found = try? await client.lifecycleCaptures(numbers: target.issues) else { return }
        record(found.captures, of: target, project: project, actor: actor)
        let done = Set(lifecycleLog.events(project: project, feature: target.slug)
            .filter { $0.stage == .ciPassed }.compactMap(\.note))
        for head in found.heads where !done.contains(head.note) {
            guard let runs = try? await client.ciRuns(commit: head.sha, note: head.note) else { continue }
            record(runs.captures, of: target, project: project, actor: actor)
        }
    }

    /// Commits on main from the last week still without "CI passed".
    private func captureMergedCommitChecks(of target: LifecycleTarget, client: GitHubClient, root: URL, project: String,
                                           actor: String) async {
        for note in commitNotesAwaitingChecks(target.slug, project: project) {
            let short = String(note.dropFirst("commit ".count))
            let sha = await GitHubClient.execute(["rev-parse", "--verify", "-q", short + "^{commit}"], in: root, git: true)
                .stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !sha.isEmpty, let runs = try? await client.ciRuns(commit: sha, note: note) else { continue }
            record(runs.captures, of: target, project: project, actor: actor)
            guard let date = runs.passed else { continue }
            recordCapture(.init(stage: .ciPassed, date: date, note: note), feature: target.slug, project: project, actor: actor)
        }
    }

    private func commitNotesAwaitingChecks(_ slug: String, project: String) -> [String] {
        let events = lifecycleLog.events(project: project, feature: slug)
        let passed = Set(events.filter { $0.stage == .ciPassed }.compactMap(\.note))
        let weekAgo = Date().addingTimeInterval(-7 * 86_400)
        return events.filter { $0.stage == .mergedToMain && $0.timestamp > weekAgo }
            .compactMap(\.note)
            .filter { $0.hasPrefix("commit ") && !passed.contains($0) }
    }

    /// Work committed straight to the default branch: a commit naming the feature folder or one of
    /// its issues, made after implementation started, is "merged to main" at its commit time.
    /// Local git only (no GitHub needed); run from the store's poll about once a minute.
    func syncLifecycleWithGit() {
        guard let project = lifecycleProject, let root, lifecycleLog.claim(project, by: self) else { return }
        let targets = lifecycleTargets
        guard !targets.isEmpty else { return }
        let actor = lifecycleActor
        tasks.store(Task {
            guard let branch = await Self.defaultBranch(root) else { return }
            let output = await GitHubClient.execute(LifecycleGit.logArguments(branch: branch), in: root, git: true)
            guard !Task.isCancelled else { return }
            let commits = LifecycleGit.commits(from: output.stdout)
            for target in targets {
                for commit in commits where commit.date >= target.since
                    && LifecycleGit.mentions(commit.message, folder: target.folder, issues: Set(target.issues)) {
                    recordCapture(.init(stage: .mergedToMain, date: commit.date, note: commit.note), feature: target.slug, project: project, actor: actor)
                }
            }
        }, for: "lifecycle-git")
    }

    /// The branch `origin/HEAD` points at (its local copy when there is one), else main or master.
    nonisolated private static func defaultBranch(_ root: URL) async -> String? {
        func exists(_ ref: String) async -> Bool {
            await GitHubClient.execute(["rev-parse", "--verify", "-q", ref], in: root, git: true).status == 0
        }
        let head = await GitHubClient.execute(["symbolic-ref", "--short", "refs/remotes/origin/HEAD"], in: root, git: true)
            .stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if !head.isEmpty {
            let local = String(head.dropFirst("origin/".count))
            return await exists("refs/heads/" + local) ? local : head
        }
        for name in ["main", "master"] where await exists("refs/heads/" + name) { return name }
        return nil
    }
}
