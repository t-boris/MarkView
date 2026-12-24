import XCTest
@testable import MarkView

/// Checks the PDF of a single document, made by the bundled PDF-book engine in its "document" mode, in real WebKit.
/// Runs in the app-hosted test target with the bundled PDF engine.
enum PDFExportTests {
    @MainActor static var failures = 0
    @MainActor static var checks = 0

    @MainActor static func check(_ ok: Bool, _ message: String, _ detail: @autoclosure () -> String = "") {
        checks += 1
        if !ok { failures += 1 }
        print("\(ok ? "ok  " : "FAIL") \(message)\(ok ? "" : " — " + String(detail().prefix(500)))")
    }

    // MARK: - Reading a PDF

    struct Pixel { var r: Double, g: Double, b: Double }


    // MARK: - Documents

    @MainActor static func run() async throws {
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("markview-pdf-export-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: output) }
        let sourceRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let fixtures = sourceRoot.appendingPathComponent("Tests/Fixtures/pdf-export", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        // The fixture and its pictures are copied, so a picture outside the allowed folder can be placed next to it.
        let docs = try copyShowcase(from: fixtures, into: output)
        let showcase = try String(contentsOf: docs.appendingPathComponent("showcase.md"), encoding: .utf8)

        try await checkShowcaseDocument(showcase, in: docs, output: output)
        try await checkStylesAndPaperSizes(showcase, in: docs, output: output)
        try await checkShortDocument(in: docs, output: output)
        let hostile = "# Hostile\n\n<span class=\"katex\" onclick=\"alert(1)\" style=\"background:url(http://example.com/x)\">x</span> <img class=\"katex\" src=\"x\" onerror=\"alert(2)\">\n\n"
            + "<span class=\"katex\" style=\"display:none\">HIDDEN</span> <span class=\"katex\" style=\"position:fixed;background:u\\72l(http://example.com/y)\">FIXED</span> <span class=\"katex\" style=\"background:image-set('http://example.com/z' 1x)\">SET</span> <span class=\"katex\" style=\"height:1em;vertical-align:-0.2em\">KEPT</span>\n"
        let (probe, probeOptions) = try await checkFormulas(in: docs, output: output)
        try await checkSanitizer(probe, options: probeOptions, hostile: hostile, in: docs)
        try checkPictureRule(in: docs)
        try await checkUnusualShapes(in: docs, output: output)
        try await checkRulesAndTitles(hostile: hostile, in: docs)
        try await checkLanguages(in: docs, output: output)
        try await checkLargeDocument(in: docs)
        print("PDFs kept in \(output.path)")
    }

    private static func copyShowcase(from fixtures: URL, into output: URL) throws -> URL {
        let work = output.appendingPathComponent("work", isDirectory: true)
        try? FileManager.default.removeItem(at: work)
        let docs = work.appendingPathComponent("docs", isDirectory: true)
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        for name in ["wide.png", "tall.png", "small.png", "showcase.md"] {
            try FileManager.default.copyItem(at: fixtures.appendingPathComponent(name), to: docs.appendingPathComponent(name))
        }
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("small.png"), to: work.appendingPathComponent("outside.png"))
        return docs
    }
}

final class PDFExportHostTests: XCTestCase {
    @MainActor func testDocumentExportInWebKit() async throws {
        try await PDFExportTests.run()
        print("PDF export hosted checks: \(PDFExportTests.checks)")
        XCTAssertEqual(PDFExportTests.failures, 0)
    }
}
