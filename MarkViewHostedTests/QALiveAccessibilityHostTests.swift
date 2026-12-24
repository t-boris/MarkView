import AppKit
import SwiftUI
import XCTest
@testable import MarkView

/// Reads the accessibility tree the way VoiceOver does, scrolling every region on the way.
@MainActor
private struct AccessibilityScan {
    /// The pressable element whose text contains this is remembered.
    let wanted: String
    var labels: [String] = []
    var pressable: NSObject?

    static func texts(of element: NSObject) -> [String] {
        ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"].compactMap { selector in
            let name = NSSelectorFromString(selector)
            guard element.responds(to: name) else { return nil }
            return element.perform(name)?.takeUnretainedValue() as? String
        }
    }

    static func children(of element: NSObject) -> [NSObject] {
        let children = NSSelectorFromString("accessibilityChildren")
        guard element.responds(to: children), let values = element.perform(children)?.takeUnretainedValue() as? [NSObject] else { return [] }
        return values
    }

    mutating func walk(_ element: NSObject, depth: Int = 0) {
        guard depth < 24 else { return }
        record(element)
        scrollToEnds(element)
        for child in Self.children(of: element) { walk(child, depth: depth + 1) }
    }

    private mutating func record(_ element: NSObject) {
        for value in Self.texts(of: element) {
            labels.append(value)
            if value.contains(wanted), element.responds(to: NSSelectorFromString("accessibilityPerformPress")) {
                pressable = element
            }
        }
    }

    private func scrollToEnds(_ element: NSObject) {
        let names = NSSelectorFromString("accessibilityActionNames")
        guard element.responds(to: names), let actions = element.perform(names)?.takeUnretainedValue() as? [String] else { return }
        for action in ["AXScrollToBottom", "AXScrollToTop"] where actions.contains(action) {
            element.perform(NSSelectorFromString("accessibilityPerformAction:"), with: action)
        }
    }
}

/// The live QA screen exposes the same rows to Accessibility without SwiftUI's crashing lazy scroll nodes.
final class QALiveAccessibilityHostTests: XCTestCase {
    /// SwiftUI's accessibility nodes implement the Objective-C selector without declaring the Swift protocol.
    private func press(_ element: NSObject) -> Bool {
        let selector = NSSelectorFromString("accessibilityPerformPress")
        guard element.responds(to: selector), let implementation = element.method(for: selector) else { return false }
        let action = unsafeBitCast(implementation, to: (@convention(c) (AnyObject, Selector) -> Bool).self)
        return action(element, selector)
    }

