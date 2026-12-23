// Web clips, the address field and what a page may ask of the camera and microphone.
import Foundation
import XCTest

@testable import MarkView

/// What a person saves from a page and types into the address field.
@MainActor
struct WebPreviewClipChecks: WebPreviewChecking {
    let report: WebPreviewReport
    let tmp: URL

    func run() {
        clipNames()
        clipDocument()
        addressField()
        mediaCapture()
    }

    func clipNames() {
        let folders = WebClip.suggestedFolders(root: tmp)
        check("research first", folders.first == "docs/research", "\(folders)")
        check("existing docs/notes offered", folders.contains("docs/notes"), "\(folders)")
        check("folder without Markdown not offered", !folders.contains("notes-free"), "\(folders)")
        check("file name", WebClip.fileName(title: "Vite: Getting Started!", url: nil, date: "2026-10-01") == "2026-10-01-vite-getting-started.md")
        check("file name from host", WebClip.fileName(title: "", url: URL(string: "http://localhost:5173/"), date: "2026-10-01") == "2026-10-01-localhost.md")
        check("sanitized name", WebClip.sanitizedName("../a/b") == "-a-b.md" && WebClip.sanitizedName("  ") == nil && WebClip.sanitizedName("x.md") == "x.md")
        check("sanitized pdf name", WebClip.sanitizedName("x", ext: "pdf") == "x.pdf" && WebClip.sanitizedName("x.PDF", ext: "pdf") == "x.PDF"
              && WebClip.sanitizedName("x.md", ext: "pdf") == "x.md.pdf" && WebClip.sanitizedName("x.pdf") == "x.pdf.md")
        check("pdf file name", WebClip.fileName(title: "My Page", url: nil, date: "2026-10-11", ext: "pdf") == "2026-10-11-my-page.pdf")
        let taken: Set<String> = ["a.md", "a-2.md"]
        check("free name", WebClip.freeURL(in: tmp, name: "a.md") { taken.contains($0.lastPathComponent) }.lastPathComponent == "a-3.md")
        check("inside project", WebClip.isInside(tmp.appendingPathComponent("docs"), root: tmp) && !WebClip.isInside(tmp.deletingLastPathComponent(), root: tmp))
    }

    func clipDocument() {
        let capture = PageCapture(title: "Guide", url: URL(string: "https://example.com/guide"), markdown: "Some **text**.", hasSelection: true)
        let doc = WebClip.document(capture, mode: .selection, title: "Guide", date: "2026-10-01")
        check("clip front matter", doc.hasPrefix("---\n") && doc.contains("source: https://example.com/guide") && doc.contains("type: web-clip"), doc)
        check("excerpt gets a title and source", doc.contains("# Guide\n\n> Excerpt — [example.com](https://example.com/guide)\n\nSome **text**."), doc)
    }

    func addressField() {
        check("localhost over http", BrowserAddress.url(from: "localhost:5173")?.absoluteString == "http://localhost:5173")
        check("host over https", BrowserAddress.url(from: "example.com/docs")?.absoluteString == "https://example.com/docs")
        check("full url kept", BrowserAddress.url(from: "http://192.168.1.4:8080/x")?.absoluteString == "http://192.168.1.4:8080/x")
        check("words search", BrowserAddress.url(from: "swift concurrency")?.host == "duckduckgo.com")
        check("private address is local", BrowserAddress.isLocal("10.0.0.5") && BrowserAddress.isLocal("172.20.1.1") && !BrowserAddress.isLocal("8.8.8.8"))
    }

    /// Camera and microphone (BUG-158).
    func mediaCapture() {
        check("a page on screen is asked about camera and microphone", BrowserSession.mediaCaptureDecision(automating: false, onScreen: true) == .prompt)
        check("a page an agent drives is refused the camera", BrowserSession.mediaCaptureDecision(automating: true, onScreen: true) == .deny)
        check("a page that is not on screen is refused the camera", BrowserSession.mediaCaptureDecision(automating: false, onScreen: false) == .deny)
    }
}
