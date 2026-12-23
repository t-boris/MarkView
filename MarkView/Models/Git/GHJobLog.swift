import Foundation
import os

/// One line of a job log, without its timestamp.
struct GHLogLine: Hashable, Sendable {
    let index: Int
    let text: String
    /// ##[error] lines and compiler-style "error:" lines.
    let isError: Bool
    let isWarning: Bool
}

enum GHJobLog {
    /// Split a job's log into its steps. The log marks where steps begin: after "Set up job"
    /// each step opens with a top-level `##[group]Run …` line, post steps with "Post job
    /// cleanup.", and "Complete job" with "Cleaning up orphan processes". Steps are walked in
    /// order; a `Run` marker only moves on once the next step has started (by the steps'
    /// whole-second times), so the inner steps of composite actions stay in their step.
    static func split(_ log: String, steps: [GHStep]) -> [Int: [GHLogLine]] {
        // Skipped steps print nothing.
        var cursor = StepCursor(ran: steps.filter { ($0.conclusion ?? "").lowercased() != "skipped" })
        var result: [Int: [GHLogLine]] = [:]
        var index = 0
        for raw in log.split(separator: "\n", omittingEmptySubsequences: false) {
            let (text, date) = unstamped(String(raw))
            cursor.follow(text, at: date)
            if text == "##[endgroup]" { continue }
            result[cursor.stepNumber, default: []].append(logLine(text, index: index))
            index += 1
        }
        return result
    }

    /// The step the walk through the log is in.
    private struct StepCursor {
        let ran: [GHStep]
        private var position = 0

        init(ran: [GHStep]) { self.ran = ran }

        var stepNumber: Int { ran.isEmpty ? 0 : ran[position].number }

        /// Moves on when `text` marks the start of a later step.
        mutating func follow(_ text: String, at date: Date?) {
            if text.hasPrefix("##[group]Run ") {
                advance(where: { !Self.isPost($0) && !Self.isComplete($0) }, at: date)
            } else if text == "Post job cleanup." {
                advance(where: Self.isPost, at: nil)
            } else if text.hasPrefix("Cleaning up orphan processes") {
                advance(where: Self.isComplete, at: nil)
            }
        }

        private static func isPost(_ step: GHStep) -> Bool { step.name.hasPrefix("Post ") }
        private static func isComplete(_ step: GHStep) -> Bool { step.name == "Complete job" }

        private mutating func advance(where match: (GHStep) -> Bool, at date: Date?) {
            guard let next = ran.indices.first(where: { $0 > position && match(ran[$0]) }) else { return }
            if let date, let start = GHDate.parse(ran[next].startedAt), date < start { return }
            position = next
        }
    }

    /// A raw line without its byte order mark, carriage return and timestamp, with the time the stamp named.
    private static func unstamped(_ raw: String) -> (text: String, date: Date?) {
        var line = raw
        if line.hasPrefix("\u{FEFF}") { line.removeFirst() }
        if line.hasSuffix("\r") { line.removeLast() }
        guard line.count > 29, line.dropFirst(4).first == "-", let space = line.firstIndex(of: " ") else { return (line, nil) }
        return (String(line[line.index(after: space)...]), parseStamp(String(line[..<space])))
    }

    private static func logLine(_ raw: String, index: Int) -> GHLogLine {
        let lower = raw.lowercased()
        let isError = raw.hasPrefix("##[error]") || mentionsError(lower)
        let isWarning = !isError && (raw.hasPrefix("##[warning]") || lower.contains(" warning:"))
        return GHLogLine(index: index, text: readable(raw), isError: isError, isWarning: isWarning)
    }

    private static func mentionsError(_ lower: String) -> Bool {
        lower.contains(" error:") || lower.hasPrefix("error:")
            || lower.contains("** build failed **") || lower.contains("fatal:")
    }

    /// Workflow commands as readable text.
    private static func readable(_ raw: String) -> String {
        var text = raw
        for (marker, replacement) in [("##[group]", "▸ "), ("##[error]", "Error: "), ("##[warning]", "Warning: "),
                                      ("##[notice]", "Notice: "), ("##[debug]", "")] where text.hasPrefix(marker) {
            text = replacement + text.dropFirst(marker.count)
        }
        return text
    }

    // The formatter is accessed only while this lock is held.
    private static let stampFormatter: OSAllocatedUnfairLock<ISO8601DateFormatter> = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return OSAllocatedUnfairLock(uncheckedState: f)
    }()

    /// "2026-09-25T11:51:34.4762030Z" (7 fraction digits) → Date.
    private static func parseStamp(_ stamp: String) -> Date? {
        guard stamp.hasSuffix("Z"), let dot = stamp.firstIndex(of: ".") else { return GHDate.parse(stamp) }
        let fraction = stamp[stamp.index(after: dot)..<stamp.index(before: stamp.endIndex)]
        let trimmed = String(stamp[..<dot]) + "." + fraction.prefix(3) + "Z"
        return stampFormatter.withLock { $0.date(from: trimmed) }
    }
}
