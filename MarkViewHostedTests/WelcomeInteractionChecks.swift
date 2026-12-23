// Clicks, the Background pill and accessibility scrolling on the hosted welcome screen.
import AppKit
import SwiftUI
import XCTest

@testable import MarkView

/// What a person or an assistive client does on the screen.
enum WelcomeInteractionChecks: WelcomeCheckGroup {
    /// The tiles really run what they are given: real mouse clicks on a grid of points over the hosted window (a window that is ordered
    /// in, far outside every display), and every action of the catalogue must fire from some point.
    @MainActor
    static func tiles() {
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        // With a backdrop drawn, so the check also proves that the backdrop lets every click through.
        for (git, project) in [(true, "MarkView"), (false, "MarkView"), (false, nil)] as [(Bool, String?)] {
            tileClicks(git: git, project: project)
        }
    }

    @MainActor
    private static func tileClicks(git: Bool, project: String?) {
        var performed: [WelcomeActionID] = []
        let size = NSSize(width: 1000, height: 1100)
        let (window, hosting) = host(WelcomeHostSetup(project: project, git: git, theme: .classicDark, size: size, still: true)) { performed.append($0) }
        defer { window.close() }
        settle(hosting)
        // Use the real accessibility frames to send one native click to each catalogue tile.
        // A coordinate sweep sends thousands of irrelevant events through SwiftUI hit testing.
        _ = accessibilityButtons(hosting)
        settle(hosting, seconds: 0.4)
        let buttons = accessibilityButtons(hosting)
        let actions = project == nil ? WelcomeCatalogue.emptyWindow : WelcomeCatalogue.project(isGitRepo: git).flatMap(\.actions)
        for action in actions {
            guard let frame = buttons.first(where: { $0.label == action.title })?.frame else {
                check(false, "tile is accessible: \(action.title)")
                continue
            }
            let before = performed.count
            click(frame, in: window)
            check(Array(performed.dropFirst(before)) == [action.id], "native click reaches only \(action.title)")
        }
        let expected = Set(actions.map(\.id))
        let fired = Set(performed)
        let name = project == nil ? "a window without a folder" : (git ? "a Git project" : "a project that is not a Git repository")
        check(fired == expected, "tiles, \(name): a click reaches exactly the \(expected.count) tiles of the catalogue", "missing \(expected.subtracting(fired).map { "\($0)" }.sorted()), extra \(fired.subtracting(expected).map { "\($0)" }.sorted())")
    }

