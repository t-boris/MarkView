import AppKit
import MarkViewCore
import SwiftUI
import XCTest
@testable import MarkView

/// The Presentations tool as the window shows it, driven through its real views (interactive-project-presentation, REQ-003): what
/// the reader presses is found the way an assistive client finds it.
@MainActor
final class PresentationReaderViewHostTests: XCTestCase {
    private var scenario: PresentationScenario!
    private var window: OffscreenProbeWindow!

    override func setUp() async throws {
        scenario = try PresentationScenario()
        // SwiftUI builds its accessibility tree only for an assistive client.
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        window = tab(width: 1200, height: 800)
    }

    override func tearDown() async throws {
        await scenario.host.settle()
        scenario.host.close()
        window.close()
        scenario.fixture.remove()
    }

    /// A tab gives its tool an area of a fixed size, whatever the tool would like to have.
    private func tab(width: CGFloat, height: CGFloat) -> OffscreenProbeWindow {
        OffscreenProbeWindow(PresentationsView(host: scenario.host).frame(width: width, height: height), width: width, height: height)
    }

    private func read(target: String) -> (labels: [String], pressable: NSObject?) {
        var labels: [String] = []
        var pressable: NSObject?
        AccessibilityProbe.walk(window.hosting, target: target, labels: &labels, pressable: &pressable)
        return (labels, pressable)
    }

    private func press(_ target: String, file: StaticString = #filePath, line: UInt = #line) async throws {
        var found: NSObject?
        _ = await scenario.wait(5) {
            found = self.read(target: target).pressable
            return found != nil
        }
        let seen = read(target: target).labels.joined(separator: " | ")
        XCTAssertTrue(try AccessibilityProbe.press(try XCTUnwrap(found, "nothing to press shows “\(target)” among: \(seen)",
                                                                 file: file, line: line)),
                      file: file, line: line)
    }

    private var slideText: NSTextView? {
        var found: NSTextView?
        func search(_ view: NSView) {
            if let view = view as? NSTextView { found = view }
            view.subviews.forEach(search)
        }
        search(window.hosting)
        return found
    }

    func testATermTheReaderSelectsIsGeneratedFromTheButtonUnderIt() async throws {
        try await press("New presentation from the empty list")
        let host = scenario.host
        let opened = await scenario.wait { host.open != nil && self.slideText != nil }
        XCTAssertTrue(opened, host.problem ?? "the overview is not on screen")
        let id = try XCTUnwrap(host.open?.id)

        // "folder" is in the text of the first slide and is not one of its topics: nothing offers it until it is selected.
        let text = try XCTUnwrap(slideText)
        let range = (text.string as NSString).range(of: "folder")
        XCTAssertNotEqual(range.location, NSNotFound)
        XCTAssertFalse(read(target: "folder").labels.contains { $0.contains("topic folder") })
        scenario.script.hold("folder")
        text.setSelectedRange(range)
        try await press("Generate presentation about “folder”")

        // It is generated in the background, on the slide the reader is on, and shows as a topic of the slide.
        let asked = await scenario.wait { self.scenario.script.count(of: "folder") == 1 }
        XCTAssertTrue(asked)
        XCTAssertEqual(host.state(of: "folder", in: try XCTUnwrap(host.presentation(id))), .generating)
        XCTAssertEqual(scenario.position, ReaderStep(deckID: "overview", slide: 0))
        let shownGenerating = await scenario.wait { self.read(target: "Cancel topic folder").pressable != nil }
        XCTAssertTrue(shownGenerating, "the slide shows the term as a topic being generated")
        scenario.script.release("folder")
        let ready = await scenario.wait { host.presentation(id)?.deck(forTopic: "folder") != nil }
        XCTAssertTrue(ready)
        XCTAssertEqual(scenario.position, ReaderStep(deckID: "overview", slide: 0), "the deck does not open by itself")

        // The chip and the link in the text are told apart: the chip says what pressing it does, the link is the term itself.
        try await press("Open topic folder")
        XCTAssertEqual(scenario.position?.deckID, host.presentation(id)?.deck(forTopic: "folder")?.id)
        XCTAssertEqual(scenario.script.count(of: "folder"), 1)
    }

    func testTheLinkOfATopicAndItsChipHaveLabelsOfTheirOwn() async throws {
        try await press("New presentation from the empty list")
        let opened = await scenario.wait { self.scenario.host.open != nil && self.slideText != nil }
        XCTAssertTrue(opened)
        let labels = read(target: "Workspace").labels
        XCTAssertEqual(labels.filter { $0 == "Request topic Workspace" }.count, 1, "the chip names its action")
        XCTAssertFalse(labels.contains { $0 != "Request topic Workspace" && $0.hasSuffix("topic Workspace") })
        let text = try XCTUnwrap(slideText)
        let range = (text.string as NSString).range(of: "Workspace")
        let spoken = text.textStorage?.attribute(.accessibilityCustomText, at: range.location, effectiveRange: nil) as? String
        XCTAssertEqual(spoken, "Workspace, topic, no deck yet")
    }

