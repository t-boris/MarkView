import AppKit
import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// What the tools' tabs need of the window beyond its parts: the window itself, a file opened the way the window opens files, and the
/// feature panel shown beside a document. `WorkspaceManager` is the one implementation.
@MainActor
protocol ToolTabsWindow: AnyObject {
    /// The window this workspace is shown in; nil before its view has one.
    var hostWindow: NSWindow? { get }
    func openFile(_ url: URL)
    func showFeatureContext(_ slug: String?)
    func showAIConsole()
    /// "Implement with AI" handed to the assistant terminal with the checklist (the Cockpit's direct-handoff fallback, REQ-001).
    func startImplementation(_ url: URL, done: DefinitionOfDone)
}

/// What the tools take from the window's feature flow.
@MainActor
struct ToolTabsFlow {
    let features: FeatureStore
    /// The repository the window's GitHub integration works with, read when it is needed.
    let gitHubRepo: () -> GitHubRepo?
    let git: ToolTabsGit
}

/// What a tool that commits beside the working tree takes from the window (UI Studio's pull request, DEC-018).
@MainActor
struct ToolTabsGit {
    /// The GitHub repository the window pushes to, while the GitHub integration is on and its account is known; nil otherwise.
    let pushRepository: () -> GitHubRepo?
    /// A tool moved a branch of the repository: the Git panel looks again.
    let branchesChanged: () -> Void
}

/// Opens the tabs of the tools of `ToolRegistry` in one window (`AR-14` step 10, `AR-31`): the tool's tab is shown, or built once, and
/// the tool's own store is wired to the project the window has open. The router owns the objects of the tools that have state or
/// behaviour of their own (`DeploymentsHost`, `DiscussionsHost`, the studios), builds the ones that are not always needed on first
/// use, and tells them when the folder opens or closes and when the window ends. The window holds the router and no tool of its own.
/// A new tool is one `ToolDescriptor`, one view in `ToolTabViews` and, when it needs wiring, one entry of `opener(for:)`.
@MainActor
final class ToolTabsRouter: ToolOpening {
    private unowned let window: any ToolTabsWindow
    private let project: any ProjectProviding
    private let tabs: TabsController
    private let layout: PanelLayout
    private let chrome: WindowChrome
    private let requests: WindowRequests
    let features: FeatureStore
    private let terminals: any AssistantProviding & AssistantPrompting
    private let tasks = TaskBag()
    /// The repository the window's GitHub integration works with (the Audit lists its pull requests).
    private let gitHubRepo: () -> GitHubRepo?
    private let git: ToolTabsGit

    /// Where the project runs and how each place is doing (the Deployments tab), and the assistant questions about it.
    private(set) lazy var deployments = DeploymentsHost(project: project, assistants: terminals, showTab: { [weak self] in self?.open(.deployments) })
    /// Questions asked before there is a feature, answered as pages (the Discussions tab).
    private(set) lazy var discussions = DiscussionsHost(project: project, showTab: { [weak self] in self?.open(.discussions) })
    /// The project's presentations and the one being read (the Presentations tab).
    private(set) lazy var presentations = PresentationsHost(project: project)
    /// The measurements of the project and its last audit run (the Audit tab).
    private(set) lazy var audit = AuditHost(project: project, features: features, assistants: terminals, gitHubRepo: gitHubRepo,
                                            open: { [weak self] url in self?.window.openFile(url) })
    /// What the assistants used for this project and for all of them, read from the usage ledger (the AI Usage tab).
    private(set) lazy var usage = UsageScreenModel(ledger: AssistantUsage.ledger, intake: .shared, directory: usageTasks)
    /// The state of the Workflow tab: the draft being edited survives a switch to another tab.
    let workflowEditor = WorkflowEditorModel()
    /// End-to-End QA: the scenarios of the project and the one being edited.
    let qa = QAModel()
    private(set) lazy var uiStudio = UIStudioHost(project: project, tabs: tabs, features: features, git: git, window: window)
    private lazy var cockpit = CockpitHost(window: window, tabs: tabs, tools: self,
                                           services: CockpitServices(qa: qa, features: features, assistants: terminals))
    /// The prototypes of the project and the creator sheet (Prototype Studio).
    private(set) lazy var prototypes = PrototypeStudioHost(
        project: project, surface: WindowSurface(tabs: tabs, panels: WindowPanels(layout: layout, chrome: chrome, requests: requests)),
        tools: self)

