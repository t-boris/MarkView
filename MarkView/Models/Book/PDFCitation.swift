import CryptoKit
import Foundation

/// A persisted citation from a Markdown research note or requirement to a passage in a project PDF.
///
/// The saved fields match REQ-001 (project-relative document reference, original page, selected quote,
/// surrounding text) plus an optional SHA-256 fingerprint and per-page UTF-16 ranges used strictly to
/// reopen the exact selection when the PDF is unchanged. When the PDF has been revised (fingerprint differs
/// or is absent), resolution searches the whole document for the quote alone and never uses the original
/// page or surrounding text to choose among duplicate matches (DEC-005).
struct PDFCitation: Identifiable, Equatable, Hashable, Sendable {
    struct PageRange: Equatable, Hashable, Sendable {
        /// 1-based page number.
        let page: Int
        /// UTF-16 code unit offset in `PDFPage.string`.
        let location: Int
        /// UTF-16 code unit length in `PDFPage.string`.
        let length: Int

        var encoded: String { "\(page):\(location)+\(length)" }

        static func parseList(_ text: String) -> [PageRange] {
            guard !text.isEmpty else { return [] }
            return text.split(separator: ",").compactMap { item in
                let parts = item.split(separator: ":", maxSplits: 1)
                guard parts.count == 2, let page = Int(parts[0]), page > 0 else { return nil }
                let span = parts[1].split(separator: "+", maxSplits: 1)
                guard span.count == 2,
                      let location = Int(span[0]), location >= 0,
                      let length = Int(span[1]), length > 0 else { return nil }
                return PageRange(page: page, location: location, length: length)
            }
        }

        static func encodeList(_ ranges: [PageRange]) -> String {
            ranges.map(\.encoded).joined(separator: ",")
        }
    }

    var id: String
    /// Project-relative POSIX path to the PDF inside the destination project (DEC-006).
    var document: String
    /// 1-based original page number where the selection started.
    var page: Int
    /// Exact selected quote (`\r\n` / `\r` normalized to `\n`).
    var quote: String
    /// Surrounding text immediately before the quote.
    var prefix: String
    /// Surrounding text immediately after the quote.
    var suffix: String
    /// SHA-256 hex digest of the PDF file bytes when cited; distinguishes unchanged vs revised PDFs.
    var documentHash: String?
    /// Exact UTF-16 ranges of the original selection; used only when `documentHash` matches the PDF on disk.
    var pageRanges: [PageRange]
    /// Marked true when a revised PDF has zero or multiple occurrences of `quote` (DEC-005) or the PDF is missing.
    var needsReview: Bool
    /// Human-readable reason explaining why review is needed.
    var reviewReason: String?

    var surroundingText: String {
        let before = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        let after = suffix.trimmingCharacters(in: .whitespacesAndNewlines)
        switch (before.isEmpty, after.isEmpty) {
        case (true, true): return ""
        case (false, true): return "…\(prefix)\(quote)"
        case (true, false): return "\(quote)\(suffix)…"
        case (false, false): return "…\(prefix)\(quote)\(suffix)…"
        }
    }

    var yaml: YAMLValue {
        var entries: [(key: String, value: YAMLValue)] = [
            ("id", .string(id)),
            ("document", .string(document)),
            ("page", .string(String(page))),
            ("quote", .string(quote)),
            ("prefix", .string(prefix)),
            ("suffix", .string(suffix)),
        ]
        if let documentHash, !documentHash.isEmpty {
            entries.append(("document_hash", .string(documentHash)))
        }
        if !pageRanges.isEmpty {
            entries.append(("page_ranges", .string(PageRange.encodeList(pageRanges))))
        }
        entries.append(("status", .string(needsReview ? "needs-review" : "active")))
        if needsReview, let reviewReason, !reviewReason.isEmpty {
            entries.append(("review_reason", .string(reviewReason)))
        }
        return .map(entries)
    }

    /// The cited passage: where it starts, what was selected and the text around it.
    struct Passage {
        var page: Int
        var quote: String
        var prefix: String
        var suffix: String
    }

    /// What reopens the exact selection while the PDF is unchanged.
    struct Anchor {
        var documentHash: String?
        var pageRanges: [PageRange] = []
    }

    /// Whether the citation must be checked by the person, and why.
    struct Review {
        var needsReview = false
        var reason: String?
    }

    init(id: String, document: String, passage: Passage, anchor: Anchor = Anchor(), review: Review = Review()) {
        self.id = id
        self.document = document
        self.page = passage.page
        self.quote = passage.quote
        self.prefix = passage.prefix
        self.suffix = passage.suffix
        self.documentHash = anchor.documentHash
        self.pageRanges = anchor.pageRanges
        self.needsReview = review.needsReview
        self.reviewReason = review.reason
    }

