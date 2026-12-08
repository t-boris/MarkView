import CryptoKit
import Foundation
import PDFKit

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

    init(id: String, document: String, page: Int, quote: String, prefix: String, suffix: String,
         documentHash: String? = nil, pageRanges: [PageRange] = [], needsReview: Bool = false,
         reviewReason: String? = nil) {
        self.id = id
        self.document = document
        self.page = page
        self.quote = quote
        self.prefix = prefix
        self.suffix = suffix
        self.documentHash = documentHash
        self.pageRanges = pageRanges
        self.needsReview = needsReview
        self.reviewReason = reviewReason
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

/// Strict project containment and relative-path helpers for PDF citations (DEC-006).
enum PDFCitationPaths {
    /// Returns the POSIX path of `fileURL` relative to `projectRoot` iff the resolved real file sits
    /// strictly inside the resolved `projectRoot`. Symlinks escaping `projectRoot` and sibling prefixes
    /// (e.g. `/tmp/proj2` vs `/tmp/proj`) are rejected.
    static func projectRelativePath(for fileURL: URL, in projectRoot: URL) -> String? {
        guard fileURL.isFileURL, projectRoot.isFileURL else { return nil }
        let resolvedRoot = projectRoot.resolvingSymlinksInPath().standardizedFileURL.path
        let resolvedFile = fileURL.resolvingSymlinksInPath().standardizedFileURL.path
        let prefix = resolvedRoot.hasSuffix("/") ? resolvedRoot : resolvedRoot + "/"
        guard resolvedFile.hasPrefix(prefix) else { return nil }
        let relative = String(resolvedFile.dropFirst(prefix.count))
        return relative.isEmpty ? nil : relative
    }

    /// Resolves a stored project-relative path strictly inside `projectRoot`. Rejects absolute paths,
    /// `..` traversal, control characters, URL schemes, and symlinks pointing outside `projectRoot`.
    static func resolve(relativePath: String, in projectRoot: URL) -> URL? {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("/"),
              !trimmed.contains("://"),
              !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            return nil
        }
        let components = trimmed.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !components.contains(""), !components.contains("."), !components.contains("..") else { return nil }
        let candidate = components.reduce(projectRoot.standardizedFileURL) { $0.appendingPathComponent($1) }
        guard FileManager.default.fileExists(atPath: candidate.path),
              projectRelativePath(for: candidate, in: projectRoot) != nil else {
            return nil
        }
        return candidate.standardizedFileURL
    }

    /// Finds the project root containing `noteURL`. Prefers `openProjectRoot` when it contains `noteURL`;
    /// otherwise detects a feature object note at `<root>/docs/features/<slug>/<kind>/<file>.md` so
    /// citations still reopen after an app restart even if the note was opened directly.
    static func projectRoot(forNote noteURL: URL, openProjectRoot: URL?) -> URL? {
        if let openProjectRoot, projectRelativePath(for: noteURL, in: openProjectRoot) != nil {
            return openProjectRoot.standardizedFileURL
        }
        let resolved = noteURL.resolvingSymlinksInPath().standardizedFileURL
        let components = resolved.pathComponents
        // Look for .../docs/features/<slug>/<folder>/<note>.md
        for index in stride(from: components.count - 4, through: 1, by: -1) {
            if components[index] == "docs", index + 1 < components.count, components[index + 1] == "features" {
                let rootComponents = Array(components[0..<index])
                let path = NSString.path(withComponents: rootComponents)
                if !path.isEmpty { return URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL }
            }
        }
        return nil
    }

    /// Computes a percent-encoded relative Markdown link path from `noteURL`'s folder to the project-relative
    /// `pdfPath` inside `projectRoot`. Always starts with `./` or `../` so DOMPurify treats it as relative.
    static func markdownLinkPath(fromNote noteURL: URL, toProjectRelative pdfPath: String, projectRoot: URL) -> String {
        let noteDirRelative = projectRelativePath(for: noteURL.deletingLastPathComponent(), in: projectRoot)
        let fromParts = (noteDirRelative?.split(separator: "/").map(String.init)) ?? []
        let toParts = pdfPath.split(separator: "/").map(String.init)
        var common = 0
        while common < fromParts.count, common < toParts.count, fromParts[common] == toParts[common] {
            common += 1
        }
        let ups = Array(repeating: "..", count: fromParts.count - common)
        let downs = toParts[common...].map(encodePathComponent)
        let combined = ups + downs
        if combined.isEmpty { return "./" }
        let joined = combined.joined(separator: "/")
        return ups.isEmpty ? "./" + joined : joined
    }

    private static let pathSegmentAllowed: CharacterSet = {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/:?#[]@!$&'()*+,;=% ")
        return allowed
    }()

    private static func encodePathComponent(_ segment: String) -> String {
        segment.addingPercentEncoding(withAllowedCharacters: pathSegmentAllowed) ?? segment
    }
}

