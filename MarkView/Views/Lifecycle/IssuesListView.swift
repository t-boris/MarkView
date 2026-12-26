import SwiftUI

/// Features (docs/features/*) and bugs (docs/bugs/*.md) of the project, filtered by the text
/// field and the funnel menu, ordered by the sort menu within each section (issue #24).
struct IssuesListView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var store: FeatureStore
    /// The window's bug basket: open bugs can be put in it from their rows (issue #31).
    @ObservedObject var batch: BugBatch
    let open: (String) -> Void
    @EnvironmentObject private var flow: FeatureFlowCoordinator
    @EnvironmentObject private var requests: WindowRequests
    @State private var filter = ""
    @State private var showFeatures = true
    @State private var showBugs = true
    @State private var statusSelection = BugStatusSelection()
    @State private var showStatusPicker = false
    @State private var targetStatus = ""
    @State private var sharedReason = ""
    @State private var applyingStatus = false
    @State private var batchSummary: BulkBugStatusSummary?

    var body: some View {
        let features = store.listedFeatures().filter { matches($0.title + " " + $0.slug) }
        let bugs = listedBugs
        let visibleBugPaths = Set(bugs.map { store.relativePath($0.url) })
        // Unfiltered, both sections show (with their "+"), even when empty.
        let filtering = !filter.isEmpty || !store.issueFilter.isDefault
        VStack(spacing: 0) {
            searchBar
            if !store.issueFilter.isDefault { activeFilterSummary }
            IssueSyncReportView(sync: store.issueSync)
            Divider().background(palette.border)
            if filtering, features.isEmpty, bugs.isEmpty {
                noMatches
            } else {
                sections(features: features, bugs: bugs, filtering: filtering)
            }
        }
        .onChange(of: visibleBugPaths) { visible in
            guard !applyingStatus else { return }
            statusSelection.prune(keeping: visible)
            if statusSelection.isEmpty { showStatusPicker = false }
        }
        .onChange(of: store.root) { _ in
            resetBulkStatusState()
        }
        .onChange(of: store.lifecycle.workflow.bug.statusIDs) { ids in
            if !targetStatus.isEmpty && !ids.contains(targetStatus) { targetStatus = "" }
        }
        .sheet(item: $batchSummary) { summary in
            BulkBugStatusSummarySheet(summary: summary)
        }
    }

    private var listedBugs: [BugReport] {
        let workflow = store.lifecycle.workflow
        return store.issueSort.sorted(store.bugs.filter {
            matches($0.title + " " + $0.key) && store.issueFilter.matches($0.issueFacts(in: workflow))
        }, facts: { $0.issueFacts(in: workflow) })
    }

    private var searchBar: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass").uiFont(size: 9).foregroundColor(palette.textDim)
            TextField("Filter", text: $filter).textFieldStyle(.plain).uiFont(size: 11)
            filterMenu
            sortMenu
            IssueSyncButton(sync: store.issueSync, start: startSync)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
    }

    private func sections(features: [Feature], bugs: [BugReport], filtering: Bool) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !(filtering && features.isEmpty) { featureSection(features) }
                if !(filtering && bugs.isEmpty) { bugSection(bugs) }
            }
            .padding(.bottom, 10)
        }
    }

    @ViewBuilder
    private func featureSection(_ features: [Feature]) -> some View {
        sectionHeader("Features", count: features.count, expanded: $showFeatures, kind: .feature)
        if showFeatures {
            ForEach(features) { featureRow($0) }
        }
    }

    @ViewBuilder
    private func bugSection(_ bugs: [BugReport]) -> some View {
        let visiblePaths = bugs.map { store.relativePath($0.url) }
        sectionHeader("Bugs", count: bugs.count, expanded: $showBugs, kind: .bug)
        if showBugs {
            if !bugs.isEmpty || !statusSelection.isEmpty {
                BulkBugSelectionBar(
                    selectedCount: statusSelection.count,
                    visibleCount: bugs.count,
                    allSelected: statusSelection.allSelected(in: visiblePaths),
                    isApplying: applyingStatus,
                    pickerOpen: showStatusPicker,
                    onSelectAll: { statusSelection.selectAll(visiblePaths) },
                    onClear: {
                        statusSelection.clear()
                        showStatusPicker = false
                    },
                    onTogglePicker: {
                        showStatusPicker.toggle()
                        if showStatusPicker {
                            targetStatus = ""
                            sharedReason = ""
                        }
                    }
                )
            }
            if showStatusPicker && !statusSelection.isEmpty {
                BulkBugStatusPicker(
                    statuses: store.lifecycle.workflow.bug.statuses,
                    targetStatus: $targetStatus,
                    sharedReason: $sharedReason,
                    selectedCount: statusSelection.count,
                    isApplying: applyingStatus,
                    onCancel: { showStatusPicker = false },
                    onApply: { applyBulkStatus(in: bugs) }
                )
            }
            ForEach(bugs) { bugRow($0) }
        }
    }

    private func featureRow(_ feature: Feature) -> some View {
        HStack(spacing: 5) {
            Button(action: { open(feature.slug) }) {
                HStack(spacing: 5) {
                    Image(systemName: feature.isStructured ? "square.stack.3d.up" : "doc.text")
                        .uiFont(size: 9).foregroundColor(palette.blue).frame(width: 12)
                    Text(feature.title).uiFont(size: 11).foregroundColor(palette.text).lineLimit(1)
                    Spacer(minLength: 2)
                }
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(feature.title + "\n" + feature.slug)
            IssueLinks(numbers: feature.issueNumbers)
            let facts = feature.issueFacts(in: store.lifecycle.workflow)
            // A finished feature's badge says it all (readiness-in-the-issues-list REQ-002).
            if !IssueStatus.isClosed(facts) {
                let readiness = feature.readiness
                Text("\(readiness)%").uiFont(size: 9, design: .monospaced)
                    .foregroundColor(ReadinessBar.color(readiness, palette))
                    .fixedSize()
                    .layoutPriority(1)
                    .help(feature.readinessSummary)
            }
            // Without a status the feature reads as its default (Idea / Draft), muted.
            IssueStatusBadge(text: FeatureVocabulary.label(feature.status), tone: IssueStatus.tone(facts),
                             muted: feature.front.string("status").isEmpty)
        }
        .padding(.leading, 18).padding(.trailing, 8)
    }

    private func bugRow(_ bug: BugReport) -> some View {
        let path = store.relativePath(bug.url)
        let selected = statusSelection.contains(path)
        return HStack(spacing: 0) {
            statusSelectionToggle(bug, path: path, selected: selected)
            bugSummary(bug)
            basketToggle(bug)
        }
        .background(selected ? palette.blue.opacity(0.10) : Color.clear)
    }

    private func statusSelectionToggle(_ bug: BugReport, path: String, selected: Bool) -> some View {
        Button(action: {
            statusSelection.toggle(path)
            if statusSelection.isEmpty { showStatusPicker = false }
        }) {
            Image(systemName: selected ? "checkmark.square.fill" : "square")
                .uiFont(size: 10)
                .foregroundColor(selected ? palette.blue : palette.textDim)
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(applyingStatus)
        .padding(.leading, 10)
        .accessibilityLabel("\(selected ? "Deselect" : "Select") \(bug.key) \(bug.title)")
        .help("\(selected ? "Deselect" : "Select") \(bug.key) for bulk status change\n\(path)")
    }

    private func applyBulkStatus(in bugs: [BugReport]) {
        let chosenTarget = targetStatus
        let reason = sharedReason
        let selected = statusSelection.selectedBugs(in: bugs) { store.relativePath($0.url) }
        guard !chosenTarget.isEmpty, !selected.isEmpty else { return }
        let startedRoot = store.root
        applyingStatus = true
        let started = store.jobs.start("bulk-bug-status") {
            let summary = await BulkBugStatusRunner.run(store: store, bugs: selected, to: chosenTarget, sharedReason: reason)
            guard !Task.isCancelled, store.root == startedRoot else {
                applyingStatus = false
                return
            }
            applyingStatus = false
            statusSelection.clear()
            showStatusPicker = false
            targetStatus = ""
            sharedReason = ""
            batchSummary = summary
        }
        if !started { applyingStatus = false }
    }

    private func resetBulkStatusState() {
        statusSelection.clear()
        showStatusPicker = false
        targetStatus = ""
        sharedReason = ""
        applyingStatus = false
        batchSummary = nil
    }

    /// In the basket, or open and can go in; other bugs keep the space empty so rows line up.
    @ViewBuilder private func basketToggle(_ bug: BugReport) -> some View {
        let inBasket = batch.contains(bug)
        if inBasket || batch.canAdd(bug) {
            Button(action: { batch.toggle(bug) }) {
                Image(systemName: inBasket ? "basket.fill" : "basket").uiFont(size: 9)
                    .foregroundColor(inBasket ? palette.blue : palette.textDim)
                    .frame(width: 18, height: 16).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 4)
            .help(inBasket ? "Remove from basket" : "Add to basket — fix several bugs in one AI run")
        } else {
            Color.clear.frame(width: 22, height: 16)
        }
    }

    private func bugSummary(_ bug: BugReport) -> some View {
        HStack(spacing: 5) {
            bugButton(bug)
            IssueLinks(numbers: bug.issueNumbers)
            IssueStatusBadge(text: bug.hasStatus ? IssueStatus.normalize(bug.status) : "open",
                             tone: IssueStatus.tone(bug.issueFacts(in: store.lifecycle.workflow)), muted: !bug.hasStatus)
        }
        .padding(.leading, 4).padding(.trailing, 2)
    }

    private func bugButton(_ bug: BugReport) -> some View {
        Button(action: {
            flow.showFeatureContext(nil)
            flow.open(bug.url)
        }) {
            bugLabel(bug)
        }
        .buttonStyle(.plain)
        .help(bug.title + "\n\(bug.key) · \(bug.status)\(bug.severity.isEmpty ? "" : " · \(bug.severity)")")
    }

    private func bugLabel(_ bug: BugReport) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "ladybug").uiFont(size: 9)
                .foregroundColor(["critical", "high"].contains(bug.severity) ? palette.red : palette.orange).frame(width: 12)
            Text(bug.key).uiFont(size: 9, design: .monospaced).foregroundColor(palette.textDim)
            Text(bug.title).uiFont(size: 11).foregroundColor(!bug.hasStatus || store.lifecycle.workflow.role(.bug, IssueStatus.normalize(bug.status)) == .notStarted ? palette.text : palette.textDim).lineLimit(1)
            Spacer(minLength: 2)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }

    /// Status, type and implementation toggles; highlighted while any is on (DEC-001, DEC-006).
    private var filterMenu: some View {
        let active = !store.issueFilter.isDefault
        return Menu {
            ForEach(IssueFilterToggle.Group.allCases, id: \.self) { filterSection($0) }
            if active {
                Divider()
                Button("Reset Filter") { store.issueFilter = IssueFilter() }
            }
        } label: {
            Image(systemName: active ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 3).fill(active ? palette.blue.opacity(0.35) : Color.clear))
        .help(active ? "Filter: \(store.issueFilter.summary)" : "Filter by status and type")
    }

    private func filterSection(_ group: IssueFilterToggle.Group) -> some View {
        Section(group.title) {
            ForEach(group.toggles, id: \.self) { filterToggle($0) }
        }
    }

    private func filterToggle(_ toggle: IssueFilterToggle) -> some View {
        Toggle(toggle.title, isOn: Binding(get: { store.issueFilter.selected.contains(toggle) },
                                           set: { _ in store.issueFilter.toggle(toggle) }))
    }

    /// Date or priority, and the direction; a new field starts newest / highest first (DEC-008).
    private var sortMenu: some View {
        let sort = store.issueSort
        return Menu {
            Section("Sort By") {
                ForEach(IssueSort.Field.allCases, id: \.self) { sortFieldToggle($0, sort: sort) }
            }
            Section("Order") {
                ForEach([true, false], id: \.self) { sortOrderToggle(descending: $0, sort: sort) }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .padding(2)
        .help("Sort: \(sort.field.title), \(sort.directionTitle.lowercased())")
    }

    private func sortFieldToggle(_ field: IssueSort.Field, sort: IssueSort) -> some View {
        Toggle(field.title, isOn: Binding(get: { sort.field == field },
                                          set: { _ in if sort.field != field { store.issueSort = IssueSort(field: field) } }))
    }

    private func sortOrderToggle(descending: Bool, sort: IssueSort) -> some View {
        Toggle(IssueSort.directionTitle(sort.field, descending: descending),
               isOn: Binding(get: { sort.descending == descending },
                             set: { _ in store.issueSort.descending = descending }))
    }

    /// "Open · Bugs  ✕": the funnel filter in force; ✕ clears it, not the text or the sort (DEC-010).
    private var activeFilterSummary: some View {
        HStack(spacing: 4) {
            Image(systemName: "line.3.horizontal.decrease").uiFont(size: 8).foregroundColor(palette.blue)
            Text(store.issueFilter.summary).uiFont(size: 10).foregroundColor(palette.text)
                .lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 2)
            Button(action: { store.issueFilter = IssueFilter() }) {
                Image(systemName: "xmark.circle.fill").uiFont(size: 10).foregroundColor(palette.textDim)
            }
            .buttonStyle(.plain).help("Reset the filter")
        }
        .padding(.horizontal, 8).padding(.bottom, 4)
    }

    /// Nothing matches the text and the funnel together: one action clears both (DEC-009).
    private var noMatches: some View {
        VStack(spacing: 6) {
            Text("No matching items").uiFont(size: 11).foregroundColor(palette.textDim)
            Button("Reset Filters") {
                store.issueFilter = IssueFilter()
                filter = ""
            }
            .uiFont(size: 11)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 16)
    }

    /// Every listed feature and bug, whatever the filter shows (issue #36).
    private func startSync() {
        guard let root = store.root else { return }
        store.issueSync.start(root: root, features: store.features.map(\.folder), bugs: store.bugs.map(\.url), lifecycle: store.lifecycle)
    }

    private func matches(_ text: String) -> Bool {
        filter.isEmpty || text.localizedCaseInsensitiveContains(filter)
    }

    private func sectionHeader(_ title: String, count: Int, expanded: Binding<Bool>, kind: IntakeKind) -> some View {
        HStack(spacing: 5) {
            Button(action: { expanded.wrappedValue.toggle() }) {
                HStack(spacing: 5) {
                    Image(systemName: expanded.wrappedValue ? "chevron.down" : "chevron.right").uiFont(size: 8).foregroundColor(palette.textDim).frame(width: 10)
                    Text(title.uppercased()).uiFont(size: 9, weight: .bold).foregroundColor(palette.textDim)
                    Text("\(count)").uiFont(size: 9, design: .monospaced).foregroundColor(palette.textDim)
                }
            }.buttonStyle(.plain)
            Spacer()
            Button(action: { requests.intake = IntakeRequest(kind: kind) }) {
                Image(systemName: "plus").uiFont(size: 9).foregroundColor(palette.textDim)
            }.buttonStyle(.plain).help(kind.title)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
    }
}

/// Status of a feature or bug in its row: up to 12 characters, then cut with the whole value in
/// the tooltip; the title gives way first (DEC-014).
struct IssueStatusBadge: View {
    @Environment(\.palette) private var palette
    let text: String
    let tone: IssueStatus.Tone
    /// No status written: the default is shown dimmed.
    var muted = false

    var body: some View {
        let color = muted ? palette.textDim : toneColor
        Text(text.count > 12 ? String(text.prefix(11)) + "…" : text)
            .uiFont(size: 9, weight: .medium)
            .foregroundColor(color)
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 3).fill(color.opacity(0.15)))
            .fixedSize()
            .layoutPriority(1)
            .help(muted ? "No status set: \(text)" : "Status: \(text)")
    }

    private var toneColor: Color {
        switch tone {
        case .open: return palette.blue
        case .active: return palette.yellow
        case .done: return palette.green
        case .dropped: return palette.textDim
        }
    }
}

/// Keep linked issues accessible within a sidebar row's width.
struct IssueLinks: View {
    @Environment(\.palette) private var palette
    let numbers: [Int]
    @EnvironmentObject private var flow: FeatureFlowCoordinator

    var body: some View {
        if numbers.count > 1 {
            issueMenu
        } else if let number = numbers.first {
            Button("#\(number)") { flow.openGitHubIssue(number) }
                .buttonStyle(.plain)
                .uiFont(size: 9, weight: .medium, design: .monospaced)
                .foregroundColor(palette.blue)
                .fixedSize()
                .help("Open GitHub issue #\(number)")
        }
    }

    private var issueMenu: some View {
        Menu {
            ForEach(numbers, id: \.self) { number in
                Button("#\(number)") { flow.openGitHubIssue(number) }
            }
        } label: {
            Label("\(numbers.count)", systemImage: "link")
                .uiFont(size: 9, weight: .medium, design: .monospaced)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .controlSize(.mini)
        .tint(palette.blue)
        .fixedSize()
        .accessibilityLabel("\(numbers.count) linked GitHub issues")
        .help("Show linked GitHub issues")
    }
}
