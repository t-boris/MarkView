import AVKit
import SwiftUI
import WebKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// A generated diagram or animation (DEC-004). The markup is untrusted: it is shown in a web view of its own with JavaScript off,
/// no message handlers, no scheme handlers and a store that keeps nothing, inside a page whose content security policy allows
/// inline styles and embedded pictures only; every navigation away from that page is refused. So the markup cannot reach the
/// app's bridge, a file or the network.
struct PresentationMarkupView: NSViewRepresentable {
    let markup: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let view = Self.makeIsolatedWebView(delegate: context.coordinator)
        view.setAccessibilityLabel("Generated diagram")
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.show(markup, in: view)
    }

    /// The web view generated markup is shown in; `delegate` decides its navigations and has to be kept by the caller.
    @MainActor
    static func makeIsolatedWebView(delegate: Coordinator) -> WKWebView {
        let configuration = WebHost.makeConfiguration(dataStore: .nonPersistent, permissions: .init(javaScript: false))
        let view = WebHost.makeWebView(configuration: configuration)
        view.navigationDelegate = delegate
        return view
    }

    /// Loads the page of a visual, lets that one load through and refuses every navigation after it: a link, a form, a redirect,
    /// a frame.
    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        private var shown: String?
        private var allowsNext = false

        func show(_ markup: String, in view: WKWebView) {
            guard shown != markup else { return }
            shown = markup
            allowsNext = true
            view.loadHTMLString(PresentationMarkup.document(for: markup), baseURL: nil)
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            let isPage = allowsNext && action.targetFrame?.isMainFrame == true && action.request.url?.scheme == "about"
            allowsNext = false
            decisionHandler(isPage ? .allow : .cancel)
        }
    }
}

/// What a slide shows beside its text: a generated diagram or animation, an image or a video of the project, or a generated
/// illustration. A visual that cannot be shown leaves a note in its place; the slide's text is always there.
struct PresentationVisualView: View {
    @Environment(\.palette) private var palette
    let visual: SlideVisual
    /// The project folder, for the project's own images and videos.
    let root: URL
    /// The file of a generated illustration by its name.
    let illustration: (String) -> URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            content
                .frame(maxWidth: .infinity)
                .aspectRatio(visual.kind == .video ? 16.0 / 10.0 : 320.0 / 220.0, contentMode: .fit)
                .background(visual.kind == .video ? Color.black : Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.border, lineWidth: 1))
            HStack(spacing: 6) {
                Text(badge).uiFont(size: 11)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .foregroundColor(badgeColor)
                    .background(badgeColor.opacity(0.12))
                    .cornerRadius(4)
                if !visual.caption.isEmpty {
                    Text(visual.caption).uiFont(size: 11).foregroundColor(palette.textDim).lineLimit(2)
                }
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch visual.kind {
        case .diagram, .animation:
            PresentationMarkupView(markup: visual.markup ?? "")
        case .image:
            if let url = visual.path.flatMap({ PresentationProjectScan.mediaURL($0, root: root) }) {
                PresentationPictureView(url: url)
            } else {
                missing("\(visual.path ?? "The image") is no longer in the project.")
            }
        case .video:
            if let url = visual.path.flatMap({ PresentationProjectScan.mediaURL($0, root: root) }) {
                PresentationVideoView(url: url)
            } else {
                missing("\(visual.path ?? "The video") is no longer in the project.")
            }
        case .illustration:
            if let url = visual.file.flatMap(illustration) {
                PresentationPictureView(url: url)
            } else {
                missing("No illustration: the image service is not set up or did not answer. The slide is complete without it.")
            }
        }
    }

    private func missing(_ text: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "photo").font(.system(size: 26)).foregroundColor(Color.gray.opacity(0.6))
            Text(text).uiFont(size: 11).foregroundColor(Color.gray).multilineTextAlignment(.center)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var badge: String {
        switch visual.kind {
        case .diagram: return "Diagram · HTML/SVG/CSS · saved as markup"
        case .animation: return "Animation · HTML/SVG/CSS · saved as markup"
        case .image: return "Project image · \(visual.path ?? "")"
        case .video: return "Project video · \(visual.path ?? "")"
        case .illustration:
            return visual.file == nil ? "Illustration · not available" : "Illustration · external model · saved as image file"
        }
    }

    private var badgeColor: Color {
        switch visual.kind {
        case .diagram, .animation: return palette.blue
        case .image, .video: return palette.green
        case .illustration: return palette.purple
        }
    }
}

