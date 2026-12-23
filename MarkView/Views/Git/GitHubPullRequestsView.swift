import SwiftUI

// MARK: Pull requests

struct GitHubPullRequestsView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var gitHub: GitHubStore
    let flow: FeatureFlowCoordinator
    let codeXRay: CodeAndXRayCoordinator
    let gitClient: GitClient
    @State private var search = ""
    @State private var textAction: TextAction?
    @State private var confirm: Confirm?
    @State private var showNewPR = false

    /// The job an action on a pull request runs as; its row shows what it is doing (`working`).
    private static func jobKey(_ number: Int) -> String { "pr-\(number)" }
    /// A pull request an action is running on, and what the action is (shown in its row).
    private func working(_ number: Int) -> String? {
        gitHub.jobs[Self.jobKey(number)].flatMap { $0.isRunning ? $0.label : nil }
    }

    struct TextAction: Identifiable {
        let id = UUID()
        let pr: GHPullRequest
        /// approve | request-changes | comment
        let kind: String

        var sheetTitle: String {
            switch kind {
            case "approve": return "Approve #\(pr.number)"
            case "comment": return "Comment on #\(pr.number)"
            default: return "Request changes on #\(pr.number)"
            }
        }
        var buttonTitle: String { kind == "approve" ? "Approve" : kind == "comment" ? "Comment" : "Request changes" }
        var progressLabel: String { kind == "approve" ? "Approving…" : kind == "comment" ? "Commenting…" : "Requesting changes…" }
    }

    struct Confirm: Identifiable {
        let id = UUID()
        let pr: GHPullRequest
        /// merge | squash | rebase | close
        let kind: String

        var isClose: Bool { kind == "close" }
    }

    var body: some View {
        VStack(spacing: 0) {
            filterBar
            GitHubErrorBanner(gitHub.lastError)
            Divider().background(palette.border)
            pullRequestList
        }
        .onAppear { if gitHub.pullRequests.isEmpty { gitHub.refreshPullRequests() } }
        .sheet(item: $textAction) { action in textSheet(action) }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                            presenting: confirm) { item in
            confirmButton(item)
        }
        .sheet(isPresented: $showNewPR) {
            GitHubNewPRSheet(gitHub: gitHub, git: gitClient)
        }
        .showsFailures(of: gitHub, keyPrefix: "pr-")
    }

    private var filterBar: some View {
        GitHubSectionBar(search: $search, loading: gitHub.loadingPRs, refresh: gitHub.refreshPullRequests) {
            Picker("", selection: $gitHub.prState) {
                Text("Open").tag("open"); Text("Closed").tag("closed"); Text("Merged").tag("merged")
            }.labelsHidden().controlSize(.small).fixedSize()
            Picker("", selection: $gitHub.prFilter) {
                ForEach(GitHubClient.PRFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().controlSize(.small).fixedSize()
            Button(action: { showNewPR = true }) {
                Image(systemName: "plus").uiFont(size: 10).foregroundColor(palette.blue)
            }.buttonStyle(.plain).help("New pull request from the current branch")
        }
    }

    @ViewBuilder
    private var pullRequestList: some View {
        let list = gitHub.pullRequests.filter { gitHubMatches(search, "#\($0.number)", $0.title, $0.author?.login ?? "", $0.headRefName) }
        if list.isEmpty {
            GitHubEmptyList(gitHub.loadingPRs ? "Loading…" : "No pull requests")
        } else {
            rows(list)
        }
    }

    private func rows(_ list: [GHPullRequest]) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(list) { pr in row(pr); Divider().background(palette.border) }
            }
        }
    }

    private func textSheet(_ action: TextAction) -> some View {
        GitHubTextSheet(title: action.sheetTitle, placeholder: "Markdown is supported.",
                        action: action.buttonTitle, allowsEmpty: action.kind == "approve") { text in
            submit(action, text: text)
        }
    }

    private func submit(_ action: TextAction, text: String) {
        gitHub.start(Self.jobKey(action.pr.number), label: action.progressLabel) {
            let error = await gitHub.perform("#\(action.pr.number)") { client in
                if action.kind == "comment" { try await client.commentPR(action.pr.number, body: text) }
                else { try await client.review(action.pr.number, action: action.kind, body: text) }
            }
            gitHub.refreshPullRequests()
            return error
        }
    }

    private func confirmButton(_ item: Confirm) -> some View {
        Button(item.isClose ? "Close pull request" : "Merge", role: item.isClose ? .destructive : nil) {
            run(item)
        }
    }

    private func run(_ item: Confirm) {
        gitHub.start(Self.jobKey(item.pr.number), label: item.isClose ? "Closing…" : "Merging…") {
            let error = await gitHub.perform("#\(item.pr.number)") { client in
                if item.isClose { try await client.closePR(item.pr.number) }
                else { try await client.merge(item.pr.number, method: item.kind) }
            }
            gitHub.refreshPullRequests()
            return error
        }
    }

    private var confirmTitle: String {
        guard let confirm else { return "" }
        switch confirm.kind {
        case "close": return "Close #\(confirm.pr.number) without merging?"
        case "squash": return "Squash and merge #\(confirm.pr.number) into \(confirm.pr.baseRefName)?"
        case "rebase": return "Rebase and merge #\(confirm.pr.number) into \(confirm.pr.baseRefName)?"
        default: return "Merge #\(confirm.pr.number) into \(confirm.pr.baseRefName)?"
        }
    }

    private func row(_ pr: GHPullRequest) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            titleLine(pr)
            detailLine(pr)
            actionLine(pr)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture { openTab(pr) }
    }

    private func titleLine(_ pr: GHPullRequest) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text("#\(pr.number)").uiFont(size: 10, design: .monospaced).foregroundColor(palette.blue)
            Text(pr.title).uiFont(size: 11, weight: .medium).foregroundColor(palette.text).lineLimit(2)
            Spacer(minLength: 4)
            if let outcome = pr.checksOutcome {
                checksSummary(pr, outcome: outcome)
            }
            if let count = pr.comments?.count, count > 0 {
                GitHubCommentCount(count: count)
            }
        }
    }

    private func checksSummary(_ pr: GHPullRequest, outcome: GHOutcome) -> some View {
        HStack(spacing: 2) {
            GitHubOutcomeIcon(outcome: outcome, size: 9)
            Text("\(pr.passedChecks)/\(pr.checks.count)").uiFont(size: 9).foregroundColor(palette.textDim)
        }.help(pr.checks.map { "\($0.title): \($0.conclusion ?? $0.state ?? $0.status ?? "")" }.joined(separator: "\n"))
    }

    private func detailLine(_ pr: GHPullRequest) -> some View {
        HStack(spacing: 4) {
            if pr.isDraft == true { Text("draft").uiFont(size: 8).padding(.horizontal, 3).background(palette.bgInput).cornerRadius(2) }
            decisionBadge(pr.reviewDecision)
            Text("\(pr.author?.login ?? "") · \(pr.headRefName) → \(pr.baseRefName) · \(GHDate.ago(pr.updatedAt))")
                .uiFont(size: 9).foregroundColor(palette.textDim).lineLimit(1)
        }
    }

    private func actionLine(_ pr: GHPullRequest) -> some View {
        HStack(spacing: 10) {
            Button(action: { codeXRay.reviewPullRequest(pr.number) }) {
                Label("Review", systemImage: "sparkles").uiFont(size: 10)
            }
            .buttonStyle(.plain).foregroundColor(palette.blue)
            .help("Open this pull request in the PR X-Ray and start the AI review")
            if let label = working(pr.number) {
                Working(text: label)
            } else if pr.state.uppercased() == "OPEN" {
                checkoutButton(pr)
            }
            Spacer()
            menu(pr)
        }
    }

    private func checkoutButton(_ pr: GHPullRequest) -> some View {
        Button(action: { checkout(pr) }) {
            Label("Checkout", systemImage: "arrow.down.to.line").uiFont(size: 10)
        }
        .buttonStyle(.plain).foregroundColor(palette.textDim)
        .help("Check out the branch of this pull request (refused while there are uncommitted changes)")
    }

    private func checkout(_ pr: GHPullRequest) {
        gitHub.start(Self.jobKey(pr.number), label: "Checking out…", title: "Checkout #\(pr.number)") {
            await flow.checkoutPullRequest(pr.number)
        }
    }

    /// The pull request in its own tab: description, comments, reviews, checks, reply box.
    private func openTab(_ pr: GHPullRequest) {
        guard let repo = gitHub.selectedRepo?.slug else { return }
        flow.openGitHubTab(.pullRequest(number: pr.number, repo: repo, title: "#\(pr.number) \(pr.title)"))
    }

    private func menu(_ pr: GHPullRequest) -> some View {
        Menu {
            Button("Open") { openTab(pr) }
            Button("Open on GitHub") { gitHubOpenInBrowser(pr.url) }
            Button("Copy Link") { gitHubCopyToPasteboard(pr.url) }
            Divider()
            Button("New Feature from This PR…") { flow.startIntake(.feature, fromPullRequest: pr) }
            Button("New Bug from This PR…") { flow.startIntake(.bug, fromPullRequest: pr) }
            if pr.state.uppercased() == "OPEN" {
                openActions(pr)
            }
        } label: {
            Image(systemName: "ellipsis.circle").uiFont(size: 11).foregroundColor(palette.textDim)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }

    @ViewBuilder
    private func openActions(_ pr: GHPullRequest) -> some View {
        Divider()
        Button("Approve…") { textAction = TextAction(pr: pr, kind: "approve") }
        Button("Request Changes…") { textAction = TextAction(pr: pr, kind: "request-changes") }
        Button("Comment…") { textAction = TextAction(pr: pr, kind: "comment") }
        Divider()
        Menu("Merge") {
            Button("Squash and Merge…") { confirm = Confirm(pr: pr, kind: "squash") }
            Button("Create a Merge Commit…") { confirm = Confirm(pr: pr, kind: "merge") }
            Button("Rebase and Merge…") { confirm = Confirm(pr: pr, kind: "rebase") }
        }
        Button("Close…") { confirm = Confirm(pr: pr, kind: "close") }
    }

    @ViewBuilder
    private func decisionBadge(_ decision: String?) -> some View {
        switch decision {
        case "APPROVED": Text("approved").uiFont(size: 8).foregroundColor(palette.green)
        case "CHANGES_REQUESTED": Text("changes requested").uiFont(size: 8).foregroundColor(palette.red)
        default: EmptyView()
        }
    }
}

