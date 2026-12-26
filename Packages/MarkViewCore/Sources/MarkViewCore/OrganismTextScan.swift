import func Darwin.memmem

/// Plain substring tests over source text, for the analyzers that ask hundreds of questions of every file.
/// `String.contains` compares characters one by one and took most of the time of an analysis; these compare bytes.
enum OrganismTextScan {
    /// True when `text` holds `needle` byte for byte.
    static func contains(_ text: String, _ needle: String) -> Bool {
        var haystack = text
        return haystack.withUTF8 { bytes in holds(bytes, needle) }
    }

    /// True when `text` holds at least one of `needles`.
    static func containsAny(_ text: String, _ needles: [String]) -> Bool {
        guard !needles.isEmpty else { return false }
        var haystack = text
        return haystack.withUTF8 { bytes in needles.contains { holds(bytes, $0) } }
    }

    /// How many of `needles` `text` holds.
    static func count(in text: String, of needles: [String]) -> Int {
        var haystack = text
        return haystack.withUTF8 { bytes in needles.reduce(0) { $0 + (holds(bytes, $1) ? 1 : 0) } }
    }

    private static func holds(_ bytes: UnsafeBufferPointer<UInt8>, _ needle: String) -> Bool {
        guard let base = bytes.baseAddress else { return false }
        var copy = needle
        return copy.withUTF8 { needleBytes in
            guard let needleBase = needleBytes.baseAddress, needleBytes.count <= bytes.count else { return false }
            return memmem(base, bytes.count, needleBase, needleBytes.count) != nil
        }
    }
}

extension OrganismTextScan {
    /// The lowercased words of a declared name, split at separators, camel-case humps, and acronym boundaries
    /// (e.g. `ACPAssistant` → `["acp", "assistant"]`, `URLSession` → `["url", "session"]`).
    static func identifierTokens(_ path: String) -> [String] {
        var tokens: [String] = [], current = ""
        var prevWasLower = false, prevWasUpper = false
        func closeToken() {
            if !current.isEmpty { tokens.append(current.lowercased()) }
            current = ""
        }
        for ch in path {
            if "/_-. ".contains(ch) {
                closeToken()
                prevWasLower = false
                prevWasUpper = false
            } else if ch.isUppercase && prevWasLower {
                closeToken()
                current = String(ch)
                prevWasLower = false
                prevWasUpper = true
            } else if ch.isLowercase && prevWasUpper && current.count > 1 {
                let last = current.removeLast()
                closeToken()
                current = String(last) + String(ch)
                prevWasLower = true
                prevWasUpper = false
            } else {
                current.append(ch)
                prevWasLower = ch.isLowercase
                prevWasUpper = ch.isUppercase
            }
        }
        closeToken()
        return tokens
    }
}
