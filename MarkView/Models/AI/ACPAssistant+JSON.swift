import Foundation

/// Finding the JSON object in what an ACP assistant wrote: ACP has no schema flag, so the answer is read out of the text.
extension ACPAssistant {
    /// How many places where the answer may have started again `parseJSON` tries, latest first.
    private static let restartCandidates = 40

    /// Whether the JSON in `text` is left open, i.e. the answer stopped in the middle of it.
    /// A model often narrates before the answer ("I'll read the key files…") and that narration can
    /// contain a complete `{…}` of its own, so every brace region is scanned: the answer is
    /// unfinished when the last one never closes. Text with no JSON at all is not cut off: it is a
    /// different answer than the one asked for, and a repair turn can still fix that.
    static func looksCutOff(_ text: String) -> Bool {
        guard let last = jsonRegions(text).last else { return false }
        return !last.closed
    }

    /// Where a brace region that is being read stands: how deep it is nested and whether the reader is inside a string.
    private struct BraceScan {
        private var depth = 0
        private var inString = false
        private var escaped = false

        /// Reads one character of the region; true when it closes the region.
        mutating func closes(with character: Character) -> Bool {
            if escaped {
                escaped = false
                return false
            }
            if inString {
                readInString(character)
                return false
            }
            switch character {
            case "\"": inString = true
            case "{", "[": depth += 1
            case "}", "]":
                depth -= 1
                return depth == 0
            default: break
            }
            return false
        }

        private mutating func readInString(_ character: Character) {
            switch character {
            case "\\": escaped = true
            case "\"": inString = false
            default: break
            }
        }
    }

    /// The character that closes the brace region starting at `start`, or nil when it never closes.
    private static func closingIndex(in text: String, from start: String.Index) -> String.Index? {
        var scan = BraceScan()
        return text[start...].indices.first { scan.closes(with: text[$0]) }
    }

    /// Every top-level brace region of `text`, in order: where it starts, the text of the region,
    /// and whether it ever closed. A region that closes is followed by a search for the next one.
    private static func jsonRegions(_ text: String) -> [(text: String, closed: Bool)] {
        var regions: [(text: String, closed: Bool)] = []
        var index = text.startIndex
        while let start = text[index...].firstIndex(of: "{") {
            guard let end = closingIndex(in: text, from: start) else {
                regions.append((String(text[start...]), false))
                return regions
            }
            regions.append((String(text[start...end]), true))
            index = text.index(after: end)
        }
        return regions
    }

    /// The JSON object in `text` (a fenced block, one of its brace regions, or the outermost
    /// braces), when it has every top-level key the schema requires. A model may narrate before
    /// the answer, and that narration may contain braces of its own, so each complete brace region
    /// is a candidate — the largest first, because the answer is the substantial one.
    static func parseJSON(_ text: String, schema: [String: Any]) -> Any? {
        var candidates = [text.trimmingCharacters(in: .whitespacesAndNewlines)]
        if let fence = text.range(of: #"```(?:json)?\s*([\s\S]*?)```"#, options: .regularExpression) {
            candidates.append(String(text[fence]).replacingOccurrences(of: #"^```(?:json)?\s*|```$"#, with: "", options: .regularExpression))
        }
        candidates += jsonRegions(text).filter(\.closed).map(\.text).sorted { $0.count > $1.count }
        // A restart can begin inside the previous attempt's unfinished string, with whitespace after
        // its opening brace. Look for schema keys so nested records cannot crowd out the real answer.
        let required = schema["required"] as? [String] ?? []
        let keys = Set((schema["properties"] as? [String: Any])?.keys.map { $0 } ?? []).union(required)
        let keyPattern = keys.isEmpty ? #"(?:[^"\\]|\\.)*"# : keys.sorted().map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        let pattern = #"\{\s*"(?:\#(keyPattern))"\s*:"#
        let matches = (try? NSRegularExpression(pattern: pattern))?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []
        let starts = matches.suffix(restartCandidates).compactMap { Range($0.range, in: text)?.lowerBound }
        for start in starts.reversed() where start != text.startIndex {
            if let region = jsonRegions(String(text[start...])).first, region.closed { candidates.append(region.text) }
        }
        if let open = text.firstIndex(of: "{"), let close = text.lastIndex(of: "}"), open < close {
            candidates.append(String(text[open...close]))
        }
        for candidate in candidates {
            guard let data = candidate.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  required.allSatisfy({ object[$0] != nil }) else { continue }
            return object
        }
        return nil
    }
}
