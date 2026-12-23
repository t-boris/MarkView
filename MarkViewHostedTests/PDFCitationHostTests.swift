import AppKit
import PDFKit
import XCTest
@testable import MarkView

/// The same PDF inside the project, outside it, beside it under a sibling prefix and behind an escaping symlink.
struct PDFEligibilityFiles {
    let researchURL: URL
    let originalNote: String
    let insidePDF: URL
    let outsidePDF: URL
    let siblingPDF: URL
    let symlinkEscapePDF: URL
}

final class PDFCitationHostTests: XCTestCase {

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

        let files = try makeEligibilityFiles(projectRoot: projectRoot, externalDir: externalDir, siblingPrefixDir: siblingPrefixDir)

        let workspace = makeWorkspace(projectRoot: projectRoot, tempRoot: tempRoot)
        defer { workspace.windowWillClose() }

        let destinations = workspace.pdfCitations.destinations()
        let noteDest = try XCTUnwrap(destinations.first { $0.objectID == "R-001" })
        XCTAssertEqual(noteDest.claimCount, 0)

        // 1. Inside-project PDF: available in controller and context menu.
        let insideReader = PDFReaderController()
        await insideReader.load(files.insidePDF)
        let (insideView, insideWindow) = attachView(to: insideReader)
        defer { insideWindow.close() }

        try assertCitingIsAvailable(insideReader, in: insideView, for: files.insidePDF, workspace: workspace)

        // 2. Same PDF opened from outside the destination project: unavailable in controller, context menu, and save rejects it.
        let outsideReader = PDFReaderController()
        await outsideReader.load(files.outsidePDF)
        let (outsideView, outsideWindow) = attachView(to: outsideReader)
        defer { outsideWindow.close() }

        let outsideSelection = try assertCitingIsUnavailable(outsideReader, in: outsideView, for: files.outsidePDF, workspace: workspace)
        try assertSavesAreRefused(outsideSelection, files: files, workspace: workspace, destination: noteDest)

        // 3. Copy-prohibited PDF inside the project: unavailable and saving refused.
        try await assertCopyProhibitedPDFIsRefused(in: projectRoot, selection: outsideSelection, files: files, workspace: workspace, destination: noteDest)
    }
}

/// The steps of the eligibility test.
extension PDFCitationHostTests {
    @MainActor
    private func makeEligibilityFiles(projectRoot: URL, externalDir: URL, siblingPrefixDir: URL) throws -> PDFEligibilityFiles {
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

        return PDFEligibilityFiles(researchURL: researchURL, originalNote: originalNote, insidePDF: insidePDF,
                                   outsidePDF: outsidePDF, siblingPDF: siblingPDF, symlinkEscapePDF: symlinkEscapePDF)
    }

    @MainActor
    private func assertCitingIsAvailable(_ insideReader: PDFReaderController, in insideView: PDFReaderPDFView, for insidePDF: URL, workspace: WorkspaceManager) throws {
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
    }

    @MainActor
    private func assertCitingIsUnavailable(_ outsideReader: PDFReaderController, in outsideView: PDFReaderPDFView, for outsidePDF: URL,
                                           workspace: WorkspaceManager) throws -> PDFCitationSelection {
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

        return try XCTUnwrap(outsideReader.currentSelection)
    }

    @MainActor
    private func assertSavesAreRefused(_ outsideSelection: PDFCitationSelection, files: PDFEligibilityFiles, workspace: WorkspaceManager,
                                       destination noteDest: PDFCitationDestination) throws {
        XCTAssertThrowsError(try workspace.pdfCitations.saveCitation(outsideSelection, from: files.outsidePDF, allowsCopying: true, to: noteDest)) { error in
            XCTAssertEqual(error as? PDFCitationError, .outsideProject)
        }
        XCTAssertThrowsError(try workspace.pdfCitations.saveCitation(outsideSelection, from: files.siblingPDF, allowsCopying: true, to: noteDest)) { error in
            XCTAssertEqual(error as? PDFCitationError, .outsideProject)
        }
        XCTAssertThrowsError(try workspace.pdfCitations.saveCitation(outsideSelection, from: files.symlinkEscapePDF, allowsCopying: true, to: noteDest)) { error in
            XCTAssertEqual(error as? PDFCitationError, .outsideProject)
        }
        XCTAssertEqual(try String(contentsOf: files.researchURL, encoding: .utf8), files.originalNote, "Refused external citations must not modify the note")
    }

    @MainActor
    private func assertCopyProhibitedPDFIsRefused(in projectRoot: URL, selection outsideSelection: PDFCitationSelection, files: PDFEligibilityFiles,
                                                  workspace: WorkspaceManager, destination noteDest: PDFCitationDestination) async throws {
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
        XCTAssertEqual(try String(contentsOf: files.researchURL, encoding: .utf8), files.originalNote)
        XCTAssertEqual(try Data(contentsOf: restrictedPDF), restrictedBytesBefore, "PDF remains strictly read-only")
    }
}
