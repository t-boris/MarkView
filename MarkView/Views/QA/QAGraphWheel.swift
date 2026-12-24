import SwiftUI
import AppKit

/// Wheel, trackpad scroll and pinch over the graph: the wheel zooms around the cursor, ⇧+wheel moves the graph and a pinch zooms (as in the
/// canvas and image viewers). The view takes no clicks; it listens to the scroll events that fall inside it.
struct QAGraphWheel: NSViewRepresentable {
    var onZoom: (CGPoint, CGFloat) -> Void
    var onPan: (CGFloat, CGFloat) -> Void

    func makeNSView(context: Context) -> QAGraphWheelView {
        let view = QAGraphWheelView()
        view.onZoom = onZoom
        view.onPan = onPan
        return view
    }

    func updateNSView(_ view: QAGraphWheelView, context: Context) {
        view.onZoom = onZoom
        view.onPan = onPan
    }
}

final class QAGraphWheelView: NSView {
    var onZoom: ((CGPoint, CGFloat) -> Void)?
    var onPan: ((CGFloat, CGFloat) -> Void)?
    private var cancelMonitor: (@MainActor @Sendable () -> Void)?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        cancelMonitor?()
        cancelMonitor = nil
        guard window != nil else { return }
        guard let monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify], handler: { [weak self] event in
            self?.handle(event) ?? event
        }) else { return }
        cancelMonitor = { NSEvent.removeMonitor(monitor) }
    }

    deinit {
        let cancelMonitor = cancelMonitor
        Task { @MainActor in cancelMonitor?() }
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard let window, event.window === window else { return event }
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point) else { return event }
        if event.type == .magnify {
            onZoom?(point, 1 + event.magnification)
            return nil
        }
        let precise = event.hasPreciseScrollingDeltas
        if event.modifierFlags.contains(.shift) {
            let step: CGFloat = precise ? 1 : 12
            onPan?(event.scrollingDeltaX * step, event.scrollingDeltaY * step)
            return nil
        }
        let delta = event.scrollingDeltaY != 0 ? event.scrollingDeltaY : event.scrollingDeltaX
        guard delta != 0 else { return nil }
        onZoom?(point, exp(delta * (precise ? 0.01 : 0.08)))
        return nil
    }
}
