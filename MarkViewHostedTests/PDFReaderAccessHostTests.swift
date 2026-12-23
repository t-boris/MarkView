import AppKit
import PDFKit
import XCTest
@testable import MarkView

/// Documents that may not be copied from, searched or opened at all.
extension PDFReaderTests {
    @MainActor static func checkProtectedDocument(_ sample: PDFReaderSample, root: URL, frame: NSRect) async throws {
        let fixtureDocument = sample.document
        let protectedURL = root.appendingPathComponent("Protected.pdf")
        check(fixtureDocument.write(to: protectedURL, withOptions: [
            .ownerPasswordOption: "fixture-owner",
            .userPasswordOption: "fixture-reader",
            .accessPermissionsOption: NSNumber(value: 0)
        ]), "protected fixture can be written")
        let protectedOriginal = try Data(contentsOf: protectedURL)
        let protectedReader = PDFReaderController()
        await protectedReader.load(protectedURL)
        check(protectedReader.locked && !protectedReader.canCopy, "locked PDF gets an explicit password state")
        await protectedReader.load(protectedURL, password: "wrong")
        check(protectedReader.locked && protectedReader.error != nil, "incorrect password is reported")
        await protectedReader.load(protectedURL, password: "fixture-reader")
        check(!protectedReader.locked && protectedReader.pageCount == 3 && !protectedReader.canCopy, "user password unlocks reading without overriding copy restrictions")
        // Retry and the password field start a load: a second one asked at once replaces the first, so the later password wins.
        let started = PDFReaderController()
        started.startLoad(protectedURL, password: "wrong")
        started.startLoad(protectedURL, password: "fixture-reader")
        try await waitUntil { !started.loading && started.document != nil }
        check(!started.locked && started.pageCount == 3 && started.error == nil, "two loads started at once end with the later one shown")
        checkCopyRestriction(protectedReader, frame: frame)
        let protectedAfter = try Data(contentsOf: protectedURL)
        check(protectedAfter == protectedOriginal, "unlocking never rewrites the PDF")
    }

    @MainActor private static func checkCopyRestriction(_ protectedReader: PDFReaderController, frame: NSRect) {
        let restricted = PDFReaderPDFView(frame: frame)
        restricted.document = protectedReader.document
        restricted.setCurrentSelection(protectedReader.document!.findString("needle", withOptions: []).first, animate: false)
        preservingPasteboard {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("copy-protected", forType: .string)
            restricted.copy(nil)
            check(NSPasteboard.general.string(forType: .string) == "copy-protected", "restricted document cannot copy to pasteboard")
        }
    }

    @MainActor static func checkScannedDocument(in root: URL) async throws {
        let scanURL = root.appendingPathComponent("Scan.pdf")
        let scan = PDFDocument()
        scan.insert(fixture(scanned: true), at: 0)
        scan.insert(fixture(scanned: true), at: 1)
        check(scan.write(to: scanURL), "scan fixture can be written")
        let scanReader = PDFReaderController()
        await scanReader.load(scanURL)
        check(scanReader.pageCount == 2 && scanReader.outline.isEmpty, "image-only PDF without outline loads completely")
        scanReader.search("needle")
        try await waitUntil { !scanReader.searching }
        check(scanReader.matches.isEmpty, "image-only PDF has no text-search matches")
        let scannedIngest = await FeatureAssistant.readableText(of: scanURL)
        check(scannedIngest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              "unchanged feature-source ingestion performs no OCR on scans")
    }

    @MainActor static func checkUnreadableDocuments(_ sample: PDFReaderSample, root: URL) async throws {
        let original = sample.original
        let malformed = root.appendingPathComponent("Broken.pdf")
        try Data("not a PDF".utf8).write(to: malformed)
        for invalid in [malformed, root.appendingPathComponent("Missing.pdf"), root, URL(string: "https://example.com/document.pdf")!] {
            let failed = PDFReaderController()
            await failed.load(invalid)
            check(failed.document == nil && failed.error != nil && !failed.loading, "invalid or unavailable PDF fails explicitly")
        }
        let unreadable = root.appendingPathComponent("Unreadable.pdf")
        try original.write(to: unreadable)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: unreadable.path)
        let deniedReader = PDFReaderController()
        await deniedReader.load(unreadable)
        check(deniedReader.error != nil && deniedReader.document == nil, "file access denial is explicit")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: unreadable.path)
    }

    @MainActor static func checkEmptyDocument(in root: URL) async throws {
        let empty = root.appendingPathComponent("Empty.pdf")
        var emptyPDF = "%PDF-1.4\n"
        var offsets = [0]
        for object in ["<< /Type /Catalog /Pages 2 0 R >>", "<< /Type /Pages /Count 0 /Kids [] >>"] {
            offsets.append(emptyPDF.utf8.count)
            emptyPDF += "\(offsets.count - 1) 0 obj\n\(object)\nendobj\n"
        }
        let xref = emptyPDF.utf8.count
        emptyPDF += "xref\n0 3\n0000000000 65535 f \n"
        for offset in offsets.dropFirst() { emptyPDF += String(format: "%010d 00000 n \n", offset) }
        emptyPDF += "trailer\n<< /Size 3 /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        try Data(emptyPDF.utf8).write(to: empty)
        let emptyReader = PDFReaderController()
        await emptyReader.load(empty)
        check(emptyReader.error != nil && emptyReader.document == nil, "zero-page document cannot silently display a blank reader")
    }
}
