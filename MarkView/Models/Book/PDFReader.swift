import AppKit
import PDFKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

struct PDFReaderOutline: Identifiable {
    let id = UUID()
    let title: String
    let destination: PDFDestination?
    let children: [PDFReaderOutline]?

    static func items(in root: PDFOutline?, depth: Int = 0) -> [PDFReaderOutline] {
        guard let root, depth < 64 else { return [] }
        return (0..<root.numberOfChildren).compactMap { index in
            guard let child = root.child(at: index) else { return nil }
            let children = items(in: child, depth: depth + 1)
            return PDFReaderOutline(title: child.label ?? "Untitled",
                destination: child.destination ?? (child.action as? PDFActionGoTo)?.destination,
                children: children.isEmpty ? nil : children)
        }
    }
}

enum PDFReaderLoading {
    // Keep this transfer type and its loader private to this file.
    // unchecked Sendable: the detached loader relinquishes the PDFKit objects once; no worker accesses them after return.
    fileprivate struct Result: @unchecked Sendable {
        let document: PDFDocument
        let outline: [PDFReaderOutline]
        let documentHash: String
    }

    fileprivate static func load(_ url: URL, password: String? = nil) throws -> Result {
        guard url.isFileURL,
              (try url.resourceValues(forKeys: [.isRegularFileKey])).isRegularFile == true else {
            throw ReaderError.invalidFile
        }
        guard FileManager.default.isReadableFile(atPath: url.path) else { throw ReaderError.unreadable }
        guard let document = PDFDocument(url: url) else { throw ReaderError.invalidPDF }
        let documentHash = try PDFCitationHasher.sha256Hex(ofFile: url)
        if document.isLocked {
            guard let password, document.unlock(withPassword: password) else {
                return Result(document: document, outline: [], documentHash: documentHash)
            }
        }
        guard document.pageCount > 0 else { throw ReaderError.empty }
        // The displayed form retains its appearance, but none of its fields can be edited.
        // Only this in-memory document changes; the reader has no PDF write path.
        if document.allowsFormFieldEntry {
            for index in 0..<document.pageCount {
                for annotation in document.page(at: index)?.annotations ?? [] where annotation.type == "Widget" {
                    annotation.isReadOnly = true
                }
            }
        }
        return Result(
            document: document,
            outline: PDFReaderOutline.items(in: document.outlineRoot),
            documentHash: documentHash
        )
    }

    enum ReaderError: LocalizedError {
        case invalidFile, unreadable, invalidPDF, empty
        var errorDescription: String? {
            switch self {
            case .invalidFile: return "Choose a local PDF file."
            case .unreadable: return "This PDF cannot be read. Check its file permissions."
            case .invalidPDF: return "This file is not a readable PDF, or it is damaged."
            case .empty: return "This PDF has no pages to display."
            }
        }
    }
}

@MainActor
final class PDFReaderController: NSObject, ObservableObject, PDFReaderFindDelegate, PDFReaderCitationDelegate {
    private struct PendingCitation {
        let citation: PDFCitation
        let url: URL
        let onOutcome: ((PDFCitationOutcome) -> Void)?
    }

    private static let citationHighlightColor = NSColor.systemYellow.withAlphaComponent(0.45)

    private static func sameFile(_ lhs: URL?, _ rhs: URL) -> Bool {
        guard let lhs else { return false }
        if lhs.standardizedFileURL == rhs.standardizedFileURL { return true }
        return lhs.resolvingSymlinksInPath().standardizedFileURL == rhs.resolvingSymlinksInPath().standardizedFileURL
    }

    @Published private(set) var document: PDFDocument?
    @Published private(set) var outline: [PDFReaderOutline] = []
    @Published private(set) var loading = false
    @Published private(set) var locked = false
    @Published private(set) var error: String?
    @Published private(set) var pageNumber = 1
    @Published private(set) var zoom: CGFloat = 1
    @Published private(set) var matches: [PDFSelection] = []
    @Published private(set) var matchIndex = -1
    @Published private(set) var searching = false
    @Published private(set) var findRequest = 0
    @Published private(set) var currentSelection: PDFCitationSelection?
    @Published private(set) var activeCitation: PDFCitation?
    @Published private(set) var citationNotice: PDFCitationNotice?
    @Published private(set) var citeRequest = 0
    private(set) var loadedURL: URL?
    private(set) var loadedDocumentHash: String?
    private(set) var activeCitationHighlight: PDFSelection?
    var canCiteDocument = false
    private var loadingURL: URL?
    private var loadGeneration = UUID()
    /// The load the toolbar or the password field started (`AR-19`): a new one replaces the one before it, and the reader going away ends it.
    private let tasks = TaskBag()
    private let observers = NotificationObservers()
    private var fitMode: PDFReaderPDFView.FitMode = .page
    private weak var view: PDFReaderPDFView?
    private var query = ""
    private var pendingPage: Int?
    private var pendingCitation: PendingCitation?

