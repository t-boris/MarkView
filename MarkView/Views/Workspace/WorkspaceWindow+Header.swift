import SwiftUI

/// The top bar of a workspace window: panel toggles, the project badge, the tool buttons and their menus.
extension WorkspaceWindow {
    var workspaceHeader: some View {
        GeometryReader { geometry in
            headerBar(compact: geometry.size.width < 1100 * max(1, appFontScale))
        }
        .frame(height: min(70, 44 * max(1, appFontScale)))
        .background(palette.bgSidebar)
        .overlay(alignment: .bottom) { Divider() }
        .sheet(isPresented: $showCycleTime, onDismiss: { requests.cycleTimeItem = nil }) { cycleTimeSheet }
        .onChange(of: requests.cycleTimeItem) { item in if item != nil { showCycleTime = true } }
    }

    private func headerBar(compact: Bool) -> some View {
        let controlWidth = toolbarIconWidth
        return HStack(spacing: 5) {
            panelToggles
            headerDivider
            projectBadge(compact: compact)
            AgentUsageBar()
            Spacer(minLength: 4)
            projectButtons
            headerButton("magnifyingglass", help: "Search project (⌘⇧K)") {
                chrome.showGlobalSearch = true
            }
            newMenu.frame(width: controlWidth, height: controlWidth)
            AIToolbarMenu(workspaceManager: workspaceManager, compact: compact)
                .frame(maxWidth: compact ? controlWidth : 200)
            headerButton("paintpalette", help: "Theme (⇧⌘T)") {
                workspaceManager.theme.showsPicker.toggle()
            }
            .themePicker(workspaceManager.theme, project: workspaceManager.projectFolder)
            AssistantBell(project: questionsProject, width: controlWidth)
        }
        .padding(.leading, 12)
        .padding(.trailing, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var panelToggles: some View {
        let controlWidth = toolbarIconWidth
        return HStack(spacing: 1) {
            headerButton("sidebar.leading", help: "Navigation (⌘1)",
                         selected: chrome.showFileTree) { chrome.toggleNavigation() }
            headerButton("rectangle", help: "Workspace content",
                         selected: chrome.showCenter) { chrome.toggleCenter() }
            headerButton("sidebar.trailing", help: "Right panel (⌘2)",
                         selected: chrome.terminalVisible) { chrome.toggleRightPanel() }
            layoutMenu.frame(width: controlWidth, height: controlWidth)
        }
        .background(RoundedRectangle(cornerRadius: 7).fill(palette.bgActive.opacity(0.5)))
    }

    private func projectBadge(compact: Bool) -> some View {
        HStack(spacing: 6) {
            if let projectKey {
                ProjectColorButton(store: projectColors, projectKey: projectKey)
                    .buttonStyle(.plain)
                    .frame(width: 22 * min(1.5, max(1, appFontScale)))
            }
            Text(workspaceFolderName ?? "MarkView")
                .uiFont(size: 12, weight: .semibold)
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: compact ? 100 : 160, alignment: .leading)
                .help(WindowTitle.text(version: MarkViewApp.version, folderName: workspaceFolderName))
                .accessibilityLabel("\(workspaceFolderName.map { "Project: \($0), " } ?? "")MarkView version \(MarkViewApp.version)")
        }
        .padding(.horizontal, 10).frame(height: toolbarIconWidth)
        .fixedSize(horizontal: true, vertical: false)
        .background(palette.bgActive).cornerRadius(7)
    }

    private var projectButtons: some View {
        let controlWidth = toolbarIconWidth
        let xrayMark = Self.xrayTabMark(openTabs: tabs.openTabs, activeTab: tabs.activeTab, showCenter: chrome.showCenter)
        return HStack(spacing: 1) {
            headerButton("viewfinder", help: "X-Ray (⌘4)",
                         selected: xrayMark == .current, open: xrayMark == .open) { activate(.projectMap) }
                .disabled(fileTree.rootNode == nil)
            headerButton("checklist", help: "Tasks",
                         selected: layout.workspaceArea == .work) { activate(.work) }
                .disabled(fileTree.rootNode == nil)
            toolButtons(.primary)
            browserMenu.frame(width: controlWidth, height: controlWidth)
            toolButtons(.afterBrowser)
            headerButton("terminal", help: "Agents (⌘3)",
                         selected: chrome.agentsVisible) { workspaceManager.toggleAIConsole() }
            projectMenu.frame(width: controlWidth, height: controlWidth)
        }
        .background(RoundedRectangle(cornerRadius: 7).fill(palette.bgActive.opacity(0.5)))
    }

    private var cycleTimeSheet: some View {
        CycleTimeSheet(store: workspaceManager.flow.features, focus: requests.cycleTimeItem, open: { item in
            showCycleTime = false
            if item.kind == .feature {
                workspaceManager.flow.showFeature(item.issue, stage: .explore)
            } else if let bug = workspaceManager.flow.features.bugs.first(where: { $0.key == item.issue }) {
                workspaceManager.openFile(bug.url)
            }
        }, close: { showCycleTime = false })
    }

    private var headerDivider: some View {
        Rectangle()
            .fill(palette.border)
            .frame(width: 1, height: 22 * min(1.5, max(1, appFontScale)))
            .padding(.horizontal, 3)
    }

    private var toolbarIconWidth: CGFloat { 28 * min(1.5, max(1, appFontScale)) }

    /// `selected`: the tab or panel this button stands for is what the window shows now. `open`: its tab is open in the background.
    private func toolbarIcon(_ symbol: String, selected: Bool = false, open: Bool = false) -> some View {
        Image(systemName: symbol)
            .uiFont(size: 14)
            .foregroundColor(selected || open ? palette.blue : palette.text)
            .frame(width: toolbarIconWidth, height: toolbarIconWidth)
            .background(selected ? palette.bgActive : Color.clear)
            .overlay(alignment: .bottom) {
                if open && !selected { Circle().fill(palette.blue).frame(width: 4, height: 4).padding(.bottom, 2) }
            }
            .cornerRadius(6)
            .contentShape(Rectangle())
    }

    private func headerButton(_ symbol: String, help: String,
                              selected: Bool = false, open: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            toolbarIcon(symbol, selected: selected, open: open)
        }
        .buttonStyle(.plain)
        .help(open && !selected ? help + " (open)" : help)
        .accessibilityLabel(help)
        .accessibilityValue(selected ? "current" : (open ? "open" : ""))
    }

