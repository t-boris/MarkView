import AppKit
import PDFKit
import XCTest
@testable import MarkView

/// Reopening a citation after the PDF was revised (REQ-001 AC 8 to AC 10).
extension PDFCitationHostTests {
    /// Verifies REQ-001 AC 8 and plan I-3:
    /// Inserting a page ahead of the cited passage shifts it to a later page; MarkView reloads the revised
    /// PDF, searches the entire document, relocates the unique match, and highlights it.
    @MainActor
    func testRevisedPDFRelocatesUniqueMatchAfterInsertedPageAhead() async throws {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("mv-pdf-cite-reloc-\(UUID())")
        let projectRoot = tempRoot.appendingPathComponent("Project", isDirectory: true)
        try FileManager.default.createDirectory(at: projectRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let (researchURL, _) = try makeProjectFixture(root: projectRoot)
        let pdfURL = projectRoot.appendingPathComponent("docs/manual.pdf")
        try writePDF(pages: [
            "Original first page content.",
            "Intro before Unique relocation evidence clause trailing words."
        ], to: pdfURL)

        let workspace = makeWorkspace(projectRoot: projectRoot, tempRoot: tempRoot)
        defer { workspace.windowWillClose() }

        workspace.openFile(pdfURL)
        guard case .pdf(let reader)? = workspace.tabs.activeTab?.kind else {
            return XCTFail("Expected PDF tab")
        }
        await reader.load(pdfURL)
        let (view, window) = attachView(to: reader)
        defer { window.close() }

        let match = try XCTUnwrap(reader.document?.findString("Unique relocation evidence clause", withOptions: []).first)
        view.setCurrentSelection(match, animate: false)
        reader.refreshSelection()
        let selection = try XCTUnwrap(reader.currentSelection)
        let noteDest = try XCTUnwrap(workspace.pdfCitations.destinations().first { $0.objectID == "R-001" })
        let saved = try workspace.pdfCitations.saveCitation(selection, from: pdfURL, allowsCopying: true, to: noteDest)
        XCTAssertEqual(saved.page, 2)

        // Replace PDF on disk with a revised version inserting a new cover page ahead of page 1 (moving passage to page 3).
        try writePDF(pages: [
            "Inserted cover page ahead of original pages.",
            "Original first page content.",
            "Intro before Unique relocation evidence clause trailing words."
        ], to: pdfURL)

        // Reopen while the old PDF tab is already open — must detect on-disk revision, reload, and relocate to page 3.
        workspace.openPDFCitation(id: saved.id, fromNote: researchURL)
        try await waitUntil { reader.pageCount == 3 && !reader.loading && reader.activeCitationHighlight != nil }

        XCTAssertEqual(reader.pageNumber, 3)
        XCTAssertEqual(reader.activeCitationHighlight?.string, "Unique relocation evidence clause")
        XCTAssertEqual(view.highlightedSelections?.first?.string, "Unique relocation evidence clause")
        if case .relocated(let cited, let toPage) = reader.citationNotice {
            XCTAssertEqual(cited.id, saved.id)
            XCTAssertEqual(toPage, 3)
        } else {
            XCTFail("Expected relocated notice when page moved from 2 to 3, got \(String(describing: reader.citationNotice))")
        }

        let noteAfter = try String(contentsOf: researchURL, encoding: .utf8)
        XCTAssertEqual(PDFCitationMarkdown.citation(id: saved.id, in: noteAfter)?.needsReview, false)
    }

    /// Verifies REQ-001 AC 9 and plan I-3:
    /// Replacing the PDF with changed wording produces zero matches and marks the citation as needing review
    /// (both in the reader notice and persisted in the note's Markdown) without highlighting anything.
    @MainActor
    func testRevisedPDFChangedWordingMarksCitationNeedsReview() async throws {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("mv-pdf-cite-missing-\(UUID())")
        let projectRoot = tempRoot.appendingPathComponent("Project", isDirectory: true)
        try FileManager.default.createDirectory(at: projectRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let (researchURL, _) = try makeProjectFixture(root: projectRoot)
        let pdfURL = projectRoot.appendingPathComponent("docs/contract.pdf")
        try writePDF(pages: ["Section one original contractual wording applies."], to: pdfURL)

        let workspace = makeWorkspace(projectRoot: projectRoot, tempRoot: tempRoot)
        defer { workspace.windowWillClose() }

        let reader = PDFReaderController()
        await reader.load(pdfURL)
        let (view, window) = attachView(to: reader)
        defer { window.close() }
        let match = try XCTUnwrap(reader.document?.findString("original contractual wording", withOptions: []).first)
        view.setCurrentSelection(match, animate: false)
        reader.refreshSelection()
        let noteDest = try XCTUnwrap(workspace.pdfCitations.destinations().first { $0.objectID == "R-001" })
        let saved = try workspace.pdfCitations.saveCitation(try XCTUnwrap(reader.currentSelection), from: pdfURL, allowsCopying: true, to: noteDest)

        // Replace PDF with revised wording.
        try writePDF(pages: ["Section one amended contractual language applies."], to: pdfURL)

        workspace.openPDFCitation(id: saved.id, fromNote: researchURL)
        guard case .pdf(let activeReader)? = workspace.tabs.activeTab?.kind else {
            return XCTFail("Expected PDF tab")
        }
        try await waitUntil { activeReader.document != nil && !activeReader.loading && activeReader.citationNotice != nil }

        XCTAssertNil(activeReader.activeCitationHighlight, "Changed quote must not highlight any passage")
        if case .needsReview(let cited, .notFound) = activeReader.citationNotice {
            XCTAssertEqual(cited.id, saved.id)
        } else {
            XCTFail("Expected .needsReview(.notFound), got \(String(describing: activeReader.citationNotice))")
        }

        let updatedNote = try String(contentsOf: researchURL, encoding: .utf8)
        let updatedCitation = try XCTUnwrap(PDFCitationMarkdown.citation(id: saved.id, in: updatedNote))
        XCTAssertTrue(updatedCitation.needsReview, "Citation must be marked as needing review in Markdown front matter")
        XCTAssertNotNil(updatedCitation.reviewReason)
        XCTAssertTrue(updatedNote.contains("Needs review"), "Citation must be marked as needing review in Markdown body")

        // Recovery: restoring unique wording clears needs-review on reopen.
        try writePDF(pages: ["Cover page.", "Section one original contractual wording applies."], to: pdfURL)
        workspace.openPDFCitation(id: saved.id, fromNote: researchURL)
        try await waitUntil { activeReader.pageCount == 2 && !activeReader.loading && activeReader.activeCitationHighlight != nil }
        XCTAssertEqual(activeReader.pageNumber, 2)
        let recoveredNote = try String(contentsOf: researchURL, encoding: .utf8)
        XCTAssertEqual(PDFCitationMarkdown.citation(id: saved.id, in: recoveredNote)?.needsReview, false)
        XCTAssertFalse(recoveredNote.contains("Needs review"))
    }

    /// Verifies REQ-001 AC 10, DEC-005, and plan I-3:
    /// In a revised PDF where the saved quote occurs more than once — with one occurrence still on the
    /// original page with identical surrounding text and another on a different page with different context —
    /// MarkView MUST mark the citation as needing review and NEVER use original page or surrounding text to choose.
    @MainActor
    func testRevisedPDFDuplicateMatchesAlwaysNeedReviewNeverUsingPageOrContext() async throws {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("mv-pdf-cite-dup-\(UUID())")
        let projectRoot = tempRoot.appendingPathComponent("Project", isDirectory: true)
        try FileManager.default.createDirectory(at: projectRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let (researchURL, _) = try makeProjectFixture(root: projectRoot)
        let pdfURL = projectRoot.appendingPathComponent("docs/policy.pdf")
        try writePDF(pages: [
            "Unique prefix AAAA repeated compliance clause ZZZZ unique suffix.",
            "Unrelated appendix content on page two."
        ], to: pdfURL)

        let workspace = makeWorkspace(projectRoot: projectRoot, tempRoot: tempRoot)
        defer { workspace.windowWillClose() }

        let reader = PDFReaderController()
        await reader.load(pdfURL)
        let (view, window) = attachView(to: reader)
        defer { window.close() }
        let match = try XCTUnwrap(reader.document?.findString("repeated compliance clause", withOptions: []).first)
        view.setCurrentSelection(match, animate: false)
        reader.refreshSelection()
        let selection = try XCTUnwrap(reader.currentSelection)
        XCTAssertEqual(selection.page, 1)
        XCTAssertTrue(selection.prefix.contains("Unique prefix AAAA"))
        XCTAssertTrue(selection.suffix.contains("ZZZZ unique suffix"))

        let noteDest = try XCTUnwrap(workspace.pdfCitations.destinations().first { $0.objectID == "R-001" })
        let saved = try workspace.pdfCitations.saveCitation(selection, from: pdfURL, allowsCopying: true, to: noteDest)

        // Revised PDF: page 1 keeps EXACT original page & surrounding text; page 2 adds a second occurrence with totally different context.
        try writePDF(pages: [
            "Unique prefix AAAA repeated compliance clause ZZZZ unique suffix.",
            "Totally different prefix BBBB repeated compliance clause YYYY totally different suffix."
        ], to: pdfURL)

        workspace.openPDFCitation(id: saved.id, fromNote: researchURL)
        guard case .pdf(let activeReader)? = workspace.tabs.activeTab?.kind else {
            return XCTFail("Expected PDF tab")
        }
        let (activeView, activeWindow) = attachView(to: activeReader)
        defer { activeWindow.close() }
        try await waitUntil { activeReader.document != nil && !activeReader.loading && activeReader.citationNotice != nil }

        XCTAssertNil(activeReader.activeCitationHighlight, "Duplicate matches in a revised PDF must never auto-highlight a candidate")
        XCTAssertNil(activeView.highlightedSelections, "PDFView must not display a highlight for an ambiguous revised PDF citation")
        if case .needsReview(let cited, .multipleMatches(let count)) = activeReader.citationNotice {
            XCTAssertEqual(cited.id, saved.id)
            XCTAssertEqual(count, 2)
        } else {
            XCTFail("Expected .needsReview(.multipleMatches(2)), got \(String(describing: activeReader.citationNotice))")
        }

        let updatedNote = try String(contentsOf: researchURL, encoding: .utf8)
        let updatedCitation = try XCTUnwrap(PDFCitationMarkdown.citation(id: saved.id, in: updatedNote))
        XCTAssertTrue(updatedCitation.needsReview, "Duplicate matches in revised PDF must mark citation as needing review")
        XCTAssertTrue(updatedNote.contains("Needs review"))
    }
}
