import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: Pull request tab

/// A pull request in an editor tab: details, checks, the conversation as on GitHub, and a box to
/// answer, approve or ask for changes.
struct GitHubPullRequestView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var model: GitHubPullRequestModel
    @ObservedObject var gitHub: GitHubStore
    let flow: FeatureFlowCoordinator
    let codeXRay: CodeAndXRayCoordinator
    @EnvironmentObject var windowTheme: WindowTheme
    @Environment(\.appFontScale) private var fontScale
    @WindowStorage(Setting.editorTextSizeMirror) private var editorTextSize: Double
    @State private var comment = ""
    @State private var confirm: String?

    private var checkoutKey: String { "pr-\(model.number)-checkout" }
    private var checkingOut: Bool { gitHub.jobs[checkoutKey]?.isRunning == true }

    var body: some View {
        VStack(spacing: 0) {
            if let pr = model.pullRequest {
                conversation(pr)
            } else if let error = model.error {
                GitHubErrorBanner(error)
                Spacer()
            } else {
                GitHubEmptyList("Loading…")
            }
        }
        .showsFailures(of: gitHub, keyPrefix: "pr-\(model.number)-")
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } })) {
            if let kind = confirm {
                confirmButton(kind)
            }
        }
    }

    @ViewBuilder
    private func conversation(_ pr: GHPullRequest) -> some View {
        header(pr)
        if let error = model.error { GitHubErrorBanner(error) }
        Divider().background(palette.border)
        if let html = model.html {
            GitHubHTMLView(document: GitHubIssueDocument.html(
                author: pr.author?.login, createdAt: pr.createdAt, rendered: html, palette: windowTheme.palette.model,
                typography: .init(textSize: editorTextSize, uiScale: fontScale)))
        } else {
            GitHubEmptyList("Loading…")
        }
        if pr.state.uppercased() == "OPEN" {
            Divider().background(palette.border)
            replyBox(pr).padding(.horizontal, 16).padding(.vertical, 8)
        }
    }

    private func confirmButton(_ kind: String) -> some View {
        Button(kind == "close" ? "Close pull request" : "Merge", role: kind == "close" ? .destructive : nil) {
            perform(kind)
        }
    }

    /// `kind` is merge, squash, rebase or close.
    private func perform(_ kind: String) {
        model.act(kind == "close" ? "Close" : "Merge") { client in
            if kind == "close" { try await client.closePR(model.number) }
            else { try await client.merge(model.number, method: kind) }
        }
    }

    private var confirmTitle: String {
        guard let pr = model.pullRequest, let kind = confirm else { return "" }
        switch kind {
        case "close": return "Close #\(pr.number) without merging?"
        case "squash": return "Squash and merge #\(pr.number) into \(pr.baseRefName)?"
        case "rebase": return "Rebase and merge #\(pr.number) into \(pr.baseRefName)?"
        default: return "Merge #\(pr.number) into \(pr.baseRefName)?"
        }
    }

    private func header(_ pr: GHPullRequest) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            titleLine(pr)
            factsLine(pr)
            if !pr.checks.isEmpty { checks(pr) }
            actionBar(pr)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private func titleLine(_ pr: GHPullRequest) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(pr.title).uiFont(size: 16, weight: .semibold).foregroundColor(palette.textBright).textSelection(.enabled)
            Text("#\(pr.number)").uiFont(size: 14).foregroundColor(palette.textDim)
            Spacer()
            if model.busy || checkingOut { ProgressView().scaleEffect(0.5) }
        }
    }

    private func factsLine(_ pr: GHPullRequest) -> some View {
        HStack(spacing: 6) {
            stateBadge(pr)
            Text("\(pr.author?.login ?? "") · \(pr.headRefName) → \(pr.baseRefName) · \(GHDate.ago(pr.updatedAt))")
                .uiFont(size: 11).foregroundColor(palette.textDim).lineLimit(1)
            reviewBadge(pr.reviewDecision)
            if pr.mergeable == "CONFLICTING" { Text("conflicts").uiFont(size: 10).foregroundColor(palette.red) }
        }
    }

    private func stateBadge(_ pr: GHPullRequest) -> some View {
        let (label, color) = stateStyle(pr)
        return Text(label).uiFont(size: 10, weight: .semibold).padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.25)).cornerRadius(8)
    }

    private func stateStyle(_ pr: GHPullRequest) -> (String, Color) {
        switch pr.state.uppercased() {
        case "OPEN": return pr.isDraft == true ? ("Draft", palette.textDim) : ("Open", palette.green)
        case "MERGED": return ("Merged", palette.purple)
        default: return ("Closed", palette.red)
        }
    }

    @ViewBuilder
    private func reviewBadge(_ decision: String?) -> some View {
        switch decision {
        case "APPROVED": Text("approved").uiFont(size: 10).foregroundColor(palette.green)
        case "CHANGES_REQUESTED": Text("changes requested").uiFont(size: 10).foregroundColor(palette.red)
        case "REVIEW_REQUIRED": Text("review required").uiFont(size: 10).foregroundColor(palette.orange)
        default: EmptyView()
        }
    }

    private func actionBar(_ pr: GHPullRequest) -> some View {
        HStack(spacing: 12) {
            Button { codeXRay.reviewPullRequest(pr.number) } label: { Label("Review with AI", systemImage: "sparkles") }
                .help("Open this pull request in the PR X-Ray and start the AI review")
            if pr.state.uppercased() == "OPEN" {
                openActions(pr)
            }
            Button("Open on GitHub") { gitHubOpenInBrowser(pr.url) }
            Spacer()
            Button { model.refresh() } label: { Image(systemName: "arrow.clockwise") }.help("Refresh")
        }
        .buttonStyle(.link).uiFont(size: 11).disabled(model.busy)
    }

    @ViewBuilder
    private func openActions(_ pr: GHPullRequest) -> some View {
        Button { checkout(pr) } label: { Label("Checkout", systemImage: "arrow.down.to.line") }
            .help("Check out the branch of this pull request (refused while there are uncommitted changes)")
            .disabled(checkingOut)
        Menu("Merge") {
            Button("Squash and Merge…") { confirm = "squash" }
            Button("Create a Merge Commit…") { confirm = "merge" }
            Button("Rebase and Merge…") { confirm = "rebase" }
        }
        .menuStyle(.borderlessButton).fixedSize()
        Button("Close") { confirm = "close" }
    }

    private func checkout(_ pr: GHPullRequest) {
        gitHub.start(checkoutKey, label: "Checking out…", title: "Checkout #\(pr.number)") {
            await flow.checkoutPullRequest(pr.number)
        }
    }

    /// The checks, one chip each (hover for the verdict).
    private func checks(_ pr: GHPullRequest) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(pr.checks.enumerated()), id: \.offset) { _, check in
                    checkChip(check)
                }
            }
        }
    }

    private func checkChip(_ check: GHCheck) -> some View {
        HStack(spacing: 3) {
            GitHubOutcomeIcon(outcome: check.outcome, size: 10)
            Text(check.title).uiFont(size: 10).foregroundColor(palette.textDim).lineLimit(1)
        }
        .help("\(check.title): \(check.conclusion ?? check.state ?? check.status ?? "")")
    }

    private func replyBox(_ pr: GHPullRequest) -> some View {
        let text = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 6) {
            TextEditor(text: $comment)
                .uiFont(size: 12).frame(minHeight: 60, maxHeight: 120)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(palette.border))
            HStack {
                Spacer()
                Button("Request Changes") { review(pr.number, action: "request-changes", body: text) }
                    .disabled(text.isEmpty || model.busy)
                Button("Approve") { review(pr.number, action: "approve", body: text) }
                    .disabled(model.busy)
                Button("Comment") { post(text, on: pr.number) }
                    .disabled(text.isEmpty || model.busy)
            }
        }
    }

    private func review(_ number: Int, action: String, body: String) {
        send { try await $0.review(number, action: action, body: body) }
    }

    private func post(_ body: String, on number: Int) {
        send { try await $0.commentPR(number, body: body) }
    }

    private func send(_ action: @escaping (GitHubClient) async throws -> Void) {
        comment = ""
        model.act("Send", action)
    }
}
