import XCTest
import MarkViewCore
@testable import MarkView

/// The assistant's side of the book rewrite: the passages and paragraphs of a chapter go to it `CLICompletion.sideBySide` at a time and
/// come back in their order, even when a later one answers first.
extension PDFExportHostTests {
    /// How many calls were with the scripted assistant at once, and how many it got.
    final class RewriteGauge: @unchecked Sendable { // unchecked Sendable: every field is read and written under `lock`.
        private let lock = NSLock()
        private var running = 0
        private var peakValue = 0
        private var callCount = 0
        func begin() { lock.lock(); running += 1; callCount += 1; peakValue = max(peakValue, running); lock.unlock() }
        func end() { lock.lock(); running -= 1; lock.unlock() }
        var peak: Int { lock.lock(); defer { lock.unlock() }; return peakValue }
        var calls: Int { lock.lock(); defer { lock.unlock() }; return callCount }
    }

    /// Installs an assistant that answers each passage with `transform` of it. Earlier passages answer later, so an answer put in
    /// the order the calls end would put the passages out of place.
    static func scriptAssistant(_ gauge: RewriteGauge, _ transform: @escaping @Sendable (String) -> String) {
        AIAssistantRunner.setTestRunner { request, _, _ in
            gauge.begin()
            defer { gauge.end() }
            // The label is "pdf-book:<pass>:<passage>:<attempt>".
            let passage = Int(request.label.split(separator: ":").dropFirst(2).first ?? "") ?? 0
            try await Task.sleep(nanoseconds: UInt64(max(1, 10 - passage)) * 15_000_000)
            let text = transform(request.prompt)
            return try CLICompletion.Result(text: text, structured: ["text": text], inputTokens: 1, outputTokens: 1, costUSD: nil)
        }
    }

    @MainActor func testBookRewriteTranslatesItsPassagesSideBySideInTheirOrder() async throws {
        let gauge = RewriteGauge()
        // Structural tokens are capitals already, so capitals keep them.
        Self.scriptAssistant(gauge) { $0.uppercased() }
        defer { AIAssistantRunner.setTestRunner(nil) }
        let texts = (1...5).map { String(repeating: "Paragraph \($0) words that need a translation. ", count: 140) }
        let html = texts.map { "<p>\($0)</p>" }.joined()
        let passages = BookPDFTransform.prepare(html).chunks.count
        XCTAssertGreaterThan(passages, 3, "the chapter is more passages than run at once")
        var steps: [String] = []
        let result = try await BookPDFAssistant.rewrite(html, to: .init(language: "German", reduction: 0),
                                                        session: .init(project: nil, slots: SideBySide.Slots(limit: CLICompletion.sideBySide))) { message, _ in steps.append(message) }
        XCTAssertEqual(result, texts.map { "<p>\($0.uppercased())</p>" }.joined(), "every passage comes back translated, in its place")
        XCTAssertEqual(gauge.calls, passages, "one call per passage")
        XCTAssertGreaterThan(gauge.peak, 1, "the passages are with the assistant at the same time")
        XCTAssertLessThanOrEqual(gauge.peak, CLICompletion.sideBySide, "never more than CLICompletion.sideBySide at once")
        XCTAssertEqual(steps.last, "Translating passage \(passages) of \(passages)…")
    }