    var pageCount: Int { document?.pageCount ?? 0 }
    var canCopy: Bool { document?.allowsCopying == true && !locked }
    var canCiteCurrentSelection: Bool { canCiteDocument && canCopy && currentSelection != nil }

    /// Starts `load` for Retry and the password field.
    func startLoad(_ url: URL, password: String? = nil) {
        tasks.store(Task { [weak self] in await self?.load(url, password: password) }, for: "load")
    }

    func load(_ url: URL, password: String? = nil, forceReload: Bool = false) async {
        guard needsLoad(url, password: password, forceReload: forceReload) else { return }
        let generation = beginLoad(url, forceReload: forceReload)
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                try PDFReaderLoading.load(url, password: password)
            }.value
            guard generation == loadGeneration else { return }
            if !Task.isCancelled { show(result, of: url, passwordTried: password != nil) }
        } catch {
            guard generation == loadGeneration else { return }
            if !Task.isCancelled { showFailure(error, of: url) }
        }
        loading = false
        loadingURL = nil
    }

    private func needsLoad(_ url: URL, password: String?, forceReload: Bool) -> Bool {
        if forceReload { return true }
        if password == nil, loading, Self.sameFile(loadingURL, url) { return false }
        let alreadyShown = Self.sameFile(loadedURL, url) && document != nil && !locked && error == nil
        return !alreadyShown
    }

    /// Resets what belongs to the previous load and returns the identity of this one.
    private func beginLoad(_ url: URL, forceReload: Bool) -> UUID {
        let generation = UUID()
        loadGeneration = generation
        loadingURL = url
        loading = true
        error = nil
        currentSelection = nil
        if forceReload || !Self.sameFile(loadedURL, url) {
            loadedDocumentHash = nil
            activeCitationHighlight = nil
            activeCitation = nil
            citationNotice = nil
        }
        cancelSearch()
        return generation
    }

    private func show(_ result: PDFReaderLoading.Result, of url: URL, passwordTried: Bool) {
        document = result.document
        document?.delegate = self
        outline = result.outline
        locked = result.document.isLocked
        loadedURL = url
        loadedDocumentHash = result.documentHash
        pageNumber = 1
        if let view, !locked, view.document !== result.document {
            view.document = result.document
            view.applyFit()
        }
        if !locked, !resolvePendingCitation(for: url), let page = pendingPage {
            pendingPage = nil
            go(to: page)
        }
        if locked, passwordTried { error = "The password is incorrect. Try again." }
        refreshSelection()
    }

    private func showFailure(_ failure: Error, of url: URL) {
        document = nil
        outline = []
        locked = false
        loadedDocumentHash = nil
        activeCitationHighlight = nil
        activeCitation = nil
        currentSelection = nil
        view?.highlightedSelections = nil
        view?.clearSelection()
        error = "Cannot open this PDF. \(failure.localizedDescription)"
        guard let pending = pendingCitation, Self.sameFile(pending.url, url) else { return }
        pendingCitation = nil
        let reason = PDFCitationMatcher.ReviewReason.documentUnreadable(failure.localizedDescription)
        citationNotice = .needsReview(citation: pending.citation, reason: reason)
        pending.onOutcome?(.needsReview(reason))
    }

    func requestPDFFind() { findRequest += 1 }

    func requestPDFCite() {
        guard canCiteCurrentSelection else { return }
        citeRequest += 1
    }

    @discardableResult
    func updateCitationEligibility(for url: URL? = nil, projectRoot: URL?) -> PDFCitationEligibility {
        guard let targetURL = url ?? loadedURL else {
            canCiteDocument = false
            return .noProject
        }
        let result = PDFCitationEligibility.evaluate(
            pdfURL: targetURL,
            allowsCopying: canCopy,
            locked: locked,
            projectRoot: projectRoot
        )
        canCiteDocument = result.isEligible
        return result
    }

    func refreshSelection() {
        guard canCopy else {
            if currentSelection != nil { currentSelection = nil }
            return
        }
        let captured = PDFCitationMatcher.captureSelection(
            from: view?.currentSelection,
            in: document,
            documentHash: loadedDocumentHash
        )
        if currentSelection != captured {
            currentSelection = captured
        }
    }

    func attach(_ view: PDFReaderPDFView) {
        if self.view === view { return }
        observers.removeAll()
        self.view = view
        view.delegate = self
        view.findDelegate = self
        view.citationDelegate = self
        view.fitMode = fitMode
        if let page = document?.page(at: pageNumber - 1) { view.go(to: page) }
        for name in [Notification.Name.PDFViewPageChanged, .PDFViewScaleChanged] {
            observers.observe(name, object: view) { [weak self] _ in
                MainActor.assumeIsolated { self?.updatePosition() }
            }
        }
        observers.observe(.PDFViewSelectionChanged, object: view) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshSelection() }
        }
        view.applyFit()
        updatePosition()
        if matches.indices.contains(matchIndex) {
            revealMatch()
        } else if activeCitationHighlight != nil {
            revealCitationHighlight()
        }
        refreshSelection()
    }

    func bindThumbnails(_ thumbnails: PDFThumbnailView) {
        if thumbnails.pdfView !== view { thumbnails.pdfView = view }
    }

    private func updatePosition() {
        guard let view else { return }
        if let page = view.currentPage, let document = view.document {
            let index = document.index(for: page)
            if index != NSNotFound, pageNumber != index + 1 { pageNumber = index + 1 }
        }
        if zoom != view.scaleFactor { zoom = view.scaleFactor }
        fitMode = view.fitMode
    }

    /// A project-search result can request a page before this tab has loaded its PDF.
    func openPageWhenReady(_ page: Int) {
        guard page > 0 else { return }
        if document != nil && !locked { go(to: page) }
        else { pendingPage = page }
    }

    func go(to number: Int) {
        guard number > 0, number <= pageCount, let page = document?.page(at: number - 1) else { return }
        view?.go(to: page)
        pageNumber = number
        view?.applyFit()
    }

    func go(to destination: PDFDestination?) {
        guard let destination, let page = destination.page, page.document === document else { return }
        view?.go(to: destination)
        updatePosition()
    }

    func setFit(_ mode: PDFReaderPDFView.FitMode) {
        fitMode = mode
        view?.fitMode = mode
        view?.applyFit()
    }

    func zoom(by factor: CGFloat) {
        guard let view else { return }
        fitMode = .manual
        view.fitMode = .manual
        view.scaleFactor = min(view.maxScaleFactor, max(view.minScaleFactor, view.scaleFactor * factor))
    }
}

