import Foundation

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
