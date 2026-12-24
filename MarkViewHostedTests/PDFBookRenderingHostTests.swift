import AppKit
import PDFKit
import XCTest
@testable import MarkView

/// The PDF book: sources, layout, contents, paper sizes and cancellation.
extension PDFExportHostTests {
    @MainActor func testBookPDFRenderingAndCancellation() async throws {
        let entry = try XCTUnwrap(Bundle.main.url(forResource: "book", withExtension: "html", subdirectory: "Editor"))
        let requestedFolder = ProcessInfo.processInfo.environment["MARKVIEW_BOOK_PDF_OUTPUT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        let root = (requestedFolder ?? FileManager.default.temporaryDirectory).appendingPathComponent("markview-book-pdf-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { if requestedFolder == nil { try? FileManager.default.removeItem(at: root) } }
        let (a, b, first) = try writeBookSources(in: root)
        let collection = try assertSourcesCollectOnce(a, b, saved: first)
        try assertNeutralTransformIsExact()
        var options = BookPDFOptions(); options.title = "A Reader’s Field Guide"; options.author = "MarkView · Export verification"
        try await assertBookRenders(collection, options: options, entry: entry, root: root)
        try await assertOversizedFormulaFails(options: options, entry: entry, root: root)
        try assertFolderSelection(in: root)
        let many = try await assertContentsFlowAcrossPages(options: &options, entry: entry, root: root)
        try await assertWideTableRendersLandscape(options: &options, entry: entry, root: root)
        try await assertPreparationCancels(many, options: options, entry: entry)
        try await assertLayoutCancels(options: options, entry: entry, root: root)
    }

    private func assertSourcesCollectOnce(_ a: URL, _ b: URL, saved first: String) throws -> BookPDFSource.Collection {
        let collection = try BookPDFSource.collect([a, b, a])
        XCTAssertTrue(collection.chapters.count == 2, "Selected overlaps must not duplicate chapters.")
        let draft = try BookPDFSource.collect([a], drafts: [a.path: "# Unsaved draft\n\nKeep my draft."])
        XCTAssertTrue((try XCTUnwrap(draft.chapters.first)).text.contains("Keep my draft."))
        let saved = try String(contentsOf: a, encoding: .utf8)
        XCTAssertTrue(saved == first, "Export must not save a draft into its source.")
        return collection
    }

    private func assertNeutralTransformIsExact() throws {
        let html = "<h1>Title &amp; context</h1><p>A <a href=\"#target\">link</a> and prose.</p><pre><code>x &lt; 4</code></pre><img src=\"data:image/png;base64,AAA\">"
        let protected = BookPDFTransform.prepare(html, chunkSize: 150)
        let restored = try protected.restore(protected.chunks.map(\.text))
        XCTAssertTrue(restored == html, "A neutral transformation must preserve exact markup/entities/code/links.")
        do { _ = try protected.restore(protected.chunks.map { $0.text + "MVBOOK_DEAD_0_END" }); XCTFail("Invented tokens must fail closed.") } catch {}
        XCTAssertTrue(BookPDFTransform.system(language: "Russian", reduction: 50).contains("50%"))
        XCTAssertTrue(!BookPDFOptions().needsAI, "Default export must not need an assistant or change any prose.")
    }

    @MainActor private func assertBookRenders(_ collection: BookPDFSource.Collection, options: BookPDFOptions, entry: URL, root: URL) async throws {
        let renderer = try BookPDFRenderer(entry: entry)
        let prepared = try await renderer.prepare(collection.chapters, options: options)
        XCTAssertTrue(prepared.html.count == 2)
        let result = try await renderer.render(options: options, labels: ["book":"FIELD NOTES", "edition":"A complete edition", "contents":"Contents"]) { _, _ in }
        try result.data.write(to: root.appendingPathComponent("book.pdf"))
        let pdf = try XCTUnwrap(PDFDocument(data: result.data))
        let text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
        assertEveryPassageSurvivesPagination(pdf, text: text)
        XCTAssertTrue((try XCTUnwrap(pdf.outlineRoot)).numberOfChildren >= 3)
        let links = (0..<pdf.pageCount).flatMap { pdf.page(at: $0)?.annotations ?? [] }
        XCTAssertTrue(links.contains { $0.action is PDFActionGoTo } && links.contains { $0.action is PDFActionURL })
        XCTAssertTrue(result.warnings.isEmpty, "All selected local references should resolve: \(result.warnings)")
    }

    private func assertEveryPassageSurvivesPagination(_ pdf: PDFDocument, text: String) {
        XCTAssertTrue(pdf.pageCount > 6)
        XCTAssertTrue(text.contains("LAST_SENTINEL_FIRST") && text.contains("LAST_SENTINEL_SECOND"), "Both chapter endings must survive pagination.")
        XCTAssertTrue(text.contains("Кириллица должна читаться правильно"))
        XCTAssertTrue(text.contains("Operating") && text.contains("Outgoing"), "Display formulas must remain visible in the completed PDF.")
        XCTAssertTrue(text.components(separatedBy: "Table content stays readable.").count - 1 == 150, "Table rows must not lose or duplicate their text.")
        XCTAssertTrue(text.components(separatedBy: "exceptionally").count - 1 == 85 && text.components(separatedBy: "losing").count - 1 == 85,
                     "Tall cells must be split without losing or duplicating text, including sentences crossing a page boundary.")
    }

    @MainActor private func assertOversizedFormulaFails(options: BookPDFOptions, entry: URL, root: URL) async throws {
        let oversizedMath = root.appendingPathComponent("oversized-math.md")
        try ("# Oversized formula\n\n$$\n\\text{" + String(repeating: "An unbreakable expression ", count: 20) + "}\n$$\n")
            .write(to: oversizedMath, atomically: true, encoding: .utf8)
        let overflowRenderer = try BookPDFRenderer(entry: entry)
        _ = try await overflowRenderer.prepare(BookPDFSource.collect([oversizedMath]).chapters, options: options)
        do {
            _ = try await overflowRenderer.render(options: options, labels: ["book":"BOOK", "edition":"Complete", "contents":"Contents"]) { _, _ in }
            XCTFail("Visible oversized formulas must still fail instead of being clipped.")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("overflowing content"), "The actual layout error must reach the user: \(error.localizedDescription)")
        }
    }

