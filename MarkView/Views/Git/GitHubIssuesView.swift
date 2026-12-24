import SwiftUI

// MARK: Issues

struct GitHubIssuesView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var gitHub: GitHubStore
    let flow: FeatureFlowCoordinator
    @State private var search = ""
    @State private var showNew = false
    @State private var board = false
    @State private var groupBy = "Labels"

    private func group(_ issue: GHIssue) -> String {
        if groupBy == "Assignee" { return issue.assignees?.first?.login ?? "Unassigned" }
        return issue.labels?.first?.name ?? "No label"
    }

    private var groups: [String] {
        Array(Set(gitHub.issues.map(group))).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    var body: some View {
        VStack(spacing: 0) {
            filterBar
            groupingBar
            GitHubErrorBanner(gitHub.lastError)
            Divider().background(palette.border)
            issueList
        }
        .onAppear {
            search = gitHub.issueSearch
            if gitHub.issues.isEmpty { gitHub.refreshIssues() }
        }
        .onChange(of: search) { gitHub.searchIssues($0) }
        .sheet(isPresented: $showNew) { GitHubNewIssueSheet(gitHub: gitHub) }
    }

    private var filterBar: some View {
        GitHubSectionBar(search: $search, loading: gitHub.loadingIssues, placeholder: "Search GitHub issues…", refresh: gitHub.refreshIssues) {
            Picker("", selection: $gitHub.issueState) {
                Text("Open").tag("open"); Text("Closed").tag("closed"); Text("All states").tag("all")
            }.labelsHidden().controlSize(.small).fixedSize()
            Picker("", selection: $gitHub.issueFilter) {
                ForEach(GitHubClient.IssueFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().controlSize(.small).fixedSize()
            Button(action: { showNew = true }) {
                Image(systemName: "plus").uiFont(size: 10).foregroundColor(palette.blue)
            }.buttonStyle(.plain).help("New issue")
        }
    }

    private var groupingBar: some View {
        HStack(spacing: 8) {
            Text("\(gitHub.issues.count) results\(gitHub.issues.count == 100 ? " (limit 100)" : "")").uiFont(size: 10).foregroundColor(palette.textDim)
            Spacer()
            Picker("Group by", selection: $groupBy) {
                Text("Label").tag("Labels"); Text("Assignee").tag("Assignee")
            }.labelsHidden().controlSize(.small).fixedSize()
                .help("Grouped by the first label or assignee; issues without one have their own group")
            Button { board.toggle() } label: {
                Image(systemName: board ? "list.bullet" : "rectangle.split.3x1")
                    .foregroundColor(palette.blue)
            }.buttonStyle(.plain).help(board ? "List view" : "Board view")
        }.padding(.horizontal, 10).padding(.bottom, 7)
    }

    @ViewBuilder
    private var issueList: some View {
        if gitHub.issues.isEmpty {
            GitHubEmptyList(gitHub.loadingIssues ? "Searching GitHub…" : "No matching issues")
        } else if board {
            boardView
        } else {
            listView
        }
    }

    private var boardView: some View {
        ScrollView([.horizontal, .vertical]) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(groups, id: \.self) { name in
                    issueGroup(name).frame(width: 260)
                        .background(palette.bgInput).cornerRadius(6)
                }
            }.padding(10)
        }
    }

    private var listView: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(groups, id: \.self) { name in issueGroup(name) }
            }
        }
    }

    private func issueGroup(_ name: String) -> some View {
        let issues = gitHub.issues.filter { group($0) == name }
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(name).uiFont(size: 11, weight: .semibold).foregroundColor(palette.text)
                Text("\(issues.count)").uiFont(size: 10).foregroundColor(palette.textDim)
                Spacer()
            }.padding(.horizontal, 10).padding(.vertical, 8)
            ForEach(issues) { issue in
                issueEntry(issue)
                Divider().background(palette.border)
            }
        }
    }

    private func issueEntry(_ issue: GHIssue) -> some View {
        Button(action: { openTab(issue) }) { row(issue) }
        .buttonStyle(.plain)
        .contextMenu {
            Button("New Feature from #\(issue.number)…") { flow.startIntake(.feature, fromIssue: issue.number) }
            Button("New Bug from #\(issue.number)…") { flow.startIntake(.bug, fromIssue: issue.number) }
            Button("Open on GitHub") { gitHubOpenInBrowser(issue.url) }
        }
    }

    private func openTab(_ issue: GHIssue) {
        guard let repo = gitHub.selectedRepo?.slug else { return }
        flow.openGitHubTab(.issue(number: issue.number, repo: repo, title: "#\(issue.number) \(issue.title)"))
    }

    private func row(_ issue: GHIssue) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: issue.isOpen ? "circle.circle" : "checkmark.circle")
                    .uiFont(size: 9).foregroundColor(issue.isOpen ? palette.green : palette.purple)
                Text("#\(issue.number)").uiFont(size: 10, design: .monospaced).foregroundColor(palette.blue)
                Text(issue.title).uiFont(size: 11, weight: .medium).foregroundColor(palette.text).lineLimit(2)
                Spacer(minLength: 4)
                if let count = issue.comments?.count, count > 0 {
                    GitHubCommentCount(count: count)
                }
            }
            HStack(spacing: 4) {
                ForEach((issue.labels ?? []).prefix(4), id: \.self) { GitHubLabelChip(label: $0) }
                Text("\(issue.author?.login ?? "") · \(GHDate.ago(issue.updatedAt))")
                    .uiFont(size: 9).foregroundColor(palette.textDim).lineLimit(1)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

struct GitHubNewIssueSheet: View {
    @Environment(\.palette) private var palette
    @ObservedObject var gitHub: GitHubStore
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var bodyText = ""
    @State private var chosen: Set<String> = []

    private static let jobKey = "create-issue"
    private var job: GitHubStore.Job? { gitHub.jobs[Self.jobKey] }
    private var working: Bool { job?.isRunning == true }
    private var error: String? { job?.failure }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("New Issue").uiFont(.headline)
            TextField("Title", text: $title).textFieldStyle(.roundedBorder)
            TextEditor(text: $bodyText)
                .uiFont(size: 12).frame(minWidth: 420, minHeight: 160)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(palette.border))
            if !gitHub.labels.isEmpty {
                labelsMenu
            }
            if let error { Text(error).uiFont(.caption).foregroundColor(.red).textSelection(.enabled) }
            HStack {
                if working { ProgressView().scaleEffect(0.6) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create") { create() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(working || title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(16)
        .onAppear {
            gitHub.clearJob(Self.jobKey)
            gitHub.loadIssueMetadata()
        }
        .onChange(of: job?.end) { end in
            if end == .done { gitHub.clearJob(Self.jobKey); dismiss() }
        }
    }

    private var labelsMenu: some View {
        Menu(chosen.isEmpty ? "Labels" : chosen.sorted().joined(separator: ", ")) {
            ForEach(gitHub.labels, id: \.self) { label in
                Button((chosen.contains(label.name) ? "✓ " : "") + label.name) { toggle(label.name) }
            }
        }.fixedSize()
    }

    private func toggle(_ label: String) {
        if chosen.contains(label) { chosen.remove(label) } else { chosen.insert(label) }
    }

    private func create() {
        guard let client = gitHub.client else { return }
        let title = title, body = bodyText, labels = chosen.sorted()
        gitHub.start(Self.jobKey, label: "Creating…") {
            do {
                _ = try await client.createIssue(title: title, body: body, labels: labels)
                gitHub.refreshIssues()
                return nil
            } catch { return error.localizedDescription }
        }
    }
}
