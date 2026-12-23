import SwiftUI
import AppKit

// MARK: - Shared pieces

/// Icon and color of an outcome (runs, jobs, steps, checks).
func gitHubOutcomeIcon(_ outcome: GHOutcome?, palette: AppPalette) -> (name: String, color: Color) {
    switch outcome {
    case .success: return ("checkmark.circle.fill", palette.green)
    case .failure: return ("xmark.circle.fill", palette.red)
    case .running: return ("circle.dotted", palette.yellow)
    case .neutral: return ("minus.circle", palette.textDim)
    case nil: return ("circle", palette.textDim)
    }
}

struct GitHubOutcomeIcon: View {
    @Environment(\.palette) private var palette
    let outcome: GHOutcome?
    var size: CGFloat = 10

    var body: some View {
        let icon = gitHubOutcomeIcon(outcome, palette: palette)
        Image(systemName: icon.name).uiFont(size: size).foregroundColor(icon.color)
    }
}

/// Small toolbar of a Git tab section: pickers on the left, search, refresh.
struct GitHubSectionBar<Leading: View>: View {
    @Environment(\.palette) private var palette
    @Binding var search: String
    let loading: Bool
    var placeholder = "Filter"
    let refresh: () -> Void
    @ViewBuilder let leading: () -> Leading

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                leading()
                Spacer(minLength: 0)
                if loading { ProgressView().scaleEffect(0.4).frame(width: 12, height: 12) }
                Button(action: refresh) {
                    Image(systemName: "arrow.clockwise").uiFont(size: 10).foregroundColor(palette.textDim)
                }.buttonStyle(.plain).help("Refresh")
            }
            searchField
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
    }

    private var searchField: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass").uiFont(size: 9).foregroundColor(palette.textDim)
            TextField(placeholder, text: $search).textFieldStyle(.plain).uiFont(size: 11)
            if !search.isEmpty {
                Button(action: { search = "" }) {
                    Image(systemName: "xmark.circle.fill").uiFont(size: 9).foregroundColor(palette.textDim)
                }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(palette.bgInput).cornerRadius(4)
    }
}

func gitHubMatches(_ search: String, _ fields: String...) -> Bool {
    let query = search.trimmingCharacters(in: .whitespaces).lowercased()
    guard !query.isEmpty else { return true }
    return fields.contains { $0.lowercased().contains(query) }
}

func gitHubOpenInBrowser(_ link: String) {
    if let url = URL(string: link), url.scheme == "https" { NSWorkspace.shared.open(url) }
}

func gitHubCopyToPasteboard(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}

@MainActor
func gitHubShowError(_ title: String, _ message: String?) {
    guard let message else { return }
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = message
    alert.alertStyle = .warning
    alert.runModal()
}

extension View {
    /// Shows the failure of a finished job of `gitHub` whose key starts with `keyPrefix` in an alert, once, and forgets the job.
    func showsFailures(of gitHub: GitHubStore, keyPrefix: String) -> some View {
        onChange(of: gitHub.jobs) { jobs in
            for (key, job) in jobs where key.hasPrefix(keyPrefix) {
                guard let message = job.failure else { continue }
                gitHubShowError(job.title, message)
                gitHub.clearJob(key)
            }
        }
    }
}

struct GitHubErrorBanner: View {
    @Environment(\.palette) private var palette
    let text: String?

    init(_ text: String?) { self.text = text }

    var body: some View {
        Group {
            if let text {
                HStack(alignment: .top, spacing: 4) {
                    Image(systemName: "exclamationmark.triangle").uiFont(size: 9).foregroundColor(palette.red)
                    Text(text).uiFont(size: 9).foregroundColor(palette.red).lineLimit(3).textSelection(.enabled)
                    Spacer()
                }.padding(.horizontal, 10).padding(.vertical, 4).background(palette.red.opacity(0.1))
            }
        }
    }
}

