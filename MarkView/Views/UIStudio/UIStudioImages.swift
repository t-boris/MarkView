import AppKit
import SwiftUI

/// A capture or selection picture, read off the main thread.
struct StudioCaptureImage: View {
    @Environment(\.palette) private var palette
    let url: URL
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            } else {
                Rectangle().fill(palette.bg).overlay(ProgressView().controlSize(.small))
            }
        }
        .task(id: url) {
            let file = url
            let loaded = await Task.detached { StudioImageDiff.load(file) }.value
            image = loaded.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
        }
    }
}

/// The images attached to a request (REQ-005), as a row of small thumbnails; nothing when there are none.
struct StudioAttachmentThumbnails: View {
    @Environment(\.palette) private var palette
    let root: URL
    let paths: [String]

    var body: some View {
        let shown = paths.filter(StudioStore.isAttachmentPath)
        if !shown.isEmpty { strip(shown) }
    }

    private func strip(_ shown: [String]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(shown, id: \.self) { path in thumbnail(path) }
            }
        }
        .frame(height: 44)
    }

    private func thumbnail(_ path: String) -> some View {
        StudioCaptureImage(url: root.appendingPathComponent(path))
            .frame(width: 44, height: 44)
            .background(palette.bgInput).clipShape(RoundedRectangle(cornerRadius: 3))
            .help("Attached image " + (path as NSString).lastPathComponent)
    }
}
