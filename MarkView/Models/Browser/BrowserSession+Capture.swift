import AppKit
import WebKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension BrowserSession {
    /// Lets the user choose an element on the page, then hands it over with a screenshot.
    func pickElement() async {
        guard !isPicking else { return }
        isPicking = true
        defer { isPicking = false }
        pickNotice = nil
        do {
            let result = try await webView.callAsyncJavaScript(
                "return window.markviewPickElement ? await window.markviewPickElement() : undefined;",
                arguments: [:], in: nil, contentWorld: .defaultClient)
            guard let object = result as? [String: Any] else {
                if result == nil { pickNotice = "This page cannot be picked from yet. Wait for it to load." }
                return
            }
            guard let element = PickedElement(object) else {
                pickNotice = "That element has no size to capture."
                return
            }
            // The highlight must not be in the screenshot.
            await hidePickHighlight()
            try? await Task.sleep(nanoseconds: 60_000_000)
            let screenshot = await snapshot(of: element)
            host?.browserSession(self, picked: element, screenshot: screenshot)
        } catch {
            pickNotice = "The page changed before an element was chosen."
        }
    }

    private func hidePickHighlight() async {
        do {
            _ = try await webView.callAsyncJavaScript(
                "window.markviewPickHide && window.markviewPickHide();", arguments: [:], in: nil, contentWorld: .defaultClient)
        } catch {
            // The screenshot is still taken; at worst the picker's highlight shows in it.
            AppLog.browser.notice("The picker's highlight could not be hidden before the screenshot")
        }
    }

    /// Starts `pickElement` for the toolbar button.
    func startPickElement() {
        tasks.store(Task { [weak self] in await self?.pickElement() }, for: "pick")
    }

    /// Renders the whole page to PDF for the save sheet; `finished` gets the document or the reason, and `CancellationError` when the
    /// tab closed or a second render replaced this one.
    func startPagePDF(finished: @escaping (Result<Data, Error>) -> Void) {
        tasks.store(Task { [weak self] in
            guard let self else { return finished(.failure(CancellationError())) }
            do {
                let data = try await pagePDF()
                finished(Task.isCancelled ? .failure(CancellationError()) : .success(data))
            } catch {
                finished(.failure(Task.isCancelled ? CancellationError() : error))
            }
        }, for: "page-pdf")
    }

    func cancelPick() {
        // task: one call into the page that ends at once; it touches only the web view
        Task { _ = try? await webView.callAsyncJavaScript(
            "window.markviewPickCancel && window.markviewPickCancel();", arguments: [:], in: nil, contentWorld: .defaultClient) }
    }

    /// The element's pixels as a PNG file (what is visible of it: it is cut at the window's edge).
    private func snapshot(of element: PickedElement) async -> URL? {
        let zoom = webView.pageZoom
        let view = webView.bounds
        let rect = CGRect(x: element.x * zoom, y: element.y * zoom, width: element.width * zoom, height: element.height * zoom)
            .intersection(view)
        guard !rect.isNull, rect.width >= 1, rect.height >= 1 else { return nil }
        let configuration = WKSnapshotConfiguration()
        configuration.rect = rect
        configuration.afterScreenUpdates = true
        let image: NSImage? = await withCheckedContinuation { continuation in
            webView.takeSnapshot(with: configuration) { image, _ in continuation.resume(returning: image) }
        }
        guard let tiff = image?.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return nil }
        let file = BrowserElementPick.screenshotURL()
        return (try? AtomicFile.write(png, to: file)) != nil ? file : nil
    }

    /// The selection or the whole page as Markdown.
    func capture(_ mode: PageCapture.Mode) async throws -> PageCapture {
        let result = try await webView.callAsyncJavaScript(
            "return window.markviewPageMarkdown ? window.markviewPageMarkdown(mode) : null;",
            arguments: ["mode": mode.rawValue], in: nil, contentWorld: .defaultClient)
        guard let object = result as? [String: Any] else {
            throw CaptureError.unavailable
        }
        return PageCapture(title: object["title"] as? String ?? "",
                           url: (object["url"] as? String).flatMap(URL.init(string:)),
                           markdown: object["markdown"] as? String ?? "",
                           hasSelection: object["hasSelection"] as? Bool ?? false)
    }

    enum CaptureError: LocalizedError {
        case unavailable
        var errorDescription: String? { "This page cannot be read yet. Wait for it to load and try again." }
    }
}