/// Builds and parses citation link fragments (`#page=2&mv-citation=CIT-001`).
enum PDFCitationLink {
    static let citationKey = "mv-citation"
    static let pageKey = "page"

    static func href(fromNote noteURL: URL, citation: PDFCitation, projectRoot: URL) -> String {
        let path = PDFCitationPaths.markdownLinkPath(fromNote: noteURL, toProjectRelative: citation.document, projectRoot: projectRoot)
        let encodedID = citation.id.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? citation.id
        return "\(path)#\(pageKey)=\(citation.page)&\(citationKey)=\(encodedID)"
    }

    static func citationID(in fragment: String?) -> String? {
        guard let value = fragmentValue(for: citationKey, in: fragment), !value.isEmpty else { return nil }
        return value
    }

    static func pageNumber(in fragment: String?) -> Int? {
        guard let value = fragmentValue(for: pageKey, in: fragment), let page = Int(value), page > 0 else { return nil }
        return page
    }

    private static func fragmentValue(for key: String, in fragment: String?) -> String? {
        guard let fragment, !fragment.isEmpty else { return nil }
        for part in fragment.split(separator: "&") {
            let pair = part.split(separator: "=", maxSplits: 1)
            guard pair.count == 2, pair[0] == key else { continue }
            return String(pair[1]).removingPercentEncoding ?? String(pair[1])
        }
        return nil
    }
}

/// Reading, appending and review-status updates for PDF citations stored in Markdown notes.
enum PDFCitationMarkdown {
    static let frontMatterKey = "citations"
    static let sectionHeading = "Citations"

    /// Reads all valid `PDFCitation` entries from the Markdown file's front matter.
    static func citations(in markdown: String) -> [PDFCitation] {
        let (front, _) = FrontMatter.split(markdown)
        return (front[frontMatterKey]?.list ?? []).compactMap(PDFCitation.init(yaml:))
    }

    /// Reads a single citation by ID from the Markdown file's front matter.
    static func citation(id: String, in markdown: String) -> PDFCitation? {
        citations(in: markdown).first { $0.id == id }
    }

    /// Next sequential citation ID (`CIT-001`, `CIT-002`, …).
    static func nextID(in existing: [PDFCitation]) -> String {
        let maxNumber = existing.compactMap { entry -> Int? in
            let parts = entry.id.split(separator: "-", maxSplits: 1)
            guard parts.count == 2, parts[0] == "CIT" else { return nil }
            return Int(parts[1])
        }.max() ?? 0
        return String(format: "CIT-%03d", maxNumber + 1)
    }

    /// Appends `citation` to the note's YAML front matter (`citations:`) and its `## Citations` Markdown section.
    /// Leaves every existing section untouched, including when a research note has no claims (DEC-007).
    static func appending(_ citation: PDFCitation, noteURL: URL, projectRoot: URL,
                          to markdown: String, updatedDate: String? = nil) throws -> (markdown: String, citation: PDFCitation) {
        var (front, body) = FrontMatter.split(markdown)
        guard front.isLossless else {
            let id = front.string("id").isEmpty ? noteURL.lastPathComponent : front.string("id")
            throw PDFCitationError.nonLosslessFrontMatter(id)
        }
        var existing = (front[frontMatterKey]?.list ?? []).compactMap(PDFCitation.init(yaml:))
        var saved = citation
        if saved.id.isEmpty {
            saved.id = nextID(in: existing)
        }
        existing.append(saved)
        front[frontMatterKey] = .list(existing.map(\.yaml))
        if let updatedDate, !updatedDate.isEmpty {
            front.set("updated", updatedDate)
        }
        let bullet = renderEntry(saved, noteURL: noteURL, projectRoot: projectRoot)
        body = appendToCitationsSection(bullet, in: body)
        return (front.join(body: body), saved)
    }

