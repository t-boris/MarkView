import AppKit
import SwiftUI
import XCTest

/// A borderless window far off screen that shows one view without taking the mouse; `close()` takes it down.
@MainActor
struct OffscreenProbeWindow {
    let hosting: NSView
    private let window: NSWindow

    init(_ view: some View, width: CGFloat, height: CGFloat) {
        let hosting = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.contentView = hosting
        hosting.frame = NSRect(x: 0, y: 0, width: width, height: height)
        window.orderFrontRegardless()
        window.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        self.hosting = hosting
        self.window = window
    }

    /// Flushes AppKit layout so hosted `NSViewRepresentable` views attach and convert geometry in this window's coordinate space.
    func layoutIfNeeded() {
        window.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
    }

    func close() {
        window.orderOut(nil)
        window.close()
    }
}

/// The accessibility tree of a view, read the way an assistive client reads it.
@MainActor
enum AccessibilityProbe {
    private static let textSelectors = ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"]

    private static func object(_ element: NSObject, _ selectorName: String) -> Any? {
        let name = NSSelectorFromString(selectorName)
        guard element.responds(to: name) else { return nil }
        return element.perform(name)?.takeUnretainedValue()
    }

    private static func texts(of element: NSObject) -> [String] {
        textSelectors.compactMap { object(element, $0) as? String }
    }

    private static func children(of element: NSObject) -> [NSObject] {
        object(element, "accessibilityChildren") as? [NSObject] ?? []
    }

    private static func scrollToEnds(_ element: NSObject) {
        guard let actions = object(element, "accessibilityActionNames") as? [String] else { return }
        for action in ["AXScrollToBottom", "AXScrollToTop"] where actions.contains(action) {
            element.perform(NSSelectorFromString("accessibilityPerformAction:"), with: action)
        }
    }

    /// Visits the tree, scrolling what can scroll: collects every text and keeps the last pressable element that shows `target`.
    static func walk(_ element: NSObject, target: String, labels: inout [String], pressable: inout NSObject?, depth: Int = 0) {
        guard depth < 24 else { return }
        for value in texts(of: element) {
            labels.append(value)
            if value.contains(target), element.responds(to: NSSelectorFromString("accessibilityPerformPress")) { pressable = element }
        }
        scrollToEnds(element)
        for child in children(of: element) { walk(child, target: target, labels: &labels, pressable: &pressable, depth: depth + 1) }
    }

    static func contains(_ element: NSObject, text: String, depth: Int = 0) -> Bool {
        guard depth < 24 else { return false }
        if texts(of: element).contains(where: { $0.contains(text) }) { return true }
        return children(of: element).contains { contains($0, text: text, depth: depth + 1) }
    }

    /// The pressable element whose label, title or value is exactly `label`: a button, not a sentence that mentions its name.
    static func button(_ label: String, in element: NSObject, depth: Int = 0) -> NSObject? {
        guard depth < 24 else { return nil }
        if texts(of: element).contains(label), object(element, "accessibilityRole") as? String == NSAccessibility.Role.button.rawValue { return element }
        for child in children(of: element) {
            if let found = button(label, in: child, depth: depth + 1) { return found }
        }
        return nil
    }

    static func press(_ element: NSObject) throws -> Bool {
        let selector = NSSelectorFromString("accessibilityPerformPress")
        let implementation = try XCTUnwrap(element.method(for: selector))
        let press = unsafeBitCast(implementation, to: (@convention(c) (AnyObject, Selector) -> Bool).self)
        return press(element, selector)
    }
}

/// Ticks on the main queue every 10 ms and keeps, per named action, the longest gap between two ticks.
@MainActor
final class MainStallMonitor {
    var action = "idle"
    private(set) var largest: [String: Double] = [:]
    private var lastTick = ProcessInfo.processInfo.systemUptime
    private let timer = DispatchSource.makeTimerSource(queue: .main)

    init() {
        timer.schedule(deadline: .now(), repeating: .milliseconds(10))
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.resume()
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        largest[action] = max(largest[action] ?? 0, (now - lastTick) * 1000)
        lastTick = now
    }

    func cancel() { timer.cancel() }
}
