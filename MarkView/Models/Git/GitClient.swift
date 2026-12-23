import Combine
import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Git integration — status, diff, commit, push/pull
@MainActor
class GitClient: ObservableObject {
    @Published var isGitRepo = false
    @Published var branch = ""
    /// Local branches, most recently committed first.
    @Published var localBranches: [String] = []
    /// Remote branches ("origin/x") with no local branch of the same name, most recent first.
    @Published var remoteBranches: [String] = []
    /// Every working copy of this repository (the open folder is one of them), main checkout first.
    @Published var worktrees: [GitWorktree] = []
    @Published var changedFiles: [GitFileStatus] = []
    /// Everything Git says about the work tree: changes, untracked, conflicts and (when asked) ignored paths.
    @Published var repoStatus = GitRepoStatus.empty
    /// Tracked files without a change; loaded only while `showTracked` is on.
    @Published var cleanTracked: [String] = []
    @Published var stashCount = 0
    /// What Git is in the middle of: "merge", "rebase", "cherry-pick" or "revert" (nil = nothing).
    @Published var operationInProgress: String?
    /// The Git tab lists the ignored paths on request; the file tree always knows them (a big ignored
    /// tree such as node_modules is a single entry).
    @Published var showIgnored = false
    @Published var showTracked = false { didSet { if showTracked != oldValue { startRefresh() } } }
    @Published var commitLog: [GitCommit] = []
    /// The history's three properties are written by `GitClient+Refresh.swift`.
    @Published var hasMoreCommits = false
    @Published var loadingHistory = false
    var historyLimit = 200
    @Published var isOperating = false
    /// What a running operation is doing, in words ("Pushing…"), for the progress line of the Git tab.
    @Published var activity: String?
    @Published var lastError: String?

    /// Why the last branch operation of the Git tab failed; nil when it went through or has been read.
    @Published private(set) var branchFailure: String?
    /// The last commit the Git tab's commit bar made: the bar clears its draft when it sees its own message come back.
    @Published private(set) var lastCommit: CommitReceipt?

    var workingDirectory: URL?
    /// The current branch, sent after every refresh (the GitHub store of the window follows it).
    let branchReports = PassthroughSubject<String, Never>()
    /// What the client started for itself or for the Git tab (`AR-19`): the looks at the repository and the operations the person
    /// started. `close` cancels them with the window, and so does a change of folder.
    let tasks = TaskBag()
    /// Operations are keyed one by one: a second `git add` must not end the first, so none replaces another.
    private var operationSerial = 0

    // MARK: - Setup

    func setup(at url: URL) {
        workingDirectory = url
        startRefresh()
    }

    /// Forget the repository, e.g. when the workspace folder is closed. What was started for it stops: an answer about the old folder
    /// never lands.
    func reset() {
        tasks.cancelAll()
        workingDirectory = nil
        isGitRepo = false
        branch = ""
        localBranches = []
        remoteBranches = []
        worktrees = []
        changedFiles = []
        repoStatus = .empty
        operationInProgress = nil
        cleanTracked = []
        stashCount = 0
        commitLog = []
        historyLimit = 200
        hasMoreCommits = false
        lastError = nil
    }

    /// The window closes: the looks and the operations the client started end with it.
    func close() { tasks.cancelAll() }

    // MARK: - Starting work (`AR-19`)

    /// Looks at the repository again. A look that is still running is replaced by this one.
    func startRefresh() {
        tasks.store(Task { await refresh() }, for: "refresh")
    }

    /// Lists more of the history. A request that is still running is replaced by this one.
    func startLoadMoreHistory() {
        tasks.store(Task { await loadMoreHistory() }, for: "history")
    }

    /// `git init` in the folder, then a look.
    func startInit() { start { await self.initRepo() } }

    func startPull() { startTransfer { _ = await self.pull() } }

    func startPush() { startTransfer { _ = await self.push() } }

    /// Commits what is staged (or `paths` only), then pushes when asked and the commit went through; the receipt tells the commit bar to
    /// clear its message.
    func startCommit(message: String, paths: [String]? = nil, thenPush: Bool = false) {
        start {
            let committed: Bool
            if let paths { committed = await self.commit(paths: paths, message: message) }
            else { committed = await self.commit(message: message) }
            guard committed, !Task.isCancelled else { return }
            self.lastCommit = CommitReceipt(message: message)
            if thenPush { _ = await self.push() }
        }
    }

    /// A branch operation (create or switch) the Git tab started: `work` returns what to tell the person when it went wrong.
    func startBranchOperation(_ work: @escaping () async -> String?) {
        start {
            let failure = await work()
            guard !Task.isCancelled else { return }
            self.branchFailure = failure
        }
    }

    /// The person has read why the last branch operation failed.
    func dismissBranchFailure() { branchFailure = nil }

    /// Takes one side of a conflicted file, then stages it.
    func startResolve(_ path: String, taking side: String) { start { await self.resolve(path, taking: side) } }

    /// Adds `path` to the repository's `.gitignore`.
    func startIgnore(_ path: String, isDirectory: Bool) { start { await self.ignore(path, isDirectory: isDirectory) } }

    /// Runs `work` as an operation of its own: the person asked for it, so no later request replaces it; only the close of the window
    /// (or the folder) ends it.
    func start(_ work: @escaping () async -> Void) {
        operationSerial += 1
        tasks.store(Task { await work() }, for: "operation-\(operationSerial)")
    }

    /// A push or a pull: a second one asked for while one is running is dropped, and never replaces it, since ending a transfer
    /// half way is worse than waiting for it.
    private func startTransfer(_ work: @escaping () async -> Void) {
        guard !tasks.contains(key: "transfer") else { return }
        tasks.store(Task { await work() }, for: "transfer")
    }
}