    /// Where the control that shows `target` is, from the top of the tool.
    private func top(of target: String) throws -> CGFloat {
        window.layoutIfNeeded()
        let element = try XCTUnwrap(read(target: target).pressable, "nothing shows “\(target)”")
        let frame = try XCTUnwrap((element.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue)
        let window = try XCTUnwrap(self.window.hosting.window?.frame)
        return window.maxY - frame.maxY
    }

    func testTheBarsStayInTheWindowWhenNoticesComeAndGo() async throws {
        let created = try await scenario.create()
        let host = scenario.host
        let id = created.id
        let nextAtFirst = try top(of: "Next slide")
        XCTAssertGreaterThan(nextAtFirst, 700)
        XCTAssertLessThan(nextAtFirst, 800)

        // A regeneration puts a banner and a notice above the slide, then a result; a problem adds a strip above them all.
        host.request("Workspace")
        let ready = await scenario.wait { host.presentation(id)?.deck(forTopic: "Workspace") != nil }
        XCTAssertTrue(ready)
        scenario.script.scriptOverviews([PresentationAssistantScript.overviewAgain])
        scenario.script.hold("overview")
        host.regenerate("overview")
        let shown = await scenario.wait { self.read(target: "Cancel regeneration").pressable != nil }
        XCTAssertTrue(shown)
        XCTAssertEqual(try top(of: "Next slide"), nextAtFirst, accuracy: 1, "while a deck is regenerated")
        scenario.script.release("overview")
        let done = await scenario.wait { host.regenerated[id] != nil && self.read(target: "Dismiss regeneration result").pressable != nil }
        XCTAssertTrue(done)
        host.problem = "3 topics are being generated. Ask for “History” when one of them is ready."
        let told = await scenario.wait { self.read(target: "Dismiss problem").pressable != nil }
        XCTAssertTrue(told)
        XCTAssertEqual(try top(of: "Next slide"), nextAtFirst, accuracy: 1, "with the result of a regeneration and a problem above")

        // The deck the new version no longer mentions is opened from the list of unattached decks, with its place said above it.
        try await press("Deck Workspace")
        XCTAssertEqual(scenario.position?.deckID, host.presentation(id)?.deck(forTopic: "Workspace")?.id)
        XCTAssertTrue(read(target: "Unattached").labels.contains {
            $0 == "Not attached to any slide — “Workspace” is no longer mentioned in this presentation"
        })
        XCTAssertEqual(try top(of: "Next slide"), nextAtFirst, accuracy: 1, "an unattached deck")
        XCTAssertEqual(window.hosting.frame.height, 800)
    }

    /// The buttons of the confirmation the window shows now.
    private var confirmationButtons: [NSButton] {
        var found: [NSButton] = []
        func search(_ view: NSView) {
            if let button = view as? NSButton { found.append(button) }
            view.subviews.forEach(search)
        }
        if let content = window.hosting.window?.attachedSheet?.contentView { search(content) }
        return found
    }

    func testDeletingFromTheListAsksFirstAndRemovesThePresentationOnlyWhenConfirmed() async throws {
        let created = try await scenario.create()
        let host = scenario.host
        host.showList()
        await host.settle()
        let folder = scenario.fixture.root.appendingPathComponent(".dde/presentations/\(created.id)").path

        // Asked, then cancelled: nothing is removed.
        try await press("Delete \(created.name)")
        var asked = await scenario.wait(5) { self.confirmationButtons.count == 2 }
        XCTAssertTrue(asked, "the window asks before it deletes")
        XCTAssertEqual(host.presentations.map(\.id), [created.id], "nothing is deleted before the answer")
        try XCTUnwrap(confirmationButtons.first { $0.title == "Cancel" }).performClick(nil)
        var closed = await scenario.wait(5) { self.window.hosting.window?.attachedSheet == nil }
        XCTAssertTrue(closed)
        await host.settle()
        XCTAssertEqual(host.presentations.map(\.id), [created.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder))

        // Asked, then confirmed: the presentation leaves the list and its folder leaves the project.
        try await press("Delete \(created.name)")
        asked = await scenario.wait(5) { self.confirmationButtons.count == 2 }
        XCTAssertTrue(asked)
        try XCTUnwrap(confirmationButtons.first { $0.title == "Delete" }).performClick(nil)
        closed = await scenario.wait(5) { host.presentations.isEmpty }
        XCTAssertTrue(closed, "the confirmed presentation is deleted")
        await host.settle()
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder))
        let empty = await scenario.wait(5) { self.read(target: "New presentation from the empty list").pressable != nil }
        XCTAssertTrue(empty, "the list is empty again")
    }

    /// Every button, link and text of the tool with the place it has in the window (origin at the top left).
    private func elements() -> [(name: String, role: String, frame: CGRect)] {
        guard let area = window.hosting.window?.frame else { return [] }
        var found: [(name: String, role: String, frame: CGRect)] = []
        func value(_ element: NSObject, _ key: String) -> Any? {
            element.responds(to: NSSelectorFromString(key)) ? element.value(forKey: key) : nil
        }
        func visit(_ element: NSObject, depth: Int) {
            guard depth < 60 else { return }
            let role = (value(element, "accessibilityRole") as? String) ?? ""
            if ["AXButton", "AXLink", "AXStaticText", "AXTextArea", "AXCheckBox"].contains(role),
               let frame = (value(element, "accessibilityFrame") as? NSValue)?.rectValue, !frame.isEmpty {
                let name = (value(element, "accessibilityLabel") as? String) ?? (value(element, "accessibilityValue") as? String) ?? ""
                found.append((String(name.prefix(60)), role,
                              CGRect(x: frame.minX - area.minX, y: area.maxY - frame.maxY, width: frame.width, height: frame.height)))
            }
            for child in (value(element, "accessibilityChildren") as? [NSObject]) ?? [] { visit(child, depth: depth + 1) }
        }
        visit(window.hosting, depth: 0)
        return found
    }

    private var currentSlideTitle: String? {
        guard let open = scenario.host.open,
              let step = scenario.position,
              let deck = open.deck(step.deckID),
              deck.slides.indices.contains(step.slide) else { return nil }
        return deck.slides[step.slide].title
    }

    /// True once the probe window and every AppKit view backing its accessibility elements (such as `NSTextView` behind `AXLink`)
    /// are attached to the window, laid out in matching screen coordinates, and showing the current slide.
    private func axGeometryIsReady(width: CGFloat, height: CGFloat, slideTitle: String?) -> Bool {
        window.layoutIfNeeded()
        guard let hostingWindow = window.hosting.window else { return false }
        let area = hostingWindow.frame
        let hostingFrame = window.hosting.accessibilityFrame()
        guard abs(area.width - width) <= 0.5, abs(area.height - height) <= 0.5,
              abs(window.hosting.frame.width - width) <= 0.5, abs(window.hosting.frame.height - height) <= 0.5,
              abs(hostingFrame.minX - area.minX) <= 0.5, abs(hostingFrame.minY - area.minY) <= 0.5,
              abs(hostingFrame.width - area.width) <= 0.5, abs(hostingFrame.height - area.height) <= 0.5 else {
            return false
        }
        guard let text = slideText, text.window === hostingWindow, !text.frame.isEmpty else { return false }
        if let slideTitle, !text.string.hasPrefix(slideTitle) { return false }
        if let container = text.textContainer {
            guard container.containerSize.width > 0 else { return false }
            text.layoutManager?.ensureLayout(for: container)
        }
        return accessibilityViewsAreAttached(to: hostingWindow)
    }

    private func accessibilityViewsAreAttached(to hostingWindow: NSWindow) -> Bool {
        var ready = true
        func value(_ element: NSObject, _ key: String) -> Any? {
            element.responds(to: NSSelectorFromString(key)) ? element.value(forKey: key) : nil
        }
        func nearestView(of element: NSObject) -> NSView? {
            var current: NSObject? = element
            for _ in 0..<8 {
                if let view = current as? NSView { return view }
                current = current.flatMap { value($0, "accessibilityParent") as? NSObject }
            }
            return nil
        }
        func visit(_ element: NSObject, depth: Int) {
            guard ready, depth < 60 else { return }
            let role = (value(element, "accessibilityRole") as? String) ?? ""
            if ["AXButton", "AXLink", "AXStaticText", "AXTextArea", "AXCheckBox"].contains(role) {
                if let backingView = nearestView(of: element) {
                    if backingView.window !== hostingWindow || backingView.frame.isEmpty {
                        ready = false
                        return
                    }
                    if let textView = backingView as? NSTextView, let container = textView.textContainer {
                        guard container.containerSize.width > 0 else { ready = false; return }
                        textView.layoutManager?.ensureLayout(for: container)
                    }
                }
            }
            for child in (value(element, "accessibilityChildren") as? [NSObject]) ?? [] { visit(child, depth: depth + 1) }
        }
        visit(window.hosting, depth: 0)
        return ready
    }

    /// Nothing of the tool reaches past the sides of the tab, and the bars with their buttons are inside it from top to bottom
    /// (what is inside the tree and the slide may scroll, the bars may not).
    private func assertEverythingIsInside(width: CGFloat, height: CGFloat, bars: [String], expectedLinks: [String] = [],
                                          _ state: String) async {
        let slideTitle = currentSlideTitle
        let settled = await scenario.wait(5) {
            self.window.layoutIfNeeded()
            guard bars.allSatisfy({ self.read(target: $0).pressable != nil }) else { return false }
            return self.axGeometryIsReady(width: width, height: height, slideTitle: slideTitle)
        }
        XCTAssertTrue(settled, "\(state) at \(Int(width)) x \(Int(height)): a bar or AX geometry is not ready among \(bars)")
        let all = elements()
        XCTAssertGreaterThan(all.count, 15, state)
        for link in expectedLinks {
            XCTAssertTrue(all.contains { $0.role == "AXLink" && $0.name == link },
                          "\(state) at \(Int(width)): AXLink “\(link)” is missing from accessibility geometry")
        }
        for element in all {
            XCTAssertGreaterThanOrEqual(element.frame.minX, -0.5, "\(state) at \(Int(width)): “\(element.name)” starts left of the tab")
            XCTAssertLessThanOrEqual(element.frame.maxX, width + 0.5,
                                     "\(state) at \(Int(width)): \(element.role) “\(element.name)” ends at \(element.frame.maxX)")
        }
        for bar in bars {
            guard let frame = all.last(where: { $0.name == bar && $0.role == "AXButton" })?.frame else {
                XCTFail("\(state) at \(Int(width)): no button “\(bar)”")
                continue
            }
            XCTAssertGreaterThanOrEqual(frame.minY, -0.5, "\(state) at \(Int(width)) x \(Int(height)): “\(bar)” is above the tab")
            XCTAssertLessThanOrEqual(frame.maxY, height + 0.5,
                                     "\(state) at \(Int(width)) x \(Int(height)): “\(bar)” ends at \(frame.maxY)")
            XCTAssertGreaterThan(frame.width, 20, "\(state): “\(bar)” is squeezed")
        }
    }

    func testEveryBarAndButtonIsInsideANarrowTabAndAWideOneInTheWidestStates() async throws {
        // The widest the reader gets: a deck no slide mentions any more, the result of a regeneration, a problem, a topic of
        // the deck being generated, and the notes about all of it in the path bar.
        let created = try await scenario.create()
        let host = scenario.host
        let id = created.id
        host.request("Workspace")
        let ready = await scenario.wait { host.presentation(id)?.deck(forTopic: "Workspace") != nil }
        XCTAssertTrue(ready)
        scenario.script.scriptOverviews([PresentationAssistantScript.overviewAgain])
        host.regenerate("overview")
        let done = await scenario.wait { host.regenerated[id] != nil }
        XCTAssertTrue(done)
        host.show(try XCTUnwrap(host.presentation(id)?.deck(forTopic: "Workspace")?.id), in: id)
        host.move(by: 1)
        scenario.script.hold("Tabs")
        host.request("Tabs")
        let asked = await scenario.wait { self.scenario.script.count(of: "Tabs") == 1 }
        XCTAssertTrue(asked)
        host.problem = "3 topics are being generated. Ask for “History” when one of them is ready."
        let bars = ["Previous slide", "Next slide", "Regenerate deck", "Dismiss regeneration result", "Dismiss problem",
                    "New presentation from the list of decks"]

        for (width, height) in [(CGFloat(700), CGFloat(500)), (1400, 900)] {
            XCTAssertLessThanOrEqual(PresentationsView.treeWidth(in: width), width * 0.3)
            window.close()
            window = tab(width: width, height: height)
            // On the slide the topic was asked for: its chip with Cancel, and the notice of what is being sent.
            await assertEverythingIsInside(width: width, height: height, bars: bars + ["Cancel topic Tabs"].filter { _ in height > 600 },
                                           expectedLinks: ["Tabs"], "the slide with a topic generating")
            XCTAssertNotNil(read(target: "Cancel topic Tabs").pressable, "the chip of the topic is on the slide at \(Int(width))")
            // On the deck's first slide: the notes that the deck is unattached and that a topic is generating elsewhere.
            host.move(by: -1)
            await assertEverythingIsInside(width: width, height: height, bars: bars + ["All presentations"], "the unattached deck")
            let labels = read(target: "Not attached").labels
            XCTAssertTrue(labels.contains { $0.hasPrefix("Not attached to any slide") }, "the note of the unattached deck at \(Int(width))")
            XCTAssertTrue(labels.contains { $0.hasPrefix("Generating “Tabs”") }, "the note of the topic generating at \(Int(width))")
            XCTAssertEqual(window.hosting.frame.size, CGSize(width: width, height: height), "the tool does not resize its tab")
            host.move(by: 1)
        }
        scenario.script.release("Tabs")
    }
}