    @MainActor func testBookChapterShortensItsParagraphsSideBySideInTheirPlaces() async throws {
        let gauge = RewriteGauge()
        // Shortening by half: every other word, every structural token kept.
        Self.scriptAssistant(gauge) { prompt in
            var keep = false
            return prompt.split(whereSeparator: \.isWhitespace).filter { word in
                if word.hasPrefix("MVBOOK_") { return true }
                keep.toggle()
                return keep
            }.joined(separator: " ")
        }
        defer { AIAssistantRunner.setTestRunner(nil) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("book-shorten-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let paragraphs = (1...6).map { n in (1...60).map { "p\(n)w\($0)" }.joined(separator: " ") }
        let chapter = PDFExportTests.chapter("# Chapter\n\n" + paragraphs.joined(separator: "\n\n") + "\n", in: folder)
        let entry = try XCTUnwrap(Bundle.main.url(forResource: "book", withExtension: "html", subdirectory: "Editor"))
        let renderer = try BookPDFRenderer(entry: entry)
        let prepared = try await renderer.prepare([chapter], options: BookPDFOptions())
        let html = try XCTUnwrap(prepared.html.first?.text)
        let before = try await renderer.prosePassages(chapter.id)
        XCTAssertEqual(before.count, paragraphs.count, "each paragraph is a passage")
        var steps: [String] = []
        try await BookPDFAssistant.rewriteChapter((id: chapter.id, text: html), renderer: renderer, to: .init(language: "document", reduction: 50),
                                                  session: .init(project: nil, slots: SideBySide.Slots(limit: CLICompletion.sideBySide))) { message, _ in
            steps.append(message)
        }
        let after = try await renderer.prosePassages(chapter.id)
        let expected = paragraphs.map { paragraph in
            paragraph.split(separator: " ").enumerated().filter { $0.offset.isMultiple(of: 2) }.map(\.element).joined(separator: " ")
        }
        XCTAssertEqual(after.map { $0.html.trimmingCharacters(in: .whitespacesAndNewlines) }, expected,
                       "each paragraph is shortened in its own place")
        XCTAssertEqual(gauge.calls, paragraphs.count, "one call per paragraph")
        XCTAssertGreaterThan(gauge.peak, 1, "the paragraphs are with the assistant at the same time")
        XCTAssertLessThanOrEqual(gauge.peak, CLICompletion.sideBySide, "never more than CLICompletion.sideBySide at once")
        XCTAssertEqual(steps.last, "Shortening paragraph \(paragraphs.count) of \(paragraphs.count)…")
    }

    /// When the calls of a book export start and end, by label kind.
    final class ExportTimes: @unchecked Sendable { // unchecked Sendable: every field is read and written under `lock`.
        private let lock = NSLock()
        private var started: [String: Date] = [:]
        private var lastPassageEnd = Date.distantPast
        func start(_ kind: String) { lock.lock(); started[kind] = started[kind] ?? Date(); lock.unlock() }
        func passageEnded() { lock.lock(); lastPassageEnd = max(lastPassageEnd, Date()); lock.unlock() }
        func startedBeforeTheLastPassageEnded(_ kind: String) -> Bool {
            lock.lock(); defer { lock.unlock() }
            return started[kind].map { $0 < lastPassageEnd } ?? false
        }
    }

    /// The cover title and the labels are translated from the options alone: their calls start while the chapters are still with the
    /// assistant, not after them, through the model's own export.
    @MainActor func testBookExportTranslatesTheTitleAndLabelsWhileTheChaptersAreRewritten() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("book-export-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let chapterFile = folder.appendingPathComponent("01-notes.md")
        try "# Notes\n\nA field guide needs short, clear chapters.\n\nEvery chapter is translated before it is printed.\n"
            .write(to: chapterFile, atomically: true, encoding: .utf8)
        let times = ExportTimes()
        AIAssistantRunner.setTestRunner { request, _, _ in
            switch request.label {
            case "pdf-book:cover-title":
                times.start("title")
                return try CLICompletion.Result(text: "", structured: ["text": "FIELD NOTES"], inputTokens: 1, outputTokens: 1, costUSD: nil)
            case "pdf-book:labels":
                times.start("labels")
                let labels = ["contents": "CONTENTS", "book": "BOOK", "edition": "EDITION"]
                return try CLICompletion.Result(text: "", structured: labels, inputTokens: 1, outputTokens: 1, costUSD: nil)
            default:
                defer { times.passageEnded() }
                try await Task.sleep(nanoseconds: 200_000_000)
                let text = request.prompt.uppercased()
                return try CLICompletion.Result(text: text, structured: ["text": text], inputTokens: 1, outputTokens: 1, costUSD: nil)
            }
        }
        defer { AIAssistantRunner.setTestRunner(nil) }
        let model = BookPDFExportModel(project: folder, drafts: [:], database: nil)
        model.add([chapterFile])
        for _ in 0..<500 where model.isBusy || model.chapters.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(model.chapters.count, 1)
        model.options.title = "Field Notes"
        model.options.language = "Klingon"
        let output = folder.appendingPathComponent("book.pdf")
        model.export(to: output)
        for _ in 0..<6000 where model.isBusy { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertNil(model.error)
        XCTAssertEqual(model.savedURL, output)
        XCTAssertTrue(times.startedBeforeTheLastPassageEnded("title"), "the title is with the assistant while a chapter still is")
        XCTAssertTrue(times.startedBeforeTheLastPassageEnded("labels"), "the labels are with the assistant while a chapter still is")
    }

    /// Counts the passage calls of an export with the assistant at once.
    final class PassageGauge: @unchecked Sendable { // unchecked Sendable: every field is read and written under `lock`.
        private let lock = NSLock()
        private var running = 0
        private(set) var peak = 0
        private(set) var calls = 0
        func begin() { lock.lock(); running += 1; calls += 1; peak = max(peak, running); lock.unlock() }
        func end() { lock.lock(); running -= 1; lock.unlock() }
    }

    /// Short chapters of one passage each are translated side by side: the export's slots keep `CLICompletion.sideBySide` passage
    /// calls going across chapters instead of one chapter at a time.
    @MainActor func testBookExportRewritesShortChaptersSideBySide() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("book-chapters-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = try (1...4).map { n -> URL in
            let url = folder.appendingPathComponent(String(format: "%02d-chapter.md", n))
            try "# Chapter \(n)\n\nChapter \(n) is short enough to be one passage.\n".write(to: url, atomically: true, encoding: .utf8)
            return url
        }
        let gauge = PassageGauge()
        AIAssistantRunner.setTestRunner { request, _, _ in
            switch request.label {
            case "pdf-book:cover-title":
                return try CLICompletion.Result(text: "", structured: ["text": "NOTES"], inputTokens: 1, outputTokens: 1, costUSD: nil)
            case "pdf-book:labels":
                let labels = ["contents": "CONTENTS", "book": "BOOK", "edition": "EDITION"]
                return try CLICompletion.Result(text: "", structured: labels, inputTokens: 1, outputTokens: 1, costUSD: nil)
            default:
                gauge.begin()
                defer { gauge.end() }
                try await Task.sleep(nanoseconds: 250_000_000)
                let text = request.prompt.uppercased()
                return try CLICompletion.Result(text: text, structured: ["text": text], inputTokens: 1, outputTokens: 1, costUSD: nil)
            }
        }
        defer { AIAssistantRunner.setTestRunner(nil) }
        let model = BookPDFExportModel(project: folder, drafts: [:], database: nil)
        model.add(files)
        for _ in 0..<500 where model.isBusy || model.chapters.count < files.count { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(model.chapters.count, files.count)
        model.options.title = "Notes"
        model.options.language = "Klingon"
        let output = folder.appendingPathComponent("book.pdf")
        model.export(to: output)
        for _ in 0..<6000 where model.isBusy { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertNil(model.error)
        XCTAssertEqual(model.savedURL, output)
        XCTAssertEqual(gauge.calls, files.count, "one passage per chapter")
        XCTAssertEqual(gauge.peak, CLICompletion.sideBySide, "the chapters' passages run CLICompletion.sideBySide at a time across chapters")
    }
}
