import Foundation

/// Reading the paths of diff headers, including git's C-quoted form.
extension UnifiedDiffParser {
    private static let simpleEscapes: [Character: UInt8] = [
        "\\": 0x5C, "\"": 0x22, "n": 0x0A, "r": 0x0D, "t": 0x09, "b": 0x08, "f": 0x0C, "a": 0x07, "v": 0x0B
    ]

    /// The old and new paths of a `diff --git` line.
    static func parseDiffGitHeader(_ line: String) -> (String?, String?) {
        let rest = String(line.dropFirst("diff --git ".count))
        guard !rest.isEmpty, let (old, new) = splitGitHeaderPaths(rest) else { return (nil, nil) }
        return (stripGitPrefix(old, prefix: "a/"), stripGitPrefix(new, prefix: "b/"))
    }

    static func parseUnifiedHeaderPath(_ raw: String, prefixToStrip: String) -> String? {
        let candidate: String
        if raw.hasPrefix("\""), let (quoted, _) = readQuotedToken(raw) {
            candidate = quoted
        } else if let tabIdx = raw.firstIndex(of: "\t") {
            candidate = String(raw[..<tabIdx])
        } else {
            candidate = raw
        }
        if candidate == "/dev/null" || candidate.isEmpty {
            return nil
        }
        return stripGitPrefix(candidate, prefix: prefixToStrip)
    }

    static func unquoteGitPath(_ raw: String) -> String {
        guard raw.hasPrefix("\""), let (decoded, _) = readQuotedToken(raw) else {
            return raw
        }
        return decoded
    }

    /// Splits the two paths of a `diff --git` line, decoded but still carrying their `a/` and `b/` prefixes.
    private static func splitGitHeaderPaths(_ rest: String) -> (String, String)? {
        if rest.hasPrefix("\"") {
            guard let (first, remainder) = readQuotedToken(rest) else { return nil }
            return (first, unquoteGitPath(remainder.trimmingCharacters(in: .whitespaces)))
        }
        if rest.hasSuffix("\""), let quoteStart = rest.range(of: " \"", options: .backwards) {
            let (first, second) = halves(of: rest, at: quoteStart)
            return (first, unquoteGitPath(second))
        }
        return splitUnquotedPaths(rest)
    }

    /// Unquoted paths may contain spaces: an exact `a/<p> b/<p>` split wins over the last ` b/`, then the first space.
    private static func splitUnquotedPaths(_ rest: String) -> (String, String)? {
        var searchStart = rest.startIndex
        var fallback: (String, String)?
        while let splitRange = rest.range(of: " b/", range: searchStart..<rest.endIndex) {
            let (left, right) = halves(of: rest, at: splitRange)
            if left.hasPrefix("a/") {
                if left.dropFirst(2) == right.dropFirst(2) {
                    return (left, right)
                }
                fallback = (left, right)
            }
            searchStart = splitRange.upperBound
        }
        if let fallback { return fallback }

        let parts = rest.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard parts.count == 2 else { return nil }
        return (String(parts[0]), String(parts[1]))
    }

    /// The text before the separating space and after it.
    private static func halves(of text: String, at separator: Range<String.Index>) -> (String, String) {
        (String(text[..<separator.lowerBound]), String(text[text.index(after: separator.lowerBound)...]))
    }

    private static func stripGitPrefix(_ path: String, prefix: String) -> String {
        if path.hasPrefix(prefix) {
            return String(path.dropFirst(prefix.count))
        }
        return path
    }

    /// Reads a C-quoted git path starting with `"` and decodes escape sequences including UTF-8 octals.
    private static func readQuotedToken(_ text: String) -> (String, String)? {
        guard text.hasPrefix("\"") else { return nil }
        var bytes: [UInt8] = []
        var idx = text.index(after: text.startIndex)
        while idx < text.endIndex {
            let ch = text[idx]
            if ch == "\"" {
                let decoded = String(decoding: bytes, as: UTF8.self)
                let remainder = String(text[text.index(after: idx)...])
                return (decoded, remainder)
            }
            if ch == "\\" {
                let escapeIndex = text.index(after: idx)
                guard escapeIndex < text.endIndex else { break }
                idx = decodeEscape(in: text, at: escapeIndex, into: &bytes)
            } else {
                bytes.append(contentsOf: String(ch).utf8)
                idx = text.index(after: idx)
            }
        }
        return nil
    }

    /// Appends what the escape at `index` (the character after the backslash) stands for; returns where reading goes on.
    private static func decodeEscape(in text: String, at index: String.Index, into bytes: inout [UInt8]) -> String.Index {
        let escape = text[index]
        if ("0"..."7").contains(escape) {
            return decodeOctal(in: text, at: index, into: &bytes)
        }
        if let byte = simpleEscapes[escape] {
            bytes.append(byte)
        } else {
            bytes.append(contentsOf: String(escape).utf8)
        }
        return text.index(after: index)
    }

    /// Up to three octal digits are one byte of the path's UTF-8.
    private static func decodeOctal(in text: String, at start: String.Index, into bytes: inout [UInt8]) -> String.Index {
        var digits = String(text[start])
        var cursor = text.index(after: start)
        while digits.count < 3 && cursor < text.endIndex, ("0"..."7").contains(text[cursor]) {
            digits.append(text[cursor])
            cursor = text.index(after: cursor)
        }
        if let value = UInt8(digits, radix: 8) {
            bytes.append(value)
        }
        return cursor
    }
}
