import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The Pull request X-Ray: which changes can be shown (this checkout, a branch or date comparison, a pull request on GitHub), the
/// change that is loaded with its files, links, per-file notes, AI analysis, review and chat, and what the person does with a review's
/// findings (explain, dismiss, comment, issue). It owns its state; what is shared with the rest of the X-Ray (the snapshot, the
/// status line, the error, the run flag, the assistant call, a file's outline and the revision the page re-renders on) it asks of
/// the host. Where the changes come from is `ChangeSource`, how a diff is read is `ChangeDiff`. Loading, the notes on a file,
/// the chat, the analysis, the review and what is done on GitHub are its extensions.
@MainActor
final class ChangeReviewStore {
    unowned let host: ArchitectureHost

    init(host: ArchitectureHost) {
        self.host = host
    }

    var prSources: [PRSource] = []
    var prOverlay: PROverlay?

    var historyPicker: HistoryPicker?
    /// The work this store starts (`AR-19`), one key per kind, so a new start replaces the work of the old one and `reset` (a project
    /// switch, the window's close) ends all of it, after which nothing is written: "sources", "history" (the latest day asked for wins),
    /// "compare", "load" (the last change started is the one that shows), "analyze", "review", "info", "action", and per item
    /// "explain:<file>", "ask:<n>" with "ask-refresh:<n>", "finding:", "comment:" and "issue:" with the finding's file and index.
    let tasks = TaskBag()

    /// Per-file diffs of the loaded change (kept here, sent only for the selected file).
    var prFileDiffs: [String: String] = [:]
    var prDiffText = ""
    /// The AI's explanations of changed files, by "<source>|<path>|<diff hash>".
    var prExplanations: [String: (summary: String, notes: [PRChangeNote])] = [:]
    var prExplaining: Set<String> = []
    /// Files opened from the PR X-Ray: their viewer starts on the "Pull request" lens.
    var prFocusPaths: Set<String> = []
    /// For reloading the shown change when its files moved on (see `prFileNotes`).
    var prRoot: URL?
    /// The fetched pull request being shown (nil for local changes or when not fetchable).
    var prCheckout: PRCheckout?
    /// Commit the shown change starts from (the old side of its diff): removed files open
    /// in this version.
    var prBase: String?
    /// The GitHub repository this window's integration selected (nil when it is off): its
    /// pull requests are listed and fetched. Without it `gh` picks the repository itself.
    var gitHubRepo: GitHubRepo?
    /// The repository the shown pull request was loaded from — its actions go there, even
    /// when the Git tab selects another repository afterwards.
    var prRepo: GitHubRepo?
    var prReloadedAt = Date.distantPast
    /// Set when the PR X-Ray opens without a change chosen: show all local changes vs main.
    var selectDefaultSource = false
    /// Set by "Review" on a pull request: start the AI review as soon as it is loaded.
    var reviewWhenLoaded = false
    /// Set by the PR X-Ray tab: analyse the change as soon as it is loaded.
    var analyzeWhenLoaded = false
    /// Cache key of the review shown, to save the reviewer's marks on its findings.
    var reviewKey: (key: String, db: SemanticDatabase?)?
    /// The review save in flight: marks reach the database in the order they were made.
    var reviewSave: Task<Void, Never>?

    /// A new workspace, or the window's close: neither a commit list nor a change that is still being read, explained, analysed or
    /// reviewed may land in it, and what was under way is not marked as under way any more.
    func reset() {
        tasks.cancelAll()
        historyPicker = nil
        prSources = []
        prOverlay = nil
        prExplaining = []
    }

    // MARK: - Pull request overlay

    func refreshPRSources(root: URL) {
        tasks.store(Task {
            let repo = gitHubRepo
            // Pull requests on GitHub need `gh`: only the opt-in integration may run it. The switch
            // is read here, on the main actor, once per refresh.
            let gitHub = GitHubSettings.enabled
            let sources = await Task.detached { ChangeSource.list(root: root, repo: repo, gitHub: gitHub) }.value
            guard !Task.isCancelled else { return }
            // Comparisons the person asked for (a branch against this one, a commit of an earlier day) are not in
            // the list git builds.
            let comparisons = prSources.filter {
                (ChangeSource.comparison($0.id) != nil || HistoricalBaseline.commitHash(fromSourceId: $0.id) != nil) && !sources.contains($0)
            }
            prSources = sources + comparisons
            host.bump()
            if selectDefaultSource {
                selectDefaultSource = false
                if prOverlay == nil, let first = sources.first(where: { $0.id == "local" }) ?? sources.first {
                    showPR(first.id, root: root)
                }
            }
        }, for: "sources")
    }

    /// Show a branch comparison in the PR view; `title` is what the source picker shows.
    func showComparison(id: String, title: String, root: URL, db: SemanticDatabase?) {
        if !prSources.contains(where: { $0.id == id }) { prSources.append(PRSource(id: id, title: title)) }
        showPR(id, root: root, db: db)
    }

