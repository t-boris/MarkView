import AppKit
import WebKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif
import PDFKit
import ImageIO
import UniformTypeIdentifiers

/// WebKit returns values on the main actor; the continuation and its consumer remain on that actor.
// unchecked Sendable: the wrapped WebKit value is never accessed outside the main actor.
private struct BookPDFWebValue: @unchecked Sendable {
    @MainActor let value: Any

    @MainActor init(value: Any) { self.value = value }
}

/// Owns one isolated renderer per export, including its navigation lifetime. JavaScript
/// typesets real pages; PDFKit assembles them and adds portable links and a bookmark tree.
@MainActor
final class BookPDFRenderer: NSObject, WKNavigationDelegate {
    let webView: WKWebView
    private let entry: URL
    private var navigation: CheckedContinuation<Void, Error>?
    private var navigationTimeout: Task<Void, Never>?
    private var operations: [UUID: () -> Void] = [:]

    init(entry: URL? = nil) throws {
        guard let entry = entry ?? Bundle.main.url(forResource: "book", withExtension: "html", subdirectory: "Editor") else {
            throw BookPDFError.invalid("The book renderer is missing from the application. Reinstall MarkView.")
        }
        self.entry = entry
        webView = WebHost.makeWebView(frame: CGRect(x: 0, y: 0, width: 595, height: 842),
                                      configuration: WebHost.makeConfiguration(dataStore: .nonPersistent))
        super.init(); webView.navigationDelegate = self
    }

    struct Prepared {
        var html: [(id: String, text: String)]
    }

    /// `allowFile` limits which local files a picture may be read from (nil: any). A document that refers to a picture that cannot be
    /// read is still printed, with a note in its place; a book stops, as its pictures were chosen by the person who exports it.
    func prepare(_ chapters: [BookPDFChapter], options: BookPDFOptions, allowFile: (@Sendable (URL) -> Bool)? = nil) async throws -> Prepared {
        try await load()
        let values = chapters.map { ["id": $0.id, "url": $0.url.absoluteString, "path": $0.path,
                                     "title": $0.title, "format": $0.format, "text": $0.text] }
        let settings: [String: Any] = ["title": options.title, "author": options.author, "paper": options.paper, "theme": options.theme,
                                       "mode": options.mode, "locale": options.locale]
        let result = try await call("return await BookPDF.prepare(chapters, options)", ["chapters": values, "options": settings]) as? [String: Any]
        let requests = result?["assets"] as? [[String: String]] ?? []
        var images: [String: String] = [:]
        var bytes = 0
        for request in requests {
            try Task.checkCancellation()
            guard let id = request["id"], let raw = request["url"], let url = URL(string: raw) else { throw BookPDFError.invalid("An illustration has an invalid URL.") }
            let reading = Task.detached { try await BookPDFImage.dataURL(url, allowFile: allowFile) }
            let value: String
            do { value = try await withTaskCancellationHandler { try await reading.value } onCancel: { reading.cancel() } }
            catch {
                if options.mode == "document", !Task.isCancelled, !(error is CancellationError) { images[id] = ""; continue }
                throw error
            }
            bytes += value.utf8.count
            guard bytes <= 96 * 1024 * 1024 else { throw BookPDFError.invalid("Illustrations exceed the book's 96 MB image limit. Use smaller originals.") }
            images[id] = value
        }
        let rows = try await call("return await BookPDF.assets(images)", ["images": images]) as? [[String: String]] ?? []
        guard rows.count == chapters.count else { throw BookPDFError.invalid("Some selected documents were not rendered.") }
        return Prepared(html: try rows.map {
            guard let id = $0["id"], let html = $0["html"] else { throw BookPDFError.invalid("Invalid rendered chapter.") }
            return (id, html)
        })
    }

    func setChapter(_ id: String, html: String) async throws {
        _ = try await call("BookPDF.setChapter(id, html); return true", ["id": id, "html": html])
    }

    func proseWords() async throws -> Int { (try await call("return BookPDF.proseWords()") as? NSNumber)?.intValue ?? 0 }

    func prosePassages(_ id: String) async throws -> [(id: String, html: String)] {
        let values = try await call("return BookPDF.prosePassages(id)", ["id": id]) as? [[String: String]] ?? []
        return try values.map {
            guard let id = $0["id"], let html = $0["html"] else { throw BookPDFError.invalid("Invalid prose passage.") }
            return (id, html)
        }
    }

