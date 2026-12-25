import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// A resizable surface over the workspace, independent of the right panel.
struct FloatingAgentsView: View {
    @ObservedObject var workspaceManager: WorkspaceManager
    @ObservedObject private var state: WindowUIState
    @ObservedObject private var chrome: WindowChrome
    let available: CGSize
    @State private var resizeTranslation = CGSize.zero
    @State private var moveTranslation = CGSize.zero
    @State private var maximized = false
    @Environment(\.palette) private var palette
    @Environment(\.appFontScale) private var fontScale

    init(workspaceManager: WorkspaceManager, available: CGSize) {
        self.workspaceManager = workspaceManager
        self.state = workspaceManager.windowUI
        self.chrome = workspaceManager.chrome
        self.available = available
    }

    private var minimized: Bool { chrome.agentsMinimized }

    var body: some View {
        let geometry = savedGeometry
        let frame = panelFrame(geometry)
        return ModuleExplorerView(terminals: workspaceManager.terminals)
            .accessibilityHidden(minimized)
            .allowsHitTesting(!minimized)
            .opacity(minimized ? 0 : 1)
            .frame(width: max(0, frame.width), height: max(0, frame.height), alignment: .top)
            .clipped()
            .background(palette.bg)
            .overlay(alignment: .top) { titleBar(geometry: geometry, frame: frame) }
            .overlay(Rectangle().stroke(palette.border, lineWidth: 1).allowsHitTesting(false))
            .shadow(color: .black.opacity(0.3), radius: 12, x: -3, y: -3)
            .offset(x: -frame.minX, y: -frame.minY)
    }

    private var headerHeight: CGFloat { 26 * min(1.5, max(1, fontScale)) }

    private var savedGeometry: AgentsPanelGeometry {
        AgentsPanelGeometry(
            savedSize: CGSize(width: CGFloat(state.value(Setting.agentsWidth)), height: CGFloat(state.value(Setting.agentsHeight))),
            savedOffset: CGPoint(x: CGFloat(state.value(Setting.agentsOffsetX)), y: CGFloat(state.value(Setting.agentsOffsetY))),
            available: available)
    }

    /// Where the panel is now: the saved place, moved by the drag in progress, or what minimizing and maximizing make of it.
    private func panelFrame(_ geometry: AgentsPanelGeometry) -> CGRect {
        if maximized { return CGRect(origin: .zero, size: available) }
        let width = geometry.width(draggedBy: resizeTranslation.width)
        let height = minimized ? min(headerHeight, available.height) : geometry.height(draggedBy: resizeTranslation.height)
        return CGRect(x: geometry.offsetX(draggedBy: moveTranslation.width, width: width),
                      y: geometry.offsetY(draggedBy: moveTranslation.height, height: height),
                      width: width, height: height)
    }

    private func titleBar(geometry: AgentsPanelGeometry, frame: CGRect) -> some View {
        HStack(spacing: 0) {
            resizeCorner(geometry)
            moveStrip(geometry: geometry, size: frame.size)
            headerControl(minimized ? "arrow.up.left.and.arrow.down.right" : "minus",
                          help: minimized ? "Restore Agents" : "Minimize Agents",
                          height: headerHeight, action: toggleMinimized)
            headerControl(maximized ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", help: maximized ? "Restore Agents size" : "Maximize Agents", height: headerHeight) {
                chrome.agentsMinimized = false
                maximized.toggle()
            }
            headerControl("xmark", help: "Hide Agents", height: headerHeight) {
                workspaceManager.chrome.agentsVisible = false
            }
        }
    }

    private func resizeCorner(_ geometry: AgentsPanelGeometry) -> some View {
        Image(systemName: "arrow.up.left.and.arrow.down.right")
            .uiFont(size: 11, weight: .semibold)
            .foregroundColor(palette.textDim.opacity(minimized || maximized ? 0.4 : 1))
            .frame(width: 30, height: headerHeight)
            .background(palette.bg)
            .overlay {
                AgentsDragHandle(
                    onChanged: { if !minimized && !maximized { resizeTranslation = $0 } },
                    onEnded: { translation in
                        guard !minimized && !maximized else { return }
                        state.set(Double(geometry.width(draggedBy: translation.width)), for: Setting.agentsWidth)
                        state.set(Double(geometry.height(draggedBy: translation.height)), for: Setting.agentsHeight)
                        resizeTranslation = .zero
                    })
            }
            .help("Drag to resize Agents")
    }

