// MARK: - Lightweight Lexer

struct StaticToken: Equatable {
    enum Kind: Equatable, Sendable {
        case identifier(String)
        case dot          // . ?. !. :: ->
        case lparen       // (
        case rparen       // )
        case lbrace       // {
        case rbrace       // }
        case lbracket     // [
        case rbracket     // ]
        case langle       // <
        case rangle       // >
        case assign       // = (single)
        case colon        // : (single)
        case comma        // ,
        case question     // ?
        case arrow        // =>
        case semicolon    // ;
        case other
    }

    let kind: Kind
    let utf8Start: Int
    let utf8End: Int
}

enum StaticLexer {
    static func isIdentStart(_ byte: UInt8) -> Bool {
        (byte >= 0x41 && byte <= 0x5A) // A-Z
            || (byte >= 0x61 && byte <= 0x7A) // a-z
            || byte == 0x5F // _
            || byte == 0x24 // $
    }

    static func isIdentContinue(_ byte: UInt8) -> Bool {
        isIdentStart(byte) || (byte >= 0x30 && byte <= 0x39)
    }

    static func tokenize(line: String) -> [StaticToken] {
        let bytes = Array(line.utf8)
        var tokens: [StaticToken] = []
        var i = 0
        while i < bytes.count {
            if isBlank(bytes[i]) {
                i += 1
                continue
            }
            let token = token(in: bytes, at: i)
            tokens.append(token)
            i = token.utf8End
        }
        return tokens
    }

    private static func isBlank(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0D || byte == 0x0A
    }

    private static func isDigit(_ byte: UInt8) -> Bool {
        byte >= 0x30 && byte <= 0x39
    }

    /// The token that starts at `start`, which is not blank.
    private static func token(in bytes: [UInt8], at start: Int) -> StaticToken {
        let byte = bytes[start]
        if byte == 0x60, let escaped = escapedIdentifier(in: bytes, at: start) { return escaped }
        if isIdentStart(byte) {
            let end = endOfRun(in: bytes, from: start + 1, while: isIdentContinue)
            let word = String(decoding: bytes[start..<end], as: UTF8.self)
            return StaticToken(kind: .identifier(word), utf8Start: start, utf8End: end)
        }
        if isDigit(byte) {
            let end = endOfRun(in: bytes, from: start + 1) { isDigit($0) || $0 == 0x5F || $0 == 0x2E }
            return StaticToken(kind: .other, utf8Start: start, utf8End: end)
        }
        let (kind, length) = byte == 0x2E ? dotOperator(in: bytes, at: start) : punctuation(in: bytes, at: start)
        return StaticToken(kind: kind, utf8Start: start, utf8End: start + length)
    }

    private static func endOfRun(in bytes: [UInt8], from start: Int, while belongs: (UInt8) -> Bool) -> Int {
        var end = start
        while end < bytes.count && belongs(bytes[end]) { end += 1 }
        return end
    }

    /// A backtick-escaped Swift identifier like `default`.
    private static func escapedIdentifier(in bytes: [UInt8], at start: Int) -> StaticToken? {
        let close = endOfRun(in: bytes, from: start + 1, while: isIdentContinue)
        guard close > start + 1, close < bytes.count, bytes[close] == 0x60 else { return nil }
        let word = String(decoding: bytes[(start + 1)..<close], as: UTF8.self)
        return StaticToken(kind: .identifier(word), utf8Start: start, utf8End: close + 1)
    }

    /// `.`, or a range operator (`..`, `...`, `..<`), which is not a member access.
    private static func dotOperator(in bytes: [UInt8], at start: Int) -> (StaticToken.Kind, Int) {
        guard start + 1 < bytes.count, bytes[start + 1] == 0x2E else { return (.dot, 1) }
        let isThree = start + 2 < bytes.count && (bytes[start + 2] == 0x2E || bytes[start + 2] == 0x3C)
        return (.other, isThree ? 3 : 2)
    }

    private static let pairOperators: [String: StaticToken.Kind] = [
        "?.": .dot, "??": .other, "!.": .dot, "!=": .other, "::": .dot,
        ":=": .assign, // Go short variable declaration
        "=>": .arrow, "==": .other, "->": .other, "-=": .other, "<=": .other, ">=": .other,
        "+=": .other, "*=": .other, "/=": .other, "%=": .other, "&=": .other, "|=": .other, "^=": .other
    ]

    private static let singleOperators: [UInt8: StaticToken.Kind] = [
        0x3F: .question, 0x3A: .colon, 0x3D: .assign,
        0x28: .lparen, 0x29: .rparen, 0x7B: .lbrace, 0x7D: .rbrace, 0x5B: .lbracket, 0x5D: .rbracket,
        0x3C: .langle, 0x3E: .rangle, 0x2C: .comma, 0x3B: .semicolon
    ]

    private static func punctuation(in bytes: [UInt8], at start: Int) -> (StaticToken.Kind, Int) {
        if start + 1 < bytes.count {
            let pair = String(decoding: bytes[start...(start + 1)], as: UTF8.self)
            if let kind = pairOperators[pair] {
                let isStrictEquality = pair == "==" && start + 2 < bytes.count && bytes[start + 2] == 0x3D
                return (kind, isStrictEquality ? 3 : 2)
            }
        }
        return (singleOperators[bytes[start]] ?? .other, 1)
    }
}