    func setPassage(chapter: String, id: String, html: String) async throws {
        _ = try await call("BookPDF.setPassage(chapter, id, html); return true", ["chapter": chapter, "id": id, "html": html])
    }

    struct Result {
        var data: Data
        var pages: Int
        var warnings: [String]
    }

    func render(options: BookPDFOptions, labels: [String: String], progress: (Int, Int) -> Void) async throws -> Result {
        // A document takes its title from its own text while it is prepared.
        if options.mode != "document" { _ = try await call("BookPDF.title(title); return true", ["title": options.title]) }
        guard let layout = try await call("return await BookPDF.layout(labels)", ["labels": labels]) as? [String: Any],
              let width = layout["width"] as? Double, let height = layout["height"] as? Double,
              let count = layout["count"] as? Int, (1...2000).contains(count) else {
            throw BookPDFError.invalid("The book could not be paginated.")
        }
        webView.setFrameSize(CGSize(width: width, height: height))
        let pdf = try await printPages(count, size: CGSize(width: width, height: height), progress: progress)
        BookPDFAssembly.finish(pdf, layout: layout, pageHeight: height, options: options)
        guard let data = pdf.dataRepresentation() else { throw BookPDFError.invalid("The PDF could not be assembled.") }
        return Result(data: data, pages: count, warnings: layout["warnings"] as? [String] ?? [])
    }

    /// Prints the laid-out pages one by one, so no page boundary cuts what the page typeset.
    private func printPages(_ count: Int, size: CGSize, progress: (Int, Int) -> Void) async throws -> PDFDocument {
        let pdf = PDFDocument()
        for index in 0..<count {
            try Task.checkCancellation()
            progress(index + 1, count)
            let configuration = WKPDFConfiguration()
            configuration.rect = CGRect(x: 0, y: Double(index) * size.height, width: size.width, height: size.height)
            let data: Data = try await perform { completion in webView.createPDF(configuration: configuration, completionHandler: completion) }
            guard let page = PDFDocument(data: data)?.page(at: 0) else { throw BookPDFError.invalid("Page \(index + 1) could not be rendered.") }
            // WebKit's internal file:// links are not portable after assembling separate pages.
            for annotation in page.annotations { page.removeAnnotation(annotation) }
            pdf.insert(page, at: pdf.pageCount)
        }
        return pdf
    }

    func cancel() {
        let waiting = Array(operations.values); operations.removeAll()
        waiting.forEach { $0() }
        webView.stopLoading()
        finishNavigation(.failure(CancellationError()))
        webView.loadHTMLString("", baseURL: nil)
    }

    private func call(_ script: String, _ arguments: [String: Any] = [:]) async throws -> Any? {
        try Task.checkCancellation()
        do {
            return try await evaluate(script, arguments).value
        } catch {
            throw Self.readable(error)
        }
    }

    private func evaluate(_ script: String, _ arguments: [String: Any]) async throws -> BookPDFWebValue {
        try await perform { completion in
            webView.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page) { result in
                completion(result.map { BookPDFWebValue(value: $0) })
            }
        }
    }

    /// A script exception with the page's own message; any other error as it is.
    private static func readable(_ error: Error) -> Error {
        let failure = error as NSError
        guard failure.domain == WKError.errorDomain,
              failure.code == WKError.javaScriptExceptionOccurred.rawValue,
              let detail = failure.userInfo["WKJavaScriptExceptionMessage"] as? String, !detail.isEmpty else { return error }
        return BookPDFError.invalid("The book could not be rendered: \(detail)")
    }

    /// WebKit does not reliably resume its async-JavaScript completion when navigation destroys
    /// a pending Promise. Own each continuation and retire it exactly once on cancellation.
    private func perform<T: Sendable>(_ start: (@escaping @MainActor @Sendable (Swift.Result<T, Error>) -> Void) -> Void) async throws -> T {
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                own(continuation, as: id, start)
            }
        } onCancel: { Task { @MainActor [weak self] in self?.retire(id) } }
    }

    private func own<T: Sendable>(_ continuation: CheckedContinuation<T, Error>, as id: UUID,
                                  _ start: (@escaping @MainActor @Sendable (Swift.Result<T, Error>) -> Void) -> Void) {
        guard !Task.isCancelled else { continuation.resume(throwing: CancellationError()); return }
        operations[id] = { continuation.resume(throwing: CancellationError()) }
        start { [weak self] result in
            guard self?.operations.removeValue(forKey: id) != nil else { return }
            continuation.resume(with: result)
        }
    }

    private func retire(_ id: UUID) {
        operations.removeValue(forKey: id)?()
    }

    private func load() async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                startLoading(continuation)
            }
        } onCancel: { Task { @MainActor [weak self] in self?.cancel() } }
    }

    private func startLoading(_ continuation: CheckedContinuation<Void, Error>) {
        navigation = continuation
        navigationTimeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            guard !Task.isCancelled else { return }
            self?.finishNavigation(.failure(BookPDFError.invalid("The book renderer did not load within 30 seconds.")))
        }
        webView.loadFileURL(entry, allowingReadAccessTo: entry.deletingLastPathComponent())
    }

    private func finishNavigation(_ result: Swift.Result<Void, Error>) {
        let waiting = navigation; navigation = nil
        navigationTimeout?.cancel(); navigationTimeout = nil
        waiting?.resume(with: result)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finishNavigation(.success(())) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finishNavigation(.failure(error)) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finishNavigation(.failure(error)) }
}