    init?(yaml: YAMLValue) {
        guard case .map = yaml,
              let id = yaml["id"]?.string, !id.isEmpty,
              let document = yaml["document"]?.string, !document.isEmpty,
              let pageString = yaml["page"]?.string, let page = Int(pageString), page > 0,
              let quote = yaml["quote"]?.string, !quote.isEmpty else { return nil }
        self.id = id
        self.document = document
        self.page = page
        self.quote = quote
        self.prefix = yaml["prefix"]?.string ?? ""
        self.suffix = yaml["suffix"]?.string ?? ""
        let hash = yaml["document_hash"]?.string ?? ""
        self.documentHash = hash.isEmpty ? nil : hash
        self.pageRanges = PageRange.parseList(yaml["page_ranges"]?.string ?? "")
        let status = (yaml["status"]?.string ?? "active").lowercased()
        self.needsReview = status == "needs-review"
        let reason = yaml["review_reason"]?.string ?? ""
        self.reviewReason = reason.isEmpty ? nil : reason
    }
}

/// Live text selection captured from `PDFReaderController` ready to be cited.
struct PDFCitationSelection: Equatable, Hashable, Sendable {
    let page: Int
    let quote: String
    let prefix: String
    let suffix: String
    let pageRanges: [PDFCitation.PageRange]
    let documentHash: String
}

/// An existing research note (or requirement) that can receive a PDF passage citation.
struct PDFCitationDestination: Identifiable, Equatable, Hashable, Sendable {
    enum Kind: String, Equatable, Hashable, Sendable {
        case researchNote
        case requirement

        var label: String {
            switch self {
            case .researchNote: return "Research note"
            case .requirement: return "Requirement"
            }
        }
    }

    let id: String
    let featureSlug: String
    let featureTitle: String
    let objectID: String
    let objectTitle: String
    let kind: Kind
    let url: URL
    let projectRoot: URL
    let claimCount: Int
}

/// Eligibility of a PDF for saving a passage citation into the destination project (DEC-006, REQ-001).
enum PDFCitationEligibility: Equatable, Sendable {
    case eligible(relativePath: String)
    case locked
    case copyingProhibited
    case noProject
    case outsideProject

    var isEligible: Bool {
        if case .eligible = self { return true }
        return false
    }

    var relativePath: String? {
        if case .eligible(let path) = self { return path }
        return nil
    }

    var unavailableReason: String? {
        switch self {
        case .eligible: return nil
        case .locked: return "Unlock this PDF before citing a passage."
        case .copyingProhibited: return "This PDF's permissions do not allow copying or citing text."
        case .noProject: return "Open the project containing the destination note before citing a PDF."
        case .outsideProject: return "Only PDFs already inside the destination project can be cited."
        }
    }

    static func evaluate(pdfURL: URL, allowsCopying: Bool, locked: Bool, projectRoot: URL?) -> PDFCitationEligibility {
        if locked { return .locked }
        guard allowsCopying else { return .copyingProhibited }
        guard let projectRoot else { return .noProject }
        guard let relative = PDFCitationPaths.projectRelativePath(for: pdfURL, in: projectRoot) else {
            return .outsideProject
        }
        return .eligible(relativePath: relative)
    }
}

/// Errors thrown when a citation cannot be saved.
enum PDFCitationError: LocalizedError, Equatable {
    case locked
    case copyingProhibited
    case outsideProject
    case emptySelection
    case nonLosslessFrontMatter(String)
    case destinationUnavailable
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .locked: return "Unlock this PDF before citing a passage."
        case .copyingProhibited: return "This PDF prohibits copying, so its text cannot be saved as a citation."
        case .outsideProject: return "Only PDFs inside the destination note's project can be cited."
        case .emptySelection: return "Select non-empty text in the PDF before saving a citation."
        case .nonLosslessFrontMatter(let id):
            return "\(id) has YAML comments or structure MarkView cannot rewrite safely."
        case .destinationUnavailable: return "The destination note could not be read from disk."
        case .writeFailed(let detail): return "Could not save citation: \(detail)"
        }
    }
}

/// Result reported after the PDF reader finishes opening and resolving a citation.
enum PDFCitationOutcome: Equatable, Sendable {
    case resolved(page: Int, relocated: Bool)
    case needsReview(PDFCitationMatcher.ReviewReason)
}

/// Banner shown inside `PDFReaderView` after opening a citation from Markdown.
enum PDFCitationNotice: Equatable, Sendable {
    case relocated(citation: PDFCitation, toPage: Int)
    case needsReview(citation: PDFCitation, reason: PDFCitationMatcher.ReviewReason)
}

/// SHA-256 hashing for PDF content fingerprinting (distinguishing unchanged vs revised PDFs).
enum PDFCitationHasher {
    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func sha256Hex(ofFile url: URL) throws -> String {
        sha256Hex(try Data(contentsOf: url, options: .mappedIfSafe))
    }
}
/// Narrow host protocol implemented by the window's `PDFCitationCoordinator` so `Book` never names `Workspace` or `Lifecycle`.
@MainActor
protocol PDFCitationHost: AnyObject {
    /// Open project folder that owns the destinations; nil when no project folder is open.
    var projectRoot: URL? { get }
    /// Existing research notes and requirements in the open project.
    func destinations() -> [PDFCitationDestination]
    /// Saves `selection` from `pdfURL` directly into `destination` as a whole (DEC-006, DEC-007).
    func saveCitation(_ selection: PDFCitationSelection, from pdfURL: URL, allowsCopying: Bool,
                      to destination: PDFCitationDestination) throws -> PDFCitation
    /// Opens a destination note in the editor.
    func openNote(_ url: URL)
}
