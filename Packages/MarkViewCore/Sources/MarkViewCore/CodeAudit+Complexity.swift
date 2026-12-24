
/// Cyclomatic complexity: the decision points of a body.
extension CodeAudit {
    /// The decision points on the lines `start...end` (1-based) of comment- and string-stripped source.
    static func decisions(_ stripped: [String], from start: Int, to end: Int, language: StaticCodeLanguage) -> Int {
        guard start >= 1, start <= stripped.count else { return 0 }
        let counter = DecisionCounter(language: language)
        return stripped[(start - 1)..<min(end, stripped.count)].reduce(0) { $0 + counter.decisions(in: Array($1.utf8)) }
    }

    static func isIdentifierByte(_ byte: UInt8) -> Bool {
        (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A) || byte == 0x5F || byte >= 0x80
    }
}

/// Counts the branching words and operators of one line, by the rules of one language.
private struct DecisionCounter {
    let language: StaticCodeLanguage
    private let words: Set<String>
    /// `cond ? a : b`; a `?` glued to a name is an optional, not a branch.
    private let countsTernary: Bool
    private let countsMatchArms: Bool

    init(language: StaticCodeLanguage) {
        self.language = language
        words = Self.words(of: language)
        countsTernary = language == .swift || language == .javascript || language == .typescript || language == .cFamily
        countsMatchArms = language == .rust
    }

    private static func words(of language: StaticCodeLanguage) -> Set<String> {
        switch language {
        case .swift: return ["if", "guard", "for", "while", "case", "catch"]
        case .javascript, .typescript: return ["if", "for", "while", "case", "catch"]
        // `foreach` is the loop of C#.
        case .cFamily: return ["if", "for", "foreach", "while", "case", "catch"]
        case .python: return ["if", "elif", "for", "while", "except", "and", "or"]
        case .go: return ["if", "for", "case"]
        case .rust: return ["if", "for", "while"]
        case .other: return []
        }
    }

    func decisions(in bytes: [UInt8]) -> Int {
        var total = 0
        var index = 0
        var previousWord = ""
        while index < bytes.count {
            guard CodeAudit.isIdentifierByte(bytes[index]) else {
                let symbol = readOperator(bytes, at: index)
                total += symbol.decisions
                index += symbol.width
                continue
            }
            let wordStart = index
            while index < bytes.count, CodeAudit.isIdentifierByte(bytes[index]) { index += 1 }
            let word = String(decoding: bytes[wordStart..<index], as: UTF8.self)
            let isDirective = wordStart > 0 && bytes[wordStart - 1] == 0x23 // #if
            if !isDirective, isDecision(word, after: previousWord) { total += 1 }
            previousWord = word
        }
        return total
    }

    private func isDecision(_ word: String, after previousWord: String) -> Bool {
        // `if case`, `guard case`, `for case`, `while case` are one decision, not two.
        let isPatternOfDecision = word == "case" && ["if", "guard", "for", "while"].contains(previousWord)
        return words.contains(word) && !isPatternOfDecision
    }

    /// What the punctuation at `index` counts, and how many bytes it takes.
    private func readOperator(_ bytes: [UInt8], at index: Int) -> (decisions: Int, width: Int) {
        let byte = bytes[index]
        let next = self.byte(bytes, index + 1)
        if (byte == 0x26 && next == 0x26) || (byte == 0x7C && next == 0x7C) { // && ||
            return (language == .python ? 0 : 1, 2)
        }
        if countsMatchArms, byte == 0x3D, next == 0x3E { return (1, 2) } // =>
        return (isTernaryMark(bytes, at: index) ? 1 : 0, 1)
    }

    /// A `?` with space on both sides.
    private func isTernaryMark(_ bytes: [UInt8], at index: Int) -> Bool {
        countsTernary && bytes[index] == 0x3F && isSpace(byte(bytes, index - 1)) && isSpace(byte(bytes, index + 1))
    }

    private func byte(_ bytes: [UInt8], _ index: Int) -> UInt8? { bytes.indices.contains(index) ? bytes[index] : nil }

    private func isSpace(_ byte: UInt8?) -> Bool { byte == 0x20 || byte == 0x09 }
}
