import SwiftUI
import UniformTypeIdentifiers

/// The empty strip after the last tab: a tab dropped there goes to the end.
private let tabDropZoneWidth: CGFloat = 40

/// Open tabs: they scroll sideways (trackpad, the plain mouse wheel, or the ‹ › buttons that appear while the tabs do not fit),
/// the active one is kept in view, the ▾ menu on the right lists every tab, and tabs are reordered by dragging.
struct TabBarView: View {
    @Environment(\.palette) private var palette
    let browser: BrowserHost
    @EnvironmentObject private var tabs: TabsController
    @EnvironmentObject private var layout: PanelLayout
    @EnvironmentObject private var chrome: WindowChrome
    @EnvironmentObject private var requests: WindowRequests
    @EnvironmentObject private var fileTree: WorkspaceFileTreeStore
    /// What the ‹ › buttons need to know about this window's strip.
    @StateObject private var scroller = TabStripScroller(endInset: tabDropZoneWidth)
    /// The tab a drag is over (a blue line marks where the dragged tab lands).
    @State private var dropTarget: UUID?

    var body: some View {
        HStack(spacing: 0) {
            homeTab
            if scroller.overflows { TabStripScrollButton(scroller: scroller, side: .left, height: 24, background: palette.bg) }
            strip
            if scroller.overflows { TabStripScrollButton(scroller: scroller, side: .right, height: 24, background: palette.bg) }
            tabsMenu
        }
        .frame(height: 24)
        .background(palette.bg)
        .overlay(Rectangle().frame(height: 1).foregroundColor(palette.border), alignment: .bottom)
    }

