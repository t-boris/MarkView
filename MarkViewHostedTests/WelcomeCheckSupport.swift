// The hosted welcome screen, its themes and the pictures the welcome checks read.
import AppKit
import SwiftUI
import MarkViewCore
import XCTest

@testable import MarkView

/// The shipped themes (files in MarkView/Resources/Themes, copied next to this program by the script).
let welcomeShippedThemes = ThemeLibrary.load(builtInFolder: ThemeCatalog.bundledFolder, userFolder: nil)

/// What the hosted welcome screen is built from.
struct WelcomeHostSetup {
    var project: String?
    var git: Bool
    var theme: AppTheme
    var accent: ThemeColor?
    var size: NSSize
    var still: Bool
    var backdrop = WelcomeBackdrop(rawValue: "matrix")!
}

/// What every group of welcome screen checks shares.
protocol WelcomeCheckGroup {}

extension WelcomeCheckGroup {
    static func check(_ ok: Bool, _ message: String, _ detail: String = "") {
        if !ok { XCTFail(detail.isEmpty ? message : message + " — " + detail) }
    }

    static func finite(_ value: CGFloat) -> Bool { value.isFinite }

    /// The palette of a shipped theme, as a window with that theme draws it.
    static func themePalette(_ theme: AppTheme, accent: ThemeColor? = nil) -> ThemePalette {
        ThemePalette.make(welcomeShippedThemes.resolve(theme, systemIsDark: true).definition, accent: accent)
    }

    static func allLayers(_ layer: CALayer) -> [CALayer] { [layer] + (layer.sublayers ?? []).flatMap(allLayers) }

    @MainActor static func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }

    @MainActor
    static func settle(_ view: NSView, seconds: Double = 0.2) {
        var previous: [CGRect] = []
        var stable = 0
        let step = seconds <= 0.2 ? 0.005 : min(0.025, seconds / 4)
        let limit = max(20, Int((seconds * 5) / step))
        let requiredStable = seconds <= 0.2 ? 2 : 3
        // Retain the old maximum wait while returning after consecutive stable layouts.
        for _ in 0..<limit {
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(step))
            let frames = descendants(view).map { $0.convert($0.bounds, to: view) }
            if !frames.isEmpty && frames == previous {
                stable += 1
                if stable >= requiredStable { return }
            } else {
                stable = 0
                previous = frames
            }
        }
    }

    @MainActor
    static func hostingView(_ setup: WelcomeHostSetup,
                            perform: @escaping (WelcomeActionID) -> Void = { _ in }) -> NSHostingView<AnyView> {
        let project = setup.project, size = setup.size
        let screen = WelcomeScreen(project: WelcomeProject(name: project, isGitRepo: setup.git),
                                   backdrop: WelcomeBackdropSettings(choice: .constant(setup.backdrop), still: setup.still, seed: 11),
                                   perform: perform) {
            if project != nil {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Ready to resume").font(.system(size: 13, weight: .semibold))
                    Text("Project operations: Deploy / Install / Restart buttons from X-Ray Deployment").font(.system(size: 11))
                }
                .padding(12)
                .frame(maxWidth: 700, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(red: 0.14, green: 0.19, blue: 0.3)))
            } else {
                Text("Recent projects").font(.system(size: 13, weight: .semibold))
            }
        }
        let hosting = NSHostingView(rootView: AnyView(screen.environment(\.palette, AppPalette(themePalette(setup.theme, accent: setup.accent)))))
        hosting.frame = NSRect(origin: .zero, size: size)
        return hosting
    }

    @MainActor
    static func host(_ setup: WelcomeHostSetup,
                     perform: @escaping (WelcomeActionID) -> Void = { _ in }) -> (NSWindow, NSHostingView<AnyView>) {
        let hosting = hostingView(setup, perform: perform)
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: setup.size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.orderFrontRegardless()
        return (window, hosting)
    }

    @MainActor
    static func snapshot(_ view: NSView, _ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"], let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    /// The presentation layer tree (what the render server shows now, animations applied) drawn into a bitmap.
    @MainActor
    static func presentationImage(_ root: CALayer, size: CGSize, background: NSColor) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(background.cgColor)
        context.fill(CGRect(origin: .zero, size: size))
        (root.presentation() ?? root).render(in: context)
        return context.makeImage()
    }

    /// The share of pixels that differ between two pictures of the same size.
    static func differingShare(_ a: CGImage, _ b: CGImage, threshold: Int = 24) -> Double {
        let width = a.width, height = a.height
        guard b.width == width, b.height == height, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return 0 }
        func bytes(_ image: CGImage) -> [UInt8] {
            var data = [UInt8](repeating: 0, count: width * height * 4)
            data.withUnsafeMutableBytes { buffer in
                let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
            return data
        }
        let first = bytes(a), second = bytes(b)
        let count = width * height
        let differing = first.withUnsafeBufferPointer { f in
            second.withUnsafeBufferPointer { s in
                guard let fp = f.baseAddress, let sp = s.baseAddress else { return 0 }
                var diff = 0
                var offset = 0
                let end = count * 4
                while offset < end {
                    let dr = Int(fp[offset]) - Int(sp[offset])
                    let dg = Int(fp[offset + 1]) - Int(sp[offset + 1])
                    let db = Int(fp[offset + 2]) - Int(sp[offset + 2])
                    let total = (dr < 0 ? -dr : dr) + (dg < 0 ? -dg : dg) + (db < 0 ? -db : db)
                    if total > threshold { diff += 1 }
                    offset += 4
                }
                return diff
            }
        }
        return Double(differing) / Double(count)
    }

    /// The accessibility elements under a view, with their screen frames (SwiftUI builds the tree once an assistive client is assumed).
    @MainActor
    static func accessibilityButtons(_ root: NSObject, depth: Int = 0) -> [(label: String, frame: NSRect)] {
        // SwiftUI's accessibility nodes answer the NSAccessibility selectors without declaring the protocol, so they are asked by selector.
        func value(_ object: NSObject, _ key: String) -> Any? { object.responds(to: Selector((key))) ? object.value(forKey: key) : nil }
        guard depth < 16, let children = value(root, "accessibilityChildren") as? [NSObject] else { return [] }
        var found: [(String, NSRect)] = []
        for child in children {
            let role = value(child, "accessibilityRole") as? String
            let label = (value(child, "accessibilityLabel") as? String) ?? ""
            let title = label.isEmpty ? (value(child, "accessibilityTitle") as? String ?? "") : label
            if !title.isEmpty, role == NSAccessibility.Role.button.rawValue || role == NSAccessibility.Role.menuButton.rawValue || role == NSAccessibility.Role.popUpButton.rawValue,
               let frame = value(child, "accessibilityFrame") as? NSValue {
                found.append((title, frame.rectValue))
            }
            found += accessibilityButtons(child, depth: depth + 1)
        }
        return found
    }
}
