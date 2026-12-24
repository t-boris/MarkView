import SwiftUI

/// A window seen by the view it hosts, without keeping it alive (BUG-138).
struct WeakWindowRef: Equatable {
    weak var window: NSWindow?
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.window === rhs.window }
}

/// Captures the NSWindow hosting a SwiftUI view, so open-URL notifications can
/// be filtered to the active window instead of racing across all instances.
struct WindowAccessor: NSViewRepresentable {
    @Binding var window: WeakWindowRef

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { self.window = WeakWindowRef(window: view.window) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { self.window = WeakWindowRef(window: nsView.window) }
    }
}
