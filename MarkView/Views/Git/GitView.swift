import SwiftUI

/// Git tab — status, stage, commit, push/pull, history
struct GitView: View {
    @Environment(\.palette) var palette
    @ObservedObject var git: GitClient
    let flow: FeatureFlowCoordinator
    let codeXRay: CodeAndXRayCoordinator
    let requests: WindowRequests
    /// The window's commands the tab issues: showing a file of the repository in a tab, and opening another working copy as the project.
    let openFile: (URL) -> Void
    let openFolder: (URL) -> Void
    @State var commitMessage = ""
    @State var selectedFile: String?
    @State var diffText = ""
    @State var filter = ""
    @State var collapsed: Set<GitStatusGroup> = []
    /// Height of the status rows: the list takes what it needs, up to 260 points.
    @State var listHeight: CGFloat = 0
    @State var localSection = 0
    @State var selectedCommit: GitClient.GitCommit?
    @State var commitFiles: [String] = []
    @State var selectedCommitFile: String?
    @State var historyDiff = ""
    @State var historySearch = ""
    /// The diff the status list asks for; the `.task` that follows it ends the read before it and ends with the view.
    @State var diffRequest: DiffRequest?

    struct DiffRequest: Equatable {
        let id = UUID()
        let selection: String
        let path: String
        let staged: Bool
        let untracked: Bool
    }
    /// GitHub sections, shown only when the integration is on and the folder is on GitHub.
    @ObservedObject var gitHub: GitHubStore
    /// This window's Git section (BUG-004: not shared between windows).
    @ObservedObject var layout: PanelLayout

    /// The window's coordinators that act on what the tab shows.
    struct Coordinators {
        let flow: FeatureFlowCoordinator
        let codeXRay: CodeAndXRayCoordinator
    }

