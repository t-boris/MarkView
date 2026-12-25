import AppKit
import MarkViewCore
import NaturalLanguage

/// How far each chapter of an export has come, for the one progress bar while the chapters are rewritten side by side.
@MainActor
private final class ChapterProgress {
    var fractions: [Double]
    init(count: Int) { fractions = Array(repeating: 0, count: count) }
}

@MainActor
final class BookPDFExportModel: ObservableObject {
    @Published var chapters: [BookPDFChapter] = []
    @Published var options = BookPDFOptions()
    @Published var customLanguage = ""
    @Published private(set) var isBusy = false
    @Published private(set) var status = "Choose files or folders for your book."
    @Published private(set) var progress = 0.0
    @Published private(set) var warnings: [String] = []
    @Published private(set) var error: String?
    @Published private(set) var savedURL: URL?
    private var task: Task<Void, Never>?
    private var renderer: BookPDFRenderer?
    private let project: URL?
    private let drafts: [String: String]
    private let database: SemanticDatabase?

    init(project: URL?, drafts: [String: String], database: SemanticDatabase?) {
        self.project = project; self.drafts = drafts; self.database = database
    }

    func chooseSources() {
        let panel = NSOpenPanel(); panel.canChooseFiles = true; panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true; panel.prompt = "Add to Book"
        panel.begin { [weak self] response in if response == .OK { self?.add(panel.urls) } }
    }

    func add(_ urls: [URL]) {
        guard !isBusy, !urls.isEmpty else { return }
        isBusy = true; error = nil; savedURL = nil; status = "Reading selected files and folders…"
        let drafts = drafts
        task = Task {
            defer { isBusy = false; task = nil }
            do {
                let reading = Task.detached { try BookPDFSource.collect(urls, drafts: drafts) }
                let collection = try await withTaskCancellationHandler { try await reading.value } onCancel: { reading.cancel() }
                try Task.checkCancellation()
                var known = Set(chapters.map { $0.url.resolvingSymlinksInPath().path })
                var combined = chapters
                for var chapter in collection.chapters where known.insert(chapter.url.resolvingSymlinksInPath().path).inserted {
                    chapter.id = "c" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
                    combined.append(chapter)
                }
                guard combined.count <= BookPDFSource.maximumChapters,
                      combined.reduce(0, { $0 + $1.text.utf8.count }) <= BookPDFSource.maximumBytes else {
                    throw BookPDFError.invalid("The combined book exceeds 1,000 chapters or 12 MB of text. Remove some chapters before adding more; the existing selection was preserved.")
                }
                chapters = combined
                warnings += collection.skipped.map { "Skipped unsupported file or symbolic link: " + $0 }
                if options.title.isEmpty { options.title = chapters.count == 1 ? chapters[0].title : project?.lastPathComponent ?? "Collected writings" }
                status = chapters.isEmpty ? "No supported documents in this selection." : "\(chapters.count) chapters ready. Arrange them in reading order."
            } catch { self.error = Task.isCancelled ? nil : error.localizedDescription; status = Task.isCancelled ? "Stopped reading sources." : "Could not read the selection." }
        }
    }

    func move(_ id: String, by offset: Int) {
        guard !isBusy, let i = chapters.firstIndex(where: { $0.id == id }), chapters.indices.contains(i + offset) else { return }
        chapters.swapAt(i, i + offset); edited()
    }
    func remove(_ id: String) { guard !isBusy else { return }; chapters.removeAll { $0.id == id }; edited() }
    private func edited() {
        savedURL = nil; error = nil; progress = 0
        status = chapters.isEmpty ? "Choose files or folders for your book." : "\(chapters.count) chapters ready. Arrange them in reading order."
    }

    func export() {
        guard !isBusy, !chapters.isEmpty, !options.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let panel = NSSavePanel(); panel.allowedContentTypes = [.pdf]; panel.canCreateDirectories = true
        panel.nameFieldStringValue = options.title.replacingOccurrences(of: "/", with: "-") + ".pdf"
        panel.begin { [weak self] response in if response == .OK, let url = panel.url { self?.export(to: url) } }
    }

    func export(to url: URL) {
        guard !isBusy else { return }
        let chapters = chapters
        var options = options
        if options.language == "custom" {
            options.language = customLanguage.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !options.language.isEmpty else { error = "Enter a language name."; return }
        }
        isBusy = true; error = nil; savedURL = nil; progress = 0; status = "Preparing chapters and illustrations…"
        // The export's own copy: the title and labels calls read it while the chapters are rewritten.
        let export = Export(chapters: chapters, options: options, destination: url)
        task = Task {
            defer { isBusy = false; renderer = nil; task = nil }
            do {
                let assumed = AssumptionCollector()
                try await AssumptionCollector.$current.withValue(assumed) { try await run(export) }
                warnings += assumed.take().flatMap(\.assumptions).map { "Assumption taken without an answer: " + $0 }
            } catch {
                self.error = Task.isCancelled ? nil : error.localizedDescription
                status = Task.isCancelled ? "Export stopped. Source documents were preserved." : "The book could not be exported."
            }
        }
    }

    /// One export as the person asked for it.
    private struct Export: Sendable {
        let chapters: [BookPDFChapter]
        let options: BookPDFOptions
        let destination: URL
    }