    /// How a tab shows on its button: not open, open in the background, or the tab the centre shows now. A tab that is the window's
    /// active one but is hidden behind Tasks, the project map or a closed centre panel is only open.
    enum TabMark: Equatable { case closed, open, current }

    /// Toolbar mark for X-Ray across project-wide and scoped tabs, driven by open tabs, active tab identity and centre visibility.
    static func xrayTabMark(openTabs: [OpenTab], activeTab: OpenTab?, showCenter: Bool) -> TabMark {
        guard openTabs.contains(where: { $0.kind.isXRay }) else { return .closed }
        if let activeTab, activeTab.kind.isXRay, showCenter { return .current }
        return .open
    }

    private func tabMark(_ matches: (TabKind) -> Bool) -> TabMark {
        guard tabs.openTabs.contains(where: { matches($0.kind) }) else { return .closed }
        if let active = tabs.activeTab, matches(active.kind),
           chrome.showCenter, layout.workspaceArea == .files { return .current }
        return .open
    }

    /// The button of a tab that exists once per window: it stays marked while the tab is open, so the person does not have to click to find out.
    private func tabButton(_ symbol: String, help: String, matches: (TabKind) -> Bool,
                           action: @escaping () -> Void) -> some View {
        let mark = tabMark(matches)
        return headerButton(symbol, help: help, selected: mark == .current, open: mark == .open, action: action)
    }

    /// The buttons of the tools registered for `slot` of the toolbar (`ToolRegistry`).
    private func toolButtons(_ slot: ToolbarSlot) -> some View {
        ForEach(ToolRegistry.shared.toolbarTools(slot)) { tool in
            tabButton(tool.icon, help: tool.help, matches: { $0.toolID == tool.id }) {
                workspaceManager.openTool(tool.id)
            }.disabled(fileTree.rootNode == nil)
        }
    }

