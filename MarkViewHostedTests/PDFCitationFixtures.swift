import AppKit
import PDFKit
import XCTest
@testable import MarkView

/// Waiting, PDF and view fixtures of the citation tests.
extension PDFCitationHostTests {
    @MainActor
    func waitUntil(_ timeoutIterations: Int = 500, _ condition: @escaping () -> Bool) async throws {
        for _ in 0..<timeoutIterations {
            if condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Timed out waiting for condition")
    }

    @MainActor
    func makePDFPage(text: String) -> PDFPage {
        let data = NSMutableData()
        let consumer = CGDataConsumer(data: data)!
        var box = CGRect(x: 0, y: 0, width: 500, height: 700)
        let context = CGContext(consumer: consumer, mediaBox: &box, nil)!
        context.beginPDFPage(nil)
        context.setFillColor(NSColor.white.cgColor)
        context.fill(box)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont(name: "Helvetica", size: 14)!,
            .foregroundColor: NSColor.black
        ]
        (text as NSString).draw(in: NSRect(x: 36, y: 80, width: 428, height: 580), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
        context.endPDFPage()
        context.closePDF()
        return PDFDocument(data: data as Data)!.page(at: 0)!
    }

    @MainActor
    func writePDF(pages: [String], to url: URL, options: [PDFDocumentWriteOption: Any] = [:]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let doc = PDFDocument()
        for (index, text) in pages.enumerated() {
            doc.insert(makePDFPage(text: text), at: index)
        }
        let ok = options.isEmpty ? doc.write(to: url) : doc.write(to: url, withOptions: options)
        XCTAssertTrue(ok, "Failed to write PDF fixture at \(url.path)")
    }

    @MainActor
    func makeWorkspace(projectRoot: URL, tempRoot: URL) -> WorkspaceManager {
        let workspace = WorkspaceManager(prompts: NoPrompts(), recentFilesURL: tempRoot.appendingPathComponent("recent-\(UUID()).json"))
        workspace.flow.features.setup(root: projectRoot)
        workspace.flow.features.reloadSync()
        return workspace
    }

    func firstCitationHref(in markdown: String, citationID: String) -> String? {
        let token = "\(PDFCitationLink.citationKey)=\(citationID))"
        guard let tokenRange = markdown.range(of: token) else { return nil }
        let prefix = markdown[..<tokenRange.upperBound]
        guard let openParen = prefix.lastIndex(of: "(") else { return nil }
        return String(markdown[markdown.index(after: openParen)..<markdown.index(before: tokenRange.upperBound)])
    }

    @MainActor
    func attachView(to reader: PDFReaderController) -> (PDFReaderPDFView, NSWindow) {
        let view = PDFReaderPDFView(frame: NSRect(x: 0, y: 0, width: 720, height: 540))
        view.document = reader.document
        let window = NSWindow(
            contentRect: NSRect(x: -20000, y: -20000, width: 720, height: 540),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(view)
        reader.attach(view)
        return (view, window)
    }

    func allRanges(of needle: String, in text: String) -> [NSRange] {
        let ns = text as NSString
        var results: [NSRange] = []
        var location = 0
        while location < ns.length {
            let found = ns.range(of: needle, options: [], range: NSRange(location: location, length: ns.length - location))
            if found.location == NSNotFound { break }
            results.append(found)
            location = found.location + 1
        }
        return results
    }
}