    /// An off-screen window that shows the view with accessibility switched on. The caller closes it.
    @MainActor private func accessibleWindow(_ hosting: NSView, width: CGFloat) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: width, height: 700),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        hosting.frame = NSRect(x: 0, y: 0, width: width, height: 700)
        window.orderFrontRegardless()
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        return window
    }

    private func saveScenarios(root: URL) throws {
        for index in 0..<80 {
            var scenario = QAScenario(id: "scenario-\(index)", title: "Fixture scenario \(index)", goal: "test",
                                      appKind: .web, created: Date(), updated: Date())
            scenario.summary = "Fixture summary"
            scenario.summarySource = QASummary.source(scenario)
            try QAStore.saveScenario(scenario, root: root)
        }
    }

    @MainActor func testScenarioListAccessibility() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("qa-accessibility-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try saveScenarios(root: root)
        let model = QAModel()
        model.attach(root: root)
        defer { model.close() }
        let deadline = Date().addingTimeInterval(10)
        while model.scenarios.count < 80 && Date() < deadline { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(model.scenarios.count, 80)
        let hosting = NSHostingView(rootView: QATabView(model: model).environmentObject(WindowUIState()))
        let window = accessibleWindow(hosting, width: 1200)
        defer { window.close() }
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        var scan = AccessibilityScan(wanted: "Fixture scenario 79")
        scan.walk(hosting)
        XCTAssertTrue(scan.labels.contains { $0.contains("Fixture scenario 0") })
        XCTAssertTrue(scan.labels.contains { $0.contains("Fixture scenario 79") })
        if let scenarioButton = scan.pressable {
            XCTAssertTrue(press(scenarioButton))
            XCTAssertEqual(model.current?.id, "scenario-79", "An accessibility press opens the requested scenario")
        } else {
            XCTFail("The scenario remains an accessible button")
        }
    }

    @MainActor private func filledRun() -> QARunModel {
        let run = QARunModel()
        for index in 0..<80 {
            run.handle(.narration(QATimelineEntry(id: index, time: Double(index), branch: "branch", node: nil,
                                                 actor: nil, kind: .action, text: "Fixture feed \(index)")))
        }
        for index in 0..<40 {
            let result = QACheckResult(branch: "Fixture branch \(index)", verdict: QACheckVerdict(outcome: .passed, reason: "ok"),
                                       startedAt: Date(), finishedAt: Date())
            run.handle(.branchFinished(result))
        }
        for index in 40..<60 {
            let result = QACheckResult(branch: "Fixture branch \(index)", verdict: QACheckVerdict(outcome: .uncovered, reason: "not run"),
                                       startedAt: Date(), finishedAt: Date())
            run.handle(.branchFinished(result))
        }
        return run
    }

    @MainActor private func narrateMore(_ run: QARunModel) {
        for index in 80..<100 {
            run.handle(.narration(QATimelineEntry(id: index, time: Double(index), branch: "branch", node: nil,
                                                 actor: nil, kind: .action, text: "Fixture feed \(index)")))
        }
    }

    @MainActor func testAccessibilityScrollAndRows() {
        let run = filledRun()
        let hosting = NSHostingView(rootView: QALiveRunView(run: run, onClose: {}))
        let window = accessibleWindow(hosting, width: 900)
        defer { window.close() }
        func settle() {
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        }
        var scan = AccessibilityScan(wanted: "Not executed (20)")
        settle()
        narrateMore(run)
        settle(); scan.walk(hosting); settle(); scan.walk(hosting)
        XCTAssertTrue(scan.labels.contains { $0.contains("Fixture feed 0") }, "The first feed entry is accessible")
        XCTAssertTrue(scan.labels.contains { $0.contains("Fixture feed 99") }, "A new feed entry remains accessible")
        XCTAssertTrue(scan.labels.contains { $0.contains("Fixture branch 39") }, "The branch results remain accessible")
        let areas = scrollViews(in: hosting)
        XCTAssertTrue(scrollToOtherEnd(areas), "A long QA region remains scrollable")
        checkPageActions(areas, settle: settle)
        if let button = scan.pressable {
            XCTAssertTrue(press(button), "The uncovered-branches control accepts an accessibility press")
            settle()
            scan.walk(hosting)
            XCTAssertTrue(scan.labels.contains { $0.contains("Fixture branch 59") }, "Uncovered branches remain accessible after expansion")
        } else {
            XCTFail("The uncovered-branches control remains accessible")
        }
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }

    private func scrollViews(in view: NSView) -> [NSScrollView] { descendants(view).compactMap { $0 as? NSScrollView } }

    /// Scrolls every long region to its farther end and reports whether any of them moved.
    private func scrollToOtherEnd(_ areas: [NSScrollView]) -> Bool {
        var moved = false
        for area in areas {
            guard let document = area.documentView, document.bounds.height > area.contentView.bounds.height + 10 else { continue }
            let before = area.contentView.bounds.origin.y
            let maxY = document.bounds.height - area.contentView.bounds.height
            let target = before < maxY / 2 ? maxY : 0
            area.contentView.scroll(to: NSPoint(x: area.contentView.bounds.origin.x, y: target))
            area.reflectScrolledClipView(area.contentView)
            moved = moved || abs(area.contentView.bounds.origin.y - before) > 1
        }
        return moved
    }

    @MainActor private func containsFeed(_ element: NSObject, depth: Int = 0) -> Bool {
            guard depth < 24 else { return false }
        if AccessibilityScan.texts(of: element).contains(where: { $0.contains("Fixture feed 50") }) { return true }
        return AccessibilityScan.children(of: element).contains { containsFeed($0, depth: depth + 1) }
    }

    @MainActor private func checkPageActions(_ areas: [NSScrollView], settle: () -> Void) {
        if let area = areas.first(where: { ($0.documentView?.bounds.height ?? 0) > $0.contentView.bounds.height + 100 && containsFeed($0) }),
           let document = area.documentView {
            let middle = (document.bounds.height - area.contentView.bounds.height) / 2
            settle()
            area.contentView.scroll(to: NSPoint(x: 0, y: middle))
            area.reflectScrolledClipView(area.contentView)
            let before = area.contentView.bounds.origin.y
            area.accessibilityPerformAction(NSAccessibility.Action(rawValue: "AXScrollUpByPage"))
            settle()
            let up = area.contentView.bounds.origin.y
            area.contentView.scroll(to: NSPoint(x: 0, y: middle))
            area.reflectScrolledClipView(area.contentView)
            let beforeDown = area.contentView.bounds.origin.y
            area.accessibilityPerformAction(NSAccessibility.Action(rawValue: "AXScrollDownByPage"))
            settle()
            let down = area.contentView.bounds.origin.y
            XCTAssertGreaterThan(abs(up - before), 1, "Accessibility page-up scrolls the feed: \(before) → \(up)")
            XCTAssertGreaterThan(abs(down - beforeDown), 1, "Accessibility page-down scrolls the feed: \(beforeDown) → \(down)")
        } else {
            XCTFail("A scrollable QA region is present for the accessibility page actions")
        }
    }
}
