import AppKit
import PDFKit
import XCTest
@testable import MarkView

/// Reading the pages of a PDF, and making one from a Markdown or HTML text.
extension PDFExportTests {
    static func raster(_ page: PDFPage) -> NSBitmapImageRep {
        let box = page.bounds(for: .mediaBox)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(box.width), pixelsHigh: Int(box.height), bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let context = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: box.width, height: box.height).fill()
        page.draw(with: .mediaBox, to: context.cgContext)
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    static func pixel(_ rep: NSBitmapImageRep, _ x: Int, _ y: Int) -> Pixel {
        let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) ?? .black
        return Pixel(r: Double(color.redComponent * 255), g: Double(color.greenComponent * 255), b: Double(color.blueComponent * 255))
    }

    static func near(_ a: Pixel, _ r: Double, _ g: Double, _ b: Double, tolerance: Double = 6) -> Bool {
        abs(a.r - r) <= tolerance && abs(a.g - g) <= tolerance && abs(a.b - b) <= tolerance
    }

    /// Pixels in the outer strips of a page that differ from the page background: anything printed there was cut or ran past the margin.
    static func marginInk(_ rep: NSBitmapImageRep, background: Pixel, side: Int = 40, vertical: Int = 24) -> Int {
        var count = 0
        let w = rep.pixelsWide, h = rep.pixelsHigh
        for y in 0..<h {
            for x in 0..<w where x < side || x >= w - side || y < vertical || y >= h - vertical {
                if !near(pixel(rep, x, y), background.r, background.g, background.b, tolerance: 8) { count += 1 }
            }
        }
        return count
    }

    final class Counter { var count = 0 }

    /// The picture objects in the resources of a page (vector drawings and text are not counted).
    static func imageCount(_ page: PDFPage) -> Int {
        guard let cgPage = page.pageRef, let dictionary = cgPage.dictionary else { return 0 }
        var resources: CGPDFDictionaryRef?, objects: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources), let resources,
              CGPDFDictionaryGetDictionary(resources, "XObject", &objects), let objects else { return 0 }
        let counter = Counter()
        CGPDFDictionaryApplyFunction(objects, { _, object, info in
            var stream: CGPDFStreamRef?
            guard CGPDFObjectGetValue(object, .stream, &stream), let stream, let streamDictionary = CGPDFStreamGetDictionary(stream) else { return }
            var subtype: UnsafePointer<CChar>?
            if CGPDFDictionaryGetName(streamDictionary, "Subtype", &subtype), let subtype, String(cString: subtype) == "Image" {
                Unmanaged<Counter>.fromOpaque(info!).takeUnretainedValue().count += 1
            }
        }, Unmanaged.passUnretained(counter).toOpaque())
        return counter.count
    }

    static func text(_ pdf: PDFDocument, page index: Int) -> String { pdf.page(at: index)?.string ?? "" }
    static func fullText(_ pdf: PDFDocument) -> String { (0..<pdf.pageCount).map { text(pdf, page: $0) }.joined(separator: "\n") }
    /// Text without any white space: a title or a long word wraps, and the extracted text then has a line break inside it. A word set with
    /// wide letter spacing (the kind of document on the title page) is extracted with spaces between its letters by some macOS versions.
    static func squashed(_ value: String) -> String { value.filter { !$0.isWhitespace } }
    static func has(_ haystack: String, _ needle: String) -> Bool { squashed(haystack).contains(squashed(needle)) }

    static func chapter(_ markdown: String, in folder: URL, name: String = "document.md", format: String = "markdown") -> BookPDFChapter {
        let url = folder.appendingPathComponent(name)
        return BookPDFChapter(id: "c0", url: url, path: name, title: (name as NSString).deletingPathExtension, format: format, text: markdown, original: markdown)
    }

    static func make(_ chapter: BookPDFChapter, _ style: PDFExporter.Style = .init(), folder: URL, roots: [URL]) async throws -> (PDFDocument, BookPDFRenderer.Result) {
        let entry = Bundle.main.url(forResource: "book", withExtension: "html", subdirectory: "Editor")!
        let result = try await PDFExporter.render(chapter, style: style, entry: entry) { PDFExporter.allows($0, within: roots) }
        guard let pdf = PDFDocument(data: result.data) else { throw BookPDFError.invalid("The result is not a PDF.") }
        return (pdf, result)
    }
}
