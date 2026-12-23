import AppKit
import PDFKit
import WebKit
import XCTest
@testable import MarkView

/// Short documents, formulas, the sanitizer and the pictures a document may read.
extension PDFExportTests {
    @MainActor static func checkShortDocument(in docs: URL, output: URL) async throws {
        // 3. A short document has no contents page; a diagram or a picture that cannot be drawn does not stop it.
        let short = """
        # A short note

        Just two paragraphs.

        Second paragraph with a [link](https://example.com).

        ![gone](missing.png)

        ![outside](../outside.png)

        ```mermaid
        graph TD
          A --> ;;; broken [[[
        ```
        """
        let (note, noteResult) = try await make(chapter(short, in: docs, name: "note.md"), folder: docs, roots: [docs])
        try note.dataRepresentation()?.write(to: output.appendingPathComponent("note.pdf"))
        check(note.pageCount == 2, "a short document is the title page and one page, without a contents page", "\(note.pageCount) pages")
        check(!fullText(note).contains("Contents") && fullText(note).contains("A short note"), "…and its first heading is its title")
        check(has(fullText(note), "Picture not available: missing.png"), "a picture that does not exist is replaced by a note naming it", fullText(note))
        check(has(fullText(note), "Picture not available: outside.png"), "a picture outside the folders the document may use is not read", fullText(note))
        check(fullText(note).contains("A --> ;;; broken"), "a diagram that cannot be drawn stays as its source", fullText(note))
        check(noteResult.warnings.contains { $0.hasPrefix("A picture") } && noteResult.warnings.contains { $0.hasPrefix("A diagram") },
              "…and both are reported", "\(noteResult.warnings)")
    }

    @MainActor static func checkFormulas(in docs: URL, output: URL) async throws -> (BookPDFRenderer, BookPDFOptions) {
        // A formula is laid out by the inline styles of KaTeX: a superscript stands higher than its base, a fraction has its bar.
        let formulas = "# Formulas\n\nPower: $ZW^{Q}$ and a fraction $\\frac{ZA}{ZB}$.\n\n$$\\sqrt{ZC} + ZD_{ZE}$$\n"
        let (math, _) = try await make(chapter(formulas, in: docs, name: "math.md"), folder: docs, roots: [docs])
        try math.dataRepresentation()?.write(to: output.appendingPathComponent("math.pdf"))
        check(has(fullText(math), "ZWQ") || has(fullText(math), "ZW"), "the letters of the formulas are in the PDF", fullText(math))
        // …and the sanitizer keeps what KaTeX lays a formula out with (the inline styles, the radical's path).
        var probeOptions = BookPDFOptions()
        probeOptions.mode = "document"
        probeOptions.title = "Formulas"
        let probe = try BookPDFRenderer(entry: Bundle.main.url(forResource: "book", withExtension: "html", subdirectory: "Editor")!)
        _ = try await probe.prepare([chapter(formulas, in: docs, name: "math.md")], options: probeOptions)
        let styled = try await probe.webView.callAsyncJavaScript("return document.querySelectorAll('#source .katex-html [style]').length", in: nil, contentWorld: .page) as? Int ?? 0
        let paths = try await probe.webView.callAsyncJavaScript("return document.querySelectorAll('#source .katex-html svg path[d]').length", in: nil, contentWorld: .page) as? Int ?? 0
        let handlers = try await probe.webView.callAsyncJavaScript("return document.querySelectorAll('#source [onerror], #source [onclick], #source [href^=javascript]').length", in: nil, contentWorld: .page) as? Int ?? -1
        check(styled >= 6 && paths >= 1, "a formula keeps its inline styles and the path of its radical", "\(styled) styled elements, \(paths) paths")
        check(handlers == 0, "no script attribute survives in a formula or anywhere else", "\(handlers)")
        return (probe, probeOptions)
    }

    @MainActor static func checkSanitizer(_ probe: BookPDFRenderer, options probeOptions: BookPDFOptions, hostile: String, in docs: URL) async throws {
        _ = try await probe.prepare([chapter(hostile, in: docs, name: "hostile.md")], options: probeOptions)
        let kept = try await probe.webView.callAsyncJavaScript("return document.querySelectorAll('#source [onerror], #source [onclick], #source [style*=\"url(\"]').length", in: nil, contentWorld: .page) as? Int ?? -1
        check(kept == 0, "a hostile element that wears the class of a formula keeps neither its handler nor a style that loads a resource", "\(kept)")
        let styles = try await probe.webView.callAsyncJavaScript("return Array.from(document.querySelectorAll('#source span.katex')).map(n => n.getAttribute('style') || '').join(' | ')", in: nil, contentWorld: .page) as? String ?? ""
        check(!styles.contains("display") && !styles.contains("position") && !styles.contains("image") && !styles.contains("72l") && styles.contains("height:1em"),
              "…and only the sizes, offsets and colours of a formula survive in a style, however the rest is written", styles)
    }

    @MainActor static func checkPictureRule(in docs: URL) throws {
        // The rule that decides which picture files may be read.
        let evil = docs.deletingLastPathComponent().appendingPathComponent(docs.lastPathComponent + "-evil/x.png")
        let escape = docs.appendingPathComponent("escape.png")
        try? FileManager.default.removeItem(at: escape)
        try FileManager.default.createSymbolicLink(at: escape, withDestinationURL: URL(fileURLWithPath: "/etc/hosts"))
        let inside = docs.appendingPathComponent("wide.png")
        check(PDFExporter.allows(inside, within: [docs]) && PDFExporter.allows(inside, within: [docs.appendingPathComponent("../" + docs.lastPathComponent)]),
              "a picture inside an allowed folder is allowed (also when the folder is written with a detour)",
              "\(PDFExporter.allows(inside, within: [docs])) \(PDFExporter.allows(inside, within: [docs.appendingPathComponent("../" + docs.lastPathComponent)])) \(inside.path) in \(docs.path)")
        check(!PDFExporter.allows(evil, within: [docs]), "a folder whose name only begins like an allowed folder is not allowed")
        check(!PDFExporter.allows(escape, within: [docs]), "a link inside an allowed folder that leads out of it is not allowed")
        try? FileManager.default.removeItem(at: escape)
    }
}