    /// Updates `needsReview` and `reviewReason` for `id` in both front matter and the `## Citations` Markdown body.
    static func updatingReviewStatus(id: String, needsReview: Bool, reason: String?,
                                     in markdown: String, updatedDate: String? = nil) throws -> (markdown: String, changed: Bool) {
        var (front, body) = FrontMatter.split(markdown)
        guard front.isLossless else {
            let noteID = front.string("id").isEmpty ? "note" : front.string("id")
            throw PDFCitationError.nonLosslessFrontMatter(noteID)
        }
        var existing = (front[frontMatterKey]?.list ?? []).compactMap(PDFCitation.init(yaml:))
        guard let index = existing.firstIndex(where: { $0.id == id }) else {
            return (markdown, false)
        }
        let normalizedReason = needsReview ? reason : nil
        if existing[index].needsReview == needsReview, existing[index].reviewReason == normalizedReason {
            return (markdown, false)
        }
        existing[index].needsReview = needsReview
        existing[index].reviewReason = normalizedReason
        front[frontMatterKey] = .list(existing.map(\.yaml))
        if let updatedDate, !updatedDate.isEmpty {
            front.set("updated", updatedDate)
        }
        body = updateStatusMarker(for: existing[index], in: body)
        return (front.join(body: body), true)
    }

    static func statusBadge(for citation: PDFCitation) -> String {
        if citation.needsReview {
            if let reason = citation.reviewReason, !reason.isEmpty {
                return "*(\(citation.id) · Needs review: \(singleLine(reason)))*"
            }
            return "*(\(citation.id) · Needs review)*"
        }
        return "*(\(citation.id))*"
    }

    private static func renderEntry(_ citation: PDFCitation, noteURL: URL, projectRoot: URL) -> String {
        let href = PDFCitationLink.href(fromNote: noteURL, citation: citation, projectRoot: projectRoot)
        let label = "\(citation.document) · p. \(citation.page)"
        let badge = statusBadge(for: citation)
        var lines = ["- [\(escapeLinkLabel(label))](\(href)) \(badge)"]
        lines.append("  > Quote: \(singleLine(citation.quote))")
        let context = singleLine(citation.surroundingText)
        if !context.isEmpty {
            lines.append("  > Context: \(context)")
        }
        return lines.joined(separator: "\n")
    }

    private static func appendToCitationsSection(_ entry: String, in body: String) -> String {
        var lines = body.components(separatedBy: "\n")
        let isHeading = { (line: String) in line.hasPrefix("## ") }
        guard let start = lines.firstIndex(where: {
            isHeading($0) && $0.dropFirst(3).trimmingCharacters(in: .whitespaces).lowercased() == sectionHeading.lowercased()
        }) else {
            let trimmed = body.trimmingCharacters(in: .newlines)
            return (trimmed.isEmpty ? "" : trimmed + "\n\n") + "## \(sectionHeading)\n\n" + entry + "\n"
        }
        let end = lines[(start + 1)...].firstIndex(where: isHeading) ?? lines.endIndex
        var insertAt = end
        while insertAt > start + 1, lines[insertAt - 1].trimmingCharacters(in: .whitespaces).isEmpty {
            insertAt -= 1
        }
        let prefixLines = [""]
        let entryLines = entry.components(separatedBy: "\n")
        let suffixLines = end < lines.endIndex ? [""] : []
        lines.replaceSubrange(insertAt..<end, with: prefixLines + entryLines + suffixLines)
        return lines.joined(separator: "\n")
    }

