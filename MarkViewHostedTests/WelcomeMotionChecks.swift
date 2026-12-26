// Real motion of the backdrops, without a screen: a window that is ordered in (far outside every display) lets Core Animation
// compute the presentation layer, the values the render server shows. Two readings a moment apart must differ the way the
// animation says.
import AppKit
import SwiftUI
import MarkViewCore
import ObjectiveC
import XCTest

@testable import MarkView

private extension AppTheme { static let midnight = AppTheme("midnight") }

private extension WelcomeBackdrop {
    static let matrix = WelcomeBackdrop(rawValue: "matrix")!, aurora = WelcomeBackdrop(rawValue: "aurora")!, bugs = WelcomeBackdrop(rawValue: "bugs")!, network = WelcomeBackdrop(rawValue: "network")!
}

/// Presentation layers a moment apart, and Reduce Motion.
enum WelcomeMotionChecks: WelcomeCheckGroup {
    private typealias Reading = (position: CGPoint, contents: AnyObject?, strokeEnd: CGFloat)

    @MainActor
    static func everyBackdrop() {
        let all = WelcomeBackdrop.animated
        let batchSize = 12
        var index = 0
        while index < all.count {
            let end = min(index + batchSize, all.count)
            motionBatch(Array(all[index..<end]))
            index = end
        }
    }