    private func run(_ export: Export) async throws {
        let options = export.options
        // The cover title and the labels need only the options and the chapters' text: their calls run while the chapters
        // are prepared and rewritten.
        async let coverTitle = translatedTitle(options: options)
        async let labelsCall = bookLabels(options: options, chapters: export.chapters)
        let renderer = try BookPDFRenderer(); self.renderer = renderer
        let prepared = try await renderer.prepare(export.chapters, options: options)
        let originalWords = try await renderer.proseWords()
        if options.needsAI { try await rewrite(prepared.html, renderer: renderer, options: options) }
        var renderedOptions = options
        if let title = try await coverTitle { renderedOptions.title = title }
        let finalWords = try await renderer.proseWords()
        let labels = try await labelsCall
        status = "Typesetting the cover, contents, tables and chapters…"; progress = 0.68
        let output = try await renderer.render(options: renderedOptions, labels: labels) { [weak self] page, count in
            self?.status = "Rendering page \(page) of \(count)…"; self?.progress = 0.7 + 0.29 * Double(page) / Double(count)
        }
        try Task.checkCancellation(); status = "Saving the PDF book…"
        let url = export.destination
        try await Task.detached { try output.data.write(to: url, options: .atomic) }.value
        warnings += output.warnings; savedURL = url; progress = 1
        status = "Saved \(output.pages) pages · \(ByteCountFormatter.string(fromByteCount: Int64(output.data.count), countStyle: .file))"
        if options.reduction > 0, originalWords > 0 { status += " · Prose: \(Int((Double(finalWords) / Double(originalWords) * 100).rounded()))% retained" }
    }

    /// No chapter reads another's answer: the chapters are rewritten side by side, and every passage call of the book
    /// holds one of the export's slots, so `CLICompletion.sideBySide` calls run in all however short the chapters are.
    private func rewrite(_ chapterTexts: [(id: String, text: String)], renderer: BookPDFRenderer, options: BookPDFOptions) async throws {
        let database = database
        let session = BookPDFAssistant.Session(project: project, slots: SideBySide.Slots(limit: CLICompletion.sideBySide),
                                               usage: { $0.record(in: database) })
        let change = BookPDFAssistant.Transformation(language: options.language, reduction: options.reduction)
        let count = chapterTexts.count
        let board = ChapterProgress(count: count)
        _ = try await SideBySide.map(Array(chapterTexts.indices), limit: CLICompletion.sideBySide, work: { @MainActor [self] index in
            try await BookPDFAssistant.rewriteChapter(chapterTexts[index], renderer: renderer, to: change, session: session) { message, fraction in
                board.fractions[index] = fraction
                status = "Chapter \(index + 1) of \(count) · " + message
                progress = 0.1 + 0.55 * board.fractions.reduce(0, +) / Double(count)
            }
        })
    }

    func cancel() { if isBusy { status = "Stopping export…" }; task?.cancel(); renderer?.cancel() }

    /// The book title in the export's language; nil when the book keeps the language of its documents.
    private func translatedTitle(options: BookPDFOptions) async throws -> String? {
        guard options.language != "document" else { return nil }
        var request = CLICompletion.Request(project: project, prompt: options.title,
            systemPrompt: "Translate this book title into \(options.language). Preserve proper names and identifiers. Return JSON with only the text field; do not add commentary.",
            jsonSchema: BookPDFTransform.schema)
        request.label = "pdf-book:cover-title"; request.effort = "low"
        let (title, _) = try await AIOperation<CLICompletion.Request, String>(
            name: "pdf-book:cover-title",
            parse: { result in
                guard let title = (result.structured as? [String: Any])?["text"] as? String,
                      !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw BookPDFError.invalid("The book title could not be translated.") }
                return title
            },
            onResult: { [database] result in result.record(in: database) }).execute(request)
        return title
    }

    private func bookLabels(options: BookPDFOptions, chapters: [BookPDFChapter]) async throws -> [String: String] {
        let language = options.language == "document" ? BookPDFLabels.detectedLanguage(of: chapters.map(\.text).joined(separator: "\n"))
            : BookPDFLabels.languageCodes[options.language] ?? options.language
        if let words = BookPDFLabels.known[language] { return BookPDFLabels.dictionary(words) }
        if options.language == "document", let words = BookPDFLabels.known["en"] { return BookPDFLabels.dictionary(words) }
        let schema: [String: Any] = ["type":"object", "properties":["contents":["type":"string"], "book":["type":"string"], "edition":["type":"string"]], "required":["contents","book","edition"]]
        var request = CLICompletion.Request(project: project, prompt: "Translate these three book labels into \(options.language): contents = Contents; book = Collected writings; edition = A reader’s edition. Return JSON only.", jsonSchema: schema)
        request.label = "pdf-book:labels"; request.effort = "low"
        let (labels, _) = try await AIOperation<CLICompletion.Request, [String: String]>(
            name: "pdf-book:labels",
            parse: { result in
                guard let labels = result.structured as? [String: String], ["contents","book","edition"].allSatisfy({ !(labels[$0] ?? "").isEmpty }) else { throw BookPDFError.invalid("Book labels could not be translated.") }
                return labels
            },
            onResult: { [database] result in result.record(in: database) }).execute(request)
        return labels
    }
}
