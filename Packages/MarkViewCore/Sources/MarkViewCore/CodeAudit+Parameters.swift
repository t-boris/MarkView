
/// The parameter count of a function, read from its signature.
extension CodeAudit {
    /// The parameters between the first parentheses after the symbol's name. Python's `self` and `cls` are not counted.
    static func parameterCount(of symbol: StaticSymbol, stripped: [String], language: StaticCodeLanguage) -> Int {
        guard symbol.kind != .property || language == .javascript || language == .typescript else { return 0 }
        // An Objective-C selector names one argument a colon.
        if language == .cFamily, symbol.name.contains(":") { return symbol.name.utf8.reduce(0) { $1 == 0x3A ? $0 + 1 : $0 } }
        let signature = Array(text(stripped, from: symbol.startLine, to: symbol.signatureEndLine).utf8)
        switch parameterList(after: Array(symbol.name.utf8), in: signature, language: language) {
        case .absent(let count): return count
        case .opens(let start): return count(listFrom: start, in: signature, language: language)
        }
    }

    private enum ParameterList {
        /// The first byte after the opening parenthesis.
        case opens(Int)
        /// No parenthesized list; the number of parameters the form implies.
        case absent(Int)
    }

    private static func parameterList(after name: [UInt8], in signature: [UInt8], language: StaticCodeLanguage) -> ParameterList {
        var index = firstIndex(of: name, in: signature).map { $0 + name.count } ?? 0
        while index < signature.count, signature[index] != 0x28 { // (
            // A body or an arrow before any parenthesis: `x => x`, `var body: some View {`.
            if signature[index] == 0x7B { return .absent(0) }
            if signature[index] == 0x3D, index + 1 < signature.count, signature[index + 1] == 0x3E {
                return .absent(language == .javascript || language == .typescript ? 1 : 0)
            }
            index += 1
        }
        return index < signature.count ? .opens(index + 1) : .absent(0)
    }

    private static func count(listFrom start: Int, in signature: [UInt8], language: StaticCodeLanguage) -> Int {
        var list = ParameterScan()
        var index = start
        while index < signature.count, list.read(signature[index], after: signature[index - 1]) { index += 1 }
        guard list.hasContent else { return 0 }
        var count = list.commas + 1
        // A trailing comma adds no parameter.
        if signature.last(where: { $0 != 0x20 && $0 != 0x09 && $0 != 0x29 }) == 0x2C { count -= 1 }
        if language == .python, isReceiver(list.first) { count -= 1 }
        return max(0, count)
    }

    /// Whether the first parameter is Python's `self` or `cls`.
    private static func isReceiver(_ parameter: [UInt8]) -> Bool {
        let name = String(decoding: parameter, as: UTF8.self).split(whereSeparator: { ":=,".contains($0) }).first.map(String.init)
        return name == "self" || name == "cls"
    }

    private static func firstIndex(of needle: [UInt8], in haystack: [UInt8]) -> Int? {
        guard !needle.isEmpty, needle.count <= haystack.count else { return nil }
        for start in 0...(haystack.count - needle.count) where Array(haystack[start..<(start + needle.count)]) == needle {
            let before = start > 0 ? haystack[start - 1] : 0x20
            let afterIndex = start + needle.count
            let after = afterIndex < haystack.count ? haystack[afterIndex] : 0x20
            if !isIdentifierByte(before), !isIdentifierByte(after) { return start }
        }
        return nil
    }
}

/// What has been read of a parameter list: the commas that separate parameters, not those inside brackets or generics.
private struct ParameterScan {
    private var depth = 0
    private var angles = 0
    private(set) var commas = 0
    private(set) var hasContent = false
    /// The text of the first parameter, without spaces and brackets.
    private(set) var first: [UInt8] = []

    /// Reads one byte; false at the parenthesis that closes the list.
    mutating func read(_ byte: UInt8, after previous: UInt8) -> Bool {
        if byte == 0x29 || byte == 0x5D || byte == 0x7D { // ) ] }
            if depth == 0 { return false }
            depth -= 1
        } else {
            track(byte, after: previous)
        }
        if byte != 0x20, byte != 0x09 {
            hasContent = true
            if commas == 0, depth == 0 { first.append(byte) }
        }
        return true
    }

    private mutating func track(_ byte: UInt8, after previous: UInt8) {
        switch byte {
        case 0x28, 0x5B, 0x7B: depth += 1 // ( [ {
        case 0x3C where CodeAudit.isIdentifierByte(previous): angles += 1 // generic <
        case 0x3E where angles > 0 && previous != 0x2D && previous != 0x3D: angles -= 1 // generic >, not -> or =>
        case 0x2C where depth == 0 && angles == 0: commas += 1
        default: break
        }
    }
}
