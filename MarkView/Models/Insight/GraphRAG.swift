import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// GraphRAG — Recursive Insight prompt building: content classification, skeleton, sections
@MainActor
class GraphRAG: ObservableObject {
    let db: SemanticDatabase

    init(db: SemanticDatabase) {
        self.db = db
    }

    /// Phase 0: classify the source corpus into one of `InsightContentType`.
    /// Single fast LLM call on the first ~12 KB of concatenated source text.
    /// Returns `.general` on any failure — caller should treat as a safe default
    /// rather than failing the whole pipeline.
    func classifyContent(
        folderURL: URL,
        mdFiles: [URL]
    ) async -> InsightContentType {
        guard !mdFiles.isEmpty else { return .general }

        // Build a small sample: first 1500 bytes from up to 8 files.
        var sample = ""
        var totalBytes = 0
        let perFileCap = 1500
        let totalCap = 12_000
        let maxFiles = min(8, mdFiles.count)
        for fileURL in mdFiles.prefix(maxFiles) {
            guard let body = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
            // Take first ~perFileCap CHARACTERS (not bytes) — close enough,
            // avoids C-string conversion churn.
            let head = String(body.prefix(perFileCap))
            sample += "## \(fileURL.lastPathComponent)\n\(head)\n\n"
            totalBytes += head.utf8.count
            if totalBytes >= totalCap { break }
        }
        if sample.isEmpty { return .general }

        let allCases = InsightContentType.allCases.map { $0.rawValue }.joined(separator: ", ")
        let systemPrompt = """
        You classify a corpus of text into ONE of these categories: \(allCases).
        Respond with ONLY the category string (e.g. "philosophy"). No prose, no JSON, no explanation.
        Pick the SINGLE best fit; use "general" only if the corpus is genuinely mixed or unclear.
        """
        let userMessage = """
        Folder name: \(folderURL.lastPathComponent)
        First-page samples from up to 8 files:
        \(sample)
        """

        do {
            var classifyRequest = CLICompletion.Request(project: folderURL, prompt: userMessage, systemPrompt: systemPrompt)
            classifyRequest.effort = "low"
            classifyRequest.readsAnswerText = true
            let result = try await AIOperation<CLICompletion.Request, CLICompletion.Result>.ask(
                classifyRequest, name: "insight-classify")
            result.record(in: db)
            let token = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
                .replacingOccurrences(of: "\"", with: "")
                .replacingOccurrences(of: "'", with: "")
            let firstWord = String(token.split(separator: " ").first ?? "")
            if let t = InsightContentType(rawValue: firstWord) { return t }
            // Best-effort substring match if model padded the answer.
            for t in InsightContentType.allCases where token.contains(t.rawValue) {
                return t
            }
            return .general
        } catch {
            AppLog.insight.error("classifyContent failed, defaulting to .general: \(String(describing: error))")
            return .general
        }
    }
}
