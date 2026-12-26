import AVKit
import AppKit
import MarkViewCore
import SwiftUI
import WebKit
import XCTest
@testable import MarkView

/// The visual of a slide as the window shows it (interactive-project-presentation, REQ-002): each kind of visual builds its real
/// view, and a visual that cannot be shown leaves the slide standing.
@MainActor
final class PresentationSlideViewHostTests: XCTestCase {
    private var fixture: PresentationFixture!

    override func setUp() async throws {
        fixture = try PresentationFixture()
        // SwiftUI builds its accessibility tree only for an assistive client.
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        try await PresentationVideoFixture.write(to: fixture.root.appendingPathComponent("docs/run.mp4"))
    }

    override func tearDown() async throws { fixture.remove() }

    /// The views AppKit built for a visual laid out in a window that is never shown.
    private func views(for visual: SlideVisual) -> [NSView] {
        let root = fixture.root
        let host = NSHostingView(rootView: PresentationVisualView(visual: visual, root: root) { file in
            PresentationFiles(root: root).mediaURL(file, of: "p1")
        })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 360), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        var found: [NSView] = []
        func collect(_ view: NSView) {
            found.append(view)
            view.subviews.forEach(collect)
        }
        collect(host)
        window.contentView = nil
        return found
    }

    private func wait(_ seconds: TimeInterval = 10, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            if Date() > deadline { return false }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return true
    }

    /// The texts an assistive client reads in `view`, and the last pressable element that shows `target`.
    private func read(_ view: NSView, target: String) -> (labels: [String], pressable: NSObject?) {
        var labels: [String] = []
        var pressable: NSObject?
        AccessibilityProbe.walk(view, target: target, labels: &labels, pressable: &pressable)
        return (labels, pressable)
    }

    func testAProjectVideoShowsItsFirstFrameAndPlaysWhenTheReaderPressesPlay() async throws {
        let root = fixture.root
        let window = OffscreenProbeWindow(
            PresentationVisualView(visual: SlideVisual(kind: .video, path: "docs/run.mp4", caption: "One run"), root: root) { _ in nil },
            width: 480, height: 360)
        defer { window.close() }

        // Before Play: the first frame and the length are shown, and nothing plays by itself.
        let shown = await wait { self.read(window.hosting, target: "Play video").labels.contains("First frame of the video") }
        XCTAssertTrue(shown, "the first frame of the video is shown")
        XCTAssertTrue(read(window.hosting, target: "Play video").labels.contains { $0.hasSuffix("/ 0:02") }, "the length is shown")
        var views: [NSView] = []
        func collect(_ view: NSView) {
            views.append(view)
            view.subviews.forEach(collect)
        }
        collect(window.hosting)
        let playerView = try XCTUnwrap(views.compactMap { $0 as? AVPlayerView }.first)
        let player = try XCTUnwrap(playerView.player)
        XCTAssertEqual((player.currentItem?.asset as? AVURLAsset)?.url.lastPathComponent, "run.mp4")
        XCTAssertEqual(player.rate, 0, "a video does not start by itself")
        XCTAssertEqual(player.currentTime().seconds, 0)

        // Play: the item is ready, the player view has a frame to show and the time advances.
        let play = try XCTUnwrap(read(window.hosting, target: "Play video").pressable)
        XCTAssertTrue(try AccessibilityProbe.press(play))
        let advanced = await wait { player.currentItem?.status == .readyToPlay && player.currentTime().seconds > 0.3 }
        XCTAssertTrue(advanced, "the video plays: status \(player.currentItem?.status.rawValue ?? -1), "
                      + "time \(player.currentTime().seconds), error \(String(describing: player.currentItem?.error))")
        let hasFrame = await wait { playerView.isReadyForDisplay }
        XCTAssertTrue(hasFrame, "the player view has a frame of the video to show")

        // What is on the screen while it plays is a picture of the video, not black: the frame the player has for the current
        // time is read beside the player's own layer (a snapshot of the window cannot show a video layer).
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        player.currentItem?.add(output)
        var frame: CVPixelBuffer?
        let decoded = await wait {
            frame = output.copyPixelBuffer(forItemTime: player.currentTime(), itemTimeForDisplay: nil) ?? frame
            return frame != nil
        }
        XCTAssertTrue(decoded, "the player has a decoded frame for the current time")
        if let frame {
            CVPixelBufferLockBaseAddress(frame, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
            let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(frame)).assumingMemoryBound(to: UInt8.self)
            let middle = CVPixelBufferGetBytesPerRow(frame) * (CVPixelBufferGetHeight(frame) / 2) + (CVPixelBufferGetWidth(frame) / 2) * 4
            XCTAssertEqual(CVPixelBufferGetWidth(frame), 160)
            // The fixture's frames are a colour between blue and orange with green at 120: never black.
            XCTAssertEqual(Int(base[middle + 1]), 120, accuracy: 25, "green of the frame's middle pixel")
            XCTAssertGreaterThan(Int(base[middle]) + Int(base[middle + 2]), 150, "blue and red of the frame's middle pixel")
        }
        XCTAssertNil(read(window.hosting, target: "Play video").pressable, "the first frame gives way to the player")
    }

    func testAGeneratedDiagramGetsAWebViewOfItsOwnAndMediaOutsideTheProjectGetsNone() {
        let diagram = views(for: SlideVisual(kind: .diagram, markup: "<svg viewBox=\"0 0 10 10\"></svg>"))
        XCTAssertEqual(diagram.filter { $0 is WKWebView }.count, 1)
        // A path that leaves the project, a secret-like file and a file that is gone show no player and no web view.
        for path in ["../outside.mp4", ".env", "docs/gone.mp4"] {
            let all = views(for: SlideVisual(kind: .video, path: path))
            XCTAssertTrue(all.allSatisfy { !($0 is AVPlayerView) && !($0 is WKWebView) }, path)
        }
        XCTAssertNil(PresentationProjectScan.mediaURL("../outside.mp4", root: fixture.root))
        XCTAssertNil(PresentationProjectScan.mediaURL(".env", root: fixture.root))
        XCTAssertNotNil(PresentationProjectScan.mediaURL("docs/shot.png", root: fixture.root))
        XCTAssertNil(PresentationFiles(root: fixture.root).mediaURL("../../../README.md", of: "p1"))
        XCTAssertNil(PresentationFiles(root: fixture.root).mediaURL("picture.png", of: "../.."))
    }

    /// What the text of a slide reported: the topics pressed and the term selected.
    private final class TextEvents {
        var pressed: [String] = []
        var selection: SelectedTerm?
    }

    private func textView(for slide: PresentationSlide, topics: [(topic: String, mark: PresentationSlideText.Mark)],
                          events: TextEvents) -> (NSTextView, NSWindow)? {
        let colors = PresentationSlideText.Colors(title: .white, text: .white, accent: .blue, generating: .orange, ready: .green, failed: .red)
        let text = PresentationSlideText(slide: slide, topics: topics, colors: colors, scale: 1,
                                         selection: Binding(get: { events.selection }, set: { events.selection = $0 }),
                                         onTopic: { events.pressed.append($0) })
        let host = NSHostingView(rootView: text.frame(width: 420))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 360), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        var found: NSTextView?
        func search(_ view: NSView) {
            if let view = view as? NSTextView { found = view }
            view.subviews.forEach(search)
        }
        search(host)
        return found.map { ($0, window) }
    }

    func testATopicInTheTextIsALinkAndAnySelectedTermIsReported() throws {
        let slide = PresentationSlide(title: "Search finds a document", paragraphs: ["A teammate runs Search and follows path mentions."])
        let events = TextEvents()
        let (view, window) = try XCTUnwrap(textView(for: slide, topics: [("Search", .idle)], events: events))
        defer { window.contentView = nil }
        let text = view.string as NSString
        XCTAssertEqual(view.string, "Search finds a document\nA teammate runs Search and follows path mentions.")
        XCTAssertFalse(view.isEditable)

        // Both mentions of the topic are links, in the title and in the paragraph; pressing one reports the topic.
        let inTitle = text.range(of: "Search")
        let inParagraph = text.range(of: "Search", options: .backwards)
        for range in [inTitle, inParagraph] {
            XCTAssertEqual(view.textStorage?.attribute(.link, at: range.location, effectiveRange: nil) as? String, "Search")
        }
        XCTAssertNil(view.textStorage?.attribute(.link, at: text.range(of: "teammate").location, effectiveRange: nil))
        view.clicked(onLink: "Search", at: inParagraph.location)
        XCTAssertEqual(events.pressed, ["Search"])

        // A term that is not a topic is reported when it is selected, with its place, and forgotten when the selection goes.
        func waitUntil(_ timeout: TimeInterval = 3.0, _ condition: () -> Bool) {
            let deadline = Date().addingTimeInterval(timeout)
            while !condition() && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
        }
        view.setSelectedRange(text.range(of: "path mentions"))
        waitUntil { events.selection?.text == "path mentions" }
        XCTAssertEqual(events.selection?.text, "path mentions")
        XCTAssertGreaterThan(events.selection?.rect.width ?? 0, 20)
        view.setSelectedRange(NSRange(location: 0, length: 0))
        waitUntil { events.selection == nil }
        XCTAssertNil(events.selection)
    }
}
