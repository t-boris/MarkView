import AppKit
import PDFKit
import SwiftUI
import XCTest
import MarkViewCore
@testable import MarkView

/// The mixed text-and-scan document the reading checks share.
struct PDFReaderSample {
    let url: URL
    let document: PDFDocument
    let original: Data
}

/// The external links a reader view handed to its opener.
private final class PDFOpenedLinks {
    var urls: [URL] = []
}

enum PDFReaderTests {
    static var checks = 0

    static func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        checks += 1
        precondition(condition(), message)
    }

    /// The native copy action uses the general pasteboard. Restore its representations
    /// immediately after each synchronous check rather than leaving test data there.
    @MainActor static func preservingPasteboard(_ body: () -> Void) {
        let pasteboard = NSPasteboard.general
        let saved = (pasteboard.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
        body()
        pasteboard.clearContents()
        if !saved.isEmpty { pasteboard.writeObjects(saved) }
    }

    @MainActor static func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        throw NSError(domain: "PDFReaderTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "Native operation timed out"])
    }

    @MainActor static func fixture(scanned: Bool, text: String = "") -> PDFPage {
        let data = NSMutableData()
        let consumer = CGDataConsumer(data: data)!
        var box = CGRect(x: 0, y: 0, width: 400, height: 600)
        let context = CGContext(consumer: consumer, mediaBox: &box, nil)!
        context.beginPDFPage(nil)
        context.setFillColor(NSColor.white.cgColor)
        context.fill(box)
        if scanned {
            let image = NSImage(size: box.size, flipped: false) { rect in
                NSColor.systemBlue.setFill()
                rect.fill()
                NSColor.white.setFill()
                NSRect(x: 40, y: 100, width: 280, height: 35).fill()
                NSRect(x: 40, y: 180, width: 230, height: 35).fill()
                return true
            }
            var rect = box
            context.draw(image.cgImage(forProposedRect: &rect, context: nil, hints: nil)!, in: box)
        } else {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            (text as NSString).draw(at: NSPoint(x: 35, y: 500),
                withAttributes: [.font: NSFont(name: "Helvetica", size: 16)!, .foregroundColor: NSColor.black])
            NSGraphicsContext.restoreGraphicsState()
        }
        context.endPDFPage()
        context.closePDF()
        return PDFDocument(data: data as Data)!.page(at: 0)!
    }

    @MainActor static func run() async throws {
        PDFReaderRoutingTests.run()
        try TabClosingStoreTests.run()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MarkView PDF reader \(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sample = try makeSample(in: root)
        let ingested = await FeatureAssistant.readableText(of: sample.url)
        check(ingested.contains("FIRST") && ingested.contains("LAST"), "existing feature-source ingestion still extracts embedded text")

        let reader = PDFReaderController()
        let pdf = await checkLoading(reader, url: sample.url)

        let opened = PDFOpenedLinks()
        let view = PDFReaderPDFView(frame: NSRect(x: 170, y: 0, width: 750, height: 560), openExternal: { opened.urls.append($0) })
        view.document = pdf
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 560),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView!.addSubview(view)
        reader.attach(view)
        checkFindAndZoom(reader, view: view)
        checkPageNavigation(reader, view: view, pdf: pdf)
        checkThumbnails(reader, view: view, pdf: pdf, window: window)
        try await checkSearch(reader, view: view)
        checkLinkPolicy(reader, view: view, opened: opened)
        try await checkProtectedDocument(sample, root: root, frame: view.frame)
        try await checkScannedDocument(in: root)
        try await checkUnreadableDocuments(sample, root: root)
        try await checkEmptyDocument(in: root)
        let after = try Data(contentsOf: sample.url)
        check(after == sample.original, "all reading, searching, copying and navigation preserve exact source bytes")
        checkReattaching(reader, view: view, pdf: pdf, window: window)
        window.close()
        try await PDFReaderViewTests.run(url: sample.url)
    }

    @MainActor private static func makeSample(in root: URL) throws -> PDFReaderSample {
        let url = root.appendingPathComponent("Mixed document.PDF")
        let fixtureDocument = PDFDocument()
        fixtureDocument.insert(fixture(scanned: false, text: "FIRST embedded needle"), at: 0)
        fixtureDocument.insert(fixture(scanned: true), at: 1)
        fixtureDocument.insert(fixture(scanned: false, text: "LAST embedded needle"), at: 2)
        let first = fixtureDocument.page(at: 0)!, last = fixtureDocument.page(at: 2)!
        addOutlineAndAnnotations(to: fixtureDocument, first: first, last: last)
        check(fixtureDocument.write(to: url), "fixture can be written")
        let original = try Data(contentsOf: url)
        return PDFReaderSample(url: url, document: fixtureDocument, original: original)
    }

    @MainActor private static func addOutlineAndAnnotations(to fixtureDocument: PDFDocument, first: PDFPage, last: PDFPage) {
        let target = PDFDestination(page: last, at: NSPoint(x: 0, y: 600))
        let outline = PDFOutline()
        let chapter = PDFOutline()
        chapter.label = "First chapter"
        chapter.destination = PDFDestination(page: first, at: NSPoint(x: 0, y: 600))
        let section = PDFOutline()
        section.label = "Last section"
        section.destination = target
        chapter.insertChild(section, at: 0)
        outline.insertChild(chapter, at: 0)
        fixtureDocument.outlineRoot = outline
        let link = PDFAnnotation(bounds: NSRect(x: 30, y: 450, width: 120, height: 25), forType: .link, withProperties: nil)
        link.action = PDFActionGoTo(destination: target)
        first.addAnnotation(link)
        let external = PDFAnnotation(bounds: NSRect(x: 30, y: 410, width: 120, height: 25), forType: .link, withProperties: nil)
        external.action = PDFActionURL(url: URL(string: "https://example.com/reference")!)
        first.addAnnotation(external)
        let form = PDFAnnotation(bounds: NSRect(x: 30, y: 350, width: 150, height: 30), forType: .widget, withProperties: nil)
        form.widgetFieldType = .text
        form.fieldName = "Read-only fixture"
        form.widgetStringValue = "Do not change"
        first.addAnnotation(form)
    }

    @MainActor private static func checkLoading(_ reader: PDFReaderController, url: URL) async -> PDFDocument {
        reader.openPageWhenReady(3)
        await reader.load(url)
        check(!reader.loading && reader.error == nil && !reader.locked, "mixed PDF loads")
        check(reader.pageNumber == 3, "search result opens its page after asynchronous PDF loading")
        reader.openPageWhenReady(1)
        check(reader.pageNumber == 1, "search result opens its page in an already loaded PDF")
        let pdf = reader.document!
        checkPageContents(reader, pdf: pdf)
        return pdf
    }

    @MainActor private static func checkPageContents(_ reader: PDFReaderController, pdf: PDFDocument) {
        check(pdf.pageCount == 3, "all pages retain their order")
        check(pdf.page(at: 0)!.string!.contains("FIRST") && pdf.page(at: 2)!.string!.contains("LAST"), "first and last embedded text survive")
        check(pdf.page(at: 1)!.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false, "scanned page has no extracted text")
        check(pdf.page(at: 1)!.selection(for: pdf.page(at: 1)!.bounds(for: .mediaBox))?.string?.isEmpty != false,
              "scanned page provides no recognized selection")
        for index in 0..<pdf.pageCount {
            let image = pdf.page(at: index)!.thumbnail(of: NSSize(width: 120, height: 180), for: .mediaBox)
            check(image.size.width > 0 && image.size.height > 0 && image.tiffRepresentation != nil, "every page, including scan, renders")
        }
        let widgets = pdf.page(at: 0)!.annotations.filter { $0.type == "Widget" }
        check(widgets.count == 1 && widgets[0].isReadOnly, "form fields are read-only")
        check(reader.outline.count == 1 && reader.outline[0].children?.count == 1, "hierarchical outline is preserved")
    }

    @MainActor private static func checkFindAndZoom(_ reader: PDFReaderController, view: PDFReaderPDFView) {
        let requestsBeforeFind = reader.findRequest
        view.perform(PDFActionNamed(name: .find))
        check(reader.findRequest == requestsBeforeFind + 1, "PDF Find action reaches the attached reader")
        view.layoutSubtreeIfNeeded()
        reader.setFit(.page)
        let pageScale = view.scaleFactor
        reader.setFit(.width)
        check(view.scaleFactor > pageScale, "fit width and fit page have distinct, usable scales")
        reader.zoom(by: 1.25)
        check(view.fitMode == .manual && view.scaleFactor > pageScale, "manual zoom works")
    }

    @MainActor private static func checkPageNavigation(_ reader: PDFReaderController, view: PDFReaderPDFView, pdf: PDFDocument) {
        reader.go(to: 3)
        check(reader.pageNumber == 3, "direct last-page navigation")
        reader.go(to: 0)
        reader.go(to: 4)
        check(reader.pageNumber == 3, "invalid page numbers are ignored")
        reader.go(to: 1)
        check(reader.pageNumber == 1, "can return to first page")
        reader.go(to: reader.outline[0].children![0].destination)
        check(reader.pageNumber == 3, "outline destination navigation")
        reader.go(to: 1)
        view.perform(pdf.page(at: 0)!.annotations.first { $0.action is PDFActionGoTo }!.action!)
        check(reader.pageNumber == 3, "internal link action navigates within document")
        view.perform(PDFActionNamed(name: .firstPage))
        check(reader.pageNumber == 1, "named page links work")
        let foreign = PDFDocument()
        foreign.insert(fixture(scanned: false, text: "Foreign"), at: 0)
        view.perform(PDFActionGoTo(destination: PDFDestination(page: foreign.page(at: 0)!, at: .zero)))
        check(reader.pageNumber == 1, "cross-document actions cannot escape the current document")
    }

    @MainActor private static func checkThumbnails(_ reader: PDFReaderController, view: PDFReaderPDFView, pdf: PDFDocument, window: NSWindow) {
        let thumbnails = PDFThumbnailView(frame: NSRect(x: 0, y: 0, width: 160, height: 560))
        window.contentView!.addSubview(thumbnails)
        reader.bindThumbnails(thumbnails)
        reader.go(to: 2)
        check(thumbnails.pdfView === view && thumbnails.selectedPages?.first === pdf.page(at: 1), "native thumbnail navigation is bound to the current PDF")
    }

    @MainActor private static func checkSearch(_ reader: PDFReaderController, view: PDFReaderPDFView) async throws {
        reader.search("needle")
        try await waitUntil { !reader.searching }
        check(reader.matches.count == 2, "search spans embedded text on both text pages, not image-only pages")
        reader.nextMatch(1)
        check(reader.pageNumber == 3 && reader.matchIndex == 1, "next match reveals last-page text")
        reader.nextMatch(1)
        check(reader.pageNumber == 1 && reader.matchIndex == 0, "search results wrap")
        reader.nextMatch(-1)
        check(reader.pageNumber == 3, "previous match wraps backwards")
        preservingPasteboard {
            NSPasteboard.general.clearContents()
            view.copy(nil)
            check(NSPasteboard.general.string(forType: .string)?.lowercased() == "needle", "embedded selection copies through native PDFView")
        }
        try await checkReplacedSearches(reader)
    }

    @MainActor private static func checkReplacedSearches(_ reader: PDFReaderController) async throws {
        reader.search("not present in scan")
        try await waitUntil { !reader.searching }
        check(reader.matches.isEmpty, "no OCR text is invented for scanned pages")
        reader.search("FIRST")
        reader.search("LAST")
        try await waitUntil { !reader.searching }
        check(reader.matches.count == 1 && reader.matches[0].string == "LAST", "replacing a search cannot retain stale results")
        reader.search("")
        check(reader.matches.isEmpty && !reader.searching, "empty query clears search")
    }

    @MainActor private static func checkLinkPolicy(_ reader: PDFReaderController, view: PDFReaderPDFView, opened: PDFOpenedLinks) {
        for address in ["https://example.com/reference", "http://localhost:8080/a", "mailto:reader@example.com"] {
            let addressURL = URL(string: address)!
            check(PDFReaderLinks.allows(addressURL), "normal external link is permitted")
            view.perform(PDFActionURL(url: addressURL))
        }
        for address in ["file:///etc/passwd", "javascript:alert(1)", "data:text/html,test", "markview:run",
                        "https://user:password@example.com", "https:/missing-host", "relative.pdf", "mailto:",
                        "https://example.com/%0Acommand", "mailto:reader@example.com?subject=%0D%0Ainjected"] {
            let addressURL = URL(string: address)!
            check(!PDFReaderLinks.allows(addressURL), "untrusted external link is blocked")
            view.perform(PDFActionURL(url: addressURL))
        }
        check(opened.urls.count == 3, "only allowlisted link actions reach the external opener")
        reader.pdfViewWillClick(onLink: view, with: URL(string: "file:///etc/passwd")!)
        check(opened.urls.count == 3, "native URL delegate cannot bypass the link policy")
    }

    @MainActor private static func checkReattaching(_ reader: PDFReaderController, view: PDFReaderPDFView, pdf: PDFDocument, window: NSWindow) {
        reader.go(to: 3)
        let replacement = PDFReaderPDFView(frame: view.frame)
        replacement.document = reader.document
        window.contentView!.addSubview(replacement)
        reader.attach(replacement)
        check(reader.pageNumber == 3 && replacement.currentPage === pdf.page(at: 2), "switching tabs restores the PDF's current page")
        view.goToFirstPage(nil)
        check(reader.pageNumber == 3, "a detached view cannot update the tab's reading position")
    }
}

final class PDFReaderHostTests: XCTestCase {
    @MainActor func testPDFReaderAndWindowRouting() async throws {
        try await PDFReaderTests.run()
        print("PDF reader hosted checks: \(PDFReaderTests.checks)")
    }
}