    private static func updateStatusMarker(for citation: PDFCitation, in body: String) -> String {
        let token = "\(PDFCitationLink.citationKey)=\(citation.id))"
        let badge = statusBadge(for: citation)
        var lines = body.components(separatedBy: "\n")
        for index in lines.indices {
            guard let tokenRange = lines[index].range(of: token) else { continue }
            let prefix = String(lines[index][..<tokenRange.upperBound])
            lines[index] = "\(prefix) \(badge)"
            break
        }
        return lines.joined(separator: "\n")
    }

    private static func singleLine(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    private static func escapeLinkLabel(_ label: String) -> String {
        label.replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
    }
}

/// Captures selections from PDFKit and resolves citations in unchanged and revised PDFs.
@MainActor
enum PDFCitationMatcher {
    static let contextCharacterCount = 80

    enum ReviewReason: Equatable, Sendable {
        case notFound
        case multipleMatches(Int)
        case documentMissing
        case documentUnreadable(String)

        var message: String {
            switch self {
            case .notFound:
                return "Saved quote was not found in the revised PDF (removed or wording changed)."
            case .multipleMatches(let count):
                return "Saved quote matched \(count) passages in the revised PDF."
            case .documentMissing:
                return "The cited PDF file could not be found in the project."
            case .documentUnreadable(let detail):
                return "The cited PDF could not be opened: \(detail)"
            }
        }
    }

    enum Resolution {
        case exact(selection: PDFSelection, page: Int)
        case relocated(selection: PDFSelection, page: Int)
        case needsReview(ReviewReason)
    }

    /// Captures the reader's current selection (page, exact quote, surrounding prefix/suffix, exact UTF-16 ranges).
    static func captureSelection(from selection: PDFSelection?, in document: PDFDocument?,
                                 documentHash: String?) -> PDFCitationSelection? {
        guard let selection, let document, let documentHash, !documentHash.isEmpty else { return nil }
        let normalizedQuote = normalizeLineEndings(selection.string ?? "")
        guard !normalizedQuote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }

        let indexedPages = selection.pages.compactMap { page -> (index: Int, page: PDFPage)? in
            let index = document.index(for: page)
            return index == NSNotFound ? nil : (index, page)
        }.sorted { $0.index < $1.index }

        var pageRanges: [PDFCitation.PageRange] = []
        for entry in indexedPages {
            let count = selection.numberOfTextRanges(on: entry.page)
            for idx in 0..<count {
                let range = selection.range(at: idx, on: entry.page)
                if range.location != NSNotFound, range.length > 0 {
                    pageRanges.append(.init(page: entry.index + 1, location: range.location, length: range.length))
                }
            }
        }
        guard let first = pageRanges.first, let last = pageRanges.last else { return nil }

        let prefix = extractPrefix(before: first, in: document)
        let suffix = extractSuffix(after: last, in: document)
        return PDFCitationSelection(
            page: first.page,
            quote: normalizedQuote,
            prefix: prefix,
            suffix: suffix,
            pageRanges: pageRanges,
            documentHash: documentHash
        )
    }

    /// Resolves `citation` against `document`.
    ///
    /// - Unchanged PDF (`currentDocumentHash == citation.documentHash`): restores the exact original
    ///   `pageRanges`, so even a passage whose wording repeats on the original page highlights the
    ///   exact originally selected occurrence (plan I-2).
    /// - Revised PDF (fingerprint differs or is absent): calls `resolveInRevisedDocument(quote:in:)`,
    ///   which searches the whole document by quote alone and never receives `page`, `pageRanges`,
    ///   `prefix`, or `suffix` (DEC-005, REQ-001).
    static func resolve(_ citation: PDFCitation, in document: PDFDocument, currentDocumentHash: String?) -> Resolution {
        if let savedHash = citation.documentHash, !savedHash.isEmpty,
           let currentDocumentHash, !currentDocumentHash.isEmpty,
           savedHash == currentDocumentHash,
           let exact = exactSelection(for: citation, in: document) {
            return .exact(selection: exact, page: citation.page)
        }
        return resolveInRevisedDocument(quote: citation.quote, in: document)
    }

