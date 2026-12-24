import Foundation
import NaturalLanguage
import UniformTypeIdentifiers
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// An immutable snapshot: exporting never saves or rewrites a source document.
struct BookPDFChapter: Identifiable, Codable, Sendable {
    var id: String
    var url: URL
    var path: String
    var title: String
    var format: String
    var text: String
    var original: String
}

struct BookPDFSelection: Identifiable {
    let id = UUID()
    let urls: [URL]
}

enum BookPDFError: LocalizedError {
    case invalid(String)
    var errorDescription: String? { if case .invalid(let message) = self { return message }; return nil }
}

enum BookPDFSource {
    struct Collection: Sendable {
        var chapters: [BookPDFChapter]
        var skipped: [String]
    }
    static let maximumBytes = 12 * 1024 * 1024
    static let maximumChapters = 1000
    private static let ignored = Set([".git", ProjectPaths.localFolderName, "node_modules", ".build", ".DS_Store"])
    private static let markdown = Set(["md", "markdown", "mdown", "mkd"])

    static func collect(_ urls: [URL], drafts: [String: String] = [:]) throws -> Collection {
        var collector = Collector(drafts: drafts)
        for url in urls { try collector.visit(url, base: url.deletingLastPathComponent(), explicit: true) }
        return collector.result
    }

    /// Walks the selection and reads every supported file once.
    private struct Collector {
        private(set) var result = Collection(chapters: [], skipped: [])
        private let canonicalDrafts: [String: String]
        private var seen = Set<String>()
        private var total = 0

        init(drafts: [String: String]) {
            canonicalDrafts = Dictionary(drafts.map { (URL(fileURLWithPath: $0.key).resolvingSymlinksInPath().path, $0.value) }, uniquingKeysWith: { _, latest in latest })
        }

        /// `explicit`: the person chose this file or folder, so it is not skipped silently.
        mutating func visit(_ input: URL, base: URL, explicit: Bool) throws {
            try Task.checkCancellation()
            var url = input.standardizedFileURL
            let initial = try url.resourceValues(forKeys: [.isSymbolicLinkKey])
            if initial.isSymbolicLink == true, !explicit { result.skipped.append(url.lastPathComponent + " (symbolic link)"); return }
            if initial.isSymbolicLink == true { url = url.resolvingSymlinksInPath() }
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            let canonical = url.resolvingSymlinksInPath().path
            guard seen.insert(canonical).inserted else { return }
            if values.isDirectory == true {
                try visitFolder(url, base: base)
                return
            }
            try addFile(url, byteCount: values.fileSize ?? 0, base: base, explicit: explicit)
        }

        private mutating func addFile(_ url: URL, byteCount: Int, base: URL, explicit: Bool) throws {
            guard result.chapters.count < maximumChapters else { throw BookPDFError.invalid("This selection exceeds 1,000 chapters. Choose fewer folders or files; nothing has been truncated.") }
            let path = url.path.hasPrefix(base.path + "/") ? String(url.path.dropFirst(base.path.count + 1)) : url.lastPathComponent
            if UTType(filenameExtension: url.pathExtension.lowercased())?.conforms(to: .image) == true {
                append(url, path: path, title: url.deletingPathExtension().lastPathComponent, format: "image", text: "")
                return
            }
            guard byteCount <= maximumBytes else {
                throw BookPDFError.invalid("\(url.lastPathComponent) exceeds the 12 MB text limit. Choose a smaller selection.")
            }
            guard let text = try text(of: url) else {
                if explicit { throw BookPDFError.invalid("\(url.lastPathComponent) is not a supported text document or image. Export Markdown, HTML, UTF-8/UTF-16 text, source code, CSV/TSV or images.") }
                result.skipped.append(path); return
            }
            try add(text, of: url, path: path)
        }

        private mutating func visitFolder(_ url: URL, base: URL) throws {
            let children = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            for child in children where !ignored.contains(child.lastPathComponent) { try visit(child, base: base, explicit: false) }
        }

