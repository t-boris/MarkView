import Foundation

extension BookAnnotator {
    // MARK: - Parts and the book

    static let partsPerCall = 35

    /// Calls describing the parts (folders) from their chapters' summaries, and the book from
    /// the parts; none when no chapter has a summary yet.
    static func partsRequests(view: ArchView, language: String) -> [Built] {
        let chapters = view.nodes.filter { $0.kind == "doc" }
        // Only once the AI has annotated chapters; the scan's first-paragraph texts are not enough.
        guard chapters.contains(where: { $0.summarySignature != nil && !($0.summary ?? "").isEmpty }) else { return [] }
        let title = view.nodes.first { $0.kind == "root" }?.name ?? "Book"
        let byParent = Dictionary(grouping: chapters, by: { $0.parent ?? "d:" })
        let parts = view.nodes.filter { $0.kind == "dir" || $0.kind == "root" }
        let lines = parts.compactMap { partLine($0, view: view, chapters: byParent[$0.id] ?? []) }
        guard !lines.isEmpty else { return [] }
        let chunks = stride(from: 0, to: lines.count, by: partsPerCall).map { Array(lines[$0..<min($0 + partsPerCall, lines.count)]) }
        return chunks.enumerated().map { index, chunk in
            partsCall(chunk, title: title, first: index == 0, language: language)
        }
    }

    /// One part with its sub-parts and the first sentence of each chapter's summary; nil for an empty folder.
    private static func partLine(_ part: ArchNode, view: ArchView, chapters own: [ArchNode]) -> String? {
        let subParts = view.nodes.filter { $0.kind == "dir" && $0.parent == part.id }.map(\.name)
        guard !own.isEmpty || !subParts.isEmpty else { return nil }
        var line = "- \(part.id) (\(own.count) chapters"
        if !subParts.isEmpty { line += ", sub-parts: " + subParts.prefix(12).joined(separator: ", ") }
        line += "): "
        line += own.prefix(40).map { chapter -> String in
            let summary = (chapter.summary ?? "").split(whereSeparator: { ".!?".contains($0) }).first.map(String.init) ?? ""
            return "\"\(chapter.name)\"" + (summary.isEmpty ? "" : " — " + summary)
        }.joined(separator: "; ")
        return line
    }

    /// The call for one chunk of parts; the first one also describes the book.
    private static func partsCall(_ chunk: [String], title: String, first: Bool, language: String) -> Built {
        let system = """
        You write the blurb of each PART of a book assembled from a folder of documents: one sentence \
        saying what the documents in that folder establish and when a reader opens it — facts, not \
        "this folder contains". \(first ? "Then the BOOK itself: 2–3 sentences on what the whole documentation covers, for whom, and where to start. " : "")\
        Write in \(summaryLanguage(language)). Keep ids exactly as listed. Return only JSON.
        """
        var properties: [String: Any] = [
            "parts": [
                "type": "array",
                "items": ["type": "object", "properties": ["id": ["type": "string"], "summary": ["type": "string"]],
                          "required": ["id", "summary"]],
            ],
        ]
        var required = ["parts"]
        if first {
            properties["book"] = ["type": "object", "properties": ["summary": ["type": "string"]], "required": ["summary"]]
            required.append("book")
        }
        return Built(system: system, prompt: "Book: \(title)\n\nParts:\n" + chunk.joined(separator: "\n"),
                     schema: ["type": "object", "properties": properties, "required": required])
    }

    static func applyParts(_ answer: [String: Any], to view: ArchView) -> ArchView {
        var next = view
        var summaries: [String: String] = [:]
        for part in answer["parts"] as? [[String: Any]] ?? [] {
            let id = clean(part["id"]), summary = clean(part["summary"])
            if !id.isEmpty, !summary.isEmpty { summaries[id] = summary }
        }
        let book = clean((answer["book"] as? [String: Any])?["summary"])
        for i in next.nodes.indices {
            if next.nodes[i].kind == "dir", let summary = summaries[next.nodes[i].id] { next.nodes[i].summary = summary }
            if next.nodes[i].kind == "root" {
                if let summary = summaries[next.nodes[i].id] { next.nodes[i].summary = summary }
                if !book.isEmpty { next.nodes[i].summary = book }
            }
        }
        return next
    }
}