/// A picture from a file, read off the main thread.
struct PresentationPictureView: View {
    /// The largest picture file that is shown.
    nonisolated static let maxBytes = 40 * 1024 * 1024
    let url: URL
    @State private var image: NSImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
            } else if failed {
                Text("The picture cannot be shown.").uiFont(size: 11).foregroundColor(.gray)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: url) {
            let data = await Self.read(url)
            image = data.flatMap(NSImage.init(data:))
            failed = image == nil
        }
    }

    private nonisolated static func read(_ url: URL) async -> Data? {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= maxBytes else { return nil }
        return try? Data(contentsOf: url)
    }
}

/// A video of the project, played in place. It does not start by itself: until the reader presses Play the slide shows the
/// video's first frame and its length; then the system's player takes over with its controls.
struct PresentationVideoView: View {
    let url: URL
    @StateObject private var playback = PresentationVideoPlayback()

    var body: some View {
        ZStack {
            PresentationPlayerView(player: playback.player)
            if !playback.hasStarted {
                Color.black
                if let poster = playback.poster {
                    Image(nsImage: poster).resizable().aspectRatio(contentMode: .fit)
                        .accessibilityLabel("First frame of the video")
                }
                Button { playback.start() } label: {
                    Image(systemName: "play.fill").font(.system(size: 20)).foregroundColor(.black)
                        .frame(width: 54, height: 54)
                        .background(Color.white.opacity(0.9))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Play video")
                if let length = playback.length {
                    Text("0:00 / " + length).font(.system(size: 11)).foregroundColor(Color.white.opacity(0.85))
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
            }
        }
        .task(id: url) { await playback.load(url) }
        .onDisappear { playback.stop() }
    }
}

/// The player of one video on a slide, and what the slide shows of the video before it plays.
@MainActor
final class PresentationVideoPlayback: ObservableObject {
    let player = AVPlayer()
    /// The first frame of the video.
    @Published private(set) var poster: NSImage?
    /// How long the video is, as minutes and seconds.
    @Published private(set) var length: String?
    @Published private(set) var hasStarted = false

    func load(_ url: URL) async {
        player.pause()
        hasStarted = false
        poster = nil
        length = nil
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        let shown = await Self.firstLook(at: url)
        guard !Task.isCancelled, (player.currentItem?.asset as? AVURLAsset)?.url == url else { return }
        poster = shown.frame.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
        length = shown.seconds.map(Self.clock)
    }

    func start() {
        hasStarted = true
        player.play()
    }

    func stop() { player.pause() }

    /// 75 seconds as "1:15".
    static func clock(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded())
        return "\(whole / 60):" + String(format: "%02d", whole % 60)
    }

    private nonisolated static func firstLook(at url: URL) async -> (frame: CGImage?, seconds: Double?) {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1280, height: 1280)
        let frame = try? await generator.image(at: .zero).image
        let duration = try? await asset.load(.duration)
        let seconds = duration.map(CMTimeGetSeconds).flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        return (frame, seconds)
    }
}

/// AppKit's player view. It is wrapped here: SwiftUI's `VideoPlayer` aborts at launch of the first video in this app ("failed to
/// demangle superclass of VideoPlayerView"), because nothing else links AVKit.
struct PresentationPlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.videoGravity = .resizeAspect
        view.setAccessibilityLabel("Project video")
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player = nil
    }
}
