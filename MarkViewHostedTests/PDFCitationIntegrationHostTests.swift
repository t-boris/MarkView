import AppKit
import PDFKit
import SwiftUI
import WebKit
import XCTest
@testable import MarkView

/// Locked, missing and specially named PDFs, and the SwiftUI reader.
extension PDFCitationHostTests {
    /// Verifies locked-PDF citation reopening (waits for unlock), missing PDF review flagging,
    /// special characters in filenames/quotes, and SwiftUI `PDFReaderView` mounting with `citationHost`.
    @MainActor
    func testLockedUnlockMissingPDFSpecialCharsAndSwiftUIIntegration() async throws {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("mv-pdf-cite-misc-\(UUID())")
        let projectRoot = tempRoot.appendingPathComponent("Project", isDirectory: true)
        let outsideDir = tempRoot.appendingPathComponent("Outside", isDirectory: true)
        try FileManager.default.createDirectory(at: projectRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let (researchURL, _) = try makeProjectFixture(root: projectRoot)
        let lockedPDF = projectRoot.appendingPathComponent("docs/Spec (v2) #1.pdf")
        try writePDF(pages: [
            "Page 1 intro.",
            "Rule: \"alpha\" #note\tverified clause end."
        ], to: lockedPDF, options: [
            .ownerPasswordOption: "owner-pw",
            .userPasswordOption: "user-pw"
        ])

        let workspace = makeWorkspace(projectRoot: projectRoot, tempRoot: tempRoot)
        defer { workspace.windowWillClose() }

        let unlockReader = PDFReaderController()
        await unlockReader.load(lockedPDF, password: "user-pw")
        XCTAssertFalse(unlockReader.locked)
        XCTAssertTrue(unlockReader.canCopy)
        let (view, window) = attachView(to: unlockReader)
        defer { window.close() }
        let match = try XCTUnwrap(unlockReader.document?.findString("Rule: \"alpha\" #note", withOptions: []).first)
        view.setCurrentSelection(match, animate: false)
        unlockReader.refreshSelection()
        let noteDest = try XCTUnwrap(workspace.pdfCitations.destinations().first { $0.objectID == "R-001" })
        let saved = try workspace.pdfCitations.saveCitation(try XCTUnwrap(unlockReader.currentSelection), from: lockedPDF, allowsCopying: true, to: noteDest)


        try assertQuoteAndFilenameRoundTrip(saved, researchURL: researchURL)
        try await assertLockedReaderHighlightsAfterUnlock(saved, at: lockedPDF)
        try await assertSwiftUIViewSyncsEligibility(projectRoot: projectRoot, outsideDir: outsideDir, workspace: workspace)

        // Deleting the cited PDF marks citation as needing review on reopen.
        try FileManager.default.removeItem(at: lockedPDF)
        workspace.openPDFCitation(id: saved.id, fromNote: researchURL)
        let missingNote = try String(contentsOf: researchURL, encoding: .utf8)
        XCTAssertEqual(PDFCitationMarkdown.citation(id: saved.id, in: missingNote)?.needsReview, true)
    }

    private func assertQuoteAndFilenameRoundTrip(_ saved: PDFCitation, researchURL: URL) throws {
        // Verify YAML round-trip losslessness with quotes, colons, hashes, and parentheses in filename.
        let savedText = try String(contentsOf: researchURL, encoding: .utf8)
        XCTAssertTrue(FrontMatter.split(savedText).0.isLossless)
        XCTAssertEqual(PDFCitationMarkdown.citation(id: saved.id, in: savedText)?.quote, saved.quote)
    }

    @MainActor
    private func assertLockedReaderHighlightsAfterUnlock(_ saved: PDFCitation, at lockedPDF: URL) async throws {
        // Reopen locked PDF citation: stays locked until password is entered, then highlights page 2 automatically.
        let lockedReader = PDFReaderController()
        lockedReader.openCitationWhenReady(saved, url: lockedPDF)
        try await waitUntil { lockedReader.locked && !lockedReader.loading }
        XCTAssertNil(lockedReader.activeCitationHighlight)
        await lockedReader.load(lockedPDF, password: "user-pw")
        XCTAssertFalse(lockedReader.locked)
        XCTAssertEqual(lockedReader.pageNumber, 2)
        XCTAssertNotNil(lockedReader.activeCitationHighlight)
    }

    @MainActor
    private func assertSwiftUIViewSyncsEligibility(projectRoot: URL, outsideDir: URL, workspace: WorkspaceManager) async throws {
        // Mount SwiftUI PDFReaderView for inside vs outside project eligibility syncing.
        let plainPDF = projectRoot.appendingPathComponent("docs/plain.pdf")
        try writePDF(pages: ["Plain readable passage."], to: plainPDF)
        let outsidePlainPDF = outsideDir.appendingPathComponent("plain.pdf")
        try Data(contentsOf: plainPDF).write(to: outsidePlainPDF)

        let swiftUIReader = PDFReaderController()
        await swiftUIReader.load(plainPDF)
        let hosting = NSHostingView(rootView: PDFReaderView(url: plainPDF, reader: swiftUIReader, citationHost: workspace.pdfCitations))
        let hostWindow = NSWindow(
            contentRect: NSRect(x: -20000, y: -20000, width: 960, height: 640),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        hostWindow.isReleasedWhenClosed = false
        hostWindow.contentView = hosting
        defer { hostWindow.close() }
        hosting.layoutSubtreeIfNeeded()
        try await waitUntil {
            hosting.layoutSubtreeIfNeeded()
            return swiftUIReader.canCiteDocument
        }
        XCTAssertTrue(swiftUIReader.canCiteDocument)

        let outsideUIReader = PDFReaderController()
        await outsideUIReader.load(outsidePlainPDF)
        hosting.rootView = PDFReaderView(url: outsidePlainPDF, reader: outsideUIReader, citationHost: workspace.pdfCitations)
        hosting.layoutSubtreeIfNeeded()
        try await waitUntil { !outsideUIReader.loading }
        XCTAssertFalse(outsideUIReader.canCiteDocument)
    }
}

/// Clicking the citation link in the rendered Markdown editor.
extension PDFCitationHostTests {
    /// End-to-end check through the real WKWebView Markdown editor: renders the saved research note,
    /// verifies DOMPurify + resolveLocalURLs keep the citation link clickable, clicks it in DOM, and
    /// verifies MarkView opens the PDF tab at the cited passage with a highlight.
    @MainActor
    func testClickingCitationLinkInRenderedMarkdownEditorOpensAndHighlightsPDF() async throws {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("mv-pdf-cite-web-\(UUID())")
        let projectRoot = tempRoot.appendingPathComponent("Project", isDirectory: true)
        try FileManager.default.createDirectory(at: projectRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let (researchURL, _) = try makeProjectFixture(root: projectRoot)
        let pdfURL = projectRoot.appendingPathComponent("docs/evidence report.pdf")
        try writePDF(pages: [
            "Cover page.",
            "Context before Web editor clicked passage context after."
        ], to: pdfURL)

        let workspace = makeWorkspace(projectRoot: projectRoot, tempRoot: tempRoot)
        defer { workspace.windowWillClose() }

        let saved = try await citeClickedPassage(in: pdfURL, workspace: workspace)
        let (hosting, window) = makeEditorWindow(for: workspace)
        defer { window.close() }

        workspace.openFile(researchURL)

        try await clickRenderedCitation(saved.id, in: hosting)
        try await assertCitedPassageOpens(in: workspace)
    }

    @MainActor
    private func citeClickedPassage(in pdfURL: URL, workspace: WorkspaceManager) async throws -> PDFCitation {
        let setupReader = PDFReaderController()
        await setupReader.load(pdfURL)
        let (setupView, setupWindow) = attachView(to: setupReader)
        let match = try XCTUnwrap(setupReader.document?.findString("Web editor clicked passage", withOptions: []).first)
        setupView.setCurrentSelection(match, animate: false)
        setupReader.refreshSelection()
        let noteDest = try XCTUnwrap(workspace.pdfCitations.destinations().first { $0.objectID == "R-001" })
        let saved = try workspace.pdfCitations.saveCitation(try XCTUnwrap(setupReader.currentSelection), from: pdfURL, allowsCopying: true, to: noteDest)
        setupWindow.close()
        return saved
    }

    @MainActor
    private func makeEditorWindow(for workspace: WorkspaceManager) -> (NSView, NSWindow) {
        let editor = EditorView(research: workspace.research, insight: workspace.insight, taskBag: workspace.taskBag, audit: workspace.toolTabs.audit)
            .observingParts(of: workspace)
            .environmentObject(workspace.theme)
        let hosting = NSHostingView(rootView: editor)
        let window = NSWindow(
            contentRect: NSRect(x: -30000, y: -30000, width: 900, height: 600),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.orderBack(nil)
        defer { window.close() }
        return (hosting, window)
    }

    @MainActor
    private func findWebView(_ view: NSView) -> WKWebView? {
        if let webView = view as? WKWebView { return webView }
        for child in view.subviews {
            if let found = findWebView(child) { return found }
        }
        return nil
    }

    @MainActor
    private func renderedCitationHref(_ citationID: String, in hosting: NSView) async throws -> String? {
        var citationHref: String?
        for _ in 0..<250 {
            if let webView = findWebView(hosting), !webView.isLoading {
                citationHref = try? await webView.callAsyncJavaScript(
                    "const a = document.querySelector('#editor-rendered a[href*=\"mv-citation=\"]'); return a ? a.href : '';",
                    arguments: [:], in: nil, contentWorld: .page
                ) as? String
                if let citationHref, citationHref.contains("mv-citation=\(citationID)") { break }
            }
            try await Task.sleep(nanoseconds: 40_000_000)
        }
        return citationHref
    }

    @MainActor
    private func clickRenderedCitation(_ citationID: String, in hosting: NSView) async throws {
        let citationHref = try await renderedCitationHref(citationID, in: hosting)
        let foundHref = try XCTUnwrap(citationHref)
        XCTAssertTrue(foundHref.hasPrefix("file://") && foundHref.contains("mv-citation=\(citationID)"),
                      "Rendered Markdown link must survive DOMPurify and resolve to a clickable citation URL, got: \(foundHref)")

        let webView = try XCTUnwrap(findWebView(hosting))
        _ = try await webView.callAsyncJavaScript(
            "document.querySelector('#editor-rendered a[href*=\"mv-citation=\"]').click(); return true;",
            arguments: [:], in: nil, contentWorld: .page
        )
    }

    @MainActor
    private func assertCitedPassageOpens(in workspace: WorkspaceManager) async throws {
        try await waitUntil(400) {
            guard case .pdf(let reader)? = workspace.tabs.activeTab?.kind else { return false }
            return reader.document != nil && !reader.loading && reader.activeCitationHighlight != nil
        }
        guard case .pdf(let openedReader)? = workspace.tabs.activeTab?.kind else {
            return XCTFail("Clicking the citation link in rendered Markdown must open the PDF tab")
        }
        XCTAssertEqual(openedReader.pageNumber, 2)
        XCTAssertEqual(openedReader.activeCitationHighlight?.string, "Web editor clicked passage")
    }
}