        /// The unsaved draft of the file, else its contents; nil when they are not text.
        private func text(of url: URL) throws -> String? {
            let data = try Data(contentsOf: url)
            if let draft = canonicalDrafts[url.resolvingSymlinksInPath().path] { return draft }
            if data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]) { return String(data: data, encoding: .utf16) }
            return data.contains(0) ? nil : String(data: data, encoding: .utf8)
        }

        private mutating func add(_ text: String, of url: URL, path: String) throws {
            total += text.utf8.count
            guard total <= maximumBytes else { throw BookPDFError.invalid("The selected text exceeds 12 MB. Choose fewer files; nothing has been truncated.") }
            let ext = url.pathExtension.lowercased()
            let name = url.deletingPathExtension().lastPathComponent
            let title = markdown.contains(ext) ? markdownTitle(text) ?? name : name
            append(url, path: path, title: title, format: format(forExtension: ext), text: text)
        }

        private mutating func append(_ url: URL, path: String, title: String, format: String, text: String) {
            result.chapters.append(BookPDFChapter(id: "c" + String(result.chapters.count), url: url, path: path,
                title: title, format: format, text: text, original: text))
        }
    }

    private static func format(forExtension ext: String) -> String {
        if markdown.contains(ext) { return "markdown" }
        if ["html", "htm", "xhtml"].contains(ext) { return "html" }
        if ["csv", "tsv"].contains(ext) { return ext }
        if ["txt", "text", "rst", "org", "adoc", "asciidoc", "log"].contains(ext) { return "text" }
        return "code"
    }

    private static func markdownTitle(_ text: String) -> String? {
        var fence = false
        for line in text.components(separatedBy: .newlines) {
            if line.hasPrefix("```") || line.hasPrefix("~~~") { fence.toggle() }
            if !fence, line.hasPrefix("# ") { return String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
        }
        return nil
    }
}

struct BookPDFOptions: Sendable {
    var title = ""
    var author = ""
    var language = "document"
    /// 0 preserves the complete text; 50 targets half the prose, never a smaller font.
    var reduction = 0
    var theme = "paper"
    var paper = "a4"
    /// "book" prints chapters with a cover and contents; "document" prints one file as a document (title page from its front matter,
    /// contents only when it is long, running head with the section).
    var mode = "book"
    /// BCP 47 language code the dates on a title page are written in; empty uses the system language.
    var locale = ""
    var needsAI: Bool { reduction > 0 || language != "document" }
}

/// The fixed words of a printed book or document, by the language of its text. A language without a row asks the assistant (book) or uses English (document).
enum BookPDFLabels {
    struct Words { var contents, book, edition, document: String }
    /// The words used when a language has no row of its own.
    static let english = Words(contents: "Contents", book: "COLLECTED WRITINGS", edition: "A reader’s edition", document: "DOCUMENT")
    static let known: [String: Words] = [
        "en": english,
        "ru": Words(contents: "Оглавление", book: "СОБРАНИЕ ТЕКСТОВ", edition: "Книжное издание", document: "ДОКУМЕНТ"),
        "uk": Words(contents: "Зміст", book: "ЗІБРАННЯ ТЕКСТІВ", edition: "Книжкове видання", document: "ДОКУМЕНТ"),
        "de": Words(contents: "Inhalt", book: "GESAMMELTE TEXTE", edition: "Eine Leseausgabe", document: "DOKUMENT"),
        "fr": Words(contents: "Table des matières", book: "RECUEIL DE TEXTES", edition: "Édition de lecture", document: "DOCUMENT"),
        "es": Words(contents: "Contenido", book: "TEXTOS REUNIDOS", edition: "Edición de lectura", document: "DOCUMENTO"),
        "he": Words(contents: "תוכן עניינים", book: "אסופת כתבים", edition: "מהדורת קריאה", document: "מסמך"),
        "zh-Hans": Words(contents: "目录", book: "文集", edition: "阅读版", document: "文档"),
    ]
    static let languageCodes = ["English": "en", "Russian": "ru", "Ukrainian": "uk", "German": "de", "French": "fr", "Spanish": "es",
                                "Hebrew": "he", "Chinese (Simplified)": "zh-Hans"]

    /// The dominant language of `text` as a language code ("en" when it cannot be told).
    /// The language of the prose of `text`. Front matter, code blocks (diagram sources), table rows and short lines (labels, numbers,
    /// names) say little about it and in a business plan are mostly English words, so only the running text is looked at.
    static func detectedLanguage(of text: String) -> String {
        var sample = proseSample(of: text)
        if sample.isEmpty { sample = String(text.prefix(4000)) }
        return NLLanguageRecognizer.dominantLanguage(for: sample)?.rawValue ?? "en"
    }

    /// Up to about 20,000 characters of running text.
    private static func proseSample(of text: String) -> String {
        var sample = "", fenced = false
        for line in withoutFrontMatter(text) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { fenced.toggle(); continue }
            if fenced || trimmed.hasPrefix("|") || trimmed.count < 25 { continue }
            sample += trimmed + " "
            if sample.count >= 20_000 { break }
        }
        return sample
    }

    private static func withoutFrontMatter(_ text: String) -> ArraySlice<Substring> {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true)[...]
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else { return lines }
        return lines[(end + 1)...]
    }

    static func dictionary(_ words: Words) -> [String: String] {
        ["contents": words.contents, "book": words.book, "edition": words.edition, "document": words.document]
    }
}