    init(window: any ToolTabsWindow, project: any ProjectProviding, surface: WindowSurface, flow: ToolTabsFlow,
         assistants: any AssistantProviding & AssistantPrompting) {
        self.window = window
        self.gitHubRepo = flow.gitHubRepo
        self.git = flow.git
        self.project = project
        tabs = surface.tabs
        layout = surface.panels.layout
        chrome = surface.panels.chrome
        requests = surface.panels.requests
        self.features = flow.features
        self.terminals = assistants
        qa.assistants = assistants
    }

    /// "Implement with AI" chose Cockpit: the feature's draft opens in the Cockpit and its plan is prepared (REQ-001).
    func prepareCockpitImplementation(_ feature: CockpitFeatureContext, goal: String) {
        open(.cockpit)
        cockpit.prepareImplementation(feature, goal: goal)
    }

    /// Opens the QA tool tab and selects the scenario with `id` (`DEC-002`), waiting for a fresh reload when needed.
    func openQAScenario(_ id: String) {
        guard !id.isEmpty, QAStore.safeID(id) == id, project.root != nil else { return }
        open(.qa)
        tasks.cancel(key: "open-qa-scenario")
        if qa.scenarios.contains(where: { $0.id == id }) {
            qa.open(id)
            return
        }
        qa.reload()
        tasks.store(Task { [weak self] in
            for _ in 0..<100 {
                try? await Task.sleep(nanoseconds: 50_000_000)
                guard !Task.isCancelled, let self else { return }
                if self.qa.scenarios.contains(where: { $0.id == id }) {
                    self.qa.open(id)
                    return
                }
            }
        }, for: "open-qa-scenario")
    }

    /// What the AI Usage screen takes from the window: the names of the project's features, bugs, scenarios and Cockpit runs,
    /// how one of them is shown, and what a chat can be filed under.
    private var usageTasks: UsageTaskDirectory {
        UsageTaskDirectory(
            title: { [features, qa] task in
                switch task.kind {
                case UsageTask.Kind.feature: return features.feature(task.id)?.title
                case UsageTask.Kind.bug: return features.bugs.first { $0.key == task.id }.map { $0.key + " · " + $0.title }
                case UsageTask.Kind.qa: return qa.scenarios.first { $0.id == task.id }?.title
                default: return nil
                }
            },
            runTitles: { [project] in
                guard let root = project.root else { return [:] }
                return await Task.detached { CockpitRunStore.titles(root: root) }.value
            },
            open: { [weak self] task in self?.show(task) },
            assignable: { [features] in
                let workflow = features.lifecycle.workflow
                func rank(_ kind: IssueKind, _ status: String) -> Int {
                    let status = IssueStatus.normalize(status)
                    return workflow.isActive(kind, status) ? 0 : (workflow.isFinished(kind, status) ? 2 : 1)
                }
                func note(_ kind: IssueKind, _ name: String, _ status: String) -> String {
                    name + " · " + (workflow.lifecycle(kind).status(status)?.title ?? FeatureVocabulary.label(status))
                }
                let all = features.features.map {
                    (rank(.feature, $0.status), UsageAssignable(task: .feature($0.slug), title: $0.title, note: note(.feature, "Feature", $0.status)))
                } + features.bugs.map {
                    (rank(.bug, $0.status),
                     UsageAssignable(task: .bug($0.key), title: $0.key + " · " + $0.title, note: note(.bug, "Bug", $0.status)))
                }
                return all.enumerated().sorted { ($0.element.0, $0.offset) < ($1.element.0, $1.offset) }.map(\.element.1)
            })
    }

    /// Opens the AI Usage tool at the whole of one task of this project: the line on a feature or a bug asks for it.
    func showUsage(of task: UsageTask) {
        usage.show(task)
        open(.aiUsage)
    }

