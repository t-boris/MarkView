// Frames Core Animation really composes.
import AppKit
import SwiftUI
import XCTest

@testable import MarkView

private extension WelcomeBackdrop {
    static let matrix = WelcomeBackdrop(rawValue: "matrix")!, bugs = WelcomeBackdrop(rawValue: "bugs")!
}

/// The composed picture changes over time, and in the way each backdrop should.
enum WelcomeFrameChecks: WelcomeCheckGroup {
    @MainActor
    static func everyBackdrop() {
        let all = WelcomeBackdrop.animated
        let batchSize = 6
        var index = 0
        while index < all.count {
            let end = min(index + batchSize, all.count)
            framesBatch(Array(all[index..<end]), size: NSSize(width: 1000, height: 800))
            index = end
        }
    }

    @MainActor
    private static func framesBatch(_ backdrops: [WelcomeBackdrop], size: NSSize) {
        struct Hosted {
            let backdrop: WelcomeBackdrop
            let window: NSWindow
            let view: BackdropHostView
            let root: CALayer
        }
        struct Prepared {
            let hosted: Hosted
            let builds: Int
            let early: CGImage
        }
        let background = NSColor(AppPalette(themePalette(.classicDark)).model.bg)
        var hosted: [Hosted] = []
        defer { for item in hosted { item.window.close() } }
        for backdrop in backdrops {
            let (window, hosting) = host(WelcomeHostSetup(project: "MarkView", git: false, theme: .classicDark, size: size, still: false, backdrop: backdrop))
            settle(hosting)
            guard let view = descendants(hosting).compactMap({ $0 as? BackdropHostView }).first, let root = view.layer else {
                check(false, "frames \(backdrop.rawValue): the backdrop view exists"); window.close(); continue
            }
            hosted.append(Hosted(backdrop: backdrop, window: window, view: view, root: root))
        }
        CATransaction.flush()
        var prepared: [Prepared] = []
        for item in hosted {
            let builds = item.view.buildCount
            guard let early = presentationImage(item.root, size: item.view.bounds.size, background: background) else {
                check(false, "frames \(item.backdrop.rawValue): a frame can be drawn"); continue
            }
            prepared.append(Prepared(hosted: item, builds: builds, early: early))
        }
        guard !prepared.isEmpty else { return }
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        CATransaction.flush()
        let emptyBackground = filled(width: prepared[0].early.width, height: prepared[0].early.height, with: background)
        for item in prepared {
            let backdrop = item.hosted.backdrop, view = item.hosted.view, root = item.hosted.root
            func rebuilt() -> String { view.buildCount == item.builds ? "" : "the backdrop was rebuilt \(view.buildCount - item.builds) times while it was measured" }
            guard let late = presentationImage(root, size: view.bounds.size, background: background) else {
                check(false, "frames \(backdrop.rawValue): a second frame can be drawn"); continue
            }
            savePNG(item.early, "frame-\(backdrop.rawValue)-0.0s")
            savePNG(late, "frame-\(backdrop.rawValue)-1.5s")
            let ambient = backdrop.ambientDescription != nil
            let threshold = ambient ? 5 : 24
            let share = differingShare(item.early, late, threshold: threshold)
            check(share > (ambient ? 0.0005 : 0.002), "frames \(backdrop.rawValue): the composed picture changes in 1.5 seconds (\(String(format: "%.1f", share * 100)) % of the pixels)", rebuilt())
            let bgRef = (late.width == emptyBackground.width && late.height == emptyBackground.height)
                ? emptyBackground : filled(width: late.width, height: late.height, with: background)
            let lit = differingShare(late, bgRef, threshold: threshold)
            check(lit > 0.005, "frames \(backdrop.rawValue): the frame is not the empty background (\(String(format: "%.1f", lit * 100)) % drawn)")

            if backdrop == .bugs { bugsFace(root, rebuilt: rebuilt()) }
            if backdrop == .matrix { stripsFlicker(root) }
        }
    }

    @MainActor
    private static func filled(width: Int, height: Int, with background: NSColor) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(background.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    /// Facing: a bug's presentation transform must turn it to where its position moves.
    @MainActor
    private static func bugsFace(_ root: CALayer, rebuilt: @autoclosure () -> String) {
        let before = poses(of: root)
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        let after = poses(of: root)
        var aligned = 0, compared = 0
        for (a, b) in zip(before, after) {
            let dx = b.0.x - a.0.x, dy = b.0.y - a.0.y
            guard hypot(dx, dy) > 3, hypot(dx, dy) < 60 else { continue }
            compared += 1
            if angleBetween(atan2(dy, dx), atan2(sin(a.1) + sin(b.1), cos(a.1) + cos(b.1))) < 0.3 { aligned += 1 }
        }
        check(compared >= before.count * 7 / 10 && aligned == compared, "frames bugs: every bug in motion faces the way it moves (\(aligned) of \(compared), \(before.count) bugs)",
              rebuilt())
    }

    @MainActor
    private static func poses(of root: CALayer) -> [(CGPoint, CGFloat)] {
        CATransaction.flush()
        return (root.sublayers ?? []).compactMap { layer in
            guard let presentation = layer.presentation() else { return nil }
            let t = presentation.transform
            return (presentation.position, atan2(t.m12, t.m11))
        }
    }

    /// The symbols change while a strip falls: a layer's picture is a different one a little later, and the same one a moment later.
    @MainActor
    private static func stripsFlicker(_ root: CALayer) {
        let start = pictures(of: root)
        RunLoop.main.run(until: Date().addingTimeInterval(0.04))
        let blink = pictures(of: root)
        var changedLater = Set<Int>()
        var samples = [start]
        for _ in 0..<6 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.35))
            samples.append(pictures(of: root))
        }
        for later in samples.dropFirst() { for (index, picture) in later.enumerated() where picture !== start[index] { changedLater.insert(index) } }
        let sameSoon = zip(start, blink).filter { $0 === $1 }.count
        check(sameSoon >= start.count * 8 / 10, "frames matrix: a strip keeps its symbols for a moment (\(sameSoon) of \(start.count) unchanged after 0.04 s)")
        check(changedLater.count >= start.count * 9 / 10, "frames matrix: and its symbols change within 2.5 seconds (\(changedLater.count) of \(start.count) strips)")
    }

    @MainActor
    private static func pictures(of root: CALayer) -> [CGImage?] {
        CATransaction.flush()
        return (root.sublayers ?? []).map { $0.presentation()?.contents as! CGImage? }
    }

    private static func savePNG(_ image: CGImage, _ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    private static func angleBetween(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
        var difference = abs(a - b).truncatingRemainder(dividingBy: 2 * .pi)
        if difference > .pi { difference = 2 * .pi - difference }
        return difference
    }
}
