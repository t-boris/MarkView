
/// Blanks the comments (and optionally the literals) of a source file byte by byte, keeping every newline.
struct StaticLexicalStripper {
    private static let newline: UInt8 = 0x0A
    private static let space: UInt8 = 0x20
    private static let slash: UInt8 = 0x2F
    private static let star: UInt8 = 0x2A
    private static let hash: UInt8 = 0x23
    private static let doubleQuote: UInt8 = 0x22
    private static let singleQuote: UInt8 = 0x27
    private static let backtick: UInt8 = 0x60
    private static let backslash: UInt8 = 0x5C

    private let bytes: [UInt8]
    private let language: StaticCodeLanguage
    private let stripStrings: Bool
    private var out: [UInt8] = []
    private var i = 0

    private init(bytes: [UInt8], language: StaticCodeLanguage, stripStrings: Bool) {
        self.bytes = bytes
        self.language = language
        self.stripStrings = stripStrings
        out.reserveCapacity(bytes.count)
    }

    static func strip(_ text: String, language: StaticCodeLanguage, stripStrings: Bool) -> [String] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var stripper = StaticLexicalStripper(
            bytes: Array(normalized.utf8), language: language, stripStrings: stripStrings)
        stripper.run()
        return String(decoding: stripper.out, as: UTF8.self).components(separatedBy: "\n")
    }

    private mutating func run() {
        while i < bytes.count {
            // The order matters: a comment opener wins over a literal, and a longer literal opener over a shorter one.
            if skipLineComment() || skipBlockComment() { continue }
            if readSwiftHash() || readRustRawString() || readTripleQuoted() { continue }
            if readString() || readBacktickString() || readSingleQuoted() { continue }
            keep()
        }
    }

    // MARK: Cursor

    /// The byte `offset` places ahead of the cursor, or nil past the end.
    private func byte(ahead offset: Int) -> UInt8? {
        i + offset < bytes.count ? bytes[i + offset] : nil
    }

    /// Copies the current byte as it is.
    private mutating func keep() {
        out.append(bytes[i])
        i += 1
    }

    /// Replaces `count` bytes with spaces, keeping newlines.
    private mutating func blank(_ count: Int = 1) {
        for _ in 0..<count {
            out.append(bytes[i] == Self.newline ? Self.newline : Self.space)
            i += 1
        }
    }

    /// Passes over `count` bytes of a literal, blanking them when literals are stripped.
    private mutating func readLiteral(_ count: Int = 1) {
        if stripStrings {
            blank(count)
        } else {
            for _ in 0..<count { keep() }
        }
    }

    // MARK: Comments

    /// Python `#` comments, C-style `//` comments elsewhere.
    private mutating func skipLineComment() -> Bool {
        let opens = language.usesHashLineComments
            ? bytes[i] == Self.hash
            : bytes[i] == Self.slash && byte(ahead: 1) == Self.slash
        guard opens else { return false }
        while i < bytes.count && bytes[i] != Self.newline {
            blank()
        }
        return true
    }

    /// C-style `/* ... */` comments, nested in Swift and Rust.
    private mutating func skipBlockComment() -> Bool {
        guard !language.usesHashLineComments, bytes[i] == Self.slash, byte(ahead: 1) == Self.star else { return false }
        blank(2)
        var depth = 1
        while i < bytes.count && depth > 0 {
            if language.supportsNestedBlockComments && bytes[i] == Self.slash && byte(ahead: 1) == Self.star {
                depth += 1
                blank(2)
            } else if bytes[i] == Self.star && byte(ahead: 1) == Self.slash {
                depth -= 1
                blank(2)
            } else {
                blank()
            }
        }
        return true
    }

    // MARK: Raw strings

    private func hashRun(from start: Int) -> Int {
        var end = start
        while end < bytes.count && bytes[end] == Self.hash { end += 1 }
        return end - start
    }

    /// True when `count` hashes start at `start`; the caller has checked that they are inside the file.
    private func hasHashes(_ count: Int, from start: Int) -> Bool {
        (0..<count).allSatisfy { bytes[start + $0] == Self.hash }
    }

    private func closesRawString(hashCount: Int) -> Bool {
        bytes[i] == Self.doubleQuote && i + hashCount < bytes.count && hasHashes(hashCount, from: i + 1)
    }

    private func closesRawTripleString(hashCount: Int) -> Bool {
        bytes[i] == Self.doubleQuote && i + 2 + hashCount < bytes.count
            && bytes[i + 1] == Self.doubleQuote && bytes[i + 2] == Self.doubleQuote
            && hasHashes(hashCount, from: i + 3)
    }

    /// Swift extended regexes `#/.../#`, strings `#"..."#` and `#"""..."""#`. Any other `#` (`#if`, `#selector`) stays verbatim.
    private mutating func readSwiftHash() -> Bool {
        guard language == .swift, bytes[i] == Self.hash else { return false }
        let hashCount = hashRun(from: i)
        if byte(ahead: hashCount) == Self.slash {
            readSwiftRegex(hashCount: hashCount)
            return true
        }
        guard byte(ahead: hashCount) == Self.doubleQuote else {
            keep()
            return true
        }
        let isTriple = byte(ahead: hashCount + 2) != nil
            && byte(ahead: hashCount + 1) == Self.doubleQuote && byte(ahead: hashCount + 2) == Self.doubleQuote
        readLiteral(hashCount + (isTriple ? 3 : 1))
        readSwiftRawBody(hashCount: hashCount, isTriple: isTriple)
        return true
    }

    /// An extended regex literal `#/.../#`: a literal like a string, whatever words it holds.
    private mutating func readSwiftRegex(hashCount: Int) {
        readLiteral(hashCount + 1)
        while i < bytes.count {
            if bytes[i] == Self.backslash, i + 1 < bytes.count { readLiteral(2); continue }
            if bytes[i] == Self.slash, i + hashCount < bytes.count, hasHashes(hashCount, from: i + 1) {
                readLiteral(1 + hashCount)
                return
            }
            readLiteral()
        }
    }

    private mutating func readSwiftRawBody(hashCount: Int, isTriple: Bool) {
        while i < bytes.count {
            if readRawEscape(hashCount: hashCount) { continue }
            if isTriple {
                if closesRawTripleString(hashCount: hashCount) {
                    readLiteral(3 + hashCount)
                    return
                }
            } else {
                if bytes[i] == Self.newline { return }
                if closesRawString(hashCount: hashCount) {
                    readLiteral(1 + hashCount)
                    return
                }
            }
            readLiteral()
        }
    }

    /// `\#n` in a raw string with as many hashes as its delimiter.
    private mutating func readRawEscape(hashCount: Int) -> Bool {
        guard bytes[i] == Self.backslash else { return false }
        let escapeHashes = hashRun(from: i + 1)
        guard escapeHashes == hashCount, i + 1 + escapeHashes < bytes.count else { return false }
        readLiteral(min(bytes.count - i, 2 + escapeHashes))
        return true
    }

    /// Rust raw strings `r"..."` and `r#"..."#`.
    private mutating func readRustRawString() -> Bool {
        guard language == .rust, bytes[i] == UInt8(ascii: "r"),
              i == 0 || !StaticLexer.isIdentContinue(bytes[i - 1]) else { return false }
        let hashCount = hashRun(from: i + 1)
        guard byte(ahead: 1 + hashCount) == Self.doubleQuote else { return false }
        readLiteral(hashCount + 2)
        while i < bytes.count {
            if closesRawString(hashCount: hashCount) {
                readLiteral(1 + hashCount)
                break
            }
            readLiteral()
        }
        return true
    }

    // MARK: Quoted strings

    private func isTripled(_ quote: UInt8) -> Bool {
        bytes[i] == quote && byte(ahead: 1) == quote && byte(ahead: 2) == quote
    }

    private func allowsTripleQuote(_ quote: UInt8) -> Bool {
        if quote == Self.doubleQuote { return language == .swift || language == .python || language == .cFamily }
        return quote == Self.singleQuote && language == .python
    }

    /// `"""..."""` (Swift, Python, C-family) and `'''...'''` (Python).
    private mutating func readTripleQuoted() -> Bool {
        let quote = bytes[i]
        guard allowsTripleQuote(quote), isTripled(quote) else { return false }
        readLiteral(3)
        while i < bytes.count {
            if bytes[i] == Self.backslash && i + 1 < bytes.count {
                readLiteral(2)
            } else if isTripled(quote) {
                readLiteral(3)
                break
            } else {
                readLiteral()
            }
        }
        return true
    }

    /// The literal that opens at the cursor, up to its closing quote.
    private mutating func readQuoted(escapes: Bool, stopsAtNewline: Bool) {
        let quote = bytes[i]
        readLiteral()
        while i < bytes.count {
            if escapes && bytes[i] == Self.backslash && i + 1 < bytes.count {
                readLiteral(2)
            } else if bytes[i] == quote {
                readLiteral()
                return
            } else if stopsAtNewline && bytes[i] == Self.newline {
                return
            } else {
                readLiteral()
            }
        }
    }

    /// Standard `"..."`; only Rust lets it run over lines.
    private mutating func readString() -> Bool {
        guard bytes[i] == Self.doubleQuote else { return false }
        readQuoted(escapes: true, stopsAtNewline: language != .rust)
        return true
    }

    /// Backtick template and raw strings (JS, TS, Go only: Swift uses backticks for escaped identifiers).
    private mutating func readBacktickString() -> Bool {
        guard bytes[i] == Self.backtick,
              language == .javascript || language == .typescript || language == .go else { return false }
        readQuoted(escapes: language != .go, stopsAtNewline: false)
        return true
    }

    /// Single-quoted string or character literal (not Swift; cautious for Rust lifetimes like `'a` / `'static`).
    private mutating func readSingleQuoted() -> Bool {
        guard bytes[i] == Self.singleQuote, language != .swift else { return false }
        if language != .rust {
            readQuoted(escapes: true, stopsAtNewline: true)
        } else if let close = rustCharLiteralEnd() {
            // Only a closing quote within a short window makes it a char literal.
            readLiteral(close - i + 1)
        } else {
            keep()
        }
        return true
    }

    private func rustCharLiteralEnd() -> Int? {
        guard i + 2 < bytes.count else { return nil }
        // An escape may be long (`'\u{10FFFF}'`); a single scalar is 1 to 4 UTF-8 bytes.
        let isEscape = bytes[i + 1] == Self.backslash
        let limit = min(bytes.count, i + (isEscape ? 14 : 6))
        var j = i + (isEscape ? 3 : 2)
        while j < limit {
            if bytes[j] == Self.newline { return nil }
            if bytes[j] == Self.singleQuote { return j }
            j += 1
        }
        return nil
    }
}