    /// Document-wide search for a revised PDF (DEC-005). By signature, this function does not receive
    /// the original page or surrounding text and can never use them to disambiguate duplicate matches.
    static func resolveInRevisedDocument(quote: String, in document: PDFDocument) -> Resolution {
        let needle = normalizedScalars(quote)
        guard !needle.isEmpty else { return .needsReview(.notFound) }

        let indexed = buildIndexedDocument(document)
        guard indexed.count >= needle.count else { return .needsReview(.notFound) }

        let firstScalar = needle[0]
        var matchStarts: [Int] = []
        let limit = indexed.count - needle.count
        var index = 0
        while index <= limit {
            if indexed[index].scalar == firstScalar {
                var matched = true
                var offset = 1
                while offset < needle.count {
                    if indexed[index + offset].scalar != needle[offset] {
                        matched = false
                        break
                    }
                    offset += 1
                }
                if matched {
                    matchStarts.append(index)
                }
            }
            index += 1
        }

        if matchStarts.isEmpty {
            return .needsReview(.notFound)
        }
        if matchStarts.count > 1 {
            return .needsReview(.multipleMatches(matchStarts.count))
        }

        let start = matchStarts[0]
        let slice = indexed[start..<(start + needle.count)]
        guard let (selection, firstPage) = selectionFromIndexedSlice(slice, in: document) else {
            return .needsReview(.notFound)
        }
        return .relocated(selection: selection, page: firstPage)
    }

    private static func exactSelection(for citation: PDFCitation, in document: PDFDocument) -> PDFSelection? {
        guard !citation.pageRanges.isEmpty else { return nil }
        let combined = PDFSelection(document: document)
        var addedAny = false
        for span in citation.pageRanges {
            let pageIndex = span.page - 1
            guard pageIndex >= 0, pageIndex < document.pageCount, let page = document.page(at: pageIndex) else {
                return nil
            }
            let pageString = (page.string ?? "") as NSString
            guard span.location >= 0, span.length > 0, span.location + span.length <= pageString.length,
                  let part = page.selection(for: NSRange(location: span.location, length: span.length)) else {
                return nil
            }
            combined.add(part)
            addedAny = true
        }
        guard addedAny else { return nil }
        let reconstructed = normalizedScalars(combined.string ?? "")
        let expected = normalizedScalars(citation.quote)
        guard !expected.isEmpty, reconstructed == expected else { return nil }
        return combined
    }

    private struct IndexedScalar {
        let scalar: UnicodeScalar
        let pageIndex: Int
        let utf16Start: Int
        let utf16End: Int
    }