    private func moveStrip(geometry: AgentsPanelGeometry, size: CGSize) -> some View {
        Group {
            if minimized {
                MinimizedAgentStatus(monitor: workspaceManager.terminals.activity)
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, minHeight: headerHeight, maxHeight: headerHeight, alignment: .leading)
        .overlay {
            AgentsDragHandle(
                onChanged: { if !maximized { moveTranslation = $0 } },
                onEnded: { translation in
                    guard !maximized else { return }
                    state.set(Double(geometry.offsetX(draggedBy: translation.width, width: size.width)), for: Setting.agentsOffsetX)
                    state.set(Double(geometry.offsetY(draggedBy: translation.height, height: size.height)), for: Setting.agentsOffsetY)
                    moveTranslation = .zero
                },
                onDoubleClick: toggleMinimized)
        }
        .help("Drag to move Agents")
    }

    private func toggleMinimized() {
        if maximized { maximized = false }
        if !minimized { NSApp.keyWindow?.makeFirstResponder(nil) }
        chrome.agentsMinimized.toggle()
    }

    private func headerControl(_ symbol: String, help: String, height: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).uiFont(size: 10, weight: .bold)
                .foregroundColor(palette.textDim).frame(width: 28, height: height)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// The saved size and place of the agents panel, held inside the space there is. Offsets are measured from the
/// bottom-trailing corner, so a drag towards the top left makes them, and the size, larger.
private struct AgentsPanelGeometry {
    let available: CGSize
    private let base: CGRect

    init(savedSize: CGSize, savedOffset: CGPoint, available: CGSize) {
        self.available = available
        let width = min(max(280, savedSize.width), available.width)
        let height = min(max(180, savedSize.height), available.height)
        let x = min(max(0, savedOffset.x), max(0, available.width - width))
        let y = min(max(0, savedOffset.y), max(0, available.height - height))
        base = CGRect(x: x, y: y, width: width, height: height)
    }

    func width(draggedBy translation: CGFloat) -> CGFloat {
        min(available.width - base.minX, max(min(280, available.width), base.width - translation))
    }

    func height(draggedBy translation: CGFloat) -> CGFloat {
        min(available.height - base.minY, max(min(180, available.height), base.height - translation))
    }

    func offsetX(draggedBy translation: CGFloat, width: CGFloat) -> CGFloat {
        min(max(0, available.width - width), max(0, base.minX - translation))
    }

    func offsetY(draggedBy translation: CGFloat, height: CGFloat) -> CGFloat {
        min(max(0, available.height - height), max(0, base.minY - translation))
    }
}

/// The workspace allows background window dragging. Claim the panel's handles at AppKit
/// hit testing so a mouse-down there starts a panel interaction over any workspace content.
private struct AgentsDragHandle: NSViewRepresentable {
    let onChanged: (CGSize) -> Void
    let onEnded: (CGSize) -> Void
    var onDoubleClick: (() -> Void)? = nil

    func makeNSView(context: Context) -> HandleView { HandleView() }

    func updateNSView(_ view: HandleView, context: Context) {
        view.onChanged = onChanged
        view.onEnded = onEnded
        view.onDoubleClick = onDoubleClick
    }

    final class HandleView: NSView {
        var onChanged: ((CGSize) -> Void)?
        var onEnded: ((CGSize) -> Void)?
        var onDoubleClick: (() -> Void)?
        private var start: NSPoint?
        private var didDrag = false

        override var mouseDownCanMoveWindow: Bool { false }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            start = event.locationInWindow
            didDrag = false
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start else { return }
            didDrag = true
            onChanged?(translation(from: start, to: event.locationInWindow))
        }

        override func mouseUp(with event: NSEvent) {
            guard let start else { return }
            self.start = nil
            if didDrag {
                onEnded?(translation(from: start, to: event.locationInWindow))
            } else if event.clickCount == 2 {
                onDoubleClick?()
            }
        }

        private func translation(from start: NSPoint, to end: NSPoint) -> CGSize {
            // Window coordinates stay fixed as the handle moves. SwiftUI's y-axis points down.
            CGSize(width: end.x - start.x, height: start.y - end.y)
        }
    }
}

/// Keep the same activity previously shown in the workspace toolbar visible while Agents is collapsed.
private struct MinimizedAgentStatus: View {
    @Environment(\.palette) private var palette
    @ObservedObject var monitor: AgentActivityMonitor

    var body: some View {
        HStack(spacing: 6) {
            Text("Agents").uiFont(size: 11, weight: .semibold).foregroundColor(palette.text)
            if let entry = monitor.headline {
                AgentStatusDot(state: entry.activity.state)
                Text(entry.name + ": " + entry.activity.text + (monitor.othersWorking > 0 ? "  +\(monitor.othersWorking)" : ""))
                    .uiFont(size: 10, weight: .medium)
                    .foregroundColor(entry.activity.state == .idle ? palette.textDim : palette.text)
                    .lineLimit(1).truncationMode(.tail)
                    .help(entry.activity.summary)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 6)
        .accessibilityElement(children: .combine)
    }
}
