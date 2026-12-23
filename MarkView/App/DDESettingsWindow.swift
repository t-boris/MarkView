import SwiftUI
import AppKit

/// The single DDE Settings window, opened from the menu and from places that point to a fix
/// there (a dictation field whose OpenAI key or model failed). It shows the settings of the
/// window that opened it: the assistant choice there is that window's project's (BUG-022).
@MainActor
enum DDESettingsWindow {
    private static var window: NSWindow?
    /// The workspace whose settings the window shows.
    private static weak var shownWorkspace: WorkspaceManager?
    private static var closeObserver: (any NSObjectProtocol)?

    static func show(workspace: WorkspaceManager?) {
        let window = self.window ?? makeWindow()
        if let workspace, workspace !== shownWorkspace {
            bind(window, to: workspace)
        } else if shownWorkspace == nil {
            // No window has focus (the menu with only the Settings window open): no project.
            bind(window, to: WorkspaceManager(prompts: AlertPrompts()))
        }
        window.title = shownWorkspace?.projectFolder.map { "DDE Settings — \($0.lastPathComponent)" } ?? "DDE Settings"
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private static func makeWindow() -> NSWindow {
        let screen = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1280, height: 900)
        let size = NSSize(width: min(640, screen.width - 40), height: min(740, screen.height - 60))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.contentMinSize = NSSize(width: min(600, size.width), height: min(440, size.height))
        window.center()
        self.window = window
        // Closed, it lets go of the window whose settings it showed, which may close too (BUG-138); the next show binds again.
        closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
            MainActor.assumeIsolated { release() }
        }
        return window
    }

    private static func release() {
        if let window { shownWorkspace?.theme.detach(window) }
        shownWorkspace = nil
        window?.contentView = nil
    }

    /// Show `workspace`'s settings: opened from another window, the content is rebuilt for it.
    private static func bind(_ window: NSWindow, to workspace: WorkspaceManager) {
        shownWorkspace?.theme.detach(window)
        shownWorkspace = workspace
        let size = window.contentLayoutRect.size
        let hosting = NSHostingView(
            rootView: DDESettingsView(terminals: workspace.terminals)
                .environmentObject(workspace)
                .environmentObject(workspace.windowUI)
                .observingParts(of: workspace)
                .appFontScaled()
                .windowThemed(workspace.theme)
        )
        workspace.theme.attach(window)
        // The window owns its dimensions; the scroll view follows the available viewport.
        hosting.sizingOptions = []
        window.contentView = hosting
        window.setContentSize(size)
    }
}