/// New pull request from the current branch: pushes it, then `gh pr create`.
struct GitHubNewPRSheet: View {
    @Environment(\.palette) private var palette
    @ObservedObject var gitHub: GitHubStore
    @ObservedObject var git: GitClient
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var bodyText = ""
    @State private var base = "main"
    @State private var draft = false

    private static let jobKey = "create-pr"
    private var job: GitHubStore.Job? { gitHub.jobs[Self.jobKey] }
    private var working: Bool { job?.isRunning == true }
    private var error: String? { job?.failure }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("New Pull Request").uiFont(.headline)
            Text("From \(git.branch) into:").uiFont(.caption).foregroundColor(palette.textDim)
            TextField("Base branch", text: $base).textFieldStyle(.roundedBorder)
            TextField("Title", text: $title).textFieldStyle(.roundedBorder)
            TextEditor(text: $bodyText)
                .uiFont(size: 12).frame(minWidth: 420, minHeight: 140)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(palette.border))
            Toggle("Draft", isOn: $draft)
            if let error { Text(error).uiFont(.caption).foregroundColor(.red).textSelection(.enabled) }
            HStack {
                if working { ProgressView().scaleEffect(0.6) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Push & Create") { create() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(working || title.trimmingCharacters(in: .whitespaces).isEmpty || git.branch == base)
            }
        }
        .padding(16)
        .onAppear {
            gitHub.clearJob(Self.jobKey)
            if title.isEmpty { title = git.commitLog.first?.message ?? "" }
        }
        .onChange(of: job?.end) { end in
            if end == .done { gitHub.clearJob(Self.jobKey); dismiss() }
        }
    }

    private func create() {
        guard let root = gitHub.root, let repo = gitHub.selectedRepo else { return }
        let branch = git.branch, title = title, body = bodyText, base = base, draft = draft
        gitHub.start(Self.jobKey, label: "Creating…") {
            // The branch must be on GitHub first (always to origin: our fork or the repo).
            let push = await GitHubClient.execute(["push", "-u", "origin", "HEAD"], in: root, git: true)
            guard push.status == 0 else {
                return "Push failed: " + push.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            var head = branch
            if repo.isUpstream, let origin = gitHub.repos.first(where: { !$0.isUpstream }) {
                head = (origin.slug.split(separator: "/").first.map(String.init) ?? "") + ":" + branch
            }
            do {
                let url = try await GitHubClient(root: root, repo: repo)
                    .createPR(title: title, body: body, base: base, head: head, draft: draft)
                gitHub.refreshPullRequests()
                gitHubOpenInBrowser(url)
                return nil
            } catch { return error.localizedDescription }
        }
    }
}