// MARK: - Citations

extension PDFReaderController {
    /// Opens and highlights a saved PDF citation, reloading from disk if the PDF file changed.
    func openCitationWhenReady(_ citation: PDFCitation, url: URL,
                               onOutcome: ((PDFCitationOutcome) -> Void)? = nil) {
        pendingCitation = PendingCitation(citation: citation, url: url, onOutcome: onOutcome)
        if Self.sameFile(loadedURL, url), document != nil, !locked, error == nil {
            resolveAfterCheckingDisk(url)
        } else if !Self.sameFile(loadedURL, url) || (document == nil && !loading) {
            tasks.cancel(key: "citation-check")
            tasks.store(Task { [weak self] in
                await self?.load(url, forceReload: true)
            }, for: "load")
        }
    }

    /// Resolves the pending citation in the shown document, or reloads it first when the file on disk is not the one loaded.
    private func resolveAfterCheckingDisk(_ url: URL) {
        tasks.store(Task { [weak self] in
            let diskHash = await Task.detached(priority: .userInitiated) {
                PDFReaderController.diskHash(of: url)
            }.value
            guard let self, !Task.isCancelled else { return }
            if diskHash == nil || diskHash != self.loadedDocumentHash {
                self.tasks.cancel(key: "load")
                await self.load(url, forceReload: true)
            } else {
                self.resolvePendingCitation(for: url)
            }
        }, for: "citation-check")
    }

