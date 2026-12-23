import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Sidebar sections of the active feature (spec §3, §29): each object opens its Markdown file.
struct FeatureNavigatorView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var store: FeatureStore
    var onBack: (() -> Void)? = nil
    /// Opens another feature with Previous and Next, in the tab of the open one (step-through-features REQ-001, REQ-004).
    var onStep: ((String) -> Void)? = nil
    @EnvironmentObject private var flow: FeatureFlowCoordinator
    @EnvironmentObject private var tabs: TabsController
    @State private var expanded: Set<String> = ["requirement", "question", "decision", "documents"]
    @State private var history: [String] = []
    @State private var showHistory = false
    /// Objects selected with click, ⌘-click and ⇧-click, for deleting several at once.
    @State private var selection = ListSelection<String>()

    var body: some View {
        VStack(spacing: 0) {
            if let onBack {
                backBar(onBack)
                Divider().background(palette.border)
            }
            if let feature = store.active { activeFeature(feature) }
        }
        .background(palette.bgSidebar)
    }

    private func backBar(_ back: @escaping () -> Void) -> some View {
        HStack(spacing: 4) {
            backButton(back)
            if let onStep { stepControls(onStep) }
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
    }

    private func backButton(_ back: @escaping () -> Void) -> some View {
        Button(action: back) {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left").uiFont(size: 9)
                // Never wraps when the place ("18 / 18") takes the room of a narrow sidebar.
                Text("Issues").uiFont(size: 11).lineLimit(1).fixedSize()
                Spacer()
            }
            .foregroundColor(palette.blue)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    /// The open feature's sections, and the bar for a selection of several objects.
    @ViewBuilder
    private func activeFeature(_ feature: Feature) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                header(feature)
                if feature.isStructured { overviewRows(feature) }
                documentsSection(feature)
                ForEach(FeatureObjectKind.allCases, id: \.self) { kind in section(kind, feature) }
                recordRows(feature)
                historySection(feature)
            }
            .padding(.bottom, 12)
        }
        .onChange(of: feature.slug) { _ in selection.clear() }
        .onChange(of: listedIDs(feature)) { ids in selection.keep(only: ids) }
        if selection.count > 1 { selectionBar(feature) }
    }

    @ViewBuilder
    private func overviewRows(_ feature: Feature) -> some View {
        row(icon: "doc.text", title: "Overview", detail: nil) { open(feature.overviewURL) }
        if FeaturePreview.changesUI(feature.front) == true {
            row(icon: "safari", title: "Preview", detail: nil) { flow.openPreview(of: feature.folder) }
        }
    }

    /// The implementation plan and the discussion, each opened when its file exists.
    @ViewBuilder
    private func recordRows(_ feature: Feature) -> some View {
        row(icon: "hammer", title: "Implementation", detail: feature.planIssues.isEmpty ? nil : "\(feature.planIssues.count)") {
            openIfPresent(feature.planURL)
        }
        row(icon: "bubble.left.and.bubble.right", title: "Discussion", detail: nil) {
            openIfPresent(feature.discussionURL)
        }
    }

    private func openIfPresent(_ url: URL) {
        if FileManager.default.fileExists(atPath: url.path) { open(url) }
    }

    private func selectionBar(_ feature: Feature) -> some View {
        HStack(spacing: 8) {
            Text("\(selection.count) selected").uiFont(size: 10, weight: .semibold).foregroundColor(palette.text)
            Spacer()
            Button { delete(selection.ordered(listedIDs(feature)), in: feature) } label: {
                Image(systemName: "trash").uiFont(size: 11)
            }
            .buttonStyle(.plain).foregroundColor(palette.red).help("Delete the selected objects")
            Button { selection.clear() } label: { Image(systemName: "xmark").uiFont(size: 9, weight: .semibold) }
                .buttonStyle(.plain).foregroundColor(palette.textDim).help("Clear the selection")
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(palette.bgActive)
    }

    /// Previous, the open feature's place in the Issues list ("7 / 18") and Next, in the list's order; no wrap-around, and a
    /// feature the filter hides has no place (step-through-features-from-the-open-feature REQ-001..003).
    @ViewBuilder
    private func stepControls(_ open: @escaping (String) -> Void) -> some View {
        let listed = store.listedFeatures()
        let step = ListStep(of: store.active?.slug, in: listed.map(\.slug))
        let title = { (slug: String) in listed.first { $0.slug == slug }?.title ?? slug }
        let unlisted = "This feature is not in the list"
        stepButton("chevron.up", label: "Previous feature", to: step.previous, open: open,
                   help: step.previous.map { "Previous feature: " + title($0) } ?? (step.place == nil ? unlisted : "First feature in the list"))
        if let place = step.place {
            Text("\(place) / \(step.count)").uiFont(size: 9, design: .monospaced).foregroundColor(palette.textDim).fixedSize()
        }
        stepButton("chevron.down", label: "Next feature", to: step.next, open: open,
                   help: step.next.map { "Next feature: " + title($0) } ?? (step.place == nil ? unlisted : "Last feature in the list"))
    }

    private func stepButton(_ symbol: String, label: String, to slug: String?, open: @escaping (String) -> Void, help: String) -> some View {
        Button(action: { if let slug { open(slug) } }) {
            Image(systemName: symbol).uiFont(size: 9)
                .foregroundColor(slug == nil ? palette.textDim.opacity(0.4) : palette.blue)
                .frame(width: 16, height: 14)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(slug == nil)
        .help(help)
        .accessibilityLabel(label)
    }

    /// Object ids in the order the expanded sections show them (⇧-click ranges follow it).
    private func listedIDs(_ feature: Feature) -> [String] {
        FeatureObjectKind.allCases.filter { expanded.contains($0.rawValue) }.flatMap { feature.list($0).map(\.id) }
    }

    /// Click opens the object and selects it; ⌘-click adds or removes it, ⇧-click selects a range.
    private func click(_ object: FeatureObject, in feature: Feature) {
        // The modifiers of the click itself.
        let flags = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
        let kind: ListSelection<String>.Click = flags.contains(.command) ? .toggle : flags.contains(.shift) ? .range : .plain
        selection.click(object.id, kind, in: listedIDs(feature))
        if kind == .plain { open(object.url) }
    }

    private func delete(_ ids: [String], in feature: Feature) {
        guard FeatureObjectDeletion.confirmAndDelete(ids, in: feature, store: store, tabs: tabs) else { return }
        selection.clear()
    }

    @ViewBuilder
    private func documentsSection(_ feature: Feature) -> some View {
        if !feature.documents.isEmpty {
            let isExpanded = expanded.contains("documents")
            documentsHeader(count: feature.documents.count, isExpanded: isExpanded)
            if isExpanded {
                ForEach(feature.documents, id: \.self) { documentRow($0) }
            }
        }
    }

    private func documentsHeader(count: Int, isExpanded: Bool) -> some View {
        Button(action: { if isExpanded { expanded.remove("documents") } else { expanded.insert("documents") } }) {
            HStack(spacing: 5) {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right").uiFont(size: 8).foregroundColor(palette.textDim).frame(width: 10)
                Image(systemName: "doc.on.doc").uiFont(size: 10).foregroundColor(palette.blue).frame(width: 14)
                Text("Documents").uiFont(size: 11, weight: .medium).foregroundColor(palette.text)
                Spacer()
                Text("\(count)").uiFont(size: 9, design: .monospaced).foregroundColor(palette.textDim)
            }
            .padding(.horizontal, 8).padding(.vertical, 3)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func documentRow(_ url: URL) -> some View {
        Button(action: { open(url) }) {
            HStack(spacing: 5) {
                Image(systemName: "doc.text").uiFont(size: 9).foregroundColor(palette.textDim)
                Text(url.deletingPathExtension().lastPathComponent).uiFont(size: 11)
                    .foregroundColor(isActive(url) ? palette.textBright : palette.text).lineLimit(1)
                    .help(url.lastPathComponent)
                Spacer(minLength: 0)
            }
            .padding(.leading, 28).padding(.trailing, 8).padding(.vertical, 2)
            .background(isActive(url) ? palette.selection.opacity(0.35) : Color.clear)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func header(_ feature: Feature) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(feature.title).uiFont(size: 12, weight: .semibold).foregroundColor(palette.textBright).lineLimit(2)
            if !feature.issueNumbers.isEmpty { IssueLinks(numbers: feature.issueNumbers) }
            HStack(spacing: 6) {
                FeatureStatusMenu(store: store, feature: feature)
                Spacer()
                Text("\(feature.readiness)%").uiFont(size: 10, design: .monospaced).foregroundColor(palette.textDim)
            }
            ReadinessBar(value: feature.readiness)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
    }

    @ViewBuilder
    private func section(_ kind: FeatureObjectKind, _ feature: Feature) -> some View {
        let objects = feature.list(kind)
        let isExpanded = expanded.contains(kind.rawValue)
        sectionToggle(kind, objects: objects, isExpanded: isExpanded)
        if isExpanded {
            ForEach(objects) { objectRow($0, in: feature) }
        }
    }

    private func sectionToggle(_ kind: FeatureObjectKind, objects: [FeatureObject], isExpanded: Bool) -> some View {
        let openCount = objects.filter { !$0.isClosed }.count
        return Button(action: {
            if isExpanded { expanded.remove(kind.rawValue) } else { expanded.insert(kind.rawValue) }
        }) {
            HStack(spacing: 5) {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right").uiFont(size: 8).foregroundColor(palette.textDim).frame(width: 10)
                Image(systemName: kind.icon).uiFont(size: 10).foregroundColor(palette.blue).frame(width: 14)
                Text(kind.title).uiFont(size: 11, weight: .medium).foregroundColor(palette.text)
                Spacer()
                if !objects.isEmpty {
                    Text(openCount > 0 && openCount != objects.count ? "\(openCount)/\(objects.count)" : "\(objects.count)")
                        .uiFont(size: 9, design: .monospaced).foregroundColor(palette.textDim)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func objectRow(_ object: FeatureObject, in feature: Feature) -> some View {
        Button(action: { click(object, in: feature) }) {
            HStack(spacing: 5) {
                FeatureStatusDot(object: object)
                Text(object.id).uiFont(size: 9, design: .monospaced).foregroundColor(palette.textDim)
                Text(object.title).uiFont(size: 11).foregroundColor(isActive(object.url) ? palette.textBright : palette.text).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.leading, 28).padding(.trailing, 8).padding(.vertical, 2)
            .background(selection.contains(object.id) ? palette.blue.opacity(0.3)
                        : isActive(object.url) ? palette.selection.opacity(0.35) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(object.title + "\n\(object.id) · \(object.status)")
        .contextMenu { objectMenu(object, in: feature) }
    }

    @ViewBuilder
    private func objectMenu(_ object: FeatureObject, in feature: Feature) -> some View {
        if selection.count > 1 && selection.contains(object.id) {
            Button("Delete \(selection.count) Objects…", role: .destructive) {
                delete(selection.ordered(listedIDs(feature)), in: feature)
            }
        } else {
            Button("Delete \(object.id)…", role: .destructive) { delete([object.id], in: feature) }
        }
    }

    private func row(icon: String, title: String, detail: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Color.clear.frame(width: 10)
                Image(systemName: icon).uiFont(size: 10).foregroundColor(palette.blue).frame(width: 14)
                Text(title).uiFont(size: 11, weight: .medium).foregroundColor(palette.text)
                Spacer()
                if let detail { Text(detail).uiFont(size: 9, design: .monospaced).foregroundColor(palette.textDim) }
            }
            .padding(.horizontal, 8).padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func historySection(_ feature: Feature) -> some View {
        Button(action: { showHistory.toggle() }) {
            HStack(spacing: 5) {
                Image(systemName: showHistory ? "chevron.down" : "chevron.right").uiFont(size: 8).foregroundColor(palette.textDim).frame(width: 10)
                Image(systemName: "clock.arrow.circlepath").uiFont(size: 10).foregroundColor(palette.blue).frame(width: 14)
                Text("History").uiFont(size: 11, weight: .medium).foregroundColor(palette.text)
                Spacer()
            }
            .padding(.horizontal, 8).padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Read while the section is open, and again for another feature; the read ends with the view (AR-19).
        .task(id: showHistory ? feature.folder.path : "") {
            guard showHistory else { return }
            history = await store.history(of: feature.folder, limit: 25)
        }
        if showHistory {
            if history.isEmpty {
                Text("No commits yet").uiFont(size: 10).foregroundColor(palette.textDim).padding(.leading, 28)
            }
            ForEach(history, id: \.self) { line in
                Text(line).uiFont(size: 9, design: .monospaced).foregroundColor(palette.textDim)
                    .lineLimit(2).padding(.leading, 28).padding(.trailing, 8).padding(.vertical, 1)
                    .textSelection(.enabled)
            }
        }
    }

    private func isActive(_ url: URL) -> Bool {
        tabs.activeTab?.url.standardizedFileURL == url.standardizedFileURL
    }

    private func open(_ url: URL) { flow.open(url) }
}

struct FeatureStatusMenu: View {
    @ObservedObject var store: FeatureStore
    let feature: Feature

    var body: some View {
        Menu {
            ForEach(store.lifecycle.workflow.feature.statuses) { status in
                Button((status.id == IssueStatus.normalize(feature.status) ? "✓ " : "") + status.title) {
                    LifecycleStatusChange.start(store: store, kind: .feature, issue: feature.slug, to: status.id)
                }
            }
        } label: {
            Text(FeatureVocabulary.label(feature.status)).uiFont(size: 10, weight: .semibold)
        }
        .menuStyle(.borderlessButton).fixedSize()
        .help("Feature status — how mature the specification is")
    }
}

struct ReadinessBar: View {
    @Environment(\.palette) private var palette
    let value: Int

    /// Orange below 50, yellow below 80, green from 80: the bar and the Issues list's percentage (readiness-in-the-issues-list).
    static func color(_ value: Int, _ palette: AppPalette) -> Color {
        value >= 80 ? palette.green : value >= 50 ? palette.yellow : palette.orange
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2).fill(palette.bgInput)
                RoundedRectangle(cornerRadius: 2).fill(Self.color(value, palette))
                    .frame(width: geometry.size.width * CGFloat(value) / 100)
            }
        }
        .frame(height: 4)
    }
}

/// Status of an object as a coloured dot.
struct FeatureStatusDot: View {
    @Environment(\.palette) private var palette
    let object: FeatureObject

    var body: some View {
        Circle().fill(color).frame(width: 6, height: 6)
    }

    private var color: Color {
        switch object.status {
        case "approved", "implemented", "accepted", "answered", "resolved": return palette.green
        case "rejected", "dismissed", "superseded": return palette.textDim
        case "deferred", "accepted-risk": return palette.purple
        case "review", "discussing", "proposed": return palette.yellow
        default:
            if object.kind == .finding {
                return ["blocker", "high"].contains(object.front.string("severity")) ? palette.red : palette.orange
            }
            if object.isBlocking { return palette.red }
            return palette.blue
        }
    }
}

/// Deleting feature objects from the navigator or the object panel: one confirmation, open tabs
/// of the files close, links to them are rewritten (`FeatureStore.deleteObjects`).
enum FeatureObjectDeletion {
    @MainActor
    @discardableResult
    static func confirmAndDelete(_ ids: [String], in feature: Feature, store: FeatureStore, tabs: TabsController) -> Bool {
        let objects = ids.compactMap { feature.object($0) }
        guard !objects.isEmpty else { return false }
        let alert = NSAlert()
        alert.messageText = objects.count == 1 ? "Delete \(objects[0].id)?" : "Delete \(objects.count) objects?"
        var text = objects.prefix(6).map { "• \($0.id) \($0.title)" }.joined(separator: "\n")
        if objects.count > 6 { text += "\n…and \(objects.count - 6) more" }
        text += "\n\nThe files move to the Trash; links to them are removed from the other objects."
        if objects.contains(where: FeatureStore.settlesSomething) {
            text += " Removing requirements or decisions leaves what they settled open: the Feature panel offers to explore it again."
        }
        alert.informativeText = text
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        for object in objects { tabs.closeTabs(under: object.url) }
        return store.deleteObjects(feature.slug, ids: Set(objects.map(\.id))) > 0
    }
}
