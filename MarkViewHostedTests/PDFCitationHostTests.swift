import AppKit
import PDFKit
import SwiftUI
import WebKit
import XCTest
@testable import MarkView

final class PDFCitationHostTests: XCTestCase {

    // MARK: - Helpers

    @MainActor
    private func waitUntil(_ timeoutIterations: Int = 500, _ condition: () -> Bool) async throws {
        for _ in 0..<timeoutIterations {
            if condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Timed out waiting for condition")
    }

    @MainActor
    private func makePDFPage(text: String) -> PDFPage {
        let data = NSMutableData()
        let consumer = CGDataConsumer(data: data)!
        var box = CGRect(x: 0, y: 0, width: 500, height: 700)
        let context = CGContext(consumer: consumer, mediaBox: &box, nil)!
        context.beginPDFPage(nil)
        context.setFillColor(NSColor.white.cgColor)
        context.fill(box)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont(name: "Helvetica", size: 14)!,
            .foregroundColor: NSColor.black
        ]
        (text as NSString).draw(in: NSRect(x: 36, y: 80, width: 428, height: 580), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
        context.endPDFPage()
        context.closePDF()
        return PDFDocument(data: data as Data)!.page(at: 0)!
    }

    @MainActor
    private func writePDF(pages: [String], to url: URL, options: [PDFDocumentWriteOption: Any] = [:]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let doc = PDFDocument()
        for (index, text) in pages.enumerated() {
            doc.insert(makePDFPage(text: text), at: index)
        }
        let ok = options.isEmpty ? doc.write(to: url) : doc.write(to: url, withOptions: options)
        XCTAssertTrue(ok, "Failed to write PDF fixture at \(url.path)")
    }

    private func makeProjectFixture(root: URL, featureSlug: String = "sample-feature") throws -> (researchNote: URL, requirement: URL) {
        let fm = FileManager.default
        let featureDir = root.appendingPathComponent("docs/features/\(featureSlug)", isDirectory: true)
        let researchDir = featureDir.appendingPathComponent("research", isDirectory: true)
        let reqDir = featureDir.appendingPathComponent("requirements", isDirectory: true)
        try fm.createDirectory(at: researchDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: reqDir, withIntermediateDirectories: true)

        let overview = """
        ---
        type: feature
        id: \(featureSlug)
        title: Sample Feature
        status: ready
        created: 2026-12-08
        schema: 1
        ---

        # Sample Feature
        """
        try overview.write(to: featureDir.appendingPathComponent("overview.md"), atomically: true, encoding: .utf8)

        let researchURL = researchDir.appendingPathComponent("R-001.md")
        // Intentionally zero claims to verify DEC-007 & REQ-001 AC 3 / AC 7.
        let researchNote = """
        ---
        type: research
        id: R-001
        feature: \(featureSlug)
        title: Evidence note without claims
        topic: Gather primary PDF evidence
        related: []
        claims: []
        created: 2026-12-08
        provenance: Test fixture
        schema: 1
        ---

        ## Topic

        Gather primary PDF evidence

        ## Summary

        Initial research note with no claims yet.
        """
        try researchNote.write(to: researchURL, atomically: true, encoding: .utf8)

        let reqURL = reqDir.appendingPathComponent("REQ-001.md")
        let reqDoc = """
        ---
        type: requirement
        id: REQ-001
        feature: \(featureSlug)
        title: Primary requirement
        status: approved
        created: 2026-12-08
        schema: 1
        ---

        ## Statement

        The system shall preserve source evidence.
        """
        try reqDoc.write(to: reqURL, atomically: true, encoding: .utf8)
        return (researchURL, reqURL)
    }

    @MainActor
    private func makeWorkspace(projectRoot: URL, tempRoot: URL) -> WorkspaceManager {
        let workspace = WorkspaceManager(prompts: NoPrompts(), recentFilesURL: tempRoot.appendingPathComponent("recent-\(UUID()).json"))
        workspace.flow.features.setup(root: projectRoot)
        workspace.flow.features.reloadSync()
        return workspace
    }

    private func firstCitationHref(in markdown: String, citationID: String) -> String? {
        let token = "\(PDFCitationLink.citationKey)=\(citationID))"
        guard let tokenRange = markdown.range(of: token) else { return nil }
        let prefix = markdown[..<tokenRange.upperBound]
        guard let openParen = prefix.lastIndex(of: "(") else { return nil }
        return String(markdown[markdown.index(after: openParen)..<markdown.index(before: tokenRange.upperBound)])
    }

    @MainActor
    private func attachView(to reader: PDFReaderController) -> (PDFReaderPDFView, NSWindow) {
        let view = PDFReaderPDFView(frame: NSRect(x: 0, y: 0, width: 720, height: 540))
        view.document = reader.document
        let window = NSWindow(
            contentRect: NSRect(x: -20000, y: -20000, width: 720, height: 540),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(view)
        reader.attach(view)
        return (view, window)
    }

    private func allRanges(of needle: String, in text: String) -> [NSRange] {
        let ns = text as NSString
        var results: [NSRange] = []
        var location = 0
        while location < ns.length {
            let found = ns.range(of: needle, options: [], range: NSRange(location: location, length: ns.length - location))
            if found.location == NSNotFound { break }
            results.append(found)
            location = found.location + 1
        }
        return results
    }

    // MARK: - Tests

    /// Verifies REQ-001 AC 1, AC 4, AC 5 and DEC-006:
    /// - Eligible inside-project PDF enables citation (controller + context menu + save).
    /// - Same PDF opened from outside the destination project (or sibling prefix / escaping symlink) makes citation unavailable and rejects saving.
    /// - Copy-prohibited PDF prevents saving and disables citation action.
    @MainActor
    func testEligibilityProjectContainmentAndCopyPermissions() async throws {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("mv-pdf-cite-elig-\(UUID())")
        let projectRoot = tempRoot.appendingPathComponent("ProjectAlpha", isDirectory: true)
        let externalDir = tempRoot.appendingPathComponent("External", isDirectory: true)
        let siblingPrefixDir = tempRoot.appendingPathComponent("ProjectAlpha-Outside", isDirectory: true)
        try FileManager.default.createDirectory(at: projectRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: externalDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: siblingPrefixDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let (researchURL, _) = try makeProjectFixture(root: projectRoot)
        let originalNote = try String(contentsOf: researchURL, encoding: .utf8)

        let insidePDF = projectRoot.appendingPathComponent("docs/sources/spec.pdf")
        try writePDF(pages: ["Prefix text Eligible quoted clause suffix text."], to: insidePDF)
        let pdfBytes = try Data(contentsOf: insidePDF)

        let outsidePDF = externalDir.appendingPathComponent("spec.pdf")
        try pdfBytes.write(to: outsidePDF)

        let siblingPDF = siblingPrefixDir.appendingPathComponent("spec.pdf")
        try pdfBytes.write(to: siblingPDF)

        let symlinkEscapePDF = projectRoot.appendingPathComponent("docs/sources/escaped.pdf")
        try FileManager.default.createSymbolicLink(at: symlinkEscapePDF, withDestinationURL: outsidePDF)

        let workspace = makeWorkspace(projectRoot: projectRoot, tempRoot: tempRoot)
        defer { workspace.windowWillClose() }

        let destinations = workspace.pdfCitations.destinations()
        let noteDest = try XCTUnwrap(destinations.first { $0.objectID == "R-001" })
        XCTAssertEqual(noteDest.claimCount, 0)

        // 1. Inside-project PDF: available in controller and context menu.
        let insideReader = PDFReaderController()
        await insideReader.load(insidePDF)
        let (insideView, insideWindow) = attachView(to: insideReader)
        defer { insideWindow.close() }

        let insideEligibility = insideReader.updateCitationEligibility(for: insidePDF, projectRoot: workspace.pdfCitations.projectRoot)
        XCTAssertEqual(insideEligibility, .eligible(relativePath: "docs/sources/spec.pdf"))
        let match = try XCTUnwrap(insideReader.document?.findString("Eligible quoted clause", withOptions: []).first)
        insideView.setCurrentSelection(match, animate: false)
        insideReader.refreshSelection()
        XCTAssertTrue(insideReader.canCiteDocument)
        XCTAssertTrue(insideReader.canCiteCurrentSelection)
        let insideMenu = try XCTUnwrap(insideView.menu(for: NSEvent()))
        let insideCiteItem = try XCTUnwrap(insideMenu.items.first { $0.title == "Cite Selection…" })
        XCTAssertTrue(insideCiteItem.isEnabled, "Citation action must be available for an eligible PDF inside the destination project")

        // 2. Same PDF opened from outside the destination project: unavailable in controller, context menu, and save rejects it.
        let outsideReader = PDFReaderController()
        await outsideReader.load(outsidePDF)
        let (outsideView, outsideWindow) = attachView(to: outsideReader)
        defer { outsideWindow.close() }

        let outsideEligibility = outsideReader.updateCitationEligibility(for: outsidePDF, projectRoot: workspace.pdfCitations.projectRoot)
        XCTAssertEqual(outsideEligibility, .outsideProject)
        let outsideMatch = try XCTUnwrap(outsideReader.document?.findString("Eligible quoted clause", withOptions: []).first)
        outsideView.setCurrentSelection(outsideMatch, animate: false)
        outsideReader.refreshSelection()
        XCTAssertFalse(outsideReader.canCiteDocument)
        XCTAssertFalse(outsideReader.canCiteCurrentSelection)
        let outsideMenu = try XCTUnwrap(outsideView.menu(for: NSEvent()))
        let outsideCiteItem = try XCTUnwrap(outsideMenu.items.first { $0.title == "Cite Selection…" })
        XCTAssertFalse(outsideCiteItem.isEnabled, "Citation action must be unavailable for the same PDF opened outside the project")

        let outsideSelection = try XCTUnwrap(outsideReader.currentSelection)
        XCTAssertThrowsError(try workspace.pdfCitations.saveCitation(outsideSelection, from: outsidePDF, allowsCopying: true, to: noteDest)) { error in
            XCTAssertEqual(error as? PDFCitationError, .outsideProject)
        }
        XCTAssertThrowsError(try workspace.pdfCitations.saveCitation(outsideSelection, from: siblingPDF, allowsCopying: true, to: noteDest)) { error in
            XCTAssertEqual(error as? PDFCitationError, .outsideProject)
        }
        XCTAssertThrowsError(try workspace.pdfCitations.saveCitation(outsideSelection, from: symlinkEscapePDF, allowsCopying: true, to: noteDest)) { error in
            XCTAssertEqual(error as? PDFCitationError, .outsideProject)
        }
        XCTAssertEqual(try String(contentsOf: researchURL, encoding: .utf8), originalNote, "Refused external citations must not modify the note")

        // 3. Copy-prohibited PDF inside the project: unavailable and saving refused.
        let restrictedPDF = projectRoot.appendingPathComponent("docs/sources/restricted.pdf")
        try writePDF(pages: ["Protected passage text here."], to: restrictedPDF, options: [
            .ownerPasswordOption: "owner-secret",
            .userPasswordOption: "reader-secret",
            .accessPermissionsOption: NSNumber(value: 0)
        ])
        let restrictedBytesBefore = try Data(contentsOf: restrictedPDF)
        let restrictedReader = PDFReaderController()
        await restrictedReader.load(restrictedPDF, password: "reader-secret")
        let (restrictedView, restrictedWindow) = attachView(to: restrictedReader)
        defer { restrictedWindow.close() }

        XCTAssertFalse(restrictedReader.locked)
        XCTAssertFalse(restrictedReader.canCopy)
        XCTAssertEqual(restrictedReader.updateCitationEligibility(for: restrictedPDF, projectRoot: workspace.pdfCitations.projectRoot), .copyingProhibited)
        let restrictedSelection = try XCTUnwrap(restrictedReader.document?.findString("Protected passage", withOptions: []).first)
        restrictedView.setCurrentSelection(restrictedSelection, animate: false)
        restrictedReader.refreshSelection()
        XCTAssertNil(restrictedReader.currentSelection, "Copy-prohibited PDF must not capture a citable selection")
        XCTAssertFalse(restrictedReader.canCiteCurrentSelection)
        let restrictedMenu = try XCTUnwrap(restrictedView.menu(for: NSEvent()))
        let restrictedCiteItem = try XCTUnwrap(restrictedMenu.items.first { $0.title == "Cite Selection…" })
        XCTAssertFalse(restrictedCiteItem.isEnabled)
        XCTAssertThrowsError(try workspace.pdfCitations.saveCitation(outsideSelection, from: restrictedPDF, allowsCopying: restrictedReader.canCopy, to: noteDest)) { error in
            XCTAssertEqual(error as? PDFCitationError, .copyingProhibited)
        }
        XCTAssertEqual(try String(contentsOf: researchURL, encoding: .utf8), originalNote)
        XCTAssertEqual(try Data(contentsOf: restrictedPDF), restrictedBytesBefore, "PDF remains strictly read-only")
    }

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

        let destinations = workspace1.pdfCitations.destinations()
        let researchDest = try XCTUnwrap(destinations.first { $0.objectID == "R-001" })
        let reqDest = try XCTUnwrap(destinations.first { $0.objectID == "REQ-001" })
        XCTAssertEqual(researchDest.claimCount, 0)

        let savedResearchCitation = try workspace1.pdfCitations.saveCitation(captured, from: pdfURL, allowsCopying: reader1.canCopy, to: researchDest)
        let savedReqCitation = try workspace1.pdfCitations.saveCitation(captured, from: pdfURL, allowsCopying: reader1.canCopy, to: reqDest)
        XCTAssertEqual(savedResearchCitation.id, "CIT-001")
        XCTAssertEqual(savedReqCitation.id, "CIT-001")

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

        // Tear down first workspace to simulate a complete app restart.
        window1.close()
        workspace1.windowWillClose()

        // Fresh WorkspaceManager after restart — opens note from disk, resolves link like EditorView, reopens PDF.
        let workspace2 = makeWorkspace(projectRoot: projectRoot, tempRoot: tempRoot)
        defer { workspace2.windowWillClose() }

        let noteMarkdownAfterRestart = try String(contentsOf: researchURL, encoding: .utf8)
        let rawHref = try XCTUnwrap(firstCitationHref(in: noteMarkdownAfterRestart, citationID: "CIT-001"))
        let resolvedLinkURL = try XCTUnwrap(URL(string: rawHref, relativeTo: researchURL.deletingLastPathComponent())?.absoluteURL)
        let parsedCitationID = try XCTUnwrap(PDFCitationLink.citationID(in: resolvedLinkURL.fragment))
        XCTAssertEqual(parsedCitationID, "CIT-001")

        workspace2.openPDFCitation(id: parsedCitationID, fromNote: researchURL)
        let reopenedTab = try XCTUnwrap(workspace2.tabs.activeTab)
        guard case .pdf(let reader2) = reopenedTab.kind else {
            return XCTFail("Expected active tab to be a PDF reader tab")
        }
        try await waitUntil { reader2.document != nil && !reader2.loading && reader2.activeCitationHighlight != nil }

        XCTAssertEqual(reader2.pageNumber, 2)
        XCTAssertNil(reader2.citationNotice, "Unchanged PDF exact highlight needs no review banner")
        let highlight = try XCTUnwrap(reader2.activeCitationHighlight)
        XCTAssertEqual(highlight.string, "repeated target")
        let reopenedPage2 = try XCTUnwrap(reader2.document?.page(at: 1))
        XCTAssertEqual(highlight.numberOfTextRanges(on: reopenedPage2), 1)
        let restoredRange = highlight.range(at: 0, on: reopenedPage2)
        XCTAssertEqual(restoredRange, expectedSecondSelectionRange,
                       "Unchanged PDF must reopen and highlight the exact second occurrence on page 2")
        XCTAssertEqual(restoredRange.location, secondOccurrence.location)
        XCTAssertNotEqual(restoredRange.location, occurrences[0].location)

        // Mounting the view AFTER resolution (SwiftUI order) + initial empty search must preserve the highlight.
        let (view2, window2) = attachView(to: reader2)
        defer { window2.close() }
        reader2.search("")
        XCTAssertEqual(view2.highlightedSelections?.first?.string, "repeated target")
        XCTAssertEqual(view2.currentSelection?.string, "repeated target")
        XCTAssertEqual(try Data(contentsOf: pdfURL), originalPDFBytes, "Reopening citation must never modify the PDF bytes")
    }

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

        // Verify YAML round-trip losslessness with quotes, colons, hashes, and parentheses in filename.
        let savedText = try String(contentsOf: researchURL, encoding: .utf8)
        XCTAssertTrue(FrontMatter.split(savedText).0.isLossless)
        XCTAssertEqual(PDFCitationMarkdown.citation(id: saved.id, in: savedText)?.quote, saved.quote)

        // Reopen locked PDF citation: stays locked until password is entered, then highlights page 2 automatically.
        let lockedReader = PDFReaderController()
        lockedReader.openCitationWhenReady(saved, url: lockedPDF)
        try await waitUntil { lockedReader.locked && !lockedReader.loading }
        XCTAssertNil(lockedReader.activeCitationHighlight)
        await lockedReader.load(lockedPDF, password: "user-pw")
        XCTAssertFalse(lockedReader.locked)
        XCTAssertEqual(lockedReader.pageNumber, 2)
        XCTAssertNotNil(lockedReader.activeCitationHighlight)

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

        // Deleting the cited PDF marks citation as needing review on reopen.
        try FileManager.default.removeItem(at: lockedPDF)
        workspace.openPDFCitation(id: saved.id, fromNote: researchURL)
        let missingNote = try String(contentsOf: researchURL, encoding: .utf8)
        XCTAssertEqual(PDFCitationMarkdown.citation(id: saved.id, in: missingNote)?.needsReview, true)
    }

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

        let setupReader = PDFReaderController()
        await setupReader.load(pdfURL)
        let (setupView, setupWindow) = attachView(to: setupReader)
        let match = try XCTUnwrap(setupReader.document?.findString("Web editor clicked passage", withOptions: []).first)
        setupView.setCurrentSelection(match, animate: false)
        setupReader.refreshSelection()
        let noteDest = try XCTUnwrap(workspace.pdfCitations.destinations().first { $0.objectID == "R-001" })
        let saved = try workspace.pdfCitations.saveCitation(try XCTUnwrap(setupReader.currentSelection), from: pdfURL, allowsCopying: true, to: noteDest)
        setupWindow.close()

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

        workspace.openFile(researchURL)

        func findWebView(_ view: NSView) -> WKWebView? {
            if let webView = view as? WKWebView { return webView }
            for child in view.subviews {
                if let found = findWebView(child) { return found }
            }
            return nil
        }

        var citationHref: String?
        for _ in 0..<250 {
            if let webView = findWebView(hosting), !webView.isLoading {
                citationHref = try? await webView.callAsyncJavaScript(
                    "const a = document.querySelector('#editor-rendered a[href*=\"mv-citation=\"]'); return a ? a.href : '';",
                    arguments: [:], in: nil, contentWorld: .page
                ) as? String
                if let citationHref, citationHref.contains("mv-citation=\(saved.id)") { break }
            }
            try await Task.sleep(nanoseconds: 40_000_000)
        }
        let foundHref = try XCTUnwrap(citationHref)
        XCTAssertTrue(foundHref.hasPrefix("file://") && foundHref.contains("mv-citation=\(saved.id)"),
                      "Rendered Markdown link must survive DOMPurify and resolve to a clickable citation URL, got: \(foundHref)")

        let webView = try XCTUnwrap(findWebView(hosting))
        _ = try await webView.callAsyncJavaScript(
            "document.querySelector('#editor-rendered a[href*=\"mv-citation=\"]').click(); return true;",
            arguments: [:], in: nil, contentWorld: .page
        )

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
