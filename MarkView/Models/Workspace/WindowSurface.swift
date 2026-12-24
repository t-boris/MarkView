import Foundation

/// The panels of one window and what it was asked to show in them: the window's own state objects that features act on.
@MainActor
struct WindowPanels {
    let layout: PanelLayout
    let chrome: WindowChrome
    let requests: WindowRequests
}

/// What a feature that opens tabs of its own works on: the window's tabs and the panels around them.
@MainActor
struct WindowSurface {
    let tabs: TabsController
    let panels: WindowPanels
}
