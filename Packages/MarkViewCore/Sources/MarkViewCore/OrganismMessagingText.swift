import Foundation

/// Byte-level readers of source lines used by the messaging analysis, without regular expressions.
extension OrganismMessagingAnalyzer {

    static func isCommentLine(_ trimmed: String) -> Bool {
        trimmed.hasPrefix("//") || trimmed.hasPrefix("#") || trimmed.hasPrefix("/*") || trimmed.hasPrefix("*")
    }

    static func isQuoteByte(_ byte: UInt8) -> Bool {
        byte == 0x22 || byte == 0x27 || byte == 0x60
    }

    private static func isIdentifierByte(_ byte: UInt8) -> Bool {
        (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A)
            || (byte >= 0x61 && byte <= 0x7A) || byte == 0x5F
    }

    /// Identifiers on a line, without regular expressions (this runs on every line of the repository).
    static func identifiers(in line: String) -> [String] {
        var result: [String] = []
        var current: [UInt8] = []
        var inString: UInt8 = 0
        func flush() {
            if current.count >= 4, !(current[0] >= 0x30 && current[0] <= 0x39) {
                result.append(String(decoding: current, as: UTF8.self))
            }
            current.removeAll(keepingCapacity: true)
        }
        for byte in line.utf8 {
            if inString != 0 {
                if byte == inString { inString = 0 }
                continue
            }
            if isQuoteByte(byte) {
                flush()
                inString = byte
                continue
            }
            if isIdentifierByte(byte) { current.append(byte) } else { flush() }
        }
        flush()
        return result
    }

    static func fnv1a(_ bytes: ArraySlice<UInt8>) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in bytes {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return hash
    }

    /// Finds uses of the known subject symbols in a whole file: zero-based line index to symbol names. It hashes
    /// identifiers in place and builds a string only on a hash match, because it runs over every file.
    static func scanSymbolHits(in text: String, hashes: Set<UInt64>, symbols: [String: [SubjectSymbol]]) -> [Int: [String]] {
        var hits: [Int: [String]] = [:]
        let bytes = Array(text.utf8)
        var line = 0
        var start: Int?
        var quote: UInt8 = 0
        // One step past the end, read as a newline, closes an identifier at the end of the text.
        for index in 0...bytes.count {
            let byte: UInt8 = index < bytes.count ? bytes[index] : 0x0A
            if quote != 0 {
                if byte == quote || byte == 0x0A { quote = 0 }
            } else if isIdentifierByte(byte) {
                start = start ?? index
            } else {
                if let begin = start, let name = symbolName(bytes[begin..<index], hashes: hashes, symbols: symbols) {
                    hits[line, default: []].append(name)
                }
                start = nil
                if isQuoteByte(byte) { quote = byte }
            }
            if byte == 0x0A { line += 1 }
        }
        return hits
    }

    private static func symbolName(_ identifier: ArraySlice<UInt8>, hashes: Set<UInt64>,
                                   symbols: [String: [SubjectSymbol]]) -> String? {
        guard identifier.count >= 6, hashes.contains(fnv1a(identifier)) else { return nil }
        let name = String(decoding: identifier, as: UTF8.self)
        return symbols[name] != nil ? name : nil
    }

    /// Contents of the quoted literals on a line.
    static func stringLiterals(in line: String) -> [String] {
        var result: [String] = []
        var current: [UInt8] = []
        var quote: UInt8 = 0
        for byte in line.utf8 {
            if quote != 0 {
                if byte == quote {
                    result.append(String(decoding: current, as: UTF8.self))
                    current.removeAll(keepingCapacity: true)
                    quote = 0
                } else {
                    current.append(byte)
                }
            } else if isQuoteByte(byte) {
                quote = byte
            }
        }
        return result
    }
}
