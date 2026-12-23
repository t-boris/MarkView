import SwiftUI

/// Left panel: the file tree, or — when the project has docs/features or docs/bugs — its issues:
/// features and bugs, each with its GitHub issue.
struct LeftPanelView: View {
    @EnvironmentObject private var flow: FeatureFlowCoordinator
    @EnvironmentObject private var layout: PanelLayout

    var body: some View {
        LeftPanelContent(store: flow.features, layout: layout)
    }
}

private struct LeftPanelContent: View {
    @Environment(\.palette) private var palette
    @ObservedObject var store: FeatureStore
    /// This window's Files/Issues choice and open feature (BUG-004: not shared between windows).
    @ObservedObject var layout: PanelLayout
    @EnvironmentObject private var flow: FeatureFlowCoordinator
    private var mode: String {
        get { layout.leftPanel }
        nonmutating set { layout.leftPanel = newValue }
    }
    /// The feature opened from the Issues list; kept so "New Feature" can open it.
    private var openFeature: String? {
        get { layout.issuesFeature.isEmpty ? nil : layout.issuesFeature }
        nonmutating set { layout.issuesFeature = newValue ?? "" }
    }

    var body: some View {
        let showingIssues = mode == "issues" && store.hasIssues
        VStack(spacing: 0) {
            if store.hasIssues { switcher(showingIssues: showingIssues) }
            if showingIssues {
                issues
            } else {
                FileTreeView()
            }
        }
        .background(palette.bgSidebar)
    }

    /// The Files / Issues buttons, shown when the project has issues.
    @ViewBuilder private func switcher(showingIssues: Bool) -> some View {
        HStack(spacing: 4) {
            sidebarButton("Files", symbol: "folder", selected: !showingIssues) { mode = "files" }
            sidebarButton("Issues", symbol: "checklist", selected: showingIssues) { mode = "issues" }
        }
        .padding(6)
        Divider().background(palette.border)
    }

    @ViewBuilder private var issues: some View {
        if let slug = openFeature, store.feature(slug) != nil {
            FeatureNavigatorView(store: store, onBack: { openFeature = nil }, onStep: step)
        } else {
            IssuesListView(store: store, batch: flow.bugBatch, open: openFromList)
        }
        // The basket stays in view while features are opened and closed (REQ-001).
        BugBasketView(batch: flow.bugBatch, assistant: store.assistant)
    }

    /// A feature opened from the Issues list: it becomes the active one, the sidebar shows it, the right panel follows and its
    /// overview opens.
    private func openFromList(_ slug: String) {
        show(slug)
        if let feature = store.feature(slug) { flow.open(feature.overviewURL) }
    }

    /// A feature reached with the open feature's Previous and Next: as `openFromList`, but its overview takes the tab of the
    /// overview it leaves (step-through-features REQ-004).
    private func step(to slug: String) {
        let leaving = openFeature.flatMap(store.feature)?.overviewURL
        show(slug)
        if let feature = store.feature(slug) { flow.open(feature.overviewURL, inPlaceOf: leaving) }
    }

    private func show(_ slug: String) {
        store.activeSlug = slug
        openFeature = slug
        flow.showFeatureContext(slug)
    }

    private func sidebarButton(_ title: String, symbol: String, selected: Bool,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .uiFont(size: 11, weight: selected ? .semibold : .regular)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(selected ? palette.bgActive : Color.clear)
                .cornerRadius(5)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Show \(title) sidebar")
    }
}
