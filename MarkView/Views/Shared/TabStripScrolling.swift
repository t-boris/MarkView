import AppKit
import SwiftUI

/// What the ‹ › buttons need from the tab strip: whether there is more to see on either side, and a move by a page. It watches the
/// `NSScrollView` SwiftUI made for the strip (found by `TabStripScrollHook`) and publishes a flag only when it changes, so scrolling
/// does not redraw the bar on every tick. Main thread only.
@MainActor
final class TabStripScroller: ObservableObject {
    enum Side { case left, right }

    @Published private(set) var canScrollLeft = false
    @Published private(set) var canScrollRight = false
    // unchecked Sendable: main actor only; the one nonisolated reader is `deinit`, which runs when no other reference exists.
    private nonisolated(unsafe) weak var scrollView: NSScrollView?
    // unchecked Sendable: same as `scrollView`: main actor only, plus `deinit`.
    private nonisolated(unsafe) var observers: [NSObjectProtocol] = []
    /// Empty room after the last tab that does not count as something more to see: the right end is reached when only it is hidden.
    private let endInset: CGFloat

    init(endInset: CGFloat = 0) { self.endInset = endInset }

    /// True while the tabs do not all fit.
    var overflows: Bool { canScrollLeft || canScrollRight }

    deinit { detach() }

    func attach(_ scroll: NSScrollView) {
        guard scroll !== scrollView else { return }
        detach()
        scrollView = scroll
        let clip = scroll.contentView
        clip.postsBoundsChangedNotifications = true
        clip.postsFrameChangedNotifications = true
        var watched: [(Notification.Name, NSView)] = [(NSView.boundsDidChangeNotification, clip), (NSView.frameDidChangeNotification, clip)]
        if let document = scroll.documentView {
            document.postsFrameChangedNotifications = true
            watched.append((NSView.frameDidChangeNotification, document))
        }
        observers = watched.map { name, view in
            NotificationCenter.default.addObserver(forName: name, object: view, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.refresh() }
            }
        }
        refresh()
    }

    nonisolated func detach() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        scrollView = nil
    }

    private func refresh() {
        guard let scroll = scrollView, let document = scroll.documentView else { return }
        let clip = scroll.contentView
        let maxX = lastOffset(document: document, clip: clip)
        let left = clip.bounds.origin.x > 0.5, right = clip.bounds.origin.x < maxX - 0.5
        if left != canScrollLeft { canScrollLeft = left }
        if right != canScrollRight { canScrollRight = right }
    }

    /// The offset at which the last tab is fully in view.
    private func lastOffset(document: NSView, clip: NSClipView) -> CGFloat {
        max(0, document.frame.width - endInset - clip.bounds.width)
    }

    /// Moves the strip by 60% of its visible width (animated), never past either end.
    func page(_ side: Side) {
        guard let scroll = scrollView, let document = scroll.documentView else { return }
        let clip = scroll.contentView
        let maxX = lastOffset(document: document, clip: clip)
        let step = clip.bounds.width * 0.6 * (side == .left ? -1 : 1)
        let target = min(max(0, clip.bounds.origin.x + step), maxX)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            clip.animator().setBoundsOrigin(NSPoint(x: target, y: clip.bounds.origin.y))
        }
    }
}

/// Sits behind a tab strip. The plain mouse wheel (vertical) scrolls the enclosing horizontal scroll view sideways while the pointer
/// is over it (trackpad swipes keep working as they do), and the strip's `NSScrollView` is handed to the `TabStripScroller`.
struct TabStripScrollHook: NSViewRepresentable {
    let scroller: TabStripScroller

    /// A plain view that tells its owner when it has a window or a new size, which is when the strip's scroll view can be found.
    final class HookView: NSView {
        var onChange: (() -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in self?.onChange?() }
        }
        override func layout() {
            super.layout()
            DispatchQueue.main.async { [weak self] in self?.onChange?() }
        }
    }

    func makeNSView(context: Context) -> NSView {
        let view = HookView()
        let coordinator = context.coordinator
        coordinator.view = view
        coordinator.scroller = scroller
        view.onChange = { [weak coordinator] in coordinator?.attachIfNeeded() }
        coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak coordinator] event in
            coordinator?.handle(event) ?? event
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.scroller = scroller
        DispatchQueue.main.async { [weak coordinator = context.coordinator] in coordinator?.attachIfNeeded() }
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        if let monitor = coordinator.monitor { NSEvent.removeMonitor(monitor) }
        coordinator.scroller?.detach()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    final class Coordinator {
        weak var view: NSView?
        var scroller: TabStripScroller?
        var monitor: Any?

        func attachIfNeeded() {
            guard let view, view.window != nil, let scroller, let scrollView = Self.scrollView(near: view) else { return }
            scroller.attach(scrollView)
        }

        func handle(_ event: NSEvent) -> NSEvent? {
            guard let view, let window = view.window, event.window === window,
                  abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX),
                  let scrollView = Self.scrollView(near: view) else { return event }
            let point = scrollView.convert(event.locationInWindow, from: nil)
            guard scrollView.bounds.contains(point) else { return event }
            let clip = scrollView.contentView
            let maxX = max(0, (scrollView.documentView?.frame.width ?? 0) - clip.bounds.width)
            let step = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 12
            var origin = clip.bounds.origin
            origin.x = min(max(0, origin.x - step), maxX)
            clip.scroll(to: origin)
            scrollView.reflectScrolledClipView(clip)
            return nil
        }

        /// The NSScrollView SwiftUI made for the tab row: the one lying where this background
        /// view lies in the window.
        private static func scrollView(near view: NSView) -> NSScrollView? {
            if let own = view.enclosingScrollView { return own }
            let target = view.convert(view.bounds, to: nil)
            var ancestor = view.superview
            for _ in 0..<6 {
                guard let current = ancestor else { break }
                if let found = firstScrollView(in: current, over: target) { return found }
                ancestor = current.superview
            }
            return nil
        }

        private static func firstScrollView(in view: NSView, over target: NSRect) -> NSScrollView? {
            if let scroll = view as? NSScrollView {
                let rect = scroll.convert(scroll.bounds, to: nil)
                if rect.intersection(target).width > target.width * 0.8, abs(rect.midY - target.midY) < 6 { return scroll }
            }
            for sub in view.subviews { if let found = firstScrollView(in: sub, over: target) { return found } }
            return nil
        }
    }
}

/// A small arrow at one end of a tab strip, shown while the tabs do not fit: it moves them by most of the visible width and is
/// dimmed once that end is reached. The editor's tabs and the console's terminals share it.
struct TabStripScrollButton: View {
    @Environment(\.palette) private var palette
    @ObservedObject var scroller: TabStripScroller
    let side: TabStripScroller.Side
    let height: CGFloat
    let background: Color

    var body: some View {
        let enabled = side == .left ? scroller.canScrollLeft : scroller.canScrollRight
        let name = side == .left ? "left" : "right"
        Button { scroller.page(side) } label: {
            Image(systemName: "chevron.\(name)")
                .uiFont(size: 9, weight: .semibold)
                .foregroundColor(palette.textDim)
                .opacity(enabled ? 1 : 0.35)
                .frame(width: 18, height: height)
                .background(background)
                .overlay(Rectangle().frame(width: 1).foregroundColor(palette.border), alignment: side == .left ? .trailing : .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help("Show the tabs on the \(name)")
        .accessibilityLabel("Scroll tabs \(name)")
    }
}
