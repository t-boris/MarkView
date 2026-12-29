import Combine
import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// What the feature flow needs of the window's tabs (`AR-14` step 9): the tab the person looks at, a file shown, the tab of a GitHub item,
/// and the open tabs taking what changed on disk. `WorkspaceManager` conforms.
@MainActor
protocol FeatureFlowTabs: AnyObject {
    /// The tab the person is looking at; nil on the Welcome tab.
    var activeTab: OpenTab? { get }
    /// Shows `url` in a tab of the window.
    func openFile(_ url: URL)
    /// Shows `url` in the tab of `previous` when that tab holds no unsaved changes, else as `openFile(_:)` does.
    func openFile(_ url: URL, inPlaceOf previous: URL?)
    /// Shows the tab of a GitHub issue, pull request or workflow run of the project at `root`, or returns to it.
    func showGitHubTab(_ item: GitHubItem, root: URL)
    /// Shows a local HTML file rendered, in a browser tab of the window.
    func openHTML(_ url: URL)
    /// Open tabs take the text of files that changed on disk (after a branch switch, or what an assistant wrote).
    func reloadChangedOpenFiles(all: Bool) async
}

/// The parts of the window that feed its feature flow or take work from it: the folder's Git client and the research maps.
@MainActor
struct FeatureFlowSources {
    let gitClient: GitClient
    let research: ResearchMapController
}

/// The feature flow of one window (`AR-14` step 9): the feature workspaces and the folder's GitHub repository that feed it, the intake
/// that starts a feature, a bug or a research, "Implement with AI" and "Fix with AI" with the hand-off that marks the issue, the batch of
/// bugs, and what GitHub offers the AI (an issue to start on, a failed run, a pull request to check out). It owns the stores of that flow
/// (`features`, `gitHub`, `bugBatch`) and what is wired between them and the folder's Git client. The status of an issue changes only
/// through the lifecycle of `features` (`IssueLifecycleCoordinator`); this object decides when a hand-off counts as a start.
///
/// The open project is read through `ProjectProviding`, the assistants are reached through `AssistantProviding` and `AssistantPrompting` and the tabs through
/// `FeatureFlowTabs`; the window's panels and sheet requests are the window's own state objects. Work it starts is in its own `TaskBag`:
/// cancelled when the folder switches (`reset`) and when the window closes (`close`).
@MainActor
final class FeatureFlowCoordinator: ObservableObject {
    /// Feature workspaces of the folder (docs/features/<slug>/…).
    let features: FeatureStore
    /// Pull requests, issues and Actions of the folder's GitHub repository.
    let gitHub: GitHubStore
    /// This window's bug basket for batch Fix with AI (issue #31); a new folder empties it.
    private(set) lazy var bugBatch = BugBatch(store: features)

    let project: any ProjectProviding
    let assistants: any AssistantProviding & AssistantPrompting
    /// The window, held weakly as the other coordinators hold theirs: it owns this coordinator, so a strong hold would keep a
    /// closed window alive (BUG-138).
    weak var tabs: (any FeatureFlowTabs)?
    let requests: WindowRequests
    let layout: PanelLayout
    let chrome: WindowChrome
    let gitClient: GitClient
    let research: ResearchMapController
    /// The coordinator's own one-off background work (`AR-19`).
    let tasks = TaskBag()
    /// What the assistant makes behind the window from the intake sheet, and what it could not make (kept, with the person's text
    /// and files, until it is opened again or dismissed). Changed by the intake only (`FeatureFlowCoordinator+Intake`).
    @Published var makings: [IntakeMaking] = []

    /// Folder the GitHub integration works in (folders only, never a single file).
    private var gitHubRoot: URL?
    /// Watches the Settings switch (every window follows it).
    private var gitHubSettingObserver: SettingsObserver?
    /// What follows the folder's repository: the Git client's branch reaches GitHub, and each poll reaches the lifecycle of the features.
    private var branchFollower: AnyCancellable?
    private var pollFollower: AnyCancellable?

    init(project: any ProjectProviding, assistants: any AssistantProviding & AssistantPrompting, tabs: any FeatureFlowTabs,
         panels: WindowPanels, sources: FeatureFlowSources) {
        self.project = project
        self.assistants = assistants
        self.tabs = tabs
        requests = panels.requests
        layout = panels.layout
        chrome = panels.chrome
        gitClient = sources.gitClient
        research = sources.research
        let gitHub = GitHubStore()
        self.gitHub = gitHub
        features = FeatureStore(gitHub: gitHub)
    }