    /// Shows a task the AI Usage screen names: the feature beside its overview, the bug's record, the scenario, the run.
    private func show(_ task: UsageTask) {
        switch task.kind {
        case UsageTask.Kind.feature:
            guard let feature = features.feature(task.id) else { return }
            window.showFeatureContext(feature.slug)
            if let document = feature.isStructured ? feature.overviewURL : feature.documents.first { window.openFile(document) }
        case UsageTask.Kind.bug:
            if let bug = features.bugs.first(where: { $0.key == task.id }) { window.openFile(bug.url) }
        case UsageTask.Kind.qa:
            openQAScenario(task.id)
        case UsageTask.Kind.cockpit:
            guard let root = project.root else { return }
            open(.cockpit)
            NotificationCenter.default.post(name: .cockpitNoticeOpened, object: nil,
                                            userInfo: ["cockpitRoot": root.path, "cockpitRunID": task.id])
        default:
            break
        }
    }

    /// What opening the tool does beyond showing its tab. Every tool of the registry that is not listed opens as a plain `.tool` tab.
    private func opener(for id: ToolID) -> ToolOpener {
        switch id {
        case .deployments: return ToolOpener(prepare: { [unowned self] root in deployments.prepare(root) })
        case .discussions: return ToolOpener(prepare: { [unowned self] root in discussions.prepare(root) })
        case .audit: return ToolOpener(prepare: { [unowned self] root in audit.prepare(root) })
        case .presentations: return ToolOpener(prepare: { [unowned self] root in presentations.prepare(root) })
        case .aiUsage: return ToolOpener(prepare: { [unowned self] root in usage.prepare(root) })
        case .workflow: return ToolOpener(prepare: { [unowned self] _ in window.hostWindow?.makeKeyAndOrderFront(nil) })
        case .qa:
            return ToolOpener(prepare: { [unowned self] root in
                window.hostWindow?.makeKeyAndOrderFront(nil)
                qa.attach(root: root)
                if qa.run.bugFiler == nil { qa.run.bugFiler = QABugFiler(sink: QAFeatureStoreBugSink(store: features)) }
                qa.archive.bugFiler = qa.run.bugFiler
                // A run that a Cockpit result links is never deleted.
                qa.run.runLinks = CockpitRunLinks()
                qa.archive.runLinks = qa.run.runLinks
            })
        case .uiStudio: return uiStudio.opener
        case .cockpit: return cockpit.opener
        default: return ToolOpener()
        }
    }

    /// Opens the tab of a tool, or returns to it: a tool has one tab per window.
    func open(_ id: ToolID) {
        guard let root = project.root, let tool = ToolRegistry.shared.descriptor(for: id) else { return }
        let opener = opener(for: id)
        opener.prepare(root)
        layout.workspaceArea = .files
        chrome.showCenter = true
        if let index = tabs.openTabs.firstIndex(where: { $0.kind.toolID == id }) {
            tabs.activeTabIndex = index
            return
        }
        let tab: OpenTab
        if let makeTab = opener.makeTab {
            tab = makeTab(root, tool)
        } else {
            var plain = OpenTab(url: tool.sentinelURL(in: root), content: "", originalContent: "")
            plain.kind = .tool(id)
            tab = plain
        }
        tabs.appendTab(tab, activate: true)
        opener.opened(tab)
    }

    /// The folder finished opening: the stores that read it start over it, also when the tool's tab was never opened (agents use them).
    func projectOpened(_ root: URL) {
        deployments.projectOpened(root)
        discussions.projectOpened(root)
        audit.projectOpened(root)
        presentations.projectOpened(root)
        usage.prepare(root)
    }

    /// The window lets go of its folder: the stores forget it and the Cockpit ends its session for it.
    func projectClosed() {
        tasks.cancelAll()
        cockpit.projectClosed()
        deployments.projectClosed()
        discussions.projectClosed()
        audit.projectClosed()
        presentations.projectClosed()
        usage.projectClosed()
    }

    /// The window closes: the answers and records the tools started stop with it.
    func close() {
        tasks.cancelAll()
        discussions.close()
        audit.close()
        presentations.close()
        uiStudio.close()
        deployments.close()
    }
}
