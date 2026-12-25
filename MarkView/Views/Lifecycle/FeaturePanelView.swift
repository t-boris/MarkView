import SwiftUI

/// Right panel "Feature" tab: stages, readiness, the AI around the open document.
struct FeaturePanelView: View {
    @Environment(\.palette) var palette
    @ObservedObject var store: FeatureStore
    @ObservedObject var assistant: FeatureAssistant
    @EnvironmentObject private var tabs: TabsController
    @EnvironmentObject private var fileTree: WorkspaceFileTreeStore
    /// This window's stage (BUG-004: not shared between windows).
    @ObservedObject var layout: PanelLayout
    var stage: FeatureStage {
        get { layout.featureStage }
        nonmutating set { layout.featureStage = newValue }
    }
    @State var showConditions = false
    @State var cleanup: Set<FeatureCleanup>?
    @State var confirmRestart = false
    @State var confirmDelete = false

    init(store: FeatureStore, layout: PanelLayout) {
        self.store = store
        self.assistant = store.assistant
        self.layout = layout
    }

    var body: some View {
        VStack(spacing: 0) { panelContent }
        .background(palette.bgSidebar)
        // Every card watches the AI engine itself, so "working…" shows the moment a step starts.
        .environmentObject(assistant)
    }

    @ViewBuilder
    private var panelContent: some View {
        if fileTree.rootNode == nil {
            panelEmpty("Open a folder to work on features.")
        } else if let bug = openBug {
            bugContent(bug)
        } else if let feature = store.active {
            featureContent(feature)
        } else {
            panelEmpty("Create a feature with +, or choose one from navigation.")
        }
    }

    /// A bug report open in the editor: its investigation and the discussion that agrees on it before the handoff.
    @ViewBuilder
    private func bugContent(_ bug: BugReport) -> some View {
        ScrollViewReader { proxy in
            ScrollView { bugReport(bug) }
            // A new entry of the conversation (the user's or the assistant's) is scrolled into view.
            .onChange(of: bug.discussion) { _ in
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(BugPanelView.conversationEnd, anchor: .bottom) }
            }
        }
        BugDiscussionInput(bug: bug)
    }

    private func bugReport(_ bug: BugReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            errors
            actionProgress
            KeptAssumptionsView(project: store.root, place: .file(bug.url, in: store.root))
            BugPanelView(store: store, bug: bug)
        }
        .padding(10)
    }

    @ViewBuilder
    private func featureContent(_ feature: Feature) -> some View {
        header(feature)
        Divider().background(palette.border)
        ScrollViewReader { proxy in
            ScrollView { featureSections(feature) }
            // A new answer (discussion, contextual action) is scrolled into view.
            .onChange(of: assistant.results.first?.id) { id in
                guard let id else { return }
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .top) }
            }
        }
        DiscussionInput(store: store, feature: feature)
    }

    private func featureSections(_ feature: Feature) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            errors
            actionProgress
            KeptAssumptionsView(project: store.root, place: .file(feature.folder, in: store.root))
            if let located = openObject, located.feature.slug == feature.slug, let object = located.object {
                ObjectContextView(store: store, feature: feature, object: object)
            }
            results(feature)
            removedBanner(feature)
            stageView(feature)
            IssueLifecycleSection(store: store, kind: .feature, issue: feature.slug, status: feature.status)
                .id("lifecycle-feature-\(feature.slug)")
        }
        .padding(10)
    }

    @ViewBuilder
    private func stageView(_ feature: Feature) -> some View {
        switch stage {
        case .explore: ExploreStageView(store: store, feature: feature)
        case .review: ReviewStageView(store: store, feature: feature)
        case .build: BuildStageView(store: store, feature: feature)
        }
    }

    private var openObject: (feature: Feature, object: FeatureObject?)? {
        tabs.activeTab.flatMap { store.locate($0.url) }
    }

    @ViewBuilder private var actionProgress: some View {
        ForEach(assistant.actions.values.sorted { $0.started > $1.started }, id: \.key) { action in
            ActionProgressCard(action: action, assistant: assistant)
        }
    }

    private var openBug: BugReport? {
        tabs.activeTab.flatMap { store.bug(at: $0.url) }
    }

    /// Requirements or decisions were deleted: offer a question round about what they settled.
    @ViewBuilder
    private func removedBanner(_ feature: Feature) -> some View {
        let removed = feature.front.strings("removed_since_explore")
        if !removed.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Text("Removed from the specification").uiFont(size: 10, weight: .semibold).foregroundColor(palette.orange)
                Text(removed.joined(separator: "\n")).uiFont(size: 10).foregroundColor(palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                removedActions(feature)
            }
            .padding(8).background(palette.orange.opacity(0.08)).cornerRadius(5)
        }
    }

    @ViewBuilder
    private func removedActions(_ feature: Feature) -> some View {
        if assistant.isRunning("explore:" + feature.slug) {
            Working(text: "Asking about what they settled…")
        } else {
            FlowButtons {
                SmallButton(title: "Re-explore", icon: "sparkles", prominent: true) { reexplore(feature.slug) }
                    .help("A question round about what the removed requirements and decisions settled")
                SmallButton(title: "Dismiss") { dismissRemoved(feature.slug) }
            }
        }
    }

    private func reexplore(_ slug: String) {
        stage = .explore
        assistant.start("explore:" + slug) { await $0.reexplore(slug) }
    }

    private func dismissRemoved(_ slug: String) {
        store.updateFeature(slug) { front, _ in front["removed_since_explore"] = nil }
    }

    @ViewBuilder
    private var errors: some View {
        if let error = store.lastError ?? assistant.error {
            errorBanner(error)
        }
    }

    private func errorBanner(_ error: String) -> some View {
        HStack(alignment: .top, spacing: 4) {
            Image(systemName: "exclamationmark.triangle").uiFont(size: 9).foregroundColor(palette.red)
            Text(error).uiFont(size: 10).foregroundColor(palette.red).textSelection(.enabled)
            Spacer()
            Button(action: { store.lastError = nil; assistant.error = nil }) {
                Image(systemName: "xmark").uiFont(size: 8).foregroundColor(palette.textDim)
            }.buttonStyle(.plain)
        }
        .padding(6).background(palette.red.opacity(0.1)).cornerRadius(4)
    }

    @ViewBuilder
    private func results(_ feature: Feature) -> some View {
        let items = assistant.results.filter { $0.feature == nil || $0.feature == feature.slug }
        ForEach(items) { item in ResultCard(store: store, result: item, feature: feature).id(item.id) }
    }

    private func panelEmpty(_ text: String) -> some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "square.stack.3d.up").uiFont(size: 22).foregroundColor(palette.textDim)
            Text(text).uiFont(size: 11).foregroundColor(palette.textDim).multilineTextAlignment(.center).padding(.horizontal, 16)
            Spacer()
        }.frame(maxWidth: .infinity)
    }
}