    private static func buildIndexedDocument(_ document: PDFDocument) -> [IndexedScalar] {
        var result: [IndexedScalar] = []
        let space = UnicodeScalar(0x20)!
        var lastWasSpace = true

        for pageIndex in 0..<document.pageCount {
            guard let text = document.page(at: pageIndex)?.string, !text.isEmpty else { continue }
            if !result.isEmpty, !lastWasSpace {
                result.append(IndexedScalar(scalar: space, pageIndex: -1, utf16Start: 0, utf16End: 0))
                lastWasSpace = true
            }
            var utf16Offset = 0
            for scalar in text.unicodeScalars {
                let width = scalar.utf16.count
                if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                    if !lastWasSpace {
                        result.append(IndexedScalar(scalar: space, pageIndex: pageIndex, utf16Start: utf16Offset, utf16End: utf16Offset + width))
                        lastWasSpace = true
                    }
                } else {
                    result.append(IndexedScalar(scalar: scalar, pageIndex: pageIndex, utf16Start: utf16Offset, utf16End: utf16Offset + width))
                    lastWasSpace = false
                }
                utf16Offset += width
            }
        }
        while result.last?.scalar == space {
            result.removeLast()
        }
        return result
    }

    private static func normalizedScalars(_ text: String) -> [UnicodeScalar] {
        var out: [UnicodeScalar] = []
        let space = UnicodeScalar(0x20)!
        var lastWasSpace = true
        for scalar in text.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                if !lastWasSpace {
                    out.append(space)
                    lastWasSpace = true
                }
            } else {
                out.append(scalar)
                lastWasSpace = false
            }
        }
        while out.last == space {
            out.removeLast()
        }
        return out
    }

    private static func selectionFromIndexedSlice(_ slice: ArraySlice<IndexedScalar>, in document: PDFDocument) -> (PDFSelection, Int)? {
        var spansByPage: [(pageIndex: Int, start: Int, end: Int)] = []
        for entry in slice where entry.pageIndex >= 0 {
            if let lastIndex = spansByPage.indices.last, spansByPage[lastIndex].pageIndex == entry.pageIndex {
                spansByPage[lastIndex].start = min(spansByPage[lastIndex].start, entry.utf16Start)
                spansByPage[lastIndex].end = max(spansByPage[lastIndex].end, entry.utf16End)
            } else {
                spansByPage.append((entry.pageIndex, entry.utf16Start, entry.utf16End))
            }
        }
        guard let first = spansByPage.first else { return nil }
        let combined = PDFSelection(document: document)
        var addedAny = false
        for span in spansByPage {
            guard let page = document.page(at: span.pageIndex) else { continue }
            let length = span.end - span.start
            guard length > 0, let part = page.selection(for: NSRange(location: span.start, length: length)) else { continue }
            combined.add(part)
            addedAny = true
        }
        guard addedAny else { return nil }
        return (combined, first.pageIndex + 1)
    }

    private static func extractPrefix(before first: PDFCitation.PageRange, in document: PDFDocument) -> String {
        if let pageText = document.page(at: first.page - 1)?.string, first.location > 0 {
            let ns = pageText as NSString
            let rawStart = max(0, first.location - contextCharacterCount)
            let safeStart = rawStart > 0 && rawStart < ns.length
                ? ns.rangeOfComposedCharacterSequence(at: rawStart).location
                : rawStart
            let length = max(0, min(first.location, ns.length) - safeStart)
            let text = normalizeLineEndings(ns.substring(with: NSRange(location: safeStart, length: length)))
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return text
            }
        }
        if first.page > 1, let prevText = document.page(at: first.page - 2)?.string, !prevText.isEmpty {
            let ns = prevText as NSString
            let rawStart = max(0, ns.length - contextCharacterCount)
            let safeStart = rawStart > 0 && rawStart < ns.length
                ? ns.rangeOfComposedCharacterSequence(at: rawStart).location
                : rawStart
            return normalizeLineEndings(ns.substring(with: NSRange(location: safeStart, length: ns.length - safeStart)))
        }
        return ""
    }

    private static func extractSuffix(after last: PDFCitation.PageRange, in document: PDFDocument) -> String {
        let end = last.location + last.length
        if let pageText = document.page(at: last.page - 1)?.string {
            let ns = pageText as NSString
            if end < ns.length {
                let rawEnd = min(ns.length, end + contextCharacterCount)
                let safeEnd = rawEnd > end && rawEnd < ns.length
                    ? NSMaxRange(ns.rangeOfComposedCharacterSequence(at: rawEnd - 1))
                    : rawEnd
                let clampedEnd = min(ns.length, max(end, safeEnd))
                let text = normalizeLineEndings(ns.substring(with: NSRange(location: end, length: clampedEnd - end)))
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return text
                }
            }
        }
        if last.page < document.pageCount, let nextText = document.page(at: last.page)?.string, !nextText.isEmpty {
            let ns = nextText as NSString
            let rawEnd = min(ns.length, contextCharacterCount)
            let safeEnd = rawEnd > 0 && rawEnd < ns.length
                ? NSMaxRange(ns.rangeOfComposedCharacterSequence(at: rawEnd - 1))
                : rawEnd
            return normalizeLineEndings(ns.substring(with: NSRange(location: 0, length: min(ns.length, safeEnd))))
        }
        return ""
    }

    private static func normalizeLineEndings(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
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