    @MainActor
    private static func motionBatch(_ backdrops: [WelcomeBackdrop]) {
        struct Hosted {
            let backdrop: WelcomeBackdrop
            let window: NSWindow
            let layers: ArraySlice<CALayer>
        }
        var hosted: [Hosted] = []
        defer { for item in hosted { item.window.close() } }
        for backdrop in backdrops {
            let (window, hosting) = host(WelcomeHostSetup(project: "MarkView", git: false, theme: .classicDark, size: NSSize(width: 1000, height: 800), still: false, backdrop: backdrop))
            settle(hosting)
            guard let view = descendants(hosting).compactMap({ $0 as? BackdropHostView }).first, let root = view.layer else {
                check(false, "motion \(backdrop.rawValue): the backdrop view exists"); window.close(); continue
            }
            check(view.isAnimating, "motion \(backdrop.rawValue): the view animates (Reduce Motion is off in this session)")
            let layers = (root.sublayers ?? []).flatMap(allLayers).prefix(400)
            hosted.append(Hosted(backdrop: backdrop, window: window, layers: layers))
        }
        guard !hosted.isEmpty else { return }
        let startReadings = hosted.map { readings($0.layers) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        for (item, first) in zip(hosted, startReadings) {
            let second = readings(item.layers)
            let changed = zip(first, second).filter { before, after in
                abs(before.position.x - after.position.x) > 0.5 || abs(before.position.y - after.position.y) > 0.5 ||
                before.contents !== after.contents || abs(before.strokeEnd - after.strokeEnd) > 0.001
            }
            check(first.allSatisfy { $0.position.x > -1e8 }, "motion \(item.backdrop.rawValue): every layer has a presentation layer")
            check(!changed.isEmpty, "motion \(item.backdrop.rawValue): \(changed.count) of \(first.count) layers changed in 0.6 seconds")
            if item.backdrop == .matrix { stripsFall(from: first.map(\.position), to: second.map(\.position)) }
        }
    }

    @MainActor
    private static func readings(_ layers: ArraySlice<CALayer>) -> [Reading] {
        CATransaction.flush()
        return layers.map { layer in
            let presented = layer.presentation()
            return (presented?.position ?? CGPoint(x: -1e9, y: -1e9), presented?.contents.map { $0 as AnyObject },
                    (presented as? CAShapeLayer)?.strokeEnd ?? 0)
        }
    }

    /// Every strip either fell straight down, or left the bottom edge in these 0.6 seconds and came back in at the top.
    @MainActor
    private static func stripsFall(from before: [CGPoint], to after: [CGPoint]) {
        var falls: [CGFloat] = []
        var wrapped = 0
        for (before, after) in zip(before, after) {
            if abs(before.x - after.x) > 0.01 { continue }
            if before.y - after.y > 0 { falls.append((before.y - after.y) / 0.6) } else if after.y - before.y > 200 { wrapped += 1 }
        }
        let slowest = Int(falls.min() ?? 0), fastest = Int(falls.max() ?? 0)
        check(falls.count + wrapped == before.count && wrapped < before.count / 4, "motion matrix: strips fall straight down (\(falls.count) of \(before.count), \(wrapped) came round again), \(slowest) to \(fastest) points a second")
        check((falls.min() ?? 0) > 60 && (falls.max() ?? 0) < 200, "motion matrix: the speeds are the scene's (70 to 190 points a second)")
    }

    /// Reduce Motion: with the system setting on, the screen must hold still; off again, it moves. The setting is read through
    /// NSWorkspace, so the check swaps that one getter for the length of the run and announces the change as the system does.
    @MainActor
    static func reduceMotion() {
        let selector = NSSelectorFromString("accessibilityDisplayShouldReduceMotion")
        guard let method = class_getInstanceMethod(NSWorkspace.self, selector) else { check(false, "reduce motion: the system getter exists"); return }
        let original = method_getImplementation(method)
        var reduce = false
        let replacement: @convention(block) (AnyObject) -> Bool = { _ in reduce }
        let replacementIMP = imp_implementationWithBlock(replacement)
        method_setImplementation(method, replacementIMP)
        defer { method_setImplementation(method, original); _ = imp_removeBlock(replacementIMP) }
        let (window, hosting) = host(WelcomeHostSetup(project: "MarkView", git: false, theme: .classicDark, size: NSSize(width: 900, height: 700), still: false, backdrop: .bugs))
        defer { window.close() }
        settle(hosting)
        guard let view = descendants(hosting).compactMap({ $0 as? BackdropHostView }).first, let root = view.layer else { check(false, "reduce motion: the backdrop view exists"); return }
        func animated() -> Int { (root.sublayers ?? []).flatMap { [$0] + ($0.sublayers ?? []) }.filter { !($0.animationKeys() ?? []).isEmpty }.count }
        check(!reduce && view.isAnimating && animated() > 0, "reduce motion off: the bugs are animated (\(animated()) layers)")
        // The system posts the same notification for every display option (contrast, transparency, colours), and a colour space
        // change calls the backing callback too: neither changes what the layers are built from, so the animation goes on.
        let builds = view.buildCount
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        settle(hosting)
        check(view.buildCount == builds, "reduce motion off: another display option changing does not restart the animation",
              "built \(view.buildCount - builds) more times")
        window.colorSpace = window.colorSpace == NSColorSpace.displayP3 ? NSColorSpace.sRGB : NSColorSpace.displayP3
        settle(hosting)
        check(view.buildCount == builds, "a new colour space at the same scale does not restart the animation", "built \(view.buildCount - builds) more times")
        reduce = true
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        settle(hosting)
        check(!view.isAnimating && animated() == 0 && !(root.sublayers ?? []).isEmpty, "reduce motion on: the same scene stands still, nothing is animated (\((root.sublayers ?? []).count) layers)")
        let still = presentationImage(root, size: view.bounds.size, background: .black)
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        CATransaction.flush()
        if let still, let later = presentationImage(root, size: view.bounds.size, background: .black) {
            check(differingShare(still, later) == 0, "reduce motion on: two pictures 0.8 seconds apart are the same")
        }
        reduce = false
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        settle(hosting)
        check(view.isAnimating && animated() > 0, "reduce motion off again: the bugs move again (\(animated()) layers)")
    }

    /// How the screen looks in Boris's theme as his screenshot shows it (dark, green accent), at the size of that window.
    @MainActor
    static func borisThemeSnapshot() {
        guard ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] != nil else { return }
        for backdrop in [WelcomeBackdrop.matrix, .aurora, .bugs, .network] {
            let (window, hosting) = host(WelcomeHostSetup(project: "vivaa-internals", git: true, theme: .midnight, accent: ThemeColor(0x3FB950),
                                                          size: NSSize(width: 1142, height: 1068), still: true, backdrop: backdrop))
            settle(hosting)
            snapshot(hosting, "boris-\(backdrop.rawValue)")
            window.close()
        }
    }
}