    /// Takes the parts of the window the tab uses and the window's commands (`nil` outside a window: they do nothing).
    init(git: GitClient, coordinators: Coordinators, requests: WindowRequests, layout: PanelLayout, window: (any WindowCommands)?) {
        self.git = git
        flow = coordinators.flow
        codeXRay = coordinators.codeXRay
        self.requests = requests
        gitHub = coordinators.flow.gitHub
        self.layout = layout
        openFile = { [weak window] in window?.openFile($0) }
        openFolder = { [weak window] in window?.openFolder($0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            if !git.isGitRepo {
                noRepoView
            } else {
                repository
            }
        }
        .background(palette.bgSidebar)
        .onAppear { git.startRefresh() }
        .task(id: diffRequest) { await loadDiff() }
        .onChange(of: git.lastCommit) { receipt in
            // The bar clears its draft once the commit it started is made, unless the person has typed something else meanwhile.
            if receipt?.message == commitMessage { commitMessage = "" }
        }
        .onChange(of: git.branch) { _ in resetSelection() }
    }

    @ViewBuilder
    private var repository: some View {
        // Branch header
        branchHeader
        progressLine

        if gitHub.isAvailable {
            GitHubSectionPicker(gitHub: gitHub, section: $layout.gitSection)
            Divider().background(palette.border)
            gitHubSection
        } else {
            localChanges
        }
    }

    @ViewBuilder
    private var gitHubSection: some View {
        switch layout.gitSection {
        case .changes: localChanges
        case .pullRequests: GitHubPullRequestsView(gitHub: gitHub, flow: flow, codeXRay: codeXRay, gitClient: git)
        case .issues: GitHubIssuesView(gitHub: gitHub, flow: flow)
        case .actions: GitHubActionsView(gitHub: gitHub, flow: flow, openFile: { openFile($0) })
        }
    }

    /// What was selected belongs to the branch that is gone.
    private func resetSelection() {
        selectedCommit = nil
        selectedCommitFile = nil
        commitFiles = []
        historyDiff = ""
        selectedFile = nil
        diffText = ""
    }

    /// Give changes and history their own space instead of squeezing both into the sidebar.
    private var localChanges: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                sectionPicker
                if localSection == 0 {
                    changesPane(wide: geometry.size.width > 700)
                } else {
                    historyView(wide: geometry.size.width > 700)
                }
            }
        }
    }

    private var sectionPicker: some View {
        Picker("", selection: $localSection) {
            Text("Changes").tag(0)
            Text("History").tag(1)
        }
        .pickerStyle(.segmented).labelsHidden().padding(8)
    }

    @ViewBuilder
    private func changesPane(wide: Bool) -> some View {
        if wide {
            HSplitView {
                changesList.frame(minWidth: 260, idealWidth: 350, maxWidth: 450)
                diffPane
            }
        } else {
            narrowChanges
        }
    }

    @ViewBuilder
    private var diffPane: some View {
        if diffText.isEmpty {
            Text("Select a changed file to review its diff")
                .foregroundColor(palette.textDim).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            diffView.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var narrowChanges: some View {
        VStack(spacing: 0) {
            changedFilesView
            if !diffText.isEmpty { diffView }
            Spacer(minLength: 0)
            Divider().background(palette.border)
            commitBar
        }
    }

    private var changesList: some View {
        VStack(spacing: 0) {
            changedFilesView
            Spacer(minLength: 0)
            Divider().background(palette.border)
            commitBar
        }
    }

    /// What is running right now: a Git operation, or GitHub loading its lists. Without it a slow
    /// network call looks like nothing happened.
    private var progressText: String? {
        if let activity = git.activity { return activity }
        guard gitHub.isAvailable else { return nil }
        switch layout.gitSection {
        case .pullRequests where gitHub.loadingPRs: return "Loading pull requests from GitHub…"
        case .issues where gitHub.loadingIssues: return "Loading issues from GitHub…"
        case .actions where gitHub.loadingRuns: return "Loading workflow runs from GitHub…"
        default: return nil
        }
    }

    @ViewBuilder private var progressLine: some View {
        if let text = progressText {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 14, height: 14)
                    Text(text).uiFont(size: 10).foregroundColor(palette.text)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10).padding(.vertical, 4)
                ProgressView().progressViewStyle(.linear).controlSize(.mini).tint(palette.blue)
            }
            .background(palette.bgInput)
        }
    }

    // MARK: - No Repo

    private var noRepoView: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "arrow.triangle.branch").uiFont(size: 24).foregroundColor(palette.textDim)
            Text("Not a Git repository").uiFont(size: 12).foregroundColor(palette.textDim)
            Button("Initialize Git Repo") { git.startInit() }
            .buttonStyle(.borderedProminent).tint(palette.blue)
            Spacer()
        }.frame(maxWidth: .infinity)
    }

    // MARK: - Branch

    private var branchHeader: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.triangle.branch").uiFont(size: 10).foregroundColor(palette.blue)
            GitBranchMenu(git: git, flow: flow, codeXRay: codeXRay, openFolder: { openFolder($0) })
            if gitHub.isAvailable {
                GitHubBranchStatus(gitHub: gitHub) {
                    gitHub.runBranch = git.branch
                    layout.gitSection = .actions
                }
            }
            Spacer()
            if !gitHub.isAvailable {
                // Not connected (no GitHub remote, or the integration is off): create or connect
                // a repository and publish (REQ-003).
                Button(action: { requests.gitHubPublishRequested = true }) {
                    Image(systemName: "icloud.and.arrow.up").uiFont(size: 10).foregroundColor(palette.textDim)
                }.buttonStyle(.plain).help("Publish to GitHub…")
            }
            if git.isOperating {
                ProgressView().scaleEffect(0.4)
            }
            Button(action: { git.startRefresh() }) {
                Image(systemName: "arrow.clockwise").uiFont(size: 10).foregroundColor(palette.textDim)
            }.buttonStyle(.plain)
            Button(action: { git.startPull() }) {
                Image(systemName: "arrow.down.circle").uiFont(size: 10).foregroundColor(palette.textDim)
            }.buttonStyle(.plain).help("Pull")
            Button(action: { git.startPush() }) {
                Image(systemName: "arrow.up.circle").uiFont(size: 10).foregroundColor(palette.textDim)
            }.buttonStyle(.plain).help("Push")
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(palette.bgActive)
    }

    // MARK: - Helpers

    func openFile(_ relativePath: String) {
        guard let root = git.workingDirectory else { return }
        openFile(root.appendingPathComponent(relativePath))
    }

    /// Reads the diff of the file the list selected; a newer request, or the end of the view, ends the read.
    private func loadDiff() async {
        guard let request = diffRequest else { return }
        let diff = request.untracked ? await git.untrackedDiff(file: request.path)
                                     : await git.diff(file: request.path, staged: request.staged)
        guard !Task.isCancelled, selectedFile == request.selection else { return }
        diffText = diff.isEmpty ? "No text diff available." : diff
    }
}
