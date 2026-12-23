import AppKit
import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// End-to-End QA (feature end-to-end-qa, REQ-015): the window that shows a player's picture or a screenshot of a run at the size of the screen.

// MARK: - The viewer

struct QAViewerSlide: Identifiable {
    let id: String
    var title: String
    var caption: String = ""
    /// The picture file when there is one; "Open in Preview" opens it, else a copy of the picture.
    var file: URL? = nil
    var image: () -> NSImage?
}

/// Shows a view in a window of its own that can be resized, made full screen and closed with Esc. One viewer window is kept: asking again
/// replaces what it shows. The window keeps the size the person gave it: only the hosted view changes, never the window's content controller
/// (AppKit resizes a window to a new content controller's initial size, which collapsed the viewer to a few points).
@MainActor
enum QAViewer {
    private static var window: NSWindow?
    private static var host: NSHostingController<AnyView>?

    static func show<Content: View>(title: String, palette: AppPalette, @ViewBuilder content: () -> Content) {
        // A new identity for every request: the viewer then starts on the picture that was asked for instead of keeping the earlier selection.
        let root = AnyView(content().environment(\.palette, palette).foregroundStyle(palette.text).background(palette.bg).id(UUID()))
        if let window, let host, window.isVisible || window.isMiniaturized {
            host.rootView = root
            window.title = title
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            return
        }
        let host = NSHostingController(rootView: root)
        host.sizingOptions = []
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = NSSize(width: min(1280, screen.width * 0.9), height: min(860, screen.height * 0.9))
        let created = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        created.contentViewController = host
        created.setContentSize(size)
        created.title = title
        created.minSize = NSSize(width: 640, height: 420)
        created.collectionBehavior = [.fullScreenPrimary]
        created.isReleasedWhenClosed = false
        created.center()
        self.host = host
        window = created
        created.makeKeyAndOrderFront(nil)
    }

    static func close() { window?.close() }
}

/// A picture that fits its space (or shows at 100%, scrolling), centred.
struct QAZoomableImage: View {
    let image: NSImage
    let actualSize: Bool

    var body: some View {
        GeometryReader { geometry in
            let size = image.size
            let fit = size.width > 0 && size.height > 0 ? min(geometry.size.width / size.width, geometry.size.height / size.height) : 1
            let scale = actualSize ? 1 : max(fit, 0.05)
            ScrollView([.horizontal, .vertical]) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size.width * scale, height: size.height * scale)
                    .frame(minWidth: geometry.size.width, minHeight: geometry.size.height)
            }
        }
    }
}

/// The pictures of a run one at a time, with ← and → to go through them.
struct QAViewerBody: View {
    @Environment(\.palette) private var palette
    let slides: [QAViewerSlide]
    @State private var selection: String
    @State private var actualSize = false

    init(slides: [QAViewerSlide], start: String) {
        self.slides = slides
        _selection = State(initialValue: start)
    }

    private var index: Int { slides.firstIndex { $0.id == selection } ?? 0 }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            if slides.indices.contains(index), let image = slides[index].image() {
                QAZoomableImage(image: image, actualSize: actualSize)
                    .background(Color.black.opacity(0.25))
            } else {
                Text("There is no picture yet.").uiFont(size: 12).foregroundColor(palette.textDim).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if slides.indices.contains(index), !slides[index].caption.isEmpty {
                Divider()
                ScrollView {
                    Text(slides[index].caption).uiFont(size: 12).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                }
                .frame(maxHeight: 120)
            }
        }
        .onExitCommand { QAViewer.close() }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Button { step(-1) } label: { Image(systemName: "chevron.left") }
                .keyboardShortcut(.leftArrow, modifiers: []).disabled(index == 0).help("Previous picture (←)")
            Button { step(1) } label: { Image(systemName: "chevron.right") }
                .keyboardShortcut(.rightArrow, modifiers: []).disabled(index >= slides.count - 1).help("Next picture (→)")
            Text(slides.indices.contains(index) ? slides[index].title : "").uiFont(size: 12, weight: .semibold).lineLimit(1)
            Spacer(minLength: 0)
            if slides.count > 1 { Text("\(index + 1) of \(slides.count)").uiFont(size: 11).foregroundColor(palette.textDim) }
            Picker("", selection: $actualSize) {
                Text("Fit").tag(false)
                Text("100%").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 110)
            Button("Open in Preview") { openInPreview() }.disabled(!slides.indices.contains(index))
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private func step(_ delta: Int) {
        let next = min(max(index + delta, 0), slides.count - 1)
        if slides.indices.contains(next) { selection = slides[next].id }
    }

    private func openInPreview() {
        guard slides.indices.contains(index) else { return }
        let slide = slides[index]
        if let file = slide.file { NSWorkspace.shared.open(file); return }
        guard let image = slide.image(), let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("QA-\(UUID().uuidString.prefix(8)).png")
        guard (try? AtomicFile.write(png, to: url)) != nil else { return }
        NSWorkspace.shared.open(url)
    }
}

/// The viewer of the run in progress or just ended: each player's picture now (it follows the page) and every screen the feed shows.
struct QALiveViewer: View {
    @ObservedObject var run: QARunModel
    let start: String

    var body: some View { QAViewerBody(slides: run.viewerSlides(), start: start) }
}

extension QARunModel {
    func viewerSlides() -> [QAViewerSlide] {
        var slides: [QAViewerSlide] = []
        for player in players where player.picture != nil {
            let id = player.id
            let page = player.title.isEmpty ? player.address : "\(player.title) — \(player.address)"
            slides.append(QAViewerSlide(id: "player:\(id)", title: "\(player.name), now", caption: page, image: { [weak self] in
                self?.screenshot(ofPlayer: id).flatMap { NSImage(data: $0) }
            }))
        }
        var seen = Set<Int>()
        for item in feed {
            guard let data = item.screenshot, item.screen != 0, seen.insert(item.screen).inserted else { continue }
            let finding = item.finding.flatMap { found in findings.first { $0.id == found.id } ?? found }
            let title = "\(clockText(item.time)) · \(item.text)"
            var caption = item.text
            if let finding {
                caption = [finding.title, finding.detail, finding.proposal.isEmpty ? "" : "Better: " + finding.proposal].filter { !$0.isEmpty }.joined(separator: "\n")
            }
            slides.append(QAViewerSlide(id: "screen:\(item.screen)", title: title, caption: caption, image: { NSImage(data: data) }))
        }
        return slides
    }

    private func clockText(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded())
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}
