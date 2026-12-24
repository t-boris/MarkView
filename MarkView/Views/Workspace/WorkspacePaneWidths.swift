import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Width of the left pane (Files and Issues share it), remembered across launches.
/// The left pane's width. It has no ceiling of its own: the split view lets it grow until the
/// centre and the terminal are at their minimum widths; `range` only bounds what is remembered.
enum LeftPanelWidth {
    static let range: ClosedRange<CGFloat> = 180...6000
    static let standard: CGFloat = 220

    /// The width this window last had (or, for a window that has none yet, the last one any window left).
    @MainActor static func saved(in state: WindowUIState) -> CGFloat {
        let width = CGFloat(state.value(Setting.leftPanelWidth))
        return width > 0 ? min(max(width, range.lowerBound), range.upperBound) : standard
    }

    @MainActor static func save(_ width: CGFloat, in state: WindowUIState) {
        guard range.contains(width) else { return }
        state.set(Double(width.rounded()), for: Setting.leftPanelWidth, publishing: false)
    }
}

/// Behind the left pane: when the pane appears it moves the split view's divider to the saved
/// width (HSplitView ignores `idealWidth` and hands out space itself), then saves every width
/// the user drags it to. Widths before the restore are layout passes, not the user's, and are not saved.
struct LeftPanelWidthKeeper: NSViewRepresentable {
    let state: WindowUIState

    func makeNSView(context: Context) -> NSView { KeeperView(state: state) }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class KeeperView: NSView {
        private var restored = false
        private let state: WindowUIState

        init(state: WindowUIState) {
            self.state = state
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            restored = false
            let width = LeftPanelWidth.saved(in: state)
            // After this layout pass, when the split view has its panes.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil else { return }
                self.enclosingSplitView?.setPosition(width, ofDividerAt: 0)
                self.restored = true
            }
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            if restored { LeftPanelWidth.save(newSize.width, in: state) }
        }

        private var enclosingSplitView: NSSplitView? {
            var view = superview
            while let current = view {
                if let split = current as? NSSplitView { return split }
                view = current.superview
            }
            return nil
        }
    }
}

/// Restores the terminal column to a useful width after SwiftUI recreates the split view.
/// The user can still drag the divider; that width becomes the next starting width.
private enum RightPanelWidth {
    static let range: ClosedRange<CGFloat> = 320...1200
    static let standard: CGFloat = 500

    /// The width this window last had (or, for a window that has none yet, the last one any window left).
    @MainActor static func saved(in state: WindowUIState) -> CGFloat {
        let width = CGFloat(state.value(Setting.rightPanelWidth))
        return width > 0 ? min(max(width, range.lowerBound), range.upperBound) : standard
    }

    @MainActor static func save(_ width: CGFloat, in state: WindowUIState) {
        guard range.contains(width) else { return }
        state.set(Double(width.rounded()), for: Setting.rightPanelWidth, publishing: false)
    }
}

struct RightPanelWidthKeeper: NSViewRepresentable {
    let centerVisible: Bool
    let state: WindowUIState

    func makeNSView(context: Context) -> KeeperView {
        let view = KeeperView(state: state)
        view.centerVisible = centerVisible
        return view
    }

    func updateNSView(_ nsView: KeeperView, context: Context) {
        let centerWasVisible = nsView.centerVisible
        nsView.centerVisible = centerVisible
        if centerVisible && !centerWasVisible { nsView.restoreWidth() }
    }

    final class KeeperView: NSView {
        private var restored = false
        var centerVisible = true
        private var saveGeneration = 0
        private let state: WindowUIState

        init(state: WindowUIState) {
            self.state = state
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            restoreWidth()
        }

        func restoreWidth() {
            restored = false
            saveGeneration += 1
            DispatchQueue.main.async { [weak self] in
                guard let self, self.centerVisible, let split = self.enclosingSplitView,
                      split.subviews.count >= 2 else { return }
                let width = min(RightPanelWidth.saved(in: self.state), split.bounds.width / 2)
                split.setPosition(split.bounds.width - width, ofDividerAt: split.subviews.count - 2)
                self.restored = true
            }
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            saveGeneration += 1
            let generation = saveGeneration
            // task: debounces the width save; the generation check drops all but the last
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, self.saveGeneration == generation, self.restored,
                      self.centerVisible, self.window != nil,
                      (self.enclosingSplitView?.subviews.count ?? 0) >= 2,
                      abs(self.frame.width - newSize.width) < 1 else { return }
                RightPanelWidth.save(newSize.width, in: self.state)
            }
        }

        private var enclosingSplitView: NSSplitView? {
            var view = superview
            while let current = view {
                if let split = current as? NSSplitView { return split }
                view = current.superview
            }
            return nil
        }
    }
}
