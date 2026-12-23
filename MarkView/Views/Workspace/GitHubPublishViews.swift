import SwiftUI
import AppKit

// MARK: - Publish to GitHub

/// Create or connect a GitHub repository and publish the project (REQ-003): shown after
/// bootstrap and, for any folder, from the Git tab or File › Publish to GitHub….
struct GitHubPublishView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var publisher: GitHubPublisher
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch publisher.phase {
            case .loading:
                HStack { ProgressView().scaleEffect(0.6); Text("Checking GitHub…").uiFont(.caption) }
            case .needsSignIn(let message): signIn(message)
            case .blocked(let message): blocked(message)
            case .choose, .checking:
                choices
            case .confirm:
                confirmation
            case .publishing:
                HStack { ProgressView().scaleEffect(0.6); Text(publisher.progress).uiFont(.caption) }
            case .done(let slug): done(slug)
            case .failed(let message): failed(message)
            }
        }
    }

    @ViewBuilder private func signIn(_ message: String) -> some View {
        Text(message).uiFont(.caption).fixedSize(horizontal: false, vertical: true)
        HStack {
            Button("Sign In to GitHub…") { GitHubSettingsSection.openLoginInTerminal(root: publisher.root) }
            Button("Check Again") { publisher.startPrepare() }
            Spacer()
            Button("Close", action: close)
        }
    }

    @ViewBuilder private func blocked(_ message: String) -> some View {
        Text(message).uiFont(.caption).foregroundColor(palette.orange).fixedSize(horizontal: false, vertical: true)
        HStack { Spacer(); Button("Close", action: close) }
    }

    @ViewBuilder private func done(_ slug: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.seal.fill").foregroundColor(palette.green)
            Text("Connected to github.com/\(slug)").uiFont(size: 12, weight: .semibold)
        }
        Text("The first commit is pushed, the branch tracks origin, and MarkView's GitHub features are on for this folder (Git tab).")
            .uiFont(.caption).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
        HStack {
            Button("Open on GitHub") { openOnGitHub(slug) }
            Spacer()
            Button("Done", action: close).keyboardShortcut(.defaultAction)
        }
    }

    private func openOnGitHub(_ slug: String) {
        if let url = URL(string: "https://github.com/\(slug)") { NSWorkspace.shared.open(url) }
    }

    @ViewBuilder private func failed(_ message: String) -> some View {
        Text(message).uiFont(.caption).foregroundColor(.red).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        Text("What already happened is kept: Retry continues with the same repository and never creates a second one.")
            .uiFont(.caption2).foregroundColor(palette.textDim)
        HStack {
            Spacer()
            Button("Close", action: close)
            Button("Retry") { publisher.startCheck() }.keyboardShortcut(.defaultAction)
        }
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Signed in as \(publisher.account)").uiFont(.caption).foregroundColor(palette.textDim)
            ownerRow
            HStack {
                Text("Name").frame(width: 70, alignment: .leading)
                TextField("repository", text: $publisher.name).textFieldStyle(.roundedBorder)
                    .disabled(publisher.lockedTarget)
            }
            if publisher.lockedTarget {
                Text("MarkView already created this repository for the project; publishing continues with it.")
                    .uiFont(.caption).foregroundColor(palette.textDim)
            }
            HStack(alignment: .top) {
                Text("Visibility").frame(width: 70, alignment: .leading)
                VStack(alignment: .leading, spacing: 4) {
                    visibilityOption("private", "Private — only you and people you invite can see it")
                    visibilityOption("public", "Public — anyone on the internet can see it")
                }
            }
            if let problem = publisher.targetProblem {
                Text(problem).uiFont(.caption).foregroundColor(palette.orange).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if publisher.phase == .checking { ProgressView().scaleEffect(0.6); Text("Checking \(publisher.slug)…").uiFont(.caption) }
                Spacer()
                Button("Close", action: close)
                Button("Continue") { publisher.startCheck() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(publisher.phase == .checking || publisher.name.isEmpty)
            }
        }
    }

    private var ownerRow: some View {
        HStack {
            Text("Owner").frame(width: 70, alignment: .leading)
            Picker("", selection: $publisher.owner) {
                ForEach(publisher.owners, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden().frame(maxWidth: 220)
            .disabled(publisher.lockedTarget)
            Spacer()
        }
    }

    private func visibilityOption(_ value: String, _ label: String) -> some View {
        Button(action: { publisher.visibility = value }) {
            HStack(spacing: 5) {
                Image(systemName: publisher.visibility == value ? "largecircle.fill.circle" : "circle")
                Text(label).uiFont(.caption)
            }
        }
        .buttonStyle(.plain)
    }

    private var confirmation: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Publish to github.com/\(publisher.slug)").uiFont(size: 12, weight: .semibold)
            plannedSteps
            if publisher.hasCommits && !publisher.files.isEmpty {
                Toggle("Also commit the \(publisher.files.count) uncommitted file\(publisher.files.count == 1 ? "" : "s") below", isOn: $publisher.commitChanges)
                    .uiFont(.caption)
            }
            if !publisher.files.isEmpty { filesToCommit }
            VStack(alignment: .leading, spacing: 3) {
                Text(publisher.originSet ? "• Push \(publisher.branch) to origin" : "• Add it as origin and push \(publisher.branch)")
                Text("• Turn on MarkView's GitHub integration (Settings › GitHub — it applies to every window)")
            }
            .uiFont(.caption)
            HStack {
                Button("Back") { publisher.back() }
                Spacer()
                Button("Close", action: close)
                Button("Publish") { publisher.startPublish() }.keyboardShortcut(.defaultAction)
            }
        }
    }

    /// The repository that is created or reused, and what is committed.
    private var plannedSteps: some View {
        VStack(alignment: .leading, spacing: 3) {
            repositoryStep
            if publisher.files.isEmpty || !publisher.commitChanges {
                Text("• No new commit — the current commits are pushed")
            } else {
                Text("• Commit \(publisher.files.count) file\(publisher.files.count == 1 ? "" : "s"):")
            }
        }
        .uiFont(.caption)
    }

    @ViewBuilder private var repositoryStep: some View {
        switch publisher.target {
        case .new?:
            Text("• Create the \(publisher.visibility ?? "") repository \(publisher.slug)")
        case .existing(let visibility, let ours)?:
            Text("• Use the existing \(visibility) repository \(publisher.slug)" + (ours ? " (created by MarkView for this project)" : ""))
        case nil:
            EmptyView()
        }
    }

    /// The files of the first commit and its message.
    @ViewBuilder private var filesToCommit: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(publisher.files, id: \.self) { Text($0).uiFont(size: 10, design: .monospaced) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 110)
        .padding(4).background(palette.bgInput).cornerRadius(4)
        if publisher.commitChanges {
            HStack {
                Text("Message").uiFont(.caption)
                TextField("Commit message", text: $publisher.commitMessage).textFieldStyle(.roundedBorder)
            }
        }
    }
}

/// File › Publish to GitHub… and the Git tab's button, for the open folder.
struct GitHubPublishSheet: View {
    @Environment(\.palette) private var palette
    @ObservedObject var workspaceManager: WorkspaceManager
    @StateObject private var publisher: GitHubPublisher
    @Environment(\.dismiss) private var dismiss

    init(root: URL, workspaceManager: WorkspaceManager) {
        self.workspaceManager = workspaceManager
        _publisher = StateObject(wrappedValue: GitHubPublisher(root: root) { [weak workspaceManager] slug in
            // nil from activateGitHub is success: only a missing window is an error here.
            guard let workspaceManager else { return "The window was closed." }
            return await workspaceManager.flow.activateGitHub(expecting: slug, in: root)
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "icloud.and.arrow.up").foregroundColor(palette.blue)
                Text("Publish to GitHub").uiFont(.headline)
            }
            GitHubPublishView(publisher: publisher) { dismiss() }
        }
        .padding(16)
        .frame(width: 560)
        .task { await publisher.prepare() }
    }
}