    private func assertFolderSelection(in root: URL) throws {
        let folder = root.appendingPathComponent("selection", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("Ten".utf8).write(to: folder.appendingPathComponent("10.txt")); try Data("Two".utf8).write(to: folder.appendingPathComponent("02.txt"))
        try Data([0,255,3]).write(to: folder.appendingPathComponent("unsupported.bin"))
        let nested = try BookPDFSource.collect([folder, folder.appendingPathComponent("02.txt")])
        XCTAssertTrue(nested.chapters.map(\.title) == ["02", "10"] && nested.skipped.count == 1, "Folders need natural order, overlap deduplication and explicit unsupported-file notices.")
    }

    @MainActor private func assertContentsFlowAcrossPages(options: inout BookPDFOptions, entry: URL, root: URL) async throws -> [BookPDFChapter] {
        let extra = root.appendingPathComponent("many.html")
        let sections = (1...60).map { "<h2>Section \($0)</h2><p>Readable section \($0), retained in full.</p>" }.joined()
        try ("<article id='named'><p>HTML_INTRO <a href='#named'>named container</a></p>" + sections + "<p>HTML_LAST</p></article><script>throw Error('Source script must never execute')</script>").write(to: extra, atomically: true, encoding: .utf8)
        options.theme = "white"; options.paper = "letter"; options.title = "An extended contents page"
        let many = try BookPDFSource.collect([extra]).chapters
        let more = try BookPDFRenderer(entry: entry)
        _ = try await more.prepare(many, options: options)
        let extended = try await more.render(options: options, labels: ["book":"BOOK", "edition":"Complete edition", "contents":"Contents"]) { _, _ in }
        let extendedPDF = try XCTUnwrap(PDFDocument(data: extended.data))
        XCTAssertTrue((try XCTUnwrap(try XCTUnwrap(extendedPDF.page(at: 2)).string)).contains("Contents"), "A long contents list must flow across pages with working numbering.")
        XCTAssertTrue((try XCTUnwrap(try XCTUnwrap(extendedPDF.outlineRoot).child(at: 1))).numberOfChildren == 60, "Every heading must have a native PDF bookmark.")
        XCTAssertTrue((try XCTUnwrap(extendedPDF.page(at: 0))).bounds(for: .mediaBox).size == CGSize(width: 612,height:792))
        XCTAssertTrue(extended.warnings.isEmpty, "HTML container anchors must survive pagination.")
        try extended.data.write(to: root.appendingPathComponent("extended-contents.pdf"))
        return many
    }

    @MainActor private func assertWideTableRendersLandscape(options: inout BookPDFOptions, entry: URL, root: URL) async throws {
        options.paper = "a4Landscape"; options.theme = "midnight"; options.title = "A wide table"
        let wide = root.appendingPathComponent("wide.md")
        try "# A wide table\n\n中文排版保持清晰。\n\n| One | Two | Three | Four | Five | Six | Seven |\n|---|---|---|---|---|---|---|\n| 1 | 2 | 3 | 4 | 5 | 6 | 7 |\n\nWIDE_SENTINEL\n".write(to: wide, atomically: true, encoding: .utf8)
        let landscape = try BookPDFRenderer(entry: entry)
        _ = try await landscape.prepare(BookPDFSource.collect([wide]).chapters, options: options)
        let wideResult = try await landscape.render(options: options, labels: ["book":"BOOK", "edition":"Complete", "contents":"Contents"]) { _, _ in }
        let widePDF = try XCTUnwrap(PDFDocument(data: wideResult.data))
        try wideResult.data.write(to: root.appendingPathComponent("landscape.pdf"))
        XCTAssertTrue((try XCTUnwrap(widePDF.page(at: 0))).bounds(for: .mediaBox).size == CGSize(width:842,height:595))
        let wideText = (0..<widePDF.pageCount).compactMap { widePDF.page(at:$0)?.string }.joined(separator:"\n")
        // System CJK fonts can emit compatibility radicals in PDF ToUnicode.
        let normalizedWideText = wideText.precomposedStringWithCompatibilityMapping.filter { !$0.isWhitespace }
        XCTAssertTrue(wideText.contains("WIDE_SENTINEL") && normalizedWideText.contains("中文"), "Landscape pages must retain body and normalized CJK text.")
    }

    @MainActor private func assertPreparationCancels(_ many: [BookPDFChapter], options: BookPDFOptions, entry: URL) async throws {
        let cancellation = try BookPDFRenderer(entry: entry)
        let cancelled = Task { try await cancellation.prepare(many, options: options) }; cancelled.cancel()
        do { _ = try await cancelled.value; XCTFail("Cancellation must finish without producing a PDF.") } catch {}
    }

    @MainActor private func assertLayoutCancels(options: BookPDFOptions, entry: URL, root: URL) async throws {
        let longFile = root.appendingPathComponent("layout-cancellation.md")
        try ("# Long layout\n\n" + String(repeating: "A long book must stay cancellable while the renderer paginates its chapters.\n\n", count: 9000)).write(to: longFile, atomically: true, encoding: .utf8)
        let longRenderer = try BookPDFRenderer(entry: entry)
        _ = try await longRenderer.prepare(BookPDFSource.collect([longFile]).chapters, options: options)
        let job = Task { try await longRenderer.render(options: options, labels: ["book":"BOOK", "edition":"Complete", "contents":"Contents"]) { _, _ in } }
        try await Task.sleep(nanoseconds: 100_000_000)
        let stoppedAt = Date(); job.cancel(); longRenderer.cancel()
        do { _ = try await job.value; XCTFail("A cancelled layout must not return a PDF.") } catch {}
        XCTAssertTrue(Date().timeIntervalSince(stoppedAt) < 10, "Cancellation must yield promptly during a long layout.")
        try FileManager.default.removeItem(at: longFile)
    }
}
