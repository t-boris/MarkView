import SwiftUI

// MARK: - Branch Menu

/// The current branch as a menu: switch to a local or remote branch, or create a new one.
struct GitBranchMenu: View {
    @Environment(\.palette) private var palette
    @ObservedObject var git: GitClient
    let flow: FeatureFlowCoordinator
    let codeXRay: CodeAndXRayCoordinator
    /// Opens another working copy of the repository as the window's project; the window's command.
    let openFolder: (URL) -> Void
    var fontSize: CGFloat = 11
    @State private var creating = false
    @State private var choosing = false
    @State private var branchSearch = ""

    init(git: GitClient, flow: FeatureFlowCoordinator, codeXRay: CodeAndXRayCoordinator, openFolder: @escaping (URL) -> Void,
         fontSize: CGFloat = 11) {
        self.git = git
        self.flow = flow
        self.codeXRay = codeXRay
        self.openFolder = openFolder
        self.fontSize = fontSize
    }

    var body: some View {
        HStack(spacing: 5) {
            menu
            if git.worktrees.count > 1 {
                Text("+\(git.worktrees.count - 1) copies").uiFont(size: fontSize - 2).foregroundColor(palette.textDim)
                    .help("Other working copies of this repository (worktrees), each on its own branch: open the branch menu to see them.")
            }
        }
    }

    private var menu: some View {
        Button { choosing.toggle() } label: {
            HStack(spacing: 3) {
                Text(git.branch).uiFont(size: fontSize, weight: .semibold).lineLimit(1)
                Image(systemName: "chevron.down").uiFont(size: fontSize - 3, weight: .semibold)
            }
        }
        .buttonStyle(.plain).disabled(git.isOperating)
        .help("Find, switch, create or compare branches")
        .popover(isPresented: $choosing, arrowEdge: .bottom) { chooser }
        .sheet(isPresented: $creating) {
            GitNewBranchForm(git: git) { name, base in
                creating = false
                git.startBranchOperation { await flow.createBranch(name, from: base) }
            }
        }
        .alert("Branch", isPresented: Binding(get: { git.branchFailure != nil }, set: { if !$0 { git.dismissBranchFailure() } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(git.branchFailure ?? "") }
    }

    /// The popover: find and switch a branch, create one, compare, or open another working copy.
    private var chooser: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Branches").uiFont(.headline)
            TextField("Find a branch", text: $branchSearch).textFieldStyle(.roundedBorder)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    branchRows(git.localBranches, heading: "Local")
                    branchRows(git.remoteBranches, heading: "Remote")
                }
            }.frame(height: 240)
            Divider()
            chooserActions
        }.padding(12).frame(width: 320)
    }

    private var chooserActions: some View {
        HStack {
            Button("New Branch…") { choosing = false; creating = true }
            Menu("Compare") {
                Menu("This branch with…") { compareList(reverse: false) }
                Menu("What another branch adds…") { compareList(reverse: true) }
            }
            if !git.worktrees.isEmpty {
                workingCopiesMenu
            }
        }.controlSize(.small)
    }

    private var workingCopiesMenu: some View {
        Menu("Working Copies") {
            ForEach(git.worktrees) { copy in
                Button(copy.branchLabel + " — " + copy.folderName) { open(copy.path) }
                    .disabled(sameFolder(copy.path) || copy.isBare)
            }
        }
    }

    private func open(_ path: String) {
        choosing = false
        openFolder(URL(fileURLWithPath: path))
    }

    @ViewBuilder private func branchRows(_ branches: [String], heading: String) -> some View {
        let matches = branches.filter { branchSearch.isEmpty || $0.localizedCaseInsensitiveContains(branchSearch) }
        if !matches.isEmpty {
            Text(heading).uiFont(size: 10, weight: .bold).foregroundColor(palette.textDim).padding(.top, 4)
            ForEach(matches, id: \.self) { name in
                branchRow(name)
            }
        }
    }

    private func branchRow(_ name: String) -> some View {
        let elsewhere = git.worktrees.first { $0.branch == name && !sameFolder($0.path) }
        return Button {
            pick(name, elsewhere: elsewhere?.path)
        } label: {
            HStack {
                Image(systemName: name == git.branch ? "checkmark" : "arrow.triangle.branch")
                    .frame(width: 15)
                Text(name).lineLimit(1).truncationMode(.middle)
                Spacer()
                if let elsewhere { Text(elsewhere.folderName).foregroundColor(palette.textDim) }
            }.padding(4).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(name == git.branch)
    }

    /// A branch checked out in another working copy opens that copy; any other one is switched to.
    private func pick(_ name: String, elsewhere path: String?) {
        choosing = false
        if let path { openFolder(URL(fileURLWithPath: path)) }
        else { git.startBranchOperation { await flow.switchBranch(name) } }
    }

    private func sameFolder(_ path: String) -> Bool {
        guard let open = git.workingDirectory else { return false }
        return open.resolvingSymlinksInPath().path == URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    /// The other branches to compare with, local first, then remote ones (opened in the PR X-Ray).
    @ViewBuilder
    private func compareList(reverse: Bool) -> some View {
        let others = git.localBranches.filter { $0 != git.branch }
        ForEach(others, id: \.self) { name in
            Button(name) { codeXRay.compareBranch(name, reverse: reverse) }
        }
        if !git.remoteBranches.isEmpty {
            remoteCompareMenu(reverse: reverse)
        }
        if others.isEmpty && git.remoteBranches.isEmpty { Text("No other branches") }
    }

    private func remoteCompareMenu(reverse: Bool) -> some View {
        Menu("Remote Branches") {
            ForEach(git.remoteBranches, id: \.self) { name in
                Button(name) { codeXRay.compareBranch(name, reverse: reverse) }
            }
        }
    }
}

/// Name and starting point of a new branch; the branch is checked out once created.
private struct GitNewBranchForm: View {
    @Environment(\.palette) private var palette
    @ObservedObject var git: GitClient
    let create: (_ name: String, _ base: String?) -> Void
    @State private var name = ""
    /// Empty means the current commit.
    @State private var base = ""

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }
    private var exists: Bool { git.localBranches.contains(trimmed) }
    private var canCreate: Bool { GitClient.isPlausibleBranchName(trimmed) && !exists }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("New Branch").uiFont(.headline)
            TextField("feat/my-change", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit { if canCreate { submit() } }
            if exists {
                Text("A branch with this name already exists.").uiFont(.caption).foregroundColor(palette.textDim)
            } else if !trimmed.isEmpty && !canCreate {
                Text("Not a valid branch name.").uiFont(.caption).foregroundColor(palette.textDim)
            }
            Picker("From", selection: $base) {
                Text("Current (\(git.branch))").tag("")
                ForEach(git.localBranches.filter { $0 != git.branch }, id: \.self) { Text($0).tag($0) }
                ForEach(git.remoteBranches, id: \.self) { Text($0).tag($0) }
            }
            HStack {
                Spacer()
                Button("Create and Switch", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canCreate)
            }
        }
        .padding(14)
        .frame(width: 300)
    }

    private func submit() { create(trimmed, base.isEmpty ? nil : base) }
}
