import SwiftUI
import AppKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Settings

/// Settings → GitHub: the switch, the account `gh` uses, and how the integration behaves.
struct GitHubSettingsSection: View {
    @Environment(\.palette) private var palette
    @EnvironmentObject var flow: FeatureFlowCoordinator
    @EnvironmentObject var project: ProjectContext
    @AppStorage(Setting.gitHubEnabled) private var enabled: Bool
    @AppStorage(Setting.gitHubIdleInterval) private var idleInterval: Double
    @AppStorage(Setting.gitHubActiveInterval) private var activeInterval: Double
    @AppStorage(Setting.gitHubNotifyRuns) private var notify: Bool
    @AppStorage(Setting.gitHubAutoReview) private var autoReview: Bool
    @AppStorage(Setting.gitHubConfigDirectory) private var configDirectory: String
    @State private var account: GitHubClient.Account?
    @State private var accountError: String?
    @State private var checking = false
    /// Bumped to ask for a look at the account; the `.task` that follows it ends the look before it and ends with the view.
    @State private var accountRequest = 0

    var body: some View {
        GroupBox("GitHub") {
            VStack(alignment: .leading, spacing: 8) {
                enableToggle
                Text("Pull requests, issues and Actions in the Git tab, and GitHub actions in the PR X-Ray. Uses the GitHub CLI (gh) and its sign-in; off, MarkView never contacts GitHub.")
                    .uiFont(.caption).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
                if enabled {
                    enabledSettings
                }
            }
            .padding(8)
        }
        .task(id: accountRequest) { await readAccount() }
    }

    private var enableToggle: some View {
        Toggle("Enable GitHub integration", isOn: $enabled)
            .onChange(of: enabled) { _ in
                // Every window follows the setting itself (WorkspaceManager observes it).
                if enabled { checkAccount() }
            }
    }

    @ViewBuilder
    private var enabledSettings: some View {
        Divider()
        accountRow
        profileRow
        HStack {
            Text("Repository:").uiFont(.caption, weight: .bold)
            Text(repositoryText).uiFont(.caption).foregroundColor(palette.textDim)
        }
        intervalPickers
        Toggle("Notify when a run on my branches finishes", isOn: $notify)
        Toggle("Start the AI review when opening a pull request for review", isOn: $autoReview)
    }

    private var intervalPickers: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                idleIntervalPicker
                activeIntervalPicker
            }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 8) {
                idleIntervalPicker
                activeIntervalPicker
            }
        }
    }

    private var repositoryText: String {
        if let repo = flow.gitHub.selectedRepo {
            return repo.slug + (flow.gitHub.repos.count > 1 ? " (+ \(flow.gitHub.repos.count - 1) more)" : "")
        }
        return project.rootNode == nil ? "Open a folder with a GitHub remote." : "This folder has no GitHub remote."
    }

    private var idleIntervalPicker: some View {
        Picker("Check Actions every", selection: $idleInterval) {
            Text("1 min").tag(60.0); Text("5 min").tag(300.0); Text("15 min").tag(900.0)
        }.fixedSize()
    }

    private var activeIntervalPicker: some View {
        Picker("while running", selection: $activeInterval) {
            Text("15 s").tag(15.0); Text("30 s").tag(30.0); Text("1 min").tag(60.0)
        }.fixedSize()
    }

    private var accountRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Account:").uiFont(.caption, weight: .bold)
                if checking {
                    ProgressView().scaleEffect(0.5)
                } else if let account {
                    Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
                    Text(account.login + " (via gh)").uiFont(.caption)
                } else {
                    Image(systemName: "xmark.circle.fill").foregroundColor(.red)
                    Text(accountError ?? "Not signed in").uiFont(.caption).foregroundColor(palette.textDim).lineLimit(2)
                }
                Spacer()
                Button(account == nil ? "Sign In…" : "Switch Account…") {
                    GitHubSettingsSection.openLoginInTerminal(root: project.rootNode?.url)
                }
                Button("Check") { checkAccount() }
            }
            if let account {
                let missing = ["repo", "workflow"].filter { !account.scopes.contains($0) }
                Text("Scopes: " + (account.scopes.isEmpty ? "—" : account.scopes.joined(separator: ", ")))
                    .uiFont(.caption2).foregroundColor(palette.textDim)
                if !missing.isEmpty {
                    Text("Missing \(missing.joined(separator: ", ")): run `gh auth refresh -s \(missing.joined(separator: ","))` to run workflows and edit pull requests.")
                        .uiFont(.caption2).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// Which `gh` configuration this folder's requests use. Several GitHub accounts on one
    /// machine each keep their own, and a project picks one with a `.ghprofile` file.
    private var profileRow: some View {
        let profile = GitHubProfile.resolve(root: project.rootNode?.url)
        return VStack(alignment: .leading, spacing: 4) {
            profileHeader(source: profile.source)
            if let directory = profile.directory {
                Text(directory.path).uiFont(.caption2).foregroundColor(palette.textDim).lineLimit(1).truncationMode(.middle)
            } else {
                Text("gh uses its own configuration (~/.config/gh). Put a \(GitHubProfile.markerFile) file naming a profile under ~/.config/gh-profiles/ in the project, or choose a directory.")
                    .uiFont(.caption2).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func profileHeader(source: String) -> some View {
        HStack {
            Text("Profile:").uiFont(.caption, weight: .bold)
            Text(source).uiFont(.caption).foregroundColor(palette.textDim)
            Spacer()
            Button("Choose…") { chooseConfigDirectory() }
            if !configDirectory.isEmpty {
                Button("Use Folder's") { configDirectory = ""; checkAccount() }
            }
        }
    }

    private func chooseConfigDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose the GitHub CLI configuration directory (GH_CONFIG_DIR) for this account."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        configDirectory = url.path
        checkAccount()
    }

    private func checkAccount() { accountRequest += 1 }

    private func readAccount() async {
        guard enabled else { return }
        checking = true
        let root = project.rootNode?.url ?? URL(fileURLWithPath: NSHomeDirectory())
        do {
            let found = try await GitHubClient.account(root: root)
            guard !Task.isCancelled else { return }
            account = found
            accountError = nil
        } catch {
            guard !Task.isCancelled else { return }
            account = nil
            accountError = error.localizedDescription
        }
        checking = false
    }

    /// `gh auth login` in Terminal.app, like the AI CLIs' login (a `.command` file, no Apple Events).
    /// The folder's configuration directory is exported first, so the sign-in lands in the
    /// profile this project uses rather than in the default one.
    static func openLoginInTerminal(root: URL?) {
        guard let gh = GitHubClient.ghPath() else {
            gitHubShowError("GitHub CLI not found", "Install it with `brew install gh`, then sign in.")
            return
        }
        let profile = GitHubProfile.resolve(root: root)
        let configLine = profile.directory.map { "export GH_CONFIG_DIR=\"\($0.path)\"\nunset GITHUB_TOKEN" } ?? ""
        let body = """
            #!/bin/zsh
            export PATH="\(CLIToolLocator.subprocessPath(toolPath: gh))"
            \(configLine)
            echo "Signing in to GitHub (repo, workflow and read:org access)…"
            "\(gh)" auth login --web --git-protocol https --scopes repo,workflow,read:org
            echo
            echo "Done. You can close this window."

            """
        do {
            NSWorkspace.shared.open(try LoginScript.write(named: "github", body: body))
        } catch {
            gitHubShowError("Could not prepare the login script", error.localizedDescription)
        }
    }
}
