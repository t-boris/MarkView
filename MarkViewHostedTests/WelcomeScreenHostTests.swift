// The welcome screen and its animated backdrops, in the hosted app.
import AppKit
import SwiftUI
import ObjectiveC
import MarkViewCore
import XCTest

@testable import MarkView

final class WelcomeScreenHostTests: XCTestCase, WelcomeCheckGroup {
    @MainActor func testAmbientScienceBackdrops() throws {
        if ProcessInfo.processInfo.environment["WELCOME_SCROLL_ONLY"] != nil { throw XCTSkip("Accessibility-only run") }
        WelcomeScienceChecks.run()
    }

    @MainActor func testScienceSceneBehindWorkspacePanes() throws {
        if ProcessInfo.processInfo.environment["WELCOME_SCROLL_ONLY"] != nil { throw XCTSkip("Accessibility-only run") }
        let recent = FileManager.default.temporaryDirectory.appendingPathComponent("ambient-recents-\(UUID()).json")
        let manager = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: recent)
        let scene = try XCTUnwrap(WelcomeBackdrop(rawValue: "crystal-growth"))
        manager.layout.welcomeBackdrop = scene
        manager.chrome.showFileTree = true
        manager.chrome.showCenter = true
        let size = NSSize(width: 1200, height: 760)
        let hosting = NSHostingView(rootView: WorkspaceWindow(windowSessionID: UUID(), workspaceManager: manager).observingParts(of: manager))
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: size.width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.orderFrontRegardless()
        defer {
            window.close()
            manager.composition.close()
            try? FileManager.default.removeItem(at: recent)
        }
        Self.settle(hosting, seconds: 0.6)
        let views = Self.descendants(hosting).compactMap { $0 as? BackdropHostView }
        XCTAssertEqual(views.count, 1, "The welcome pane and workspace share one ambient renderer")
        let backdrop = try XCTUnwrap(views.first)
        XCTAssertEqual(backdrop.currentKind, scene)
        XCTAssertEqual(backdrop.convert(backdrop.bounds, to: hosting), hosting.bounds,
                       "The renderer spans the actual content area after the window applies its minimum size")
        XCTAssertNil(backdrop.hitTest(NSPoint(x: backdrop.bounds.midX, y: backdrop.bounds.midY)))
        Self.snapshot(hosting, "ambient-workspace-crystal")
        manager.layout.welcomeBackdrop = .off
        Self.settle(hosting, seconds: 0.3)
        XCTAssertFalse(Self.descendants(hosting).contains { $0 is BackdropHostView })
    }

    @MainActor func testWelcomeCatalogue() throws {
        if ProcessInfo.processInfo.environment["WELCOME_SCROLL_ONLY"] != nil { throw XCTSkip("Accessibility-only run") }
        WelcomeCatalogueChecks.run()
    }

    @MainActor private func withAnimatedWelcomeHost(_ work: () -> Void) {
        let app = NSApplication.shared
        let previousPolicy = app.activationPolicy()
        _ = app.setActivationPolicy(.accessory)
        defer { _ = app.setActivationPolicy(previousPolicy) }
        // Exercise the animated state regardless of the test machine's accessibility settings.
        // reduceMotionChecks temporarily overrides this again to cover both system settings.
        let selector = NSSelectorFromString("accessibilityDisplayShouldReduceMotion")
        guard let method = class_getInstanceMethod(NSWorkspace.self, selector) else {
            XCTFail("Reduce Motion system getter is unavailable")
            return
        }
        let original = method_getImplementation(method)
        let replacement: @convention(block) (AnyObject) -> Bool = { _ in false }
        let replacementIMP = imp_implementationWithBlock(replacement)
        method_setImplementation(method, replacementIMP)
        defer { method_setImplementation(method, original); _ = imp_removeBlock(replacementIMP) }
        work()
    }

    @MainActor func testWelcomeScreen() {
        if ProcessInfo.processInfo.environment["WELCOME_SCROLL_ONLY"] != nil {
            let app = NSApplication.shared
            let previousPolicy = app.activationPolicy()
            _ = app.setActivationPolicy(.accessory)
            defer { _ = app.setActivationPolicy(previousPolicy) }
            WelcomeInteractionChecks.accessibilityScroll()
            return
        }
        withAnimatedWelcomeHost {
            Self.sceneAndLayerChecks()
            Self.hostedScreenChecks()
        }
    }

    @MainActor func testWelcomeScreenMotionAndFrames() throws {
        if ProcessInfo.processInfo.environment["WELCOME_SCROLL_ONLY"] != nil { throw XCTSkip("Accessibility-only run") }
        withAnimatedWelcomeHost {
            WelcomeMotionChecks.everyBackdrop()
            WelcomeFrameChecks.everyBackdrop()
            WelcomeMotionChecks.reduceMotion()
            WelcomeMotionChecks.borisThemeSnapshot()
        }
    }

    @MainActor private static func sceneAndLayerChecks() {
        WelcomeSceneChecks.choice()
        WelcomeSceneChecks.matrix()
        WelcomeSceneChecks.aurora()
        WelcomeBugSceneChecks.run()
        WelcomeSceneChecks.network()
        WelcomeLayerChecks.run()
    }

    @MainActor private static func hostedScreenChecks() {
        WelcomeHostedChecks.everyBackdrop()
        WelcomeHostedChecks.perWindow()
        WelcomeHostedChecks.projectContext()
        WelcomeHostedChecks.resize()
        WelcomeInteractionChecks.tiles()
        WelcomeInteractionChecks.pills()
        WelcomeInteractionChecks.accessibilityScroll()
    }
}
