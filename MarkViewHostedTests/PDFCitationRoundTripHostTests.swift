import AppKit
import PDFKit
import XCTest
@testable import MarkView

/// The second of two identical quotes on page 2: what was captured, where it is and where the first one is.
struct PDFSecondOccurrence {
    let captured: PDFCitationSelection
    let location: Int
    let firstLocation: Int
    let range: NSRange
}

/// Saving, the persisted Markdown and reopening after a restart.
extension PDFCitationHostTests {
    /// Verifies REQ-001 AC 1, AC 2, AC 3, AC 6, AC 7, DEC-007, and plan I-1 / I-2:
    /// - Save directly to an existing research note with NO claims (and also verify a requirement).
    /// - Persisted Markdown contains project-relative path, original page, quote, and surrounding text.
    /// - Reopening from Markdown after a simulated full app restart highlights the exact passage,
    ///   even when the selected wording appears twice on the original page of the unchanged PDF.
    @MainActor
    func testSaveAndReopenAfterRestartWithZeroClaimsAndDuplicateOnOriginalPage() async throws {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("mv-pdf-cite-roundtrip-\(UUID())")
        let projectRoot = tempRoot.appendingPathComponent("Project", isDirectory: true)
        try FileManager.default.createDirectory(at: projectRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let (researchURL, reqURL) = try makeProjectFixture(root: projectRoot)
        let pdfURL = projectRoot.appendingPathComponent("docs/papers/architecture spec.pdf")
        try writePDF(pages: [
            "Page one introductory overview.",
            "Lead alpha repeated target tail one. Lead beta repeated target tail two."
        ], to: pdfURL)
        let originalPDFBytes = try Data(contentsOf: pdfURL)

        let workspace1 = makeWorkspace(projectRoot: projectRoot, tempRoot: tempRoot)
        let reader1 = PDFReaderController()
        await reader1.load(pdfURL)
        let (view1, window1) = attachView(to: reader1)

        let second = try selectSecondOccurrence(in: reader1, view: view1, pdfURL: pdfURL, workspace: workspace1)
        let destinations = workspace1.pdfCitations.destinations()
        let researchDest = try XCTUnwrap(destinations.first { $0.objectID == "R-001" })
        let reqDest = try XCTUnwrap(destinations.first { $0.objectID == "REQ-001" })
        XCTAssertEqual(researchDest.claimCount, 0)

        let savedResearchCitation = try workspace1.pdfCitations.saveCitation(second.captured, from: pdfURL, allowsCopying: reader1.canCopy, to: researchDest)
        let savedReqCitation = try workspace1.pdfCitations.saveCitation(second.captured, from: pdfURL, allowsCopying: reader1.canCopy, to: reqDest)
        XCTAssertEqual(savedResearchCitation.id, "CIT-001")
        XCTAssertEqual(savedReqCitation.id, "CIT-001")

        try assertPersistedMarkdown(researchURL: researchURL, reqURL: reqURL, projectRoot: projectRoot)

        // Tear down first workspace to simulate a complete app restart.
        window1.close()
        workspace1.windowWillClose()

        // Fresh WorkspaceManager after restart — opens note from disk, resolves link like EditorView, reopens PDF.
        let workspace2 = makeWorkspace(projectRoot: projectRoot, tempRoot: tempRoot)
        defer { workspace2.windowWillClose() }

        guard let reader2 = try await reopenCitation(in: workspace2, fromNote: researchURL) else { return }
        try assertExactSecondOccurrenceIsHighlighted(reader2, second: second)

        // Mounting the view AFTER resolution (SwiftUI order) + initial empty search must preserve the highlight.
        let (view2, window2) = attachView(to: reader2)
        defer { window2.close() }
        reader2.search("")
        XCTAssertEqual(view2.highlightedSelections?.first?.string, "repeated target")
        XCTAssertEqual(view2.currentSelection?.string, "repeated target")
        XCTAssertEqual(try Data(contentsOf: pdfURL), originalPDFBytes, "Reopening citation must never modify the PDF bytes")
    }

    @MainActor
    private func selectSecondOccurrence(in reader1: PDFReaderController, view view1: PDFReaderPDFView, pdfURL: URL,
                                        workspace workspace1: WorkspaceManager) throws -> PDFSecondOccurrence {
        // Select the SECOND occurrence of "repeated target" on page 2.
        let page2 = try XCTUnwrap(reader1.document?.page(at: 1))
        let page2Text = try XCTUnwrap(page2.string)
        let occurrences = allRanges(of: "repeated target", in: page2Text)
        XCTAssertEqual(occurrences.count, 2, "Fixture page 2 must contain two occurrences of the selected quote")
        let secondOccurrence = occurrences[1]
        let exactSecondSelection = try XCTUnwrap(page2.selection(for: secondOccurrence))
        let expectedSecondSelectionRange = exactSecondSelection.range(at: 0, on: page2)

        _ = reader1.updateCitationEligibility(for: pdfURL, projectRoot: workspace1.pdfCitations.projectRoot)
        view1.setCurrentSelection(exactSecondSelection, animate: false)
        reader1.refreshSelection()
        let captured = try XCTUnwrap(reader1.currentSelection)
        XCTAssertEqual(captured.page, 2)
        XCTAssertEqual(captured.quote, "repeated target")
        XCTAssertTrue(captured.prefix.contains("Lead beta"), "Prefix should capture surrounding text before 2nd occurrence, got: \(captured.prefix)")
        XCTAssertTrue(captured.suffix.contains("tail two"), "Suffix should capture surrounding text after 2nd occurrence, got: \(captured.suffix)")

        return PDFSecondOccurrence(captured: captured, location: secondOccurrence.location, firstLocation: occurrences[0].location,
                                   range: expectedSecondSelectionRange)
    }

    private func assertPersistedMarkdown(researchURL: URL, reqURL: URL, projectRoot: URL) throws {
        // Verify persisted Markdown on disk.
        let savedMarkdown = try String(contentsOf: researchURL, encoding: .utf8)
        let (front, body) = FrontMatter.split(savedMarkdown)
        XCTAssertTrue(front.isLossless, "Saved front matter must remain lossless")
        XCTAssertFalse(savedMarkdown.contains(projectRoot.path), "Saved citation must store a project-relative path, never an absolute path")
        let parsedCitations = PDFCitationMarkdown.citations(in: savedMarkdown)
        XCTAssertEqual(parsedCitations.count, 1)
        XCTAssertEqual(parsedCitations[0].document, "docs/papers/architecture spec.pdf")
        XCTAssertEqual(parsedCitations[0].page, 2)
        XCTAssertEqual(parsedCitations[0].quote, "repeated target")
        XCTAssertTrue(parsedCitations[0].prefix.contains("Lead beta"))
        XCTAssertTrue(parsedCitations[0].suffix.contains("tail two"))
        XCTAssertFalse(parsedCitations[0].needsReview)
        XCTAssertTrue(body.contains("## Citations"))
        XCTAssertTrue(body.contains("docs/papers/architecture spec.pdf"))
        XCTAssertTrue(body.contains("Initial research note with no claims yet."))

        let reqMarkdown = try String(contentsOf: reqURL, encoding: .utf8)
        XCTAssertEqual(PDFCitationMarkdown.citations(in: reqMarkdown).count, 1)
    }

    @MainActor
    private func reopenCitation(in workspace2: WorkspaceManager, fromNote researchURL: URL) async throws -> PDFReaderController? {
        let noteMarkdownAfterRestart = try String(contentsOf: researchURL, encoding: .utf8)
        let rawHref = try XCTUnwrap(firstCitationHref(in: noteMarkdownAfterRestart, citationID: "CIT-001"))
        let resolvedLinkURL = try XCTUnwrap(URL(string: rawHref, relativeTo: researchURL.deletingLastPathComponent())?.absoluteURL)
        let parsedCitationID = try XCTUnwrap(PDFCitationLink.citationID(in: resolvedLinkURL.fragment))
        XCTAssertEqual(parsedCitationID, "CIT-001")

        workspace2.openPDFCitation(id: parsedCitationID, fromNote: researchURL)
        let reopenedTab = try XCTUnwrap(workspace2.tabs.activeTab)
        guard case .pdf(let reader2) = reopenedTab.kind else {
            XCTFail("Expected active tab to be a PDF reader tab")
            return nil
        }
        try await waitUntil { reader2.document != nil && !reader2.loading && reader2.activeCitationHighlight != nil }
        return reader2
    }

    @MainActor
    private func assertExactSecondOccurrenceIsHighlighted(_ reader2: PDFReaderController, second: PDFSecondOccurrence) throws {
        XCTAssertEqual(reader2.pageNumber, 2)
        XCTAssertNil(reader2.citationNotice, "Unchanged PDF exact highlight needs no review banner")
        let highlight = try XCTUnwrap(reader2.activeCitationHighlight)
        XCTAssertEqual(highlight.string, "repeated target")
        let reopenedPage2 = try XCTUnwrap(reader2.document?.page(at: 1))
        XCTAssertEqual(highlight.numberOfTextRanges(on: reopenedPage2), 1)
        let restoredRange = highlight.range(at: 0, on: reopenedPage2)
        XCTAssertEqual(restoredRange, second.range,
                       "Unchanged PDF must reopen and highlight the exact second occurrence on page 2")
        XCTAssertEqual(restoredRange.location, second.location)
        XCTAssertNotEqual(restoredRange.location, second.firstLocation)
    }
}
