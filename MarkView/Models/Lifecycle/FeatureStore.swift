import Foundation
import MarkViewCore

/// Where the feature workspaces read the GitHub client of the folder's repository from: the window's `GitHubStore`.
@MainActor
protocol GitHubClientSource: AnyObject {
    /// The client of the folder's repository; nil while the integration is off or the repository is not known.
    var client: GitHubClient? { get }
}

/// The window's GitHub store is the source: the feature workspaces name it, the Git domain does not name them.
extension GitHubStore: GitHubClientSource {}

/// The feature workspaces of the open folder (`docs/features/<slug>/`): read from their Markdown
/// files, written back as the user and the AI act on them. Files changed outside the app
/// (editor, git, the AI terminal) are picked up by a light polling of their dates.
@MainActor
final class FeatureStore: ObservableObject {
    /// Features live with the documentation: docs/features/<slug>/.
    static let folderName = "docs/features"

    @Published private(set) var features: [Feature] = []
    /// Bug reports in docs/bugs/.
    @Published private(set) var bugs: [BugReport] = []
    /// The project has docs/features/ (the Feature tab is shown only then).
    @Published private(set) var hasFeaturesFolder = false
    /// The project has docs/features/ or docs/bugs/ (the Issues list is shown only then).
    @Published private(set) var hasIssues = false
    @Published var activeSlug: String? {
        didSet {
            guard let root, let activeSlug else { return }
            settings.set(activeSlug, for: Self.activeKey(root))
        }
    }
    /// Funnel filter and order of the Issues list, kept per project (REQ-005).
    @Published var issueFilter = IssueFilter() {
        didSet {
            guard let root else { return }
            settings.set(issueFilter.storedValue, for: Setting.issueFilter(project: Self.projectHash(root)))
        }
    }
    @Published var issueSort = IssueSort.default {
        didSet {
            guard let root else { return }
            settings.set(issueSort.storedValue, for: Setting.issueSort(project: Self.projectHash(root)))
        }
    }
    @Published var lastError: String?

    /// The folder's GitHub repository, for the assistant (`FeatureAssistant.gitHubClient`); nil for a store that has none.
    private(set) weak var gitHub: (any GitHubClientSource)?
    private(set) var root: URL?
    /// True once the project's features and bugs were read at least once since the folder was opened: only then is an empty list a
    /// project without items rather than a list not read yet.
    private(set) var hasLoaded = false
    /// The 60 s look at the lifecycle and the files, a job of the app's scheduler (`AR-19`).
    private let pollKey = "feature-store-" + UUID().uuidString
    var polling = PollingScheduler.app
    private var changeMonitor: ProjectChangeMonitor?
    private var changeDebounce: Task<Void, Never>?
    /// The reads and the lifecycle syncs that are running, keyed so that a new one replaces the old; a reset cancels them (`AR-19`).
    let tasks = TaskBag()
    /// What the person started from the panels (an AI step, a status change, a source); a reset ends it (`AR-19`).
    let jobs = FeatureJobs()
    private var fingerprint = ""
    /// Bumped by every write and reset: a background reload that started earlier is dropped.
    private var generation = 0
    private var gitUserName: String?
    /// Last look at GitHub for review, CI and merge events.
    var lastLifecycleSync: Date?
    /// The AI side of the workspaces (explore, review, actions…).
    private(set) lazy var assistant = FeatureAssistant(store: self)

    private let settings: Settings

    init(gitHub: (any GitHubClientSource)? = nil, settings: Settings = .standard) {
        self.gitHub = gitHub
        self.settings = settings
    }
    /// Every status change of a feature or a bug goes through it (Models/FeatureStore+Lifecycle.swift).
    private(set) lazy var lifecycle = IssueLifecycleCoordinator(store: self)
    /// Sync of documented status to GitHub issues and its last report (issue #36).
    let issueSync = IssueSyncRun()

    var featuresFolder: URL? { root?.appendingPathComponent(Self.folderName, isDirectory: true) }
    var bugsFolder: URL? { root?.appendingPathComponent("docs/bugs", isDirectory: true) }

    var active: Feature? {
        features.first { $0.slug == activeSlug } ?? features.first
    }

    func feature(_ slug: String) -> Feature? { features.first { $0.slug == slug } }

    /// The features the Issues list shows, in its order: this project's funnel filter and sort. The list's text field narrows
    /// them further; the open feature's Previous and Next step through them (step-through-features-from-the-open-feature REQ-002).
    func listedFeatures() -> [Feature] {
        let workflow = lifecycle.workflow
        return issueSort.sorted(features.filter { issueFilter.matches($0.issueFacts(in: workflow)) }, facts: { $0.issueFacts(in: workflow) })
    }

    private static func activeKey(_ root: URL) -> SettingsKey<String> { Setting.featureActive(project: projectHash(root)) }

    /// Keys per-project settings.
    private static func projectHash(_ root: URL) -> String {
        String(ContentHash.of(root.standardizedFileURL.path).prefix(12))
    }

    // MARK: Setup and loading

    func setup(root: URL) {
        guard self.root != root else { return }
        reset()
        // Restored while `root` is nil, so restoring does not write them back.
        let project = Self.projectHash(root)
        issueFilter = IssueFilter(stored: settings.stored(Setting.issueFilter(project: project)))
        issueSort = IssueSort(stored: settings.stored(Setting.issueSort(project: project)))
        self.root = root
        activeSlug = settings.stored(Self.activeKey(root))
        reload()
        loadGitUser()
        watchFiles(of: root)
        pollEveryMinute()
    }