struct GitHubEmptyList: View {
    @Environment(\.palette) private var palette
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        VStack {
            Spacer()
            Text(text).uiFont(size: 11).foregroundColor(palette.textDim)
            Spacer()
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The number of comments of a list row, next to its title.
struct GitHubCommentCount: View {
    @Environment(\.palette) private var palette
    let count: Int

    var body: some View {
        HStack(spacing: 1) {
            Image(systemName: "bubble.left").uiFont(size: 8)
            Text("\(count)").uiFont(size: 9)
        }.foregroundColor(palette.textDim)
    }
}

/// A sheet asking for one text (review comment, pull request comment…).
struct GitHubTextSheet: View {
    @Environment(\.palette) private var palette
    let title: String
    let placeholder: String
    let action: String
    /// An empty text is allowed (e.g. Approve without a comment).
    var allowsEmpty = false
    let onDone: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).uiFont(.headline)
            TextEditor(text: $text)
                .uiFont(size: 12)
                .frame(minWidth: 380, minHeight: 120)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(palette.border))
            Text(placeholder).uiFont(.caption).foregroundColor(palette.textDim)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(action) { onDone(text); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!allowsEmpty && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16)
    }
}

// MARK: - Git tab sections

// MARK: - Git tab sections

/// The section picker under the Git tab's branch header, with the repository picker when the
/// folder is a fork (origin and upstream).
struct GitHubSectionPicker: View {
    @Environment(\.palette) private var palette
    @ObservedObject var gitHub: GitHubStore
    @Binding var section: GitSection

    var body: some View {
        VStack(spacing: 0) {
            tabs
            if gitHub.repos.count > 1 {
                repositoryPicker
            }
        }
        .background(palette.bg)
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach(GitSection.allCases, id: \.self) { item in
                PanelTabButton(title: title(item), isSelected: section == item) { section = item }
            }
        }
        .padding(.horizontal, 4).padding(.vertical, 3)
    }

    private var repositoryPicker: some View {
        HStack(spacing: 4) {
            Image(systemName: "shippingbox").uiFont(size: 9).foregroundColor(palette.textDim)
            Picker("", selection: Binding(get: { gitHub.selectedRepo }, set: { gitHub.selectedRepo = $0 })) {
                ForEach(gitHub.repos, id: \.self) { repo in
                    Text(repo.slug + (repo.isUpstream ? " (upstream)" : "")).tag(Optional(repo))
                }
            }
            .labelsHidden().controlSize(.small)
        }
        .padding(.horizontal, 10).padding(.bottom, 3)
    }

    private func title(_ item: GitSection) -> String {
        switch item {
        case .pullRequests where gitHub.prState == "open" && !gitHub.pullRequests.isEmpty:
            return "PRs \(gitHub.pullRequests.count)"
        case .issues where gitHub.issueState == "open" && !gitHub.issues.isEmpty:
            return "Issues \(gitHub.issues.count)"
        case .actions where gitHub.runs.contains(where: \.isActive):
            return "Actions ●"
        default: return item.rawValue
        }
    }
}

/// The current branch's CI, next to its name in the Git tab.
struct GitHubBranchStatus: View {
    @Environment(\.palette) private var palette
    @ObservedObject var gitHub: GitHubStore
    let onTap: () -> Void

    var body: some View {
        if let outcome = gitHub.branchOutcome {
            Button(action: onTap) {
                HStack(spacing: 2) {
                    GitHubOutcomeIcon(outcome: outcome, size: 9)
                    Text("CI").uiFont(size: 9).foregroundColor(palette.textDim)
                }
            }
            .buttonStyle(.plain)
            .help(gitHub.branchRuns.map { "\($0.workflowName): \($0.conclusion ?? $0.status)" }.joined(separator: "\n"))
        }
    }
}

struct GitHubLabelChip: View {
    @Environment(\.palette) private var palette
    let label: GHLabel

    var body: some View {
        let color = Color(hex: Int(label.color ?? "", radix: 16) ?? 0x808080)
        Text(label.name)
            .uiFont(size: 8, weight: .medium)
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(color.opacity(0.25))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(color.opacity(0.6), lineWidth: 0.5))
            .cornerRadius(3)
            .foregroundColor(palette.text)
    }
}
