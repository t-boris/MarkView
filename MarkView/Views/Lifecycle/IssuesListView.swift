import SwiftUI

/// Features (docs/features/*) and bugs (docs/bugs/*.md) of the project, filtered by the text
/// field and the funnel menu, ordered by the sort menu within each section (issue #24).
/// Supports Current/Archive views with single-item and bulk archiving (#597) alongside
/// bulk bug status changes (#596) and the Fix with AI bug basket (#31).
struct IssuesListView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var store: FeatureStore
    /// The window's bug basket: open bugs can be put in it from their rows (issue #31).
    @ObservedObject var batch: BugBatch
    let open: (String) -> Void
    @EnvironmentObject private var flow: FeatureFlowCoordinator
    @EnvironmentObject private var requests: WindowRequests
    @State private var viewMode: IssueListViewMode = .current
    @State private var filter = ""
    @State private var showFeatures = true
    @State private var showBugs = true
    @State private var statusSelection = BugStatusSelection()
    @State private var showStatusPicker = false
    @State private var targetStatus = ""
    @State private var sharedReason = ""
    @State private var applyingStatus = false
    @State private var batchSummary: BulkBugStatusSummary?
    @State private var archiveSelectionMode = false
    @State private var archiveSelection = IssueArchiveSelection()

    var body: some View {
        let currentFeatures = store.listedFeatures().filter { matches($0.title + " " + $0.slug) }
        let currentBugs = store.listedBugs().filter { matches($0.title + " " + $0.key) }
        let visibleCurrentBugPaths = Set(currentBugs.map { store.relativePath($0.url) })
        let eligibleArchiveIDs: [IssueArchiveID] =
            currentFeatures.filter { store.isClosed($0) }.map { store.archiveID(for: $0) }
            + currentBugs.filter { store.isClosed($0) }.map { store.archiveID(for: $0) }
        let eligibleArchiveIDSet = Set(eligibleArchiveIDs)

        let archiveFeatures = store.archivedFeatures().filter { matches($0.title + " " + $0.slug) }
        let archiveBugs = store.archivedBugs().filter { matches($0.title + " " + $0.key) }
        // Unfiltered, both sections show (with their "+"), even when empty.
        let filtering = !filter.isEmpty || !store.issueFilter.isDefault

        VStack(spacing: 0) {
            IssueViewModeSwitcher(viewMode: $viewMode, archivedCount: store.archivedIssueCount)
            searchBar
            if viewMode == .current && !store.issueFilter.isDefault { activeFilterSummary }
            IssueSyncReportView(sync: store.issueSync)
            Divider().background(palette.border)
            if viewMode == .archive {
                archiveContent(features: archiveFeatures, bugs: archiveBugs)
            } else {
                currentContent(features: currentFeatures, bugs: currentBugs, filtering: filtering,
                               eligibleArchiveIDs: eligibleArchiveIDs)
            }
        }
        .onChange(of: visibleCurrentBugPaths) { visible in
            guard !applyingStatus else { return }
            statusSelection.prune(keeping: visible)
            if statusSelection.isEmpty { showStatusPicker = false }
        }
        .onChange(of: eligibleArchiveIDSet) { eligible in
            archiveSelection.prune(keeping: eligible)
        }
        .onChange(of: viewMode) { mode in
            archiveSelectionMode = false
            archiveSelection.selectNone()
            if mode == .archive { showStatusPicker = false }
        }
        .onChange(of: store.root) { _ in
            resetBulkStatusState()
            viewMode = .current
            archiveSelectionMode = false
            archiveSelection.selectNone()
        }
        .onChange(of: store.lifecycle.workflow.bug.statusIDs) { ids in
            if !targetStatus.isEmpty && !ids.contains(targetStatus) { targetStatus = "" }
        }
        .sheet(item: $batchSummary) { summary in
            BulkBugStatusSummarySheet(summary: summary)
        }
    }

    @ViewBuilder
    private func currentContent(features: [Feature], bugs: [BugReport], filtering: Bool,
                                eligibleArchiveIDs: [IssueArchiveID]) -> some View {
        if filtering, features.isEmpty, bugs.isEmpty {
            noMatches
        } else {
            currentSections(features: features, bugs: bugs, filtering: filtering)
        }
        if archiveSelectionMode {
            BulkArchiveSelectionBar(
                selectedCount: archiveSelection.count,
                eligibleCount: eligibleArchiveIDs.count,
                allSelected: archiveSelection.allSelected(in: eligibleArchiveIDs),
                onSelectAll: { archiveSelection.selectAll(eligible: eligibleArchiveIDs) },
                onSelectNone: { archiveSelection.selectNone() },
                onArchiveSelected: archiveSelectedIssues,
                onExit: exitArchiveSelectionMode
            )
        }
    }

    @ViewBuilder
    private func archiveContent(features: [Feature], bugs: [BugReport]) -> some View {
        if !filter.isEmpty && features.isEmpty && bugs.isEmpty {
            IssueArchiveNoMatchesView { clearSearchAndResetCurrentFilters() }
        } else if features.isEmpty && bugs.isEmpty {
            IssueArchiveEmptyView { viewMode = .current }
        } else {
            archiveSections(features: features, bugs: bugs)
        }
    }

    private var searchBar: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass").uiFont(size: 9).foregroundColor(palette.textDim)
            TextField("Filter", text: $filter).textFieldStyle(.plain).uiFont(size: 11)
            if viewMode == .current { filterMenu }
            sortMenu
            IssueSyncButton(sync: store.issueSync, start: startSync)
            if viewMode == .current { archiveSelectionModeToggle }
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
    }

    private var archiveSelectionModeToggle: some View {
        Button(action: toggleArchiveSelectionMode) {
            Image(systemName: archiveSelectionMode ? "checkmark.circle.fill" : "archivebox")
                .uiFont(size: 11)
                .foregroundColor(archiveSelectionMode ? palette.blue : palette.textDim)
                .padding(2)
                .background(RoundedRectangle(cornerRadius: 3).fill(archiveSelectionMode ? palette.blue.opacity(0.25) : Color.clear))
        }
        .buttonStyle(.plain)
        .disabled(applyingStatus)
        .accessibilityLabel(archiveSelectionMode ? "Exit bulk archive selection" : "Select closed issues to archive")
        .help(archiveSelectionMode ? "Exit bulk archive selection" : "Select closed issues to archive")
    }

    private func toggleArchiveSelectionMode() {
        archiveSelectionMode.toggle()
        archiveSelection.selectNone()
        if archiveSelectionMode { showStatusPicker = false }
    }

    private func exitArchiveSelectionMode() {
        archiveSelectionMode = false
        archiveSelection.selectNone()
    }

    private func archiveSelectedIssues() {
        _ = store.archiveIssues(archiveSelection.ids)
        archiveSelection.selectNone()
    }

    private func clearSearchAndResetCurrentFilters() {
        IssueArchive.clearSearchAndResetCurrentFilters(query: &filter, filter: &store.issueFilter)
    }

    private func currentSections(features: [Feature], bugs: [BugReport], filtering: Bool) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !(filtering && features.isEmpty) { currentFeatureSection(features) }
                if !(filtering && bugs.isEmpty) { currentBugSection(bugs) }
            }
            .padding(.bottom, 10)
        }
    }

    private func archiveSections(features: [Feature], bugs: [BugReport]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !features.isEmpty {
                    sectionHeader("Features", count: features.count, expanded: $showFeatures, kind: .feature, showAdd: false)
                    if showFeatures {
                        ForEach(features) { archiveFeatureRow($0) }
                    }
                }
                if !bugs.isEmpty {
                    sectionHeader("Bugs", count: bugs.count, expanded: $showBugs, kind: .bug, showAdd: false)
                    if showBugs {
                        ForEach(bugs) { archiveBugRow($0) }
                    }
                }
            }
            .padding(.bottom, 10)
        }
    }

    @ViewBuilder
    private func currentFeatureSection(_ features: [Feature]) -> some View {
        sectionHeader("Features", count: features.count, expanded: $showFeatures, kind: .feature)
        if showFeatures {
            ForEach(features) { currentFeatureRow($0) }
        }
    }

    @ViewBuilder
    private func currentBugSection(_ bugs: [BugReport]) -> some View {
        let visiblePaths = bugs.map { store.relativePath($0.url) }
        sectionHeader("Bugs", count: bugs.count, expanded: $showBugs, kind: .bug)
        if showBugs {
            if !archiveSelectionMode && (!bugs.isEmpty || !statusSelection.isEmpty) {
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
            if !archiveSelectionMode && showStatusPicker && !statusSelection.isEmpty {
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
            ForEach(bugs) { currentBugRow($0) }
        }
    }

    private func currentFeatureRow(_ feature: Feature) -> some View {
        let facts = feature.issueFacts(in: store.lifecycle.workflow)
        let closed = IssueStatus.isClosed(facts)
        let archiveID = store.archiveID(for: feature)
        let picked = archiveSelectionMode && archiveSelection.contains(archiveID)
        return HStack(spacing: 0) {
            if archiveSelectionMode {
                archiveSelectionToggle(id: archiveID, label: feature.title, eligible: closed, selected: picked)
            }
            HStack(spacing: 5) {
                featureOpenButton(feature)
                IssueLinks(numbers: feature.issueNumbers)
                // A finished feature's badge says it all (readiness-in-the-issues-list REQ-002).
                if !closed {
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
            .padding(.leading, archiveSelectionMode ? 4 : 18)
            .padding(.trailing, 2)
            if closed {
                archiveRowButton(label: "Archive \(feature.title)") { store.archiveFeature(feature) }
            } else {
                Color.clear.frame(width: 22, height: 16)
            }
        }
        .background(picked ? palette.blue.opacity(0.10) : Color.clear)
    }

    private func archiveFeatureRow(_ feature: Feature) -> some View {
        let facts = feature.issueFacts(in: store.lifecycle.workflow)
        return HStack(spacing: 0) {
            HStack(spacing: 5) {
                featureOpenButton(feature)
                IssueLinks(numbers: feature.issueNumbers)
                IssueStatusBadge(text: FeatureVocabulary.label(feature.status), tone: IssueStatus.tone(facts),
                                 muted: feature.front.string("status").isEmpty)
            }
            .padding(.leading, 18)
            .padding(.trailing, 2)
            restoreRowButton(label: "Restore \(feature.title) to Current") { store.restoreFeature(feature) }
        }
    }

    private func featureOpenButton(_ feature: Feature) -> some View {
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
    }

    private func currentBugRow(_ bug: BugReport) -> some View {
        let path = store.relativePath(bug.url)
        let closed = store.isClosed(bug)
        let archiveID = store.archiveID(for: bug)
        let archivePicked = archiveSelectionMode && archiveSelection.contains(archiveID)
        let statusSelected = !archiveSelectionMode && statusSelection.contains(path)
        let showBasket = !archiveSelectionMode && (batch.contains(bug) || batch.canAdd(bug))
        return HStack(spacing: 0) {
            if archiveSelectionMode {
                archiveSelectionToggle(id: archiveID, label: "\(bug.key) \(bug.title)", eligible: closed, selected: archivePicked)
            } else {
                statusSelectionToggle(bug, path: path, selected: statusSelected)
            }
            bugSummary(bug)
            if showBasket { basketToggle(bug) }
            if closed {
                archiveRowButton(label: "Archive \(bug.key) \(bug.title)") { store.archiveBug(bug) }
            } else if !showBasket {
                Color.clear.frame(width: 22, height: 16)
            }
        }
        .background((archivePicked || statusSelected) ? palette.blue.opacity(0.10) : Color.clear)
    }

    private func archiveBugRow(_ bug: BugReport) -> some View {
        HStack(spacing: 0) {
            bugSummary(bug)
                .padding(.leading, 14)
            restoreRowButton(label: "Restore \(bug.key) \(bug.title) to Current") { store.restoreBug(bug) }
        }
    }

    private func archiveSelectionToggle(id: IssueArchiveID, label: String, eligible: Bool, selected: Bool) -> some View {
        Button(action: { archiveSelection.toggle(id, eligible: eligible) }) {
            Image(systemName: selected ? "checkmark.square.fill" : "square")
                .uiFont(size: 10)
                .foregroundColor(selected ? palette.blue : palette.textDim.opacity(eligible ? 1.0 : 0.35))
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!eligible)
        .padding(.leading, 10)
        .accessibilityLabel("\(selected ? "Deselect" : "Select") \(label)")
        .help(eligible ? "\(selected ? "Deselect" : "Select") \(label) for archiving" : "Only closed issues can be archived")
    }

    private func archiveRowButton(label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "archivebox").uiFont(size: 9)
                .foregroundColor(palette.textDim)
                .frame(width: 18, height: 16).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.trailing, 4)
        .accessibilityLabel(label)
        .help(label)
    }

    private func restoreRowButton(label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "arrow.uturn.backward").uiFont(size: 9)
                .foregroundColor(palette.textDim)
                .frame(width: 18, height: 16).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.trailing, 4)
        .accessibilityLabel(label)
        .help(label)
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

    /// In the basket, or open and can go in.
    private func basketToggle(_ bug: BugReport) -> some View {
        let inBasket = batch.contains(bug)
        return Button(action: { batch.toggle(bug) }) {
            Image(systemName: inBasket ? "basket.fill" : "basket").uiFont(size: 9)
                .foregroundColor(inBasket ? palette.blue : palette.textDim)
                .frame(width: 18, height: 16).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.trailing, 4)
        .help(inBasket ? "Remove from basket" : "Add to basket — fix several bugs in one AI run")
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

    /// Every listed feature and bug, whatever the filter or Archive view shows (issue #36, #597).
    private func startSync() {
        guard let root = store.root else { return }
        store.issueSync.start(root: root, features: store.features.map(\.folder), bugs: store.bugs.map(\.url), lifecycle: store.lifecycle)
    }

    private func matches(_ text: String) -> Bool {
        filter.isEmpty || text.localizedCaseInsensitiveContains(filter)
    }

    private func sectionHeader(_ title: String, count: Int, expanded: Binding<Bool>, kind: IntakeKind, showAdd: Bool = true) -> some View {
        HStack(spacing: 5) {
            Button(action: { expanded.wrappedValue.toggle() }) {
                HStack(spacing: 5) {
                    Image(systemName: expanded.wrappedValue ? "chevron.down" : "chevron.right").uiFont(size: 8).foregroundColor(palette.textDim).frame(width: 10)
                    Text(title.uppercased()).uiFont(size: 9, weight: .bold).foregroundColor(palette.textDim)
                    Text("\(count)").uiFont(size: 9, design: .monospaced).foregroundColor(palette.textDim)
                }
            }.buttonStyle(.plain)
            Spacer()
            if showAdd {
                Button(action: { requests.intake = IntakeRequest(kind: kind) }) {
                    Image(systemName: "plus").uiFont(size: 9).foregroundColor(palette.textDim)
                }.buttonStyle(.plain).help(kind.title)
            }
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