    /// The tabs themselves, in the horizontal scroll view.
    private var strip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) { tabRow }
                .background(TabStripScrollHook(scroller: scroller))
                .onChange(of: tabs.activeTabIndex) { _ in revealActiveTab(proxy, animated: true) }
                // The buttons take room from the strip when they appear: keep the active tab in view.
                .onChange(of: scroller.overflows) { _ in revealActiveTab(proxy, animated: false) }
                .onAppear { revealActiveTab(proxy, animated: false) }
        }
    }

    private var tabRow: some View {
        HStack(spacing: 0) {
            ForEach(Array(tabs.openTabs.enumerated()), id: \.element.id) { index, tab in
                tabItem(tab: tab, index: index).id(tab.id)
            }
            // Dropping after the last tab puts the dragged one at the end.
            Color.clear.frame(width: tabDropZoneWidth, height: 24)
                .onDrop(of: [UTType.plainText], isTargeted: nil) { providers in
                    drop(providers, before: tabs.openTabs.count)
                }
        }
    }

    private func revealActiveTab(_ proxy: ScrollViewProxy, animated: Bool) {
        let index = tabs.activeTabIndex
        guard tabs.openTabs.indices.contains(index) else { return }
        let id = tabs.openTabs[index].id
        if animated { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) } } else { proxy.scrollTo(id) }
    }

    /// The welcome screen stays pinned even when the other tabs scroll or close.
    private var homeTab: some View {
        let selected = tabs.activeTabIndex == -1
        return Button {
            tabs.activeTabIndex = -1
            layout.workspaceArea = .files
            chrome.showCenter = true
        } label: {
            Image(systemName: selected ? "house.fill" : "house")
                .uiFont(size: 11)
                .foregroundColor(selected ? palette.blue : palette.textDim)
                .frame(width: 32, height: 24)
                .background(selected ? palette.bgSidebar : palette.bg)
                .overlay(Rectangle().frame(height: 2).foregroundColor(selected ? palette.blue : .clear), alignment: .top)
                .overlay(Rectangle().frame(width: 1).foregroundColor(palette.border), alignment: .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Welcome")
        .accessibilityLabel("Welcome")
    }

    /// Every open tab, also those scrolled out of sight.
    private var tabsMenu: some View {
        Menu {
            ForEach(Array(tabs.openTabs.enumerated()), id: \.element.id) { index, tab in
                Button(action: { tabs.activeTabIndex = index }) {
                    Label((index == tabs.activeTabIndex ? "✓ " : "") + tab.displayName + (tab.isModified ? " •" : ""),
                          systemImage: icon(for: tab))
                }
            }
            if tabs.openTabs.count > 1 {
                Divider()
                Button("Close All") { tabs.closeAllTabs() }
            }
        } label: {
            Image(systemName: "chevron.down").uiFont(size: 9, weight: .semibold)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .padding(.horizontal, 8)
        .frame(height: 24)
        .overlay(Rectangle().frame(width: 1).foregroundColor(palette.border), alignment: .leading)
        .help("All open tabs (\(tabs.openTabs.count))")
    }

    /// The symbol of a kind of tab that always has the same one; nil for the others.
    private func viewerIcon(_ kind: TabKind) -> String? {
        switch kind {
        case .terminal: return "terminal"
        case .insight: return "sparkles"
        case .image: return "photo"
        case .pdf: return "doc.richtext"
        case .archive: return "archivebox"
        case .browser: return "globe"
        case .prototype: return "rectangle.on.rectangle.angled"
        default: return nil
        }
    }

    private func icon(for tab: OpenTab) -> String {
        viewerIcon(tab.kind) ?? contentIcon(tab)
    }

    /// The symbol of a tab whose symbol depends on what it holds.
    private func contentIcon(_ tab: OpenTab) -> String {
        switch tab.kind {
        case .architecture(let scope): return scope == XRayScope.pullRequest ? "arrow.triangle.pull" : "viewfinder"
        case .data: return dataIcon(tab.fileType)
        case .github(let item): return githubIcon(item)
        case .file: return tab.isMarkdown ? "doc.text" : "chevron.left.forwardslash.chevron.right"
        // Tools; the other kinds were answered by `viewerIcon`.
        case .tool, .uiStudio, .cockpit, .terminal, .insight, .image, .pdf, .archive, .browser, .prototype:
            return tab.kind.toolDescriptor?.icon ?? "wrench.and.screwdriver"
        }
    }

    private func dataIcon(_ type: FileType) -> String {
        switch type {
        case .log: return "list.bullet.rectangle"
        case .sqlite: return "cylinder"
        default: return "tablecells"
        }
    }

    private func githubIcon(_ item: GitHubItem) -> String {
        if case .run = item { return "gearshape.2" }
        if case .pullRequest = item { return "arrow.triangle.pull" }
        return "smallcircle.filled.circle"
    }

    private func tabItem(tab: OpenTab, index: Int) -> some View {
        let isActive = index == tabs.activeTabIndex

        return tabLabel(tab: tab, index: index, isActive: isActive)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .frame(height: 24)
            .background(isActive ? palette.bgSidebar : palette.bg)
            .overlay(
                Rectangle().frame(height: 2)
                    .foregroundColor(isActive ? palette.blue : Color.clear),
                alignment: .top
            )
            .overlay(Rectangle().frame(width: 1).foregroundColor(palette.border), alignment: .trailing)
            .overlay(Rectangle().frame(width: 2).foregroundColor(dropTarget == tab.id ? palette.blue : Color.clear), alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { tabs.activeTabIndex = index }
            .onDrag {
                tabs.activeTabIndex = index
                return NSItemProvider(object: "markview-tab:\(tab.id.uuidString)" as NSString)
            }
            .onDrop(of: [UTType.plainText], isTargeted: dropBinding(tab.id)) { providers in
                drop(providers, before: index)
            }
            .help(relativePath(for: tab))
            .contextMenu { tabContextMenu(tab: tab, index: index) }
    }

    /// Icon, unsaved mark, title and close button.
    private func tabLabel(tab: OpenTab, index: Int, isActive: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon(for: tab))
                .uiFont(size: 10)
                .foregroundColor(isActive ? palette.blue : palette.textDim)

            if tab.isModified {
                Circle()
                    .fill(palette.orange)
                    .frame(width: 6, height: 6)
            }

            title(of: tab)
                .uiFont(size: 11)
                .foregroundColor(isActive ? palette.textBright : palette.textDim)
                .lineLimit(1)

            Button(action: { tabs.closeTab(at: index) }) {
                Image(systemName: "xmark")
                    .uiFont(size: 8)
                    .foregroundColor(palette.textDim)
            }
            .buttonStyle(.plain)
            .opacity(isActive ? 1 : 0.5)
        }
    }

    /// A browser tab follows its page's title.
    @ViewBuilder private func title(of tab: OpenTab) -> some View {
        if case .browser(let session) = tab.kind { BrowserTabTitle(session: session) }
        else { Text(tab.displayName) }
    }

    private func dropBinding(_ id: UUID) -> Binding<Bool> {
        Binding(get: { dropTarget == id }, set: { dropTarget = $0 ? id : (dropTarget == id ? nil : dropTarget) })
    }

    @ViewBuilder private func tabContextMenu(tab: OpenTab, index: Int) -> some View {
        Button("Reveal in File Tree") {
            chrome.showFileTree = true
            requests.fileTreeRevealRequest = tab.url.standardizedFileURL
        }
        Divider()
        closeItems(index: index)
        Divider()
        fileItems(tab: tab)
    }

    @ViewBuilder private func closeItems(index: Int) -> some View {
        Button("Close") {
            tabs.closeTab(at: index)
        }
        Button("Close Others") {
            tabs.closeOtherTabs(except: index)
        }
        Button("Close Tabs to the Right") {
            tabs.closeTabsToRight(of: index)
        }
        // Every file tab goes; Git, Workflow, X-Ray, QA and the other tool tabs stay.
        Button("Close Documents") {
            tabs.closeDocuments()
        }
        .disabled(!tabs.openTabs.contains(where: \.isDocument))
        // Every page goes, a site or a GitHub item alike; the documents and the tool tabs stay.
        Button("Close Browser") {
            tabs.closeBrowser()
        }
        .disabled(!tabs.openTabs.contains(where: \.isWebPage))
        Button("Close All") {
            tabs.closeAllTabs()
        }
    }

    @ViewBuilder private func fileItems(tab: OpenTab) -> some View {
        if tab.isFileBacked && FileType.isHTML(tab.url) {
            Button("Open in Browser") { browser.openHTML(tab.url) }
        }
        Button("Copy Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(tab.url.path, forType: .string)
        }
        Button("Show in Finder") {
            NSWorkspace.shared.selectFile(tab.url.path, inFileViewerRootedAtPath: "")
        }
    }

    /// A dragged tab dropped before the tab at `index`.
    private func drop(_ providers: [NSItemProvider], before index: Int) -> Bool {
        dropTarget = nil
        guard let provider = providers.first else { return false }
        _ = provider.loadObject(ofClass: NSString.self) { value, _ in
            guard let text = value as? String, text.hasPrefix("markview-tab:"),
                  let id = UUID(uuidString: String(text.dropFirst("markview-tab:".count))) else { return }
            Task { @MainActor in tabs.moveTab(id: id, to: index) }
        }
        return true
    }

    private func relativePath(for tab: OpenTab) -> String {
        guard let root = fileTree.rootNode?.url else { return tab.url.path }
        let rootPath = root.path
        let filePath = tab.url.path
        if filePath.hasPrefix(rootPath) {
            return String(filePath.dropFirst(rootPath.count + 1))
        }
        return filePath
    }
}