    // MARK: Comparison by date

    /// The person chose a calendar day (`YYYY-MM-DD`) in the PR X-Ray's date picker: read the commits made that
    /// day on every local branch. A day asked for while an earlier one is still being read replaces it.
    func listHistory(day text: String, root: URL) {
        let calendar = Calendar.autoupdatingCurrent
        // A day asked for while an earlier one is still being read replaces it.
        tasks.cancel(key: "history")
        // The page sends valid days; one outside the calendar the history can have (before 1970) has no commits.
        guard let day = HistoricalBaseline.day(from: text, calendar: calendar) else {
            historyPicker = HistoryPicker(day: text, state: "ready", commits: [])
            host.bump()
            return
        }
        historyPicker = HistoryPicker(day: text, state: "loading", commits: [])
        host.bump()
        tasks.store(Task {
            let commits = await Task.detached {
                HistoricalBaseline.commits(on: day, calendar: calendar) {
                    ChangeSource.git($0, in: root)
                }
            }.value
            guard !Task.isCancelled else { return }
            historyPicker = HistoryPicker(day: text, state: commits == nil ? "unavailable" : "ready",
                                          commits: (commits ?? []).map {
                                              HistoryPicker.Entry(sha: $0.sha, short: $0.shortSha, subject: $0.subject,
                                                                  author: $0.author, time: $0.committed.timeIntervalSince1970)
                                          })
            host.bump()
        }, for: "history")
    }

    /// The person chose a commit of that day: show the working copy against it, like a branch comparison (no AI
    /// run until asked: Analyze and Review are buttons in the view).
    func compareWithCommit(sha: String, root: URL, db: SemanticDatabase?) {
        guard let id = HistoricalBaseline.sourceId(for: sha), let arguments = HistoricalBaseline.logArguments(forCommit: sha) else { return }
        let calendar = Calendar.autoupdatingCurrent
        tasks.store(Task {
            let commit = await Task.detached { () -> HistoricalBaseline.Commit? in
                ChangeSource.git(arguments, in: root)
                    .flatMap { HistoricalBaseline.parse($0).first }
            }.value
            guard !Task.isCancelled else { return }
            guard let commit, commit.sha == sha else {
                host.setError("That commit is no longer in this repository.")
                host.bump()
                return
            }
            // The commit list the person chose from is done with: a listing still being read must not bring it back.
            tasks.cancel(key: "history")
            historyPicker = nil
            showComparison(id: id, title: HistoricalBaseline.title(for: commit, calendar: calendar), root: root, db: db)
        }, for: "compare")
    }

    /// The change's version of `path`, written to MarkView's cache so the viewer shows the
    /// code under review (not the working copy): a fetched pull request's head, or — for a
    /// file the change removes — the version before it. Nil when the working copy is it.
    /// Runs `git show` off the main actor with a 15-second timeout (AR-06).
    func resolvePRFileURL(path: String) async -> URL? {
        guard let root = prRoot, !path.split(separator: "/").contains("..") else { return nil }
        let commit: String
        let cache: URL
        if prOverlay?.files.first(where: { $0.path == path })?.deleted == true, let base = prBase {
            commit = base
            cache = ChangeSource.cacheRoot(root: root, label: "base-" + base.prefix(10))
        } else if let checkout = prCheckout {
            commit = checkout.head
            cache = ChangeSource.cacheRoot(root: root, label: "PR-\(checkout.number)-\(checkout.head.prefix(10))")
        } else {
            return nil
        }
        return await ChangeSource.materialize(path: path, at: commit, into: cache, root: root)
    }

    /// Synchronous cache lookup for an already-materialized PR file URL (use `resolvePRFileURL` to fetch off the main actor).
    func prFileURL(path: String) -> URL? {
        guard let root = prRoot, !path.split(separator: "/").contains("..") else { return nil }
        let cache: URL
        if prOverlay?.files.first(where: { $0.path == path })?.deleted == true, let base = prBase {
            cache = ChangeSource.cacheRoot(root: root, label: "base-" + base.prefix(10))
        } else if let checkout = prCheckout {
            cache = ChangeSource.cacheRoot(root: root, label: "PR-\(checkout.number)-\(checkout.head.prefix(10))")
        } else {
            return nil
        }
        let file = cache.appendingPathComponent(path)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    /// Project-relative path of a file shown from the change's cache (see `prFileURL`), else nil.
    func prRelativePath(for url: URL) -> String? {
        guard let root = prRoot else { return nil }
        var labels: [String] = []
        if let checkout = prCheckout { labels.append("PR-\(checkout.number)-\(checkout.head.prefix(10))") }
        if let base = prBase { labels.append("base-" + base.prefix(10)) }
        let path = url.standardizedFileURL.path
        for label in labels {
            let base = ChangeSource.cacheRoot(root: root, label: label).standardizedFileURL.path + "/"
            if path.hasPrefix(base) { return String(path.dropFirst(base.count)) }
        }
        return nil
    }
}