/// What the printed pages do not carry by themselves: the links, the bookmarks and the document's properties, taken from the
/// layout the page reported.
@MainActor
private enum BookPDFAssembly {
    static func finish(_ pdf: PDFDocument, layout: [String: Any], pageHeight: Double, options: BookPDFOptions) {
        let destinations = destinations(layout, in: pdf, pageHeight: pageHeight)
        addLinks(layout, to: pdf, destinations: destinations, pageHeight: pageHeight)
        pdf.outlineRoot = outline(layout, destinations: destinations)
        describe(pdf, layout: layout, options: options)
    }

    private static func destinations(_ layout: [String: Any], in pdf: PDFDocument, pageHeight: Double) -> [String: PDFDestination] {
        var destinations: [String: PDFDestination] = [:]
        for value in layout["destinations"] as? [[String: Any]] ?? [] {
            guard let id = value["id"] as? String, let index = value["page"] as? Int,
                  let x = value["x"] as? Double, let y = value["y"] as? Double, let page = pdf.page(at: index) else { continue }
            destinations[id] = PDFDestination(page: page, at: NSPoint(x: x, y: pageHeight - y))
        }
        return destinations
    }

    private static func addLinks(_ layout: [String: Any], to pdf: PDFDocument, destinations: [String: PDFDestination], pageHeight: Double) {
        for link in layout["links"] as? [[String: Any]] ?? [] {
            guard let index = link["page"] as? Int, let page = pdf.page(at: index),
                  let bounds = bounds(of: link, pageHeight: pageHeight),
                  let action = action(of: link, destinations: destinations) else { continue }
            let annotation = PDFAnnotation(bounds: bounds, forType: .link, withProperties: nil)
            annotation.action = action
            annotation.border = PDFBorder(); annotation.border?.lineWidth = 0
            page.addAnnotation(annotation)
        }
    }

    private static func bounds(of link: [String: Any], pageHeight: Double) -> NSRect? {
        guard let x = link["x"] as? Double, let y = link["y"] as? Double,
              let w = link["w"] as? Double, let h = link["h"] as? Double else { return nil }
        return NSRect(x: x, y: pageHeight - y - h, width: w, height: h)
    }

    /// A link inside the book, or to a web, mail or phone address; anything else is not linked.
    private static func action(of link: [String: Any], destinations: [String: PDFDestination]) -> PDFAction? {
        if let id = link["target"] as? String, let destination = destinations[id] { return PDFActionGoTo(destination: destination) }
        if let raw = link["url"] as? String, let url = URL(string: raw), ["https", "http", "mailto", "tel"].contains(url.scheme?.lowercased() ?? "") {
            return PDFActionURL(url: url)
        }
        return nil
    }

    private static func outline(_ layout: [String: Any], destinations: [String: PDFDestination]) -> PDFOutline {
        let root = PDFOutline()
        var stack: [(Int, PDFOutline)] = [(0, root)]
        for entry in layout["outline"] as? [[String: Any]] ?? [] {
            guard let id = entry["id"] as? String, let title = entry["title"] as? String,
                  let level = entry["level"] as? Int, let destination = destinations[id] else { continue }
            while let last = stack.last, last.0 >= level { stack.removeLast() }
            let item = PDFOutline(); item.label = title; item.destination = destination
            let parent = stack.last?.1 ?? root; parent.insertChild(item, at: parent.numberOfChildren); stack.append((level, item))
        }
        return root
    }

