// The hosted welcome screen: live project context, every backdrop, per-window choice and resize.
import AppKit
import SwiftUI
import MarkViewCore
import XCTest

@testable import MarkView

private extension AppTheme { static let midnight = AppTheme("midnight") }

private extension WelcomeBackdrop {
    static let aurora = WelcomeBackdrop(rawValue: "aurora")!, bugs = WelcomeBackdrop(rawValue: "bugs")!, network = WelcomeBackdrop(rawValue: "network")!, blueprint = WelcomeBackdrop(rawValue: "blueprint")!, circuit = WelcomeBackdrop(rawValue: "circuit")!
}

// MARK: - Live project context

@MainActor private final class ProjectContextFixture: ObservableObject {
    @Published var context = ProjectBackdropContext(identity: "/projects/mobile", signals: .init(platform: .ios, sourceFiles: 40, inspected: true),
                                                     openBugs: 0, criticalBugs: 0, features: 4, completedFeatures: 1)
}

private struct ProjectContextScreen: View {
    @ObservedObject var fixture: ProjectContextFixture
    var body: some View {
        WelcomeScreen(project: WelcomeProject(name: "Mobile project", context: fixture.context),
                      backdrop: WelcomeBackdropSettings(choice: .constant(.project), seed: 11),
                      perform: { _ in }) { EmptyView() }
    }
}