    /// The layout presets (`AR-33`, `DEC-002`): chosen by hand, applied to this window only.
    private var layoutMenu: some View {
        Menu {
            LayoutMenuItems(library: layouts.library, enabled: workspaceManager.rootNode != nil,
                            apply: { workspaceManager.applyLayoutPreset($0) }, reload: { layouts.startReload() })
        } label: {
            toolbarIcon("rectangle.3.group")
        }
        .menuStyle(.borderlessButton)
        .tint(palette.text)
        .menuIndicator(.hidden)
        .help("Layout: arrange the panels of this window")
        .accessibilityLabel("Layout")
    }

    /// Less frequent window tools, kept alongside the direct project buttons.
    private var projectMenu: some View {
        ProjectToolsMenu(
            workspaceManager: workspaceManager,
            fileTree: fileTree,
            tint: palette.text,
            onShowCycleTime: { showCycleTime = true },
            onOpenSettings: { DDESettingsWindow.show(workspace: workspaceManager) }
        ) {
            toolbarIcon("ellipsis")
        }
    }

    private var browserMenu: some View {
        let selected: Bool = { if case .browser? = tabs.activeTab?.kind { return true } else { return false } }()
        return Menu {
            Button("Preview Web App (⌘6)") { workspaceManager.browser.previewWebApp() }
                .disabled(fileTree.rootNode == nil)
            Button("New Browser Tab (⌘5)") { workspaceManager.browser.open(nil) }
            Divider()
            Toggle("Open Terminal Links in MarkView", isOn: $openTerminalLinksInApp)
                .help("Pages that Claude Code, Codex or dev servers open from MarkView's terminals show in the browser tab instead of the default browser (new terminals)")
            MCPServicesMenuContent(
                isAgentRunning: { workspaceManager.terminals.hasRunningSession(for: $0) },
                onRestartAgent: { workspaceManager.terminals.restartRunningSessions(for: $0) },
                onOpenSettings: { DDESettingsWindow.show(workspace: workspaceManager) },
                prompts: workspaceManager.prompts
            )
            Button("Connect Agents to MarkView…") { AgentBrowserRegistration.connectInteractively(prompts: workspaceManager.prompts) }
                .help("Let Claude Code, Codex, Copilot, Cline and Antigravity drive these browser tabs even when started by hand in a MarkView terminal")
        } label: {
            toolbarIcon("globe", selected: selected)
        }
        .menuStyle(.borderlessButton)
        .tint(selected ? palette.blue : palette.text)
        .menuIndicator(.hidden)
        .help("Preview the project's web app on localhost, or open a browser tab")
        .accessibilityLabel("Browser and web app preview")
    }

    private var newMenu: some View {
        Menu {
            ForEach(IntakeKind.allCases) { kind in
                Button(kind.title + "…") { requests.intake = IntakeRequest(kind: kind) }
            }
            if let url = tabs.activeTab?.url, tabs.activeTab?.isFileBacked == true {
                documentIntakeSection(url)
            }
            IntakeMakingsMenu(flow: workspaceManager.flow)
        } label: {
            toolbarIcon("plus.square")
        }
        .menuStyle(.borderlessButton)
        .tint(palette.text)
        .menuIndicator(.hidden)
        .help("New feature, new bug, or research something in the project. A feature or a bug is made in the background and listed here until it is ready.")
        .accessibilityLabel("New project item")
        .disabled(fileTree.rootNode == nil)
        // Drawn over the menu, not in its label: a borderless menu keeps only the image of its label.
        .overlay(alignment: .topTrailing) { IntakeMakingsMark(flow: workspaceManager.flow).allowsHitTesting(false) }
    }

    private func documentIntakeSection(_ url: URL) -> some View {
        Section("From the open document (\(url.lastPathComponent))") {
            ForEach(IntakeKind.allCases) { kind in
                Button(kind.title + " from It…") { workspaceManager.flow.startIntake(kind, fromDocument: url) }
            }
            Button("Implement It with AI") { workspaceManager.flow.implementWithAI(url) }
        }
    }
}