    // MARK: - Folder and window

    /// Feature workspaces of a folder, and the folder's GitHub repository when the integration is turned on in Settings.
    func setUp(at root: URL) {
        setUpGitHub(at: root)
        let newFolder = features.root != root
        features.setup(root: root)
        if newFolder { bugBatch.reset() }
        features.assistant.project = project
    }

    /// Find the folder's GitHub repository and follow the current branch's CI, only when the integration is turned on in Settings
    /// (MarkView stays a plain viewer otherwise).
    private func setUpGitHub(at root: URL) {
        gitHubRoot = root
        branchFollower = gitClient.branchReports.sink { [weak self] branch in self?.gitHub.branchChanged(branch) }
        pollFollower = gitHub.polls.sink { [weak self] client in self?.features.syncLifecycle(with: client) }
        if gitHubSettingObserver == nil {
            // The Settings switch is one for every window: a change of its value looks again at it.
            gitHubSettingObserver = SettingsObserver([Setting.gitHubEnabled.erased]) { [weak self] in
                MainActor.assumeIsolated { self?.gitHubSettingChanged() }
            }
        }
        gitHubSettingChanged()
    }

    /// Start or stop the integration for the open folder, as the Settings switch says.
    private func gitHubSettingChanged() {
        if GitHubSettings.enabled, let root = gitHubRoot {
            gitHub.setup(root: root)
            if !gitClient.branch.isEmpty { gitHub.branchChanged(gitClient.branch) }
        } else {
            gitHub.reset()
        }
    }

    /// The folder closes: the work started for it stops and the stores start over.
    func reset() {
        tasks.cancelAll()
        makings = []
        gitHubRoot = nil
        gitHub.reset()
        features.reset()
    }

    /// Another folder opens in the window: work started for the old one stops. The stores are set up for the new folder by `setUp`.
    func cancelWork() {
        tasks.cancelAll()
    }

    /// The window closes: nothing started here keeps running and the Settings switch is no longer watched.
    func close() {
        gitHubSettingObserver = nil
        reset()
    }

    // MARK: - Showing a feature

    /// Shows `url` in a tab of the window: the document that a feature, a bug, an object or an issue row points at.
    func open(_ url: URL) {
        tabs?.openFile(url)
    }

    /// Shows `url` in the tab of `previous`, a step from one feature to the next (the open feature's Previous and Next): one tab
    /// follows the steps instead of one tab per feature, unless `previous` holds unsaved changes.
    func open(_ url: URL, inPlaceOf previous: URL?) {
        tabs?.openFile(url, inPlaceOf: previous)
    }

    /// Keep the selected task visible beside its documents in the right column.
    func showFeatureContext(_ slug: String?) {
        if let slug {
            features.activeSlug = slug
            layout.issuesFeature = slug
        }
        layout.navigatorTab = .feature
        chrome.showTOC = true
        chrome.terminalVisible = true
    }

    /// Opens feature `slug` in the Feature panel at `stage`, with its documents beside it.
    func showFeature(_ slug: String, stage: FeatureStage) {
        features.activeSlug = slug
        layout.leftPanel = "issues"
        layout.issuesFeature = slug
        layout.featureStage = stage
        chrome.showTOC = true
        chrome.showFileTree = true
        layout.navigatorTab = .feature
    }

    /// The project a new-project flow created is open: show it with its specification in front, the Issues list on it and the overview
    /// in the editor (DEC-023).
    func showCreatedProject(_ root: URL, specification slug: String) {
        features.activeSlug = slug
        layout.leftPanel = "issues"
        layout.issuesFeature = slug
        layout.featureStage = .explore
        chrome.showTOC = true
        chrome.showFileTree = true
        layout.navigatorTab = .feature
        tabs?.openFile(root.appendingPathComponent(FeatureStore.folderName).appendingPathComponent(slug).appendingPathComponent("overview.md"))
    }

    /// A feature was written by the app itself (the prototype hand-off): open it at its Build stage, ready for "Implement with AI", with
    /// its overview in the editor. Nothing starts by itself.
    func featureWritten(_ slug: String, overview: URL) {
        showFeature(slug, stage: .build)
        project.refreshFileTree()
        tabs?.openFile(overview)
    }

