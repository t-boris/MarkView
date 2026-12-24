import AppKit
import PDFKit
import XCTest
@testable import MarkView

/// Other languages, table captions, HTML pages and large documents.
extension PDFExportTests {
    @MainActor static func checkLanguages(in docs: URL, output: URL) async throws {
        // 4. A document in another language gets its words, and an HTML page prints like a document.
        try await checkRussianTitleAndContents(in: docs, output: output)
        try await checkRussianTextCanBeSearched(in: docs)
        try await checkTableCaptionsStayWithTheirTables(in: docs)
        checkDetectedLanguage()
        try await checkHTMLPage(in: docs)
    }

    @MainActor private static func checkRussianTitleAndContents(in docs: URL, output: URL) async throws {
        let russian = "---\ntitle: Квартальный обзор\ndate: 2026-11-07\n---\n\n" + (1...6).map { "## Раздел \($0)\n\nТекст раздела.\n\n" + String(repeating: "Длинный абзац о надёжности. ", count: 90) + "\n\n### Подраздел \($0)\n\n" + String(repeating: "Ещё текст. ", count: 150) + "\n" }.joined(separator: "\n")
        let (ru, _) = try await make(chapter(russian, in: docs, name: "ru.md"), folder: docs, roots: [docs])
        try ru.dataRepresentation()?.write(to: output.appendingPathComponent("russian.pdf"))
        check(has(text(ru, page: 0), "ДОКУМЕНТ") && text(ru, page: 0).contains("Квартальный обзор") && text(ru, page: 0).contains("2026"), "a Russian document has a Russian title page with its date", text(ru, page: 0))
        check(text(ru, page: 1).contains("Оглавление"), "…and a contents page in Russian", text(ru, page: 1))
    }

    @MainActor private static func checkRussianTextCanBeSearched(in docs: URL) async throws {
        // The text layer of the PDF must hold the letters that were typed: the system sans-serif font of macOS makes the PDF text layer hold
        // U+0138 instead of the Russian letter "к" (copying or searching "рынок" then finds nothing).
        let search = "---\ntitle: Рынок и конкуренты\nauthor: Контроль качества\n---\n\n" + (1...4).map { "## Рынок \($0): рисунок, контроль, карта\n\n" + String(repeating: "Текст рынка и конкурентов. ", count: 70) + "\n" }.joined(separator: "\n")
        let (searchable, _) = try await make(chapter(search, in: docs, name: "search.md"), folder: docs, roots: [docs])
        let searchableText = fullText(searchable)
        check(!searchableText.contains("\u{0138}"), "no page of a Russian document holds a Latin letter in place of a Russian one", String(searchableText.prefix(300)))
        check(text(searchable, page: 1).contains("Рынок 1: рисунок, контроль, карта") && text(searchable, page: 2).contains("Рынок и конкуренты"), "the contents and the running head can be searched for Russian words", text(searchable, page: 1))
    }

    @MainActor private static func checkTableCaptionsStayWithTheirTables(in docs: URL) async throws {
        // The caption of a table (a bold line of its own) is never left at the foot of a page with its table on the next one.
        let captions = (1...30).map { "## Part \($0)\n\n" + String(repeating: "Some text that fills the page a little. ", count: 12 + $0 * 3) + "\n\n**Table \($0) — Figures of part \($0)**\n\n| Item | Value |\n|---|---|\n" + (1...9).map { "| row \($0) | \($0 * 11) |" }.joined(separator: "\n") + "\n" }.joined(separator: "\n")
        let (captioned, _) = try await make(chapter(captions, in: docs, name: "captions.md"), folder: docs, roots: [docs])
        var stranded = 0
        for index in 1..<captioned.pageCount {
            let lines = text(captioned, page: index).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            // The last line of the page body is followed by the running foot ("date n / N"); the caption is the line before it.
            if let caption = lines.dropLast().last, caption.hasPrefix("Table ") && caption.contains("Figures of part") { stranded += 1 }
        }
        check(stranded == 0, "the caption of a table is not left alone at the foot of a page", "\(stranded) pages end with a caption")
    }

    @MainActor private static func checkDetectedLanguage() {
        // The language comes from the prose, not from English front matter, a table or the source of a diagram.
        let englishHeavy = "---\ntitle: Business Plan and Market Entry Strategy\nstatus: draft\n---\n\n| Item | Value |\n|---|---|\n| Document | Business plan version 1.0 |\n\n```mermaid\nflowchart LR\n  Revenue --> Margin --> Profit\n```\n\nРоссийский рынок праздников растёт быстрее, чем остальные сегменты услуг, и поставщики ищут новые каналы продаж.\n"
        check(BookPDFLabels.detectedLanguage(of: englishHeavy) == "ru", "the language of a Russian plan with English front matter, table and diagram is Russian", BookPDFLabels.detectedLanguage(of: englishHeavy))
        check(BookPDFLabels.detectedLanguage(of: "A short English sentence that is long enough to be detected as English text.") == "en", "…and English prose is English")
    }

    @MainActor private static func checkHTMLPage(in docs: URL) async throws {
        let page = "<h1>Insight</h1><p>A page that came as HTML.</p><h2>One</h2><p>First.</p>"
        let (insight, _) = try await make(chapter(page, in: docs, name: "insight.html", format: "html"), folder: docs, roots: [docs])
        check(fullText(insight).contains("A page that came as HTML.") && fullText(insight).contains("Insight"), "an HTML page is printed with the same title page and pages", fullText(insight))
    }

    @MainActor static func checkLargeDocument(in docs: URL) async throws {
        // Opt-in (PDF_EXPORT_LARGE=1): a large document with many diagrams, as in the BUG-105 report, must still be printed in reasonable time.
        if ProcessInfo.processInfo.environment["PDF_EXPORT_LARGE"] == "1" {
            var large = "# A large document\n\n"
            for section in 0..<120 {
                large += "## Section \(section)\n\nParagraph \(section) of the market entry plan, long enough to be a realistic block of prose. " + String(repeating: "More prose. ", count: 40) + "\n\n"
                large += "| Item | Owner | Value |\n|---|---|---|\n" + (0..<6).map { "| row \(section).\($0) | team \($0) | \($0 * 7) |" }.joined(separator: "\n") + "\n\n"
                large += "```mermaid\ngraph TD\n  A[Start] --> B{Choice}\n  B -->|yes| C[Done]\n  B -->|no| D[Retry]\n  D --> B\n```\n\n"
            }
            let begun = Date()
            let (big, _) = try await make(chapter(large, in: docs, name: "large.md"), folder: docs, roots: [docs])
            let seconds = Date().timeIntervalSince(begun)
            print("    large document: \(big.pageCount) pages, 120 diagrams, \(String(format: "%.1f", seconds)) s")
            check(seconds < 120 && big.pageCount > 100, "a document with 120 diagrams is printed within two minutes", "\(seconds) s, \(big.pageCount) pages")
        }
    }
}
