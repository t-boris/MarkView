import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: Issue

struct GitHubIssueView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var model: GitHubIssueModel
    @ObservedObject var gitHub: GitHubStore
    let flow: FeatureFlowCoordinator
    @EnvironmentObject var windowTheme: WindowTheme
    @Environment(\.appFontScale) private var fontScale
    @WindowStorage(Setting.editorTextSizeMirror) private var editorTextSize: Double
    @State private var comment = ""
    @State private var editing = false

    var body: some View {
        VStack(spacing: 0) {
            if let issue = model.issue {
                header(issue)
                if let error = model.error { GitHubErrorBanner(error) }
                Divider().background(palette.border)
                // The text and comments as on GitHub: its own rendering of the markdown.
                if let html = model.html {
                    GitHubHTMLView(document: GitHubIssueDocument.html(
                        issue: issue, rendered: html, palette: windowTheme.palette.model,
                        typography: .init(textSize: editorTextSize, uiScale: fontScale)))
                } else {
                    GitHubEmptyList("Loading…")
                }
                Divider().background(palette.border)
                commentBox(issue)
                    .padding(.horizontal, 16).padding(.vertical, 8)
            } else if let error = model.error {
                GitHubErrorBanner(error)
                Spacer()
            } else {
                GitHubEmptyList("Loading…")
            }
        }
        .sheet(isPresented: $editing) {
            if let issue = model.issue { GitHubEditIssueSheet(model: model, issue: issue) }
        }
        .showsFailures(of: gitHub, keyPrefix: "issue-\(model.number)-")
    }

    private func header(_ issue: GHIssue) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            titleLine(issue)
            factsLine(issue)
            actionBar(issue)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private func titleLine(_ issue: GHIssue) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(issue.title).uiFont(size: 16, weight: .semibold).foregroundColor(palette.textBright)
                .textSelection(.enabled)
            Text("#\(issue.number)").uiFont(size: 14).foregroundColor(palette.textDim)
            Spacer()
            if model.busy || starting { ProgressView().scaleEffect(0.5) }
        }
    }

    private func factsLine(_ issue: GHIssue) -> some View {
        HStack(spacing: 6) {
            Text(issue.isOpen ? "Open" : "Closed")
                .uiFont(size: 10, weight: .semibold).padding(.horizontal, 6).padding(.vertical, 2)
                .background(issue.isOpen ? palette.green.opacity(0.25) : palette.purple.opacity(0.25)).cornerRadius(8)
            Text("\(issue.author?.login ?? "") opened \(GHDate.ago(issue.createdAt))")
                .uiFont(size: 11).foregroundColor(palette.textDim)
            ForEach(issue.labels ?? [], id: \.self) { GitHubLabelChip(label: $0) }
            if let assignees = issue.assignees, !assignees.isEmpty {
                Text("→ " + assignees.map(\.login).joined(separator: ", ")).uiFont(size: 11).foregroundColor(palette.textDim)
            }
        }
    }

    private func actionBar(_ issue: GHIssue) -> some View {
        HStack(spacing: 12) {
            Button(action: startWithAI) { Label("Start with AI", systemImage: "sparkles") }
                .help("Create a branch for the issue and hand it to the AI terminal")
                .disabled(starting)
            intakeMenu(issue)
            Button("Edit") { editing = true }
            Button(issue.isOpen ? "Close Issue" : "Reopen Issue") { toggleOpen(issue) }
            labelsMenu(issue)
            assigneesMenu(issue)
            Button("Open on GitHub") { gitHubOpenInBrowser(issue.url) }
            Spacer()
            Button(action: { model.refresh() }) { Image(systemName: "arrow.clockwise") }.help("Refresh")
        }
        .buttonStyle(.link).uiFont(size: 11).disabled(model.busy)
    }

    private func intakeMenu(_ issue: GHIssue) -> some View {
        Menu("New from It") {
            Button("New Feature from #\(issue.number)…") { flow.startIntake(.feature, fromIssue: issue.number) }
            Button("New Bug from #\(issue.number)…") { flow.startIntake(.bug, fromIssue: issue.number) }
        }
        .menuStyle(.borderlessButton).fixedSize()
    }

    private func toggleOpen(_ issue: GHIssue) {
        model.act(issue.isOpen ? "Close" : "Reopen") { try await $0.setIssueOpen(issue.number, open: !issue.isOpen) }
    }

    private func labelsMenu(_ issue: GHIssue) -> some View {
        let current = Set((issue.labels ?? []).map(\.name))
        return Menu("Labels") {
            ForEach(gitHub.labels, id: \.self) { label in
                Button((current.contains(label.name) ? "✓ " : "") + label.name) {
                    toggleLabel(label.name, of: issue, isSet: current.contains(label.name))
                }
            }
            if gitHub.labels.isEmpty { Text("No labels in this repository") }
        }
        .menuStyle(.borderlessButton).fixedSize()
    }

    private func toggleLabel(_ name: String, of issue: GHIssue, isSet: Bool) {
        model.act("Labels") { client in
            try await client.editIssue(issue.number, addLabels: isSet ? [] : [name], removeLabels: isSet ? [name] : [])
        }
    }

    private func assigneesMenu(_ issue: GHIssue) -> some View {
        let current = Set((issue.assignees ?? []).map(\.login))
        let me = gitHub.account?.login
        return Menu("Assignees") {
            if let me, !current.contains(me) {
                Button("Assign Me") { assignMe(issue) }
                Divider()
            }
            ForEach(gitHub.assignableUsers, id: \.self) { user in
                Button((current.contains(user) ? "✓ " : "") + user) {
                    toggleAssignee(user, of: issue, isAssigned: current.contains(user))
                }
            }
        }
        .menuStyle(.borderlessButton).fixedSize()
    }

    private func assignMe(_ issue: GHIssue) {
        model.act("Assign") { try await $0.editIssue(issue.number, addAssignees: ["@me"]) }
    }

    private func toggleAssignee(_ user: String, of issue: GHIssue, isAssigned: Bool) {
        model.act("Assignees") { client in
            try await client.editIssue(issue.number, addAssignees: isAssigned ? [] : [user], removeAssignees: isAssigned ? [user] : [])
        }
    }

    private func commentBox(_ issue: GHIssue) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            TextEditor(text: $comment)
                .uiFont(size: 12).frame(minHeight: 60, maxHeight: 120)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(palette.border))
            HStack {
                Spacer()
                Button("Comment") { postComment(on: issue) }
                .disabled(comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.busy)
            }
        }
    }

    /// The draft is cleared once it is posted, unless the person has typed something else meanwhile.
    private func postComment(on issue: GHIssue) {
        let text = comment
        model.act("Comment", onSuccess: {
            if comment == text { comment = "" }
        }) { try await $0.commentIssue(issue.number, body: text) }
    }

    private var jobKey: String { "issue-\(model.number)-ai" }
    private var starting: Bool { gitHub.jobs[jobKey]?.isRunning == true }

    private func startWithAI() {
        guard let issue = model.issue else { return }
        gitHub.start(jobKey, label: "Starting…", title: "Start with AI") { await flow.startIssueWithAI(issue) }
    }
}

private struct GitHubEditIssueSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: GitHubIssueModel
    let issue: GHIssue
    @State private var title: String
    @State private var bodyText: String
    /// The model runs the edit and says whether it is saving and what went wrong.
    private var saving: Bool { model.busy }
    private var error: String? { model.error }

    init(model: GitHubIssueModel, issue: GHIssue) {
        self.model = model
        self.issue = issue
        _title = State(initialValue: issue.title)
        _bodyText = State(initialValue: issue.body ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Edit Issue #\(issue.number)").uiFont(.headline)
            TextField("Title", text: $title).textFieldStyle(.roundedBorder)
            TextEditor(text: $bodyText).uiFont(size: 12).frame(minWidth: 480, minHeight: 220)
            if let error { Text(error).foregroundColor(.red).textSelection(.enabled) }
            HStack {
                if saving { ProgressView().scaleEffect(0.6) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(saving)
                Button("Save") { save() }.keyboardShortcut(.defaultAction)
                    .disabled(saving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16)
        .onAppear { model.error = nil }
    }

    private func save() {
        let title = title, body = bodyText, number = issue.number
        model.act("Save", onSuccess: { dismiss() }) { try await $0.editIssueContent(number, title: title, body: body) }
    }
}
