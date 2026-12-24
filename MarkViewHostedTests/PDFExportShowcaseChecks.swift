import AppKit
import PDFKit
import XCTest
@testable import MarkView

/// The showcase document in every style and paper size.
extension PDFExportTests {
    @MainActor static func checkShowcaseDocument(_ showcase: String, in docs: URL, output: URL) async throws {
        // 1. The showcase document in the default style (paper, A4).
        let started = Date()
        let (pdf, result) = try await make(chapter(showcase, in: docs, name: "showcase.md"), folder: docs, roots: [docs])
        try result.data.write(to: output.appendingPathComponent("showcase-paper.pdf"))
        print("    showcase: \(pdf.pageCount) pages in \(String(format: "%.1f", Date().timeIntervalSince(started))) s")
        let all = fullText(pdf)
        checkTitleAndContentsPages(pdf, all: all)
        checkNothingIsLost(pdf, all: all, warnings: result.warnings)
        checkPageBackgrounds(pdf)
        checkBookmarksAndLinks(pdf)
    }

    @MainActor private static func checkTitleAndContentsPages(_ pdf: PDFDocument, all: String) {
        check(pdf.pageCount >= 10, "the showcase makes a document of several pages", "\(pdf.pageCount) pages")
        let sizes = Set((0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.bounds(for: .mediaBox).size }.map { "\(Int($0.width))x\(Int($0.height))" })
        check(sizes == ["595x842"], "every page is exactly A4, however wide a diagram or a table is", "\(sizes)")

        let cover = text(pdf, page: 0)
        check(has(cover, "Quarterly Platform Review") && cover.contains("Boris Tsekinovsky") && has(cover, "DOCUMENT"),
              "the title page has the title, the author and the kind of document from the front matter", cover)
        check(!cover.contains("Metadata") && !all.contains("title: Quarterly"), "the front matter is not printed as a table or as text", String(all.prefix(300)))
        check(text(pdf, page: 1).contains("Contents") && text(pdf, page: 1).contains("Summary"), "a long document has a contents page after the title page", text(pdf, page: 1))
        let titleCount = squashed(all).components(separatedBy: squashed("Quarterly Platform Review")).count - 1
        check(titleCount == pdf.pageCount, "the title is on the title page once and in the running head of every other page, never repeated as a heading",
              "\(titleCount) times on \(pdf.pageCount) pages")
        check(text(pdf, page: 2).contains("3 / \(pdf.pageCount)"), "the footer has the page number and the number of pages", text(pdf, page: 2))
        check((2..<pdf.pageCount).contains { text(pdf, page: $0).contains("Results") && text(pdf, page: $0).contains(" / ") },
              "the running head names the section of the page")
    }

    @MainActor private static func checkNothingIsLost(_ pdf: PDFDocument, all: String, warnings: [String]) {
        // Nothing is lost and nothing is torn.
        for needle in ["gateway-public-edge", "billing-reconciliation-worker", "search-indexer", "Edge cache", "Object store", "handler_00", "handler_69",
                       "Paragraph 14.", "A footnote that explains", "The end.", "p99 latency"] {
            check(has(all, needle), "the text “\(needle)” is in the PDF")
        }
        check(all.components(separatedBy: "Paragraph ").count - 1 >= 14, "every long paragraph is printed")
        var imageTotal = 0
        for index in 0..<pdf.pageCount { imageTotal += imageCount(pdf.page(at: index)!) }
        check(imageTotal >= 3, "the three pictures are in the PDF as pictures", "\(imageTotal) image objects")
        check(warnings.allSatisfy { !$0.hasPrefix("A picture") && !$0.hasPrefix("A diagram") }, "no picture or diagram was lost", "\(warnings)")
    }

    @MainActor private static func checkPageBackgrounds(_ pdf: PDFDocument) {
        // The background, and margins that stay empty on every page but the title page.
        let paper = Pixel(r: 251, g: 248, b: 241)
        let coverRaster = raster(pdf.page(at: 0)!)
        check(near(pixel(coverRaster, 300, 40), 26, 100, 100, tolerance: 10), "the title page has a colour band at the top",
              "\(pixel(coverRaster, 300, 40))")
        check(near(pixel(coverRaster, 300, 760), paper.r, paper.g, paper.b), "the title page has the paper background below the band", "\(pixel(coverRaster, 300, 760))")
        var dirty: [String] = []
        for index in 1..<pdf.pageCount {
            let rep = raster(pdf.page(at: index)!)
            if !near(pixel(rep, 6, 420), paper.r, paper.g, paper.b) { dirty.append("page \(index + 1) background \(pixel(rep, 6, 420))") }
            let ink = marginInk(rep, background: paper)
            if ink > 0 { dirty.append("page \(index + 1): \(ink) pixels in the margins") }
        }
        check(dirty.isEmpty, "every page has the paper background and nothing is printed in its outer margins", dirty.joined(separator: "; "))
    }

    @MainActor private static func checkBookmarksAndLinks(_ pdf: PDFDocument) {
        // Bookmarks and links.
        let outline = pdf.outlineRoot
        check((outline?.numberOfChildren ?? 0) >= 6, "the PDF has bookmarks for the headings", "\(outline?.numberOfChildren ?? 0)")
        var links: [PDFAnnotation] = []
        for index in 0..<pdf.pageCount { links += pdf.page(at: index)!.annotations.filter { $0.type == "Link" } }
        check(links.contains { $0.action is PDFActionGoTo }, "the contents entries are links to their pages")
        check(links.contains { ($0.action as? PDFActionURL)?.url?.absoluteString == "https://example.com/platform" }, "an address in the text stays a working link")
        check(pdf.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String == "Quarterly Platform Review", "the PDF's title is the document's title",
              "\(String(describing: pdf.documentAttributes?[PDFDocumentAttribute.titleAttribute]))")
    }

    @MainActor static func checkStylesAndPaperSizes(_ showcase: String, in docs: URL, output: URL) async throws {
        // 2. The same document in the other styles and on other paper.
        let (white, _) = try await make(chapter(showcase, in: docs, name: "showcase.md"), .init(theme: "white", paper: "letter"), folder: docs, roots: [docs])
        try white.dataRepresentation()?.write(to: output.appendingPathComponent("showcase-white-letter.pdf"))
        check(white.page(at: 3)!.bounds(for: .mediaBox).size == CGSize(width: 612, height: 792), "US Letter paper gives Letter pages")
        check(near(pixel(raster(white.page(at: 3)!), 6, 400), 255, 255, 255), "the white style has a white page")
        let (night, _) = try await make(chapter(showcase, in: docs, name: "showcase.md"), .init(theme: "midnight", paper: "a4Landscape"), folder: docs, roots: [docs])
        try night.dataRepresentation()?.write(to: output.appendingPathComponent("showcase-midnight-landscape.pdf"))
        check(night.page(at: 3)!.bounds(for: .mediaBox).size == CGSize(width: 842, height: 595), "A4 Landscape gives landscape pages")
        check(near(pixel(raster(night.page(at: 3)!), 6, 300), 23, 34, 43), "the midnight style has a dark page")
        let nightInk = marginInk(raster(night.page(at: 3)!), background: Pixel(r: 23, g: 34, b: 43))
        check(nightInk == 0, "nothing is printed in the margins of a landscape page", "\(nightInk) pixels")
    }
}
