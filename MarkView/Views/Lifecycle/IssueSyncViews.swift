import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The Sync button of the Issues list (issue #36): runs at once, no preview (REQ-001); disabled
/// with its progress while a run is under way (DEC-009). Not shown while the GitHub integration
/// is off, which never runs `gh`.
struct IssueSyncButton: View {
    @Environment(\.palette) private var palette
    @ObservedObject var sync: IssueSyncRun
    let start: () -> Void
    @AppStorage(Setting.gitHubEnabled) private var gitHubEnabled: Bool

    var body: some View {
        if !gitHubEnabled {
            EmptyView()
        } else if let phase = sync.phase {
            ProgressView().controlSize(.mini).frame(width: 16, height: 16)
                .help("Syncing with GitHub: \(phase)")
        } else {
            Button(action: start) {
                Image(systemName: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Sync to GitHub")
            .foregroundColor(palette.textDim)
            .padding(2)
            .help("Sync to GitHub — close the linked issues of implemented features and fixed bugs")
        }
    }
}

/// Progress of the active run, then the report of the last one (REQ-004): the summary counts
/// unique issues; the rows show each item–issue pair with its outcome and reason.
struct IssueSyncReportView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var sync: IssueSyncRun
    @EnvironmentObject private var flow: FeatureFlowCoordinator
    @EnvironmentObject private var layout: PanelLayout
    @State private var expanded = true
    @State private var showUnlinked = false
    /// Items changed from this report: their rows say so until Sync runs again.
    @State private var changed: Set<String> = []
    /// Height of the rows: the report takes only what it needs, up to 220 points.
    @State private var rowsHeight: CGFloat = 0

    var body: some View {
        if let phase = sync.phase {
            progressRow(phase)
        } else if let report = sync.report {
            reportView(report)
        }
    }

    private func progressRow(_ phase: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "arrow.triangle.2.circlepath").uiFont(size: 9).foregroundColor(palette.blue)
            Text("Sync: \(phase)").uiFont(size: 10).foregroundColor(palette.text).lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).padding(.bottom, 4)
    }

    private func reportView(_ report: IssueSyncReport) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            header(report)
            if let error = report.error {
                Text(error).uiFont(size: 10).foregroundColor(palette.text)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            } else if expanded, !report.rows.isEmpty {
                Text("Sync closes a GitHub issue once every feature (implemented) and bug (fixed) linked to it is done with verified completion (merge, checks and release). It reopens an issue only when a linked item was reopened after it was closed.")
                    .uiFont(size: 9).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
                rowList(report)
            }
        }
        .padding(.horizontal, 8).padding(.bottom, 5)
    }

    private func rowList(_ report: IssueSyncReport) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(report.linkedRows) { row($0, report: report) }
                unlinked(report)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(rowsHeightReader)
        }
        .frame(height: min(max(rowsHeight, 1), 220))
    }

    private var rowsHeightReader: some View {
        GeometryReader { proxy in
            Color.clear.onAppear { rowsHeight = proxy.size.height }
                .onChange(of: proxy.size.height) { rowsHeight = $0 }
        }
    }

    private func header(_ report: IssueSyncReport) -> some View {
        HStack(spacing: 4) {
            Button(action: { expanded.toggle() }) {
                HStack(spacing: 4) {
                    Image(systemName: report.error != nil ? "exclamationmark.triangle.fill"
                          : (expanded ? "chevron.down" : "chevron.right"))
                        .uiFont(size: 8).foregroundColor(report.error != nil ? palette.orange : palette.textDim).frame(width: 10)
                    Text(report.error != nil ? "Sync stopped, nothing changed" : "Sync: \(report.summary)")
                        .uiFont(size: 10, weight: .medium).foregroundColor(palette.text).lineLimit(1).truncationMode(.tail)
                }
            }
            .buttonStyle(.plain)
            .help(report.error ?? "\(report.summary) — \(report.origin), \(report.finished.formatted(date: .omitted, time: .shortened))")
            Spacer(minLength: 2)
            Button(action: { sync.report = nil }) {
                Image(systemName: "xmark.circle.fill").uiFont(size: 10).foregroundColor(palette.textDim)
            }
            .buttonStyle(.plain).help("Hide the sync report")
        }
    }

    /// A row of `linkedRows`: an unlinked row has no target and is listed by `unlinked`.
    @ViewBuilder private func row(_ row: IssueSyncReport.Row, report: IssueSyncReport) -> some View {
        if let target = row.target { linkedRow(row, target: target, origin: report.origin) }
    }

    private func linkedRow(_ row: IssueSyncReport.Row, target: IssueSyncTarget, origin: String) -> some View {
        let inProject = target.repo == origin.lowercased()
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: icon(row.outcome.kind)).uiFont(size: 9).foregroundColor(color(row.outcome.kind)).frame(width: 12)
                Button(target.label(origin: origin)) { open(target, inProject: inProject) }
                    .buttonStyle(.plain)
                    .uiFont(size: 9, weight: .medium, design: .monospaced)
                    .foregroundColor(palette.blue)
                    .fixedSize()
                    .help("Open \(target.repo)#\(target.number) on GitHub")
                Button(row.item.kind == .bug ? row.item.id : row.item.title) { openItem(row.item) }
                    .buttonStyle(.plain)
                    .uiFont(size: 10).foregroundColor(palette.text).lineLimit(1).truncationMode(.tail)
                    .help("Open \(row.item.id) · \(row.item.status.isEmpty ? "no status" : row.item.status)")
            }
            Text(row.outcome.detail).uiFont(size: 9).foregroundColor(palette.textDim)
                .lineLimit(2).padding(.leading, 16)
                .help(row.outcome.detail)
            if row.outcome.kind == .skipped, !row.item.isDone {
                actionLine(row.item, button: row.item.kind == .bug ? "Mark fixed" : "Mark implemented",
                           help: "Ask MarkView to record it as done. It is recorded when merge, checks and the release are evidenced; otherwise you can change it anyway with a reason, but Sync closes an issue only for verified completion") { markDone(row.item) }
            }
        }
        .padding(.vertical, 1)
    }

    @ViewBuilder private func unlinked(_ report: IssueSyncReport) -> some View {
        let rows = report.unlinkedRows
        if !rows.isEmpty {
            Button(action: { showUnlinked.toggle() }) {
                HStack(spacing: 4) {
                    Image(systemName: showUnlinked ? "chevron.down" : "chevron.right").uiFont(size: 8).frame(width: 12)
                    Text("\(rows.count) without an explicit issue link").uiFont(size: 9)
                }
                .foregroundColor(palette.textDim)
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
            .help("Only issue, issues and github fields and full issue URLs count; \"issue #n\" in text does not")
            if showUnlinked {
                ForEach(rows) { row in unlinkedRow(row.item) }
            }
        }
    }

    private func unlinkedRow(_ item: IssueSyncItem) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(item.kind == .bug ? "\(item.id) \(item.title)" : item.title) { openItem(item) }
                .buttonStyle(.plain).uiFont(size: 9).foregroundColor(palette.textDim).lineLimit(1)
            actionLine(item, button: "Link issue…", help: "Write the GitHub issue's number into this item") { linkIssue(item) }
        }.padding(.leading, 16)
    }

    /// A small button under a row, or the note that the item was changed.
    @ViewBuilder private func actionLine(_ item: IssueSyncItem, button: String, help: String, action: @escaping () -> Void) -> some View {
        if changed.contains(item.id) {
            Text("Changed. Run Sync again.").uiFont(size: 9).foregroundColor(palette.green).padding(.leading, 16)
        } else {
            Button(button, action: action)
                .buttonStyle(.plain).uiFont(size: 9, weight: .medium).foregroundColor(palette.blue)
                .padding(.leading, 16).help(help)
        }
    }

    /// The feature in the Issues panel, or the bug report in the editor.
    private func openItem(_ item: IssueSyncItem) {
        let store = flow.features
        switch item.kind {
        case .feature:
            guard store.feature(item.id) != nil else { return }
            layout.leftPanel = "issues"
            layout.issuesFeature = item.id
            store.activeSlug = item.id
        case .bug:
            if let bug = store.bugs.first(where: { $0.key == item.id }) { flow.open(bug.url) }
        }
    }

    /// Set the status that counts as done: a feature implemented, a bug fixed.
    private func markDone(_ item: IssueSyncItem) {
        let store = flow.features
        let kind: IssueKind = item.kind == .feature ? .feature : .bug
        // Where finished work goes from the item's status in this project's workflow (REQ-002).
        guard let target = store.lifecycle.lifecycle(kind, of: item.id).finishTarget(from: store.lifecycle.storedStatus(kind, item.id) ?? item.status) else {
            store.lastError = "\(item.id) has no completion step from its status in this project's workflow."
            return
        }
        // Through the lifecycle: evidence decides; without it the person is asked for a reason (Q-002 B).
        LifecycleStatusChange.start(store: store, kind: kind, issue: item.id, to: target) { changed.insert(item.id) }
    }

    /// Ask for the GitHub issue (a number or its URL) and write it into the item's `issues`.
    private func linkIssue(_ item: IssueSyncItem) {
        let alert = NSAlert()
        alert.messageText = "Link a GitHub issue to \(item.kind == .bug ? item.id : item.title)"
        alert.informativeText = "The number or the URL of the issue. It is written into the item's issues field."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = "123 or https://github.com/…/issues/123"
        alert.accessoryView = field
        alert.addButton(withTitle: "Link")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let digits = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: { !$0.isNumber }).last
        guard let number = digits.flatMap({ Int($0) }), number > 0 else { return }
        let store = flow.features
        let add: (inout FrontMatter) -> Void = { front in
            let existing = front.strings("issues") + front.strings("issue")
            let known = existing.compactMap { Int($0.filter(\.isNumber)) }
            if !known.contains(number) { front.set("issues", list: front.strings("issues") + ["#\(number)"]) }
        }
        switch item.kind {
        case .feature: store.updateFeature(item.id) { front, _ in add(&front) }
        case .bug:
            guard let bug = store.bugs.first(where: { $0.key == item.id }) else { return }
            store.updateBug(bug.url) { front, _ in add(&front) }
        }
        changed.insert(item.id)
    }

    private func open(_ target: IssueSyncTarget, inProject: Bool) {
        if inProject {
            flow.openGitHubIssue(target.number)
        } else if let url = URL(string: "https://github.com/\(target.repo)/issues/\(target.number)") {
            NSWorkspace.shared.open(url)
        }
    }

    private func icon(_ kind: IssueSyncOutcome.Kind) -> String {
        switch kind {
        case .updated: return "checkmark.circle.fill"
        case .unchanged: return "equal.circle"
        case .skipped: return "arrow.uturn.right.circle"
        case .failed: return "xmark.octagon.fill"
        }
    }

    private func color(_ kind: IssueSyncOutcome.Kind) -> Color {
        switch kind {
        case .updated: return palette.green
        case .unchanged: return palette.textDim
        case .skipped: return palette.yellow
        case .failed: return palette.red
        }
    }
}
