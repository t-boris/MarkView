import AppKit
import PDFKit
import XCTest
@testable import MarkView

/// Documents of an unusual shape are still printed, never refused.
extension PDFExportTests {
    @MainActor static func checkUnusualShapes(in docs: URL, output: URL) async throws {
        // Documents of an unusual shape are still printed, never refused.
        let long = String(repeating: "A very long title that goes on and on ", count: 5)
        let shapes: [(String, String)] = [
            ("an empty file", ""),
            ("a file without headings", "Only a paragraph.\n\nAnother paragraph with **bold** text.\n"),
            ("a document that starts with a second-level heading", "## Part one\n\nText.\n\n## Part two\n\nMore text.\n"),
            ("a document with a very long title", "---\ntitle: \(long)\n---\n\nBody text.\n"),
            ("a title and nothing else", "# Only a title\n"),
            ("a document with a title of 700 characters", "# " + String(repeating: "Endless title ", count: 50) + "\n\nBody.\n"),
            ("a picture with an address that is not a URL", "# Pictures\n\n![broken](https://) and <img src=\"http://[::1\"> and ![none]()\n\nText after.\n"),
            ("a title in a folded front matter value", "---\ntitle: >-\n  A title written over\n  two lines\n---\n\nBody text.\n"),
            ("a table without a header row and a list of 80 items", "| a | b |\n|---|---|\n| 1 | 2 |\n\n" + (1...80).map { "- item \($0)" }.joined(separator: "\n") + "\n"),
        ]
        try await checkLongTitle(long, in: docs, output: output)
        for (name, source) in shapes {
            do {
                let (shaped, _) = try await make(chapter(source, in: docs, name: "shape.md"), folder: docs, roots: [docs])
                check(shaped.pageCount >= 1 && shaped.page(at: 0)!.bounds(for: .mediaBox).size == CGSize(width: 595, height: 842), "\(name) is printed", "\(shaped.pageCount) pages")
            } catch { check(false, "\(name) is printed", "\(error)") }
        }
    }

    @MainActor private static func checkLongTitle(_ long: String, in docs: URL, output: URL) async throws {
        // A very long title is set smaller so that it stays on the colour band (white text on the paper would be invisible).
        let (longTitled, _) = try await make(chapter("---\ntitle: \(long)\nsubtitle: A subtitle that also has to stay on the band\n---\n\nBody text.\n", in: docs, name: "long.md"), folder: docs, roots: [docs])
        try longTitled.dataRepresentation()?.write(to: output.appendingPathComponent("long-title.pdf"))
        let longRaster = raster(longTitled.page(at: 0)!)
        var whiteOnPaper = 0
        for y in stride(from: 430, to: 600, by: 1) { for x in 40..<560 where near(pixel(longRaster, x, y), 255, 255, 255, tolerance: 4) { whiteOnPaper += 1 } }
        check(whiteOnPaper == 0, "a very long title does not run out of the colour band", "\(whiteOnPaper) white pixels below the band")
        check(has(text(longTitled, page: 0), "A subtitle that also has to stay on the band"), "…and the subtitle is on the title page")
    }

    @MainActor static func checkRulesAndTitles(hostile: String, in docs: URL) async throws {
        let ruled = try await make(chapter("---\n\nIntro paragraph before the first rule.\n\n---\n\n# Next\n\nAfter.\n", in: docs, name: "ruled.md"), folder: docs, roots: [docs]).0
        check(fullText(ruled).contains("Intro paragraph before the first rule."), "a horizontal rule at the top of a file is not taken for front matter, and the text after it is printed", fullText(ruled))
        let folded = try await make(chapter("---\ntitle: >-\n  A title written over\n  two lines\n---\n\nBody text.\n", in: docs, name: "folded.md"), folder: docs, roots: [docs]).0
        check(text(folded, page: 0).contains("A title written over") && !text(folded, page: 0).contains(">-"), "a title written as a folded value is the title of the cover", text(folded, page: 0))
        let hiddenText = fullText(try await make(chapter(hostile, in: docs, name: "hostile2.md"), folder: docs, roots: [docs]).0)
        check(hiddenText.contains("HIDDEN") && hiddenText.contains("FIXED"), "text that only claims to be a formula is printed, not hidden", hiddenText)
    }
}
