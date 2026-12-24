import Foundation
import PDFKit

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

        let matchStarts = (0...(indexed.count - needle.count)).filter { start in
            needle.indices.allSatisfy { indexed[start + $0].scalar == needle[$0] }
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

    /// Stands for every run of whitespace in the indexed text and in the quote.
    private static let space: UnicodeScalar = " "

    private static func buildIndexedDocument(_ document: PDFDocument) -> [IndexedScalar] {
        var result: [IndexedScalar] = []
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
                let isSpace = CharacterSet.whitespacesAndNewlines.contains(scalar)
                if !(isSpace && lastWasSpace) {
                    result.append(IndexedScalar(scalar: isSpace ? space : scalar, pageIndex: pageIndex,
                                                utf16Start: utf16Offset, utf16End: utf16Offset + width))
                }
                lastWasSpace = isSpace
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
        var lastWasSpace = true
        for scalar in text.unicodeScalars {
            let isSpace = CharacterSet.whitespacesAndNewlines.contains(scalar)
            if !(isSpace && lastWasSpace) {
                out.append(isSpace ? space : scalar)
            }
            lastWasSpace = isSpace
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