    private nonisolated static func diskHash(of url: URL) -> String? {
        do {
            return try PDFCitationHasher.sha256Hex(ofFile: url)
        } catch {
            // An unreadable file counts as changed: the caller reloads it, and the load reports why it cannot be read.
            AppLog.app.notice("A cited PDF could not be hashed; reloading it")
            return nil
        }
    }

    /// Resolves the citation that waits for `url`; false when none does.
    @discardableResult
    private func resolvePendingCitation(for url: URL) -> Bool {
        guard let pending = pendingCitation, Self.sameFile(pending.url, url) else { return false }
        pendingCitation = nil
        pendingPage = nil
        resolveCitation(pending)
        return true
    }

    private func resolveCitation(_ pending: PendingCitation) {
        guard let document else { return }
        document.cancelFindString()
        searching = false
        matches = []
        matchIndex = -1
        query = ""
        activeCitation = pending.citation
        switch PDFCitationMatcher.resolve(pending.citation, in: document, currentDocumentHash: loadedDocumentHash) {
        case .exact(let selection, let page):
            selection.color = Self.citationHighlightColor
            activeCitationHighlight = selection
            citationNotice = nil
            pageNumber = page
            revealCitationHighlight()
            pending.onOutcome?(.resolved(page: page, relocated: false))
        case .relocated(let selection, let page):
            selection.color = Self.citationHighlightColor
            activeCitationHighlight = selection
            citationNotice = page == pending.citation.page ? nil : .relocated(citation: pending.citation, toPage: page)
            pageNumber = page
            revealCitationHighlight()
            pending.onOutcome?(.resolved(page: page, relocated: true))
        case .needsReview(let reason):
            activeCitationHighlight = nil
            view?.highlightedSelections = nil
            view?.clearSelection()
            refreshSelection()
            let fallback = min(max(1, pending.citation.page), max(1, pageCount))
            go(to: fallback)
            citationNotice = .needsReview(citation: pending.citation, reason: reason)
            pending.onOutcome?(.needsReview(reason))
        }
    }

    private func revealCitationHighlight() {
        guard let highlight = activeCitationHighlight, let view else { return }
        highlight.color = Self.citationHighlightColor
        view.highlightedSelections = [highlight]
        view.setCurrentSelection(highlight, animate: false)
        view.go(to: highlight)
        updatePosition()
        refreshSelection()
    }

    func clearCitationNotice() {
        citationNotice = nil
        activeCitationHighlight = nil
        activeCitation = nil
        view?.highlightedSelections = nil
    }
}

// MARK: - Find

extension PDFReaderController: @preconcurrency PDFDocumentDelegate {
    func search(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty && query.isEmpty && !searching && matches.isEmpty { return }
        cancelSearch()
        query = trimmed
        guard !query.isEmpty, let document, !document.isLocked else { return }
        searching = true
        document.beginFindString(query, withOptions: [.caseInsensitive])
    }

    func cancelSearch() {
        document?.cancelFindString()
        searching = false
        matches = []
        matchIndex = -1
        view?.highlightedSelections = activeCitationHighlight.map { [$0] }
        if activeCitationHighlight == nil {
            view?.clearSelection()
        }
    }

    func didMatchString(_ instance: PDFSelection) {
        guard searching else { return }
        matches.append(instance)
        if matchIndex == -1 {
            matchIndex = 0
            revealMatch()
        }
    }

    func documentDidEndDocumentFind(_ notification: Notification) {
        searching = false
    }

    func nextMatch(_ step: Int) {
        guard !matches.isEmpty else { return }
        matchIndex = (matchIndex + step + matches.count) % matches.count
        revealMatch()
    }

    private func revealMatch() {
        guard matches.indices.contains(matchIndex), let view else { return }
        view.setCurrentSelection(matches[matchIndex], animate: false)
        view.go(to: matches[matchIndex])
        updatePosition()
    }
}

// MARK: - Links

extension PDFReaderController: @preconcurrency PDFViewDelegate {
    func pdfViewWillClick(onLink sender: PDFView, with url: URL) {
        guard PDFReaderLinks.allows(url) else { return }
        (sender as? PDFReaderPDFView)?.openExternal(url)
    }
}