/// One running or finished AI action of the panel: its stage, elapsed time and what was left of a stopped run.
private struct ActionProgressCard: View {
    @Environment(\.palette) private var palette
    let action: FeatureAssistant.ActionState
    let assistant: FeatureAssistant

    private var isUnfinished: Bool { action.phase == .stopped || action.phase == .failed }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            titleRow
            Text("\(action.scope) · \(action.assistant) → \(action.output)")
                .uiFont(size: 10).foregroundColor(palette.textDim).lineLimit(2)
            Text(action.stage).uiFont(size: 10)
                .foregroundColor(action.phase == .failed ? palette.red : palette.textDim)
            if action.phase == .running { ProgressView().controlSize(.mini) }
            unfinishedNotes
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.bgActive)
        .cornerRadius(6)
    }

    private var titleRow: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .foregroundColor(action.phase == .failed ? palette.red : palette.blue)
            Text(action.title)
                .uiFont(size: 11, weight: .semibold)
            Spacer()
            trailingControls
        }
    }

    private var icon: String {
        action.phase == .running ? "sparkle" :
            action.phase == .completed ? "checkmark.circle" : "exclamationmark.circle"
    }

    @ViewBuilder
    private var trailingControls: some View {
        if action.phase == .running {
            elapsed
            Button("Stop") { assistant.stopAction(action.key) }
        } else {
            Button { assistant.dismissAction(action.key) } label: { Image(systemName: "xmark") }
                .help("Dismiss action status")
        }
    }

    private var elapsed: some View {
        TimelineView(.periodic(from: action.started, by: 1)) { context in
            Text("\(Int(context.date.timeIntervalSince(action.started)))s")
                .uiFont(size: 10, design: .monospaced)
        }
    }

    @ViewBuilder
    private var unfinishedNotes: some View {
        if isUnfinished, !action.partial.isEmpty {
            Text(action.partial.prefix(600)).uiFont(size: 10)
                .lineLimit(6).textSelection(.enabled)
            Text("Incomplete output").uiFont(size: 9).foregroundColor(palette.orange)
        }
        if isUnfinished {
            Text("Run this action again from its original control to retry.")
                .uiFont(size: 9).foregroundColor(palette.textDim)
        }
    }
}