    /// Reloads shortly after a file under docs/features or docs/bugs changes.
    private func watchFiles(of root: URL) {
        let prefix = root.standardizedFileURL.resolvingSymlinksInPath().path
        changeMonitor = ProjectChangeMonitor(root: root, includeGenerated: true, shouldInclude: { path in
            path == prefix || path == prefix + "/docs" || path == prefix + "/docs/features" || path.hasPrefix(prefix + "/docs/features/") ||
                path == prefix + "/docs/bugs" || path.hasPrefix(prefix + "/docs/bugs/")
        }) { [weak self] in
            // task: hops onto the main actor from the file-system event callback; it only restarts the debounce
            Task { @MainActor [weak self] in self?.reloadSoon(ifStill: root) }
        }
    }

    private func reloadSoon(ifStill root: URL) {
        guard self.root == root else { return }
        changeDebounce?.cancel()
        changeDebounce = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 700_000_000) } catch { return } // cancelled: a newer change restarted it
            guard !Task.isCancelled else { return }
            self?.reloadIfChanged()
        }
    }

    private func pollEveryMinute() {
        var tick = 0
        let key = pollKey, polling = polling
        polling.every(60, key: key) { [weak self] in
            guard let self else { polling.stop(key: key); return }
            self.syncLifecycleWithGit()
            tick += 1
            if tick % 2 == 0 { self.reloadIfChanged() } // A fallback if the event stream is unavailable.
        }
    }

    func reset() {
        generation += 1
        tasks.cancelAll()
        jobs.cancelAll()
        if let project = lifecycleProject { lifecycleLog.release(project, by: self) }
        lastLifecycleSync = nil
        polling.stop(key: pollKey)
        changeDebounce?.cancel()
        changeDebounce = nil
        changeMonitor = nil
        root = nil
        issueFilter = IssueFilter()
        issueSort = .default
        features = []
        bugs = []
        hasLoaded = false
        hasFeaturesFolder = false
        hasIssues = false
        fingerprint = ""
        lastError = nil
        issueSync.clear()
    }

    /// Read every feature again (off the main thread).
    func reload() {
        guard let folder = featuresFolder, let bugsFolder else { return }
        let started = generation
        tasks.store(Task {
            let (loaded, bugList, print) = await Task.detached { () -> ([Feature], [BugReport], String) in
                (Self.loadAll(folder), Self.loadBugs(bugsFolder), Self.fingerprint(folder) + "#" + Self.fingerprint(bugsFolder))
            }.value
            // The app wrote something meanwhile: this read may miss it.
            guard !Task.isCancelled, folder == featuresFolder, started == generation else { return }
            features = loaded
            bugs = bugList
            hasLoaded = true
            updateFolderFlags()
            lifecycle.requestReconciliation()
            fingerprint = print
            if let activeSlug, !loaded.contains(where: { $0.slug == activeSlug }) { self.activeSlug = loaded.first?.slug }
        }, for: "reload")
    }

    private func reloadIfChanged() {
        guard let folder = featuresFolder, let bugsFolder else { return }
        let started = generation
        tasks.store(Task {
            let print = await Task.detached { Self.fingerprint(folder) + "#" + Self.fingerprint(bugsFolder) }.value
            if !Task.isCancelled, started == generation, print != fingerprint { reload() }
        }, for: "fingerprint")
    }

    private func updateFolderFlags() {
        let fm = FileManager.default
        hasFeaturesFolder = featuresFolder.map { fm.fileExists(atPath: $0.path) } ?? false
        hasIssues = hasFeaturesFolder || (bugsFolder.map { fm.fileExists(atPath: $0.path) } ?? false)
    }

    // MARK: People

    /// Default owner of new questions and decisions (git user.name).
    var defaultOwner: String { gitUserName ?? "" }

    /// Who lifecycle events are recorded for: git user.name of the project, else the macOS
    /// user (DEC-011).
    var lifecycleActor: String {
        if let gitUserName, !gitUserName.isEmpty { return gitUserName }
        return NSFullUserName().isEmpty ? NSUserName() : NSFullUserName()
    }

    private func loadGitUser() {
        guard let root else { return }
        tasks.store(Task {
            let output = await GitHubClient.execute(["config", "user.name"], in: root, git: true)
            guard !Task.isCancelled else { return }
            gitUserName = output.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        }, for: "git-user")
    }

    // MARK: Writing

    private static let dateFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withFullDate]
        return f
    }()

    static var today: String { dateFormatter.string(from: Date()) }

    /// Reload now (after the app's own writes, so the UI shows them at once). Only the feature
    /// written is read again; older background reloads are dropped.
    func reloadSync(_ slug: String? = nil) {
        guard let folder = featuresFolder else { return }
        generation += 1
        if let slug, let index = features.firstIndex(where: { $0.slug == slug }),
           let feature = Feature.load(folder: folder.appendingPathComponent(slug)) {
            features[index] = feature
        } else {
            features = Self.loadAll(folder)
        }
        if let bugsFolder { bugs = Self.loadBugs(bugsFolder) }
        hasLoaded = true
        updateFolderFlags()
        lifecycle.requestReconciliation()
        fingerprint = ""  // the poll re-reads the dates and settles
    }

    // MARK: Delivery evidence (feature cycle-time-as-a-view-over-the-workflow)

    /// Evidence lines are keyed by the project root's absolute path.
    /// False for a new-project draft: it is not a project yet, so no evidence.
    var recordsLifecycle = true
    #if MARKVIEW_HOSTED_TEST_HOST
    var testLifecycleLog: LifecycleLog?
    #endif
    var lifecycleLog: LifecycleLog {
        #if MARKVIEW_HOSTED_TEST_HOST
        return testLifecycleLog ?? LifecycleLog.shared
        #else
        return LifecycleLog.shared
        #endif
    }

    var lifecycleProject: String? { recordsLifecycle ? root?.standardizedFileURL.path : nil }
}