/// What a window with the welcome screen draws.
enum WelcomeHostedChecks: WelcomeCheckGroup {
    @MainActor
    static func projectContext() {
        let fixture = ProjectContextFixture()
        let hosting = NSHostingView(rootView: ProjectContextScreen(fixture: fixture).environment(\.palette, AppPalette(themePalette(.midnight))))
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 1000, height: 800), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.orderFrontRegardless()
        defer { window.close() }
        settle(hosting)
        guard let view = descendants(hosting).compactMap({ $0 as? BackdropHostView }).first else { check(false, "project context: the real backdrop view exists"); return }
        let seed = view.currentSeed
        check(view.currentKind == .blueprint && seed == fixture.context.seed, "project context: mobile evidence resolves to a stable device composition")
        snapshot(hosting, "context-ios")
        fixture.context.openBugs = 12
        settle(hosting)
        check(view.currentKind == .bugs && view.currentSeed == seed, "project context: newly opened bugs change the live scene without changing project identity")
        snapshot(hosting, "context-bugs")
        let builds = view.buildCount
        let unchanged = fixture.context
        fixture.context = unchanged
        settle(hosting)
        check(view.buildCount == builds, "project context: unchanged facts do not restart the animation")
        fixture.context.openBugs = 0
        settle(hosting)
        check(view.currentKind == .blueprint, "project context: closing the bugs restores the platform scene")
        fixture.context.identity = "/projects/backend"
        fixture.context.signals.platform = .backend
        settle(hosting)
        check(view.currentKind == .circuit && view.currentSeed != seed, "project context: switching projects changes the scene and composition")
        snapshot(hosting, "context-backend")
    }

    @MainActor
    static func everyBackdrop() {
        // Every backdrop, in a dark and a light theme, in a project window and in a window without a folder.
        // Reuse one off-screen NSWindow while constructing a fresh NSHostingView for each combination.
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: NSSize(width: 1142, height: 1068)),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderFrontRegardless()
        defer { window.contentView = nil; window.close() }
        for backdrop in WelcomeBackdrop.all where backdrop != .shuffle {
            for theme in [AppTheme.classicDark, .classicLight, .midnight] {
                for (project, git, size) in [("MarkView", true, NSSize(width: 1142, height: 1068)), (nil, false, NSSize(width: 900, height: 700)), ("A-long-project-folder-name", false, NSSize(width: 560, height: 800))] as [(String?, Bool, NSSize)] {
                    hostedWindow(WelcomeHostSetup(project: project, git: git, theme: theme, size: size, still: true, backdrop: backdrop), in: window)
                }
            }
        }
    }

    @MainActor
    private static func hostedWindow(_ setup: WelcomeHostSetup, in window: NSWindow) {
        let (project, theme, size, backdrop) = (setup.project, setup.theme, setup.size, setup.backdrop)
        let hosting = hostingView(setup)
        window.setContentSize(size)
        window.contentView = hosting
        settle(hosting)
        let name = "\(backdrop.rawValue)-\(theme.id)-\(project == nil ? "empty" : (size.width < 600 ? "narrow" : "project"))"
        let views = descendants(hosting)
        let backdropViews = views.compactMap { $0 as? BackdropHostView }
        check(backdropViews.count == (backdrop == .off ? 0 : 1), "\(name): \(backdrop == .off ? "no backdrop view" : "one backdrop view")")
        if let view = backdropViews.first { drawnBackdrop(view, of: backdrop, theme: theme, in: hosting, name: name) }
        snapshot(hosting, name)
        window.contentView = nil
    }

    @MainActor
    private static func drawnBackdrop(_ view: BackdropHostView, of backdrop: WelcomeBackdrop, theme: AppTheme, in hosting: NSHostingView<AnyView>, name: String) {
        let layers = (view.layer?.sublayers ?? [])
        check(!layers.isEmpty, "\(name): the backdrop has \(layers.count) layers", "bounds \(view.bounds)")
        check(view.hitTest(NSPoint(x: view.bounds.midX, y: view.bounds.midY)) == nil, "\(name): the backdrop takes no mouse event")
        let builds = view.buildCount
        view.configure(kind: backdrop.scene(pick: 0), colors: BackdropColors(AppPalette(themePalette(theme))), seed: view.currentSeed, still: true)
        check(view.buildCount == builds, "\(name): an update that changes nothing does not rebuild (the animation keeps running)")
        check(view.frame.size == hosting.bounds.size, "\(name): the backdrop fills the window")
    }

    /// BUG-120: the background belongs to the window that chose it. The screen shows only the binding it is given, so the stored value that
    /// the old @AppStorage shared with every window cannot reach it, and two windows hold two different choices at once.
    @MainActor
    static func perWindow() {
        let settings = Settings.standard
        let previous = settings.stored(Setting.welcomeBackdrop)
        defer { settings.set(previous, for: Setting.welcomeBackdrop) }
        settings.set(WelcomeBackdrop.aurora.rawValue, for: Setting.welcomeBackdrop)
        let size = NSSize(width: 900, height: 700)
        let (first, firstHosting) = host(WelcomeHostSetup(project: "MarkView", git: false, theme: .classicDark, size: size, still: true, backdrop: .network))
        let (second, secondHosting) = host(WelcomeHostSetup(project: "MarkView", git: false, theme: .classicDark, size: size, still: true, backdrop: .bugs))
        defer { first.close(); second.close() }
        settle(firstHosting); settle(secondHosting)
        let kinds = [firstHosting, secondHosting].map { descendants($0).compactMap { $0 as? BackdropHostView }.first?.currentKind }
        check(kinds == [.network, .bugs], "per window: two windows show two different backgrounds at the same time", "\(kinds)")
        check(kinds.allSatisfy { $0 != .aurora }, "per window: the stored value other windows may have written does not change a window that has its own")
        // A third window that chose Off stays empty while the others animate.
        let (third, thirdHosting) = host(WelcomeHostSetup(project: "MarkView", git: false, theme: .classicDark, size: size, still: true, backdrop: .off))
        defer { third.close() }
        settle(thirdHosting)
        check(descendants(thirdHosting).compactMap { $0 as? BackdropHostView }.isEmpty, "per window: a window that chose Off draws nothing while the others animate")
    }

    /// A window that is resized gets a backdrop of its new size, and not a rebuild for every pixel on the way.
    @MainActor
    static func resize() {
        let (window, hosting) = host(WelcomeHostSetup(project: "MarkView", git: false, theme: .classicDark, size: NSSize(width: 700, height: 600), still: false))
        defer { window.close() }
        settle(hosting)
        guard let view = descendants(hosting).compactMap({ $0 as? BackdropHostView }).first else { check(false, "resize: the backdrop view exists"); return }
        let first = view.buildCount
        check(view.builtSize == CGSize(width: 700, height: 600), "resize: built for the first size", "\(view.builtSize)")
        // Twenty small steps, as a drag of the window edge makes them.
        for step in 1...20 {
            window.setContentSize(NSSize(width: 700 + CGFloat(step) * 20, height: 600 + CGFloat(step) * 15))
            hosting.frame = NSRect(origin: .zero, size: window.contentRect(forFrameRect: window.frame).size)
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        check(view.buildCount - first <= 2, "resize: a drag does not rebuild on every step (\(view.buildCount - first) builds in 20 steps)")
        let deadline = Date().addingTimeInterval(1.5)
        while view.builtSize != CGSize(width: 1100, height: 900) && Date() < deadline {
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        settle(hosting, seconds: 0.2)
        check(view.builtSize == CGSize(width: 1100, height: 900) && view.bounds.size == view.builtSize, "resize: once the size has settled the backdrop is built for it", "built \(view.builtSize), view \(view.bounds.size)")
        let tops = (view.layer?.sublayers ?? []).compactMap { ($0.animation(forKey: "fall") as? CABasicAnimation)?.fromValue as? Double }
        check(!tops.isEmpty && tops.allSatisfy { $0 > 900 }, "resize: the strips now start above the new, taller window")
    }
}