    @MainActor
    private static func click(_ frame: NSRect, in window: NSWindow) {
        let localFrame = window.convertFromScreen(frame)
        let location = NSPoint(x: localFrame.midX, y: localFrame.midY)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                                 pressure: type == .leftMouseUp ? 0 : 1) else { continue }
            window.sendEvent(event)
        }
    }

    /// Found in the running app (5.53.0): in a pane narrower or shorter than the tile list, the pill pinned to the window's corner covered the last
    /// visible tile. It now sits beside the app icon inside the scrolled column.
    @MainActor
    static func pills() {
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        let titles = Set(WelcomeCatalogue.project(isGitRepo: true).flatMap { $0.actions.map(\.title) })
        for size in [NSSize(width: 520, height: 520), NSSize(width: 620, height: 800), NSSize(width: 1000, height: 640), NSSize(width: 460, height: 900)] {
            pill(at: size, tileTitles: titles)
        }
    }

    @MainActor
    private static func pill(at size: NSSize, tileTitles titles: Set<String>) {
        let (window, hosting) = host(WelcomeHostSetup(project: "MarkView", git: true, theme: .classicDark, size: size, still: true))
        settle(hosting, seconds: 0.3)
        // SwiftUI builds its accessibility tree on the first question of an assistive client and fills it in over the next turns.
        _ = accessibilityButtons(hosting)
        settle(hosting, seconds: 0.4)
        let buttons = accessibilityButtons(hosting)
        let pill = buttons.first { $0.label.contains("Matrix Rain") }
        let tiles = buttons.filter { titles.contains($0.label) }
        check(pill != nil, "pill \(Int(size.width))x\(Int(size.height)): the Background pill is found in the accessibility tree")
        check(tiles.count >= 4, "pill \(Int(size.width))x\(Int(size.height)): tiles are found too (\(tiles.count))")
        if let pill {
            let covered = tiles.filter { $0.frame.intersects(pill.frame.insetBy(dx: 1, dy: 1)) }.map(\.label)
            check(covered.isEmpty, "pill \(Int(size.width))x\(Int(size.height)): the pill covers no tile (covers: \(covered))")
        }
        window.close()
    }

    /// E2E clients send these actions to every advertised scroll container, including grids below the fold.
    /// On macOS 27, the welcome screen's nested lazy grids trapped in ForEachState.item during this walk.
    @MainActor
    static func accessibilityScroll() {
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        for project in ["MarkView", nil] as [String?] { scrolledWindow(project: project) }
    }

    @MainActor
    private static func scroll(_ element: NSObject, depth: Int = 0) {
        guard depth < 20 else { return }
        performScrollActions(element)
        let children = NSSelectorFromString("accessibilityChildren")
        if element.responds(to: children), let kids = element.perform(children)?.takeUnretainedValue() as? [NSObject] {
            for child in kids { scroll(child, depth: depth + 1) }
        }
    }

    @MainActor
    private static func performScrollActions(_ element: NSObject) {
        let names = NSSelectorFromString("accessibilityActionNames")
        guard element.responds(to: names), let actions = element.perform(names)?.takeUnretainedValue() as? [String] else { return }
        for action in ["AXScrollToBottom", "AXScrollToTop"] where actions.contains(action) {
            element.perform(NSSelectorFromString("accessibilityPerformAction:"), with: action)
        }
    }

    @MainActor
    private static func scrolledWindow(project: String?) {
        let (window, hosting) = host(WelcomeHostSetup(project: project, git: true, theme: .classicDark, size: NSSize(width: 440, height: 700), still: true))
        defer { window.close() }
        for size in [NSSize(width: 440, height: 700), NSSize(width: 900, height: 500), NSSize(width: 620, height: 800)] {
            scrolled(window, hosting: hosting, to: size, project: project)
        }
    }

    @MainActor
    private static func scrolled(_ window: NSWindow, hosting: NSHostingView<AnyView>, to size: NSSize, project: String?) {
        window.setContentSize(size)
        settle(hosting, seconds: 0.3)
        scroll(hosting)
        settle(hosting, seconds: 0.2)
        scroll(hosting)
        if project != nil, let area = descendants(hosting).compactMap({ $0 as? NSScrollView }).first {
            pageScroll(area, in: hosting)
        }
        let titles = Set(project == nil ? WelcomeCatalogue.emptyWindow.map(\.title)
                         : WelcomeCatalogue.project(isGitRepo: true).flatMap { $0.actions.map(\.title) })
        let found = Set(accessibilityButtons(hosting).map(\.label))
        check(titles.isSubset(of: found), "AX scrolling at \(Int(size.width))x\(Int(size.height)) keeps every welcome action reachable")
    }

    @MainActor
    private static func pageScroll(_ area: NSScrollView, in hosting: NSHostingView<AnyView>) {
        // Use the same Accessibility API to reach the beginning; SwiftUI's hosted clip/document coordinates
        // are not a reliable indication of which end an assistive client currently sees.
        for _ in 0..<4 {
            area.accessibilityPerformAction(NSAccessibility.Action(rawValue: "AXScrollUpByPage"))
            settle(hosting, seconds: 0.2)
        }
        let top = area.contentView.bounds.origin.y
        area.accessibilityPerformAction(NSAccessibility.Action(rawValue: "AXScrollDownByPage"))
        settle(hosting, seconds: 0.5)
        let down = area.contentView.bounds.origin.y
        check(abs(down - top) > 1, "AX page-down reaches welcome tiles below the fold", "before \(top), after \(down)")
        area.accessibilityPerformAction(NSAccessibility.Action(rawValue: "AXScrollUpByPage"))
        settle(hosting, seconds: 0.5)
        let up = area.contentView.bounds.origin.y
        check((up - down) * (down - top) < 0, "AX page-up scrolls back toward the welcome header", "before \(top), down \(down), up \(up)")
    }
}
