import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// One line per CLI completion, appended to `Application Support/MarkView/ai-calls.jsonl`: what
/// was asked (the caller's label), which assistant and model answered, the effort, how long it
/// took, the tokens and the cost. The file measures the AI workflows (how long discovery rounds
/// take, what an intake costs) without keeping any prompt or answer text.
enum AICallLog {
    struct Entry: Codable {
        var timestamp: Date
        /// The project the call worked for (its readable folder), or "" outside any project.
        var project: String
        /// The caller's label, e.g. "intake:feature", "explore:<slug>", "answer:<slug>".
        var label: String
        var tool: String
        var model: String
        var effort: String
        var seconds: Double
        var inputTokens: Int
        var outputTokens: Int
        var costUSD: Double?
        /// "ok", "failed", "cancelled" or "timeout" (CLI process-level outcome).
        var outcome: String
        /// Result acceptance assessed by `AIOperation` separately from CLI process exit (REQ-009):
        /// "accepted", "repair_needed", "rejected", or nil for raw process-level log entries.
        var acceptance: String? = nil
        /// 1-based attempt number inside `AIOperation`, when recorded at the operation level.
        var attempt: Int? = nil
        /// Short reason `parse` or `validate` rejected a response (never contains secrets or documents).
        var rejectionReason: String? = nil
    }

    static var url: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("MarkView", isDirectory: true).appendingPathComponent("ai-calls.jsonl")
    }

    /// Operation-level log recording validation/acceptance separately from CLI process completion (REQ-009).
    static var operationsURL: URL {
        url.deletingLastPathComponent().appendingPathComponent("ai-operations.jsonl")
    }

    /// Writes in order, off the caller's thread.
    private static let queue = DispatchQueue(label: "markview.ai-call-log")

    static func record(_ entry: Entry, to destination: URL? = nil) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(entry) else { return }
        let url = destination ?? url
        queue.async { try? AtomicFile.append(data + Data("\n".utf8), to: url) }
    }

    /// Records an operation-level acceptance outcome into `ai-operations.jsonl` (or a test destination).
    static func recordOperation(_ entry: Entry, to destination: URL? = nil) {
        record(entry, to: destination ?? operationsURL)
    }

    /// Wait for queued writes before removing a temporary destination.
    static func waitForPendingWrites() { queue.sync {} }

    /// How long a call of one work usually takes: the median of the recent calls that ended well, in seconds. The calls of
    /// `project` are taken when it has `enough` of them, else those of every project; nil when even those are too few. A call's
    /// label is the work ("intake:feature") or the work and a key of its own ("intake:feature:1a2b3c4d"). Only the end of the
    /// log is read (`recent` bytes), so the answer follows the models in use now; call it off the main thread.
    static func usualSeconds(of work: String, project: String, from source: URL? = nil, recent: Int = 4_000_000,
                             enough: Int = 3) -> Double? {
        let calls = read(last: recent, from: source ?? url).filter {
            $0.outcome == "ok" && ($0.label == work || $0.label.hasPrefix(work + ":"))
        }
        let here = calls.filter { $0.project == project }
        let seconds = (here.count >= enough ? here : calls).map(\.seconds).sorted()
        guard seconds.count >= enough else { return nil }
        let middle = seconds.count / 2
        return seconds.count.isMultiple(of: 2) ? (seconds[middle - 1] + seconds[middle]) / 2 : seconds[middle]
    }

    /// The entries in the last `bytes` of the log, oldest first. A line cut by where the reading starts is left out.
    private static func read(last bytes: Int, from source: URL) -> [Entry] {
        guard let handle = try? FileHandle(forReadingFrom: source) else { return [] }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let start = size > UInt64(bytes) ? size - UInt64(bytes) : 0
        guard (try? handle.seek(toOffset: start)) != nil, var data = try? handle.readToEnd() else { return [] }
        if start > 0 { data = data.firstIndex(of: 0x0A).map { data[data.index(after: $0)...] } ?? Data() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return JSONLinesFile.decode(Entry.self, from: String(decoding: data, as: UTF8.self), using: decoder, owner: "AI call log").records
    }

    /// Entries of the log, oldest first; damaged lines are skipped.
    static func read(from source: URL? = nil) -> [Entry] {
        guard let text = try? String(contentsOf: source ?? url, encoding: .utf8) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return JSONLinesFile.decode(Entry.self, from: text, using: decoder, owner: "AI call log").records
    }
}