    /// An intake made something behind the window: the right panel opens on it, also when it was closed. A feature leaves the left
    /// panel and the editor's document as they are, because the person may be at work there; the Issues list has it chosen for when
    /// it is looked at. A bug is shown by the panel only while its report is the open document, so the report opens.
    func intakeFinished(_ kind: IntakeKind, outcome: FeatureAssistant.IntakeOutcome) {
        project.refreshFileTree()
        showFeatureContext(outcome.feature)
        if outcome.feature != nil {
            layout.featureStage = kind == .quickFeature ? .build : .explore
        } else if let file = outcome.file {
            tabs?.openFile(file)
        }
    }

    /// A contextual action on text selected in the editor: the answer (or the created
    /// requirement / decision / question) appears in the right panel's Feature tab.
    func runFeatureAction(_ name: String, text: String, question: String) {
        // A comment on a research document: the AI revises that section (DEC-017).
        if name == "comment" {
            guard let tab = tabs?.activeTab, tab.isFileBacked, project.root != nil else { return }
            let url = tab.url
            research.jobs.comment(on: text, comment: question, in: url)
            return
        }
        guard let action = FeatureAction(rawValue: name) else { return }
        guard project.root != nil else { return }
        let url = tabs?.activeTab?.url
        let located = url.flatMap { features.locate($0) }
        let slug = located?.feature.slug ?? features.active?.slug
        let document = url.map { features.relativePath($0) }
        chrome.showTOC = true
        layout.navigatorTab = .feature
        tasks.store(Task { [weak self] in
            await self?.features.assistant.perform(action, selection: text, document: document, question: question, feature: slug)
        }, for: "featureAction:" + UUID().uuidString)
    }

    /// The specification hand-off the window offers to resume: its linked files that are still in the project open beside it.
    func resumeHandoff(slug: String, title: String, linkedFiles: [String]) {
        guard let root = features.root else { return }
        tasks.store(Task { [weak self] in
            let checked = await Self.checkLinkedFiles(linkedFiles, under: root)
            guard let self, !Task.isCancelled, self.features.root == root else { return }
            self.requests.handoffResume = HandoffResume(slug: slug, title: title,
                                                        linkedFiles: linkedFiles, missingFiles: checked.missing)
            for url in checked.available { self.tabs?.openFile(url) }
            self.layout.workspaceArea = .files
        }, for: "resumeHandoff:" + slug)
    }

    /// Which of a hand-off's linked files are regular files inside `root` (a link that resolves outside it, an absolute path or a
    /// `..` segment counts as missing). Reads the disk off the main actor.
    private nonisolated static func checkLinkedFiles(_ linkedFiles: [String], under root: URL) async -> (available: [URL], missing: [String]) {
        let base = root.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        var available: [URL] = []
        var missing: [String] = []
        for path in linkedFiles {
            let parts = path.split(separator: "/", omittingEmptySubsequences: false)
            guard !path.hasPrefix("/"), !parts.isEmpty,
                  parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
                missing.append(path)
                continue
            }
            let url = root.appendingPathComponent(path).resolvingSymlinksInPath().standardizedFileURL
            guard url.path.hasPrefix(base),
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                missing.append(path)
                continue
            }
            available.append(url)
        }
        return (available, missing)
    }

    // MARK: - GitHub

    /// Turn MarkView's GitHub integration on (a Settings switch for every window, DEC-020) and look for `slug` in this folder again. Nil
    /// when found, else why not.
    func activateGitHub(expecting slug: String, in folder: URL) async -> String? {
        // Right after bootstrap the folder may still be opening in this window.
        for _ in 0..<40 where project.root?.standardizedFileURL != folder.standardizedFileURL {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        guard let root = project.root, root.standardizedFileURL == folder.standardizedFileURL else {
            return "This window does not show \(folder.lastPathComponent) any more. Open it and use File › Publish to GitHub… to finish."
        }
        if !GitHubSettings.enabled { Settings.standard.set(true, for: Setting.gitHubEnabled) }
        // The remote was added after the folder opened: detect again.
        gitHub.reset()
        gitHubRoot = root
        gitHubSettingChanged()
        for _ in 0..<40 {
            if gitHub.repos.contains(where: { $0.slug.lowercased() == slug.lowercased() }) { return nil }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        return gitHub.lastError ?? "MarkView did not find \(slug) among this folder's remotes."
    }
}