    private static func describe(_ pdf: PDFDocument, layout: [String: Any], options: BookPDFOptions) {
        let title = layout["title"] as? String ?? options.title
        let author = layout["author"] as? String ?? options.author
        pdf.documentAttributes = [PDFDocumentAttribute.titleAttribute: title,
                                  PDFDocumentAttribute.authorAttribute: author,
                                  PDFDocumentAttribute.creatorAttribute: "MarkView",
                                  PDFDocumentAttribute.subjectAttribute: options.mode == "document" ? "Document" : "Book · \(options.language)"]
    }
}

/// One illustration as a data URL the page can embed: read within its limits, SVG kept as it is, a bitmap reduced to PNG.
private enum BookPDFImage {
    private static let byteLimit = 24 * 1024 * 1024

    static func dataURL(_ url: URL, allowFile: (@Sendable (URL) -> Bool)?) async throws -> String {
        let data: Data
        if url.scheme == "data" {
            data = try inline(url)
        } else if url.isFileURL {
            data = try file(url, allowFile: allowFile)
        } else {
            data = try await download(url)
        }
        return try embedded(data, from: url)
    }

    private static func inline(_ url: URL) throws -> Data {
        guard url.absoluteString.hasPrefix("data:image/"), let comma = url.absoluteString.firstIndex(of: ",") else { throw BookPDFError.invalid("Only image data URLs can be embedded.") }
        let payload = String(url.absoluteString[url.absoluteString.index(after: comma)...])
        guard let decoded = Data(base64Encoded: payload), decoded.count <= byteLimit else { throw BookPDFError.invalid("An inline illustration is invalid or too large.") }
        return decoded
    }

    private static func file(_ url: URL, allowFile: (@Sendable (URL) -> Bool)?) throws -> Data {
        guard allowFile?(url) ?? true else { throw BookPDFError.invalid("Illustration \(url.lastPathComponent) is outside the folders this document may use.") }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= byteLimit else { throw BookPDFError.invalid("Illustration \(url.lastPathComponent) exceeds 24 MB.") }
        return try Data(contentsOf: url)
    }

    private static func download(_ url: URL) async throws -> Data {
        guard ["https", "http"].contains(url.scheme?.lowercased() ?? "") else { throw BookPDFError.invalid("An illustration uses an unsupported URL scheme.") }
        let config = URLSessionConfiguration.ephemeral; config.timeoutIntervalForResource = 30; config.httpShouldSetCookies = false
        let session = URLSession(configuration: config); defer { session.invalidateAndCancel() }
        let (temporary, response) = try await session.download(from: url)
        defer { discard(temporary) }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              (try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= byteLimit else { throw BookPDFError.invalid("Illustration \(url.lastPathComponent) could not be downloaded or exceeds 24 MB.") }
        return try Data(contentsOf: temporary)
    }

    private static func discard(_ temporary: URL) {
        do {
            try FileManager.default.removeItem(at: temporary)
        } catch {
            // The picture is already read; the system clears its temporary folder later.
            AppLog.app.debug("Book PDF: a downloaded illustration stays in the temporary folder: \(error.localizedDescription)")
        }
    }

    private static func embedded(_ data: Data, from url: URL) throws -> String {
        if let text = String(data: data, encoding: .utf8), text.range(of: "<svg", options: .caseInsensitive) != nil {
            return "data:image/svg+xml;base64," + data.base64EncodedString()
        }
        return "data:image/png;base64," + (try png(data, from: url)).base64EncodedString()
    }

    private static func png(_ data: Data, from url: URL) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 4000, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else {
            throw BookPDFError.invalid("Illustration \(url.lastPathComponent) is not a decodable image.")
        }
        let encoded = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(encoded, UTType.png.identifier as CFString, 1, nil) else { throw BookPDFError.invalid("An illustration could not be encoded.") }
        CGImageDestinationAddImage(target, image, nil)
        guard CGImageDestinationFinalize(target) else { throw BookPDFError.invalid("An illustration could not be encoded.") }
        return encoded as Data
    }
}
