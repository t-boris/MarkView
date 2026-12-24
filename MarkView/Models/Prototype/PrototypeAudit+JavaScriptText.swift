import Foundation

/// Text scans over the JavaScript of a screen: comments, strings, brackets and function literals. Not a parser.
extension PrototypeAudit {
    /// `source` without its `//` and `/* */` comments; quotes and template literals are respected so a URL in a string survives.
    static func withoutComments(_ source: String) -> String {
        var stripper = CommentStripper(source)
        while !stripper.isAtEnd { stripper.step() }
        return stripper.out
    }

    private struct CommentStripper {
        /// The source followed by one NUL, so the character after the current one can always be read.
        private let chars: [Character]
        private var i = 0
        private var quote: Character?
        private(set) var out = ""

        init(_ source: String) { chars = Array(source) + ["\0"] }

        var isAtEnd: Bool { i >= chars.count - 1 }

        mutating func step() {
            if let open = quote { copyQuoted(closing: open) } else { readCode() }
        }

        private mutating func copyQuoted(closing open: Character) {
            let c = chars[i], next = chars[i + 1]
            out.append(c)
            if c == "\\" && next != "\0" { out.append(next); i += 2; return }
            if c == open { quote = nil }
            i += 1
        }

        private mutating func readCode() {
            switch (chars[i], chars[i + 1]) {
            case ("/", "/"): skipLineComment()
            case ("/", "*"): skipBlockComment()
            case (let c, _):
                if c == "\"" || c == "'" || c == "`" { quote = c }
                out.append(c)
                i += 1
            }
        }

        private mutating func skipLineComment() {
            while !isAtEnd && chars[i] != "\n" { i += 1 }
        }

        private mutating func skipBlockComment() {
            i += 2
            while !isAtEnd && !(chars[i] == "*" && chars[i + 1] == "/") { i += 1 }
            i += 2
            out.append(" ")
        }
    }

    /// `body` with the blocks and expressions of the function literals inside it removed: what is left runs when the body runs.
    static func withoutFunctionLiterals(_ body: String) -> String {
        var stripper = FunctionLiteralStripper(units: Array(body.utf16))
        while !stripper.isAtEnd { stripper.step() }
        return String(decoding: stripper.out, as: UTF16.self)
    }

    private struct FunctionLiteralStripper {
        let units: [UInt16]
        private var i = 0
        private var quote: UInt16?
        private(set) var out: [UInt16] = []

        init(units: [UInt16]) { self.units = units }

        var isAtEnd: Bool { i >= units.count }

        mutating func step() {
            if let open = quote { blankQuoted(closing: open); return }
            let c = units[i]
            if PrototypeAudit.isQuote(c) { quote = c; out.append(c); i += 1; return }
            if isArrow { skipArrowBody(); return }
            if isFunctionKeyword, skipFunctionLiteral() { return }
            out.append(c); i += 1
        }

        /// The inside of a string is not code: the quotes stay, what they hold becomes blanks.
        private mutating func blankQuoted(closing open: UInt16) {
            let c = units[i]
            if c == 0x5C, i + 1 < units.count { out.append(contentsOf: [0x20, 0x20]); i += 2; return }
            if c == open { quote = nil; out.append(c) } else { out.append(0x20) }
            i += 1
        }

        /// `=>`
        private var isArrow: Bool { units[i] == 0x3D && i + 1 < units.count && units[i + 1] == 0x3E }

        /// The word `function`, not a part of a longer name.
        private var isFunctionKeyword: Bool {
            guard units[i] == 0x66, i + 8 <= units.count, String(decoding: units[i..<(i + 8)], as: UTF16.self) == "function" else { return false }
            return (i == 0 || !isWordUnit(units[i - 1])) && (i + 8 == units.count || !isWordUnit(units[i + 8]))
        }

        private func isWordUnit(_ u: UInt16) -> Bool {
            (u >= 0x30 && u <= 0x39) || (u >= 0x41 && u <= 0x5A) || (u >= 0x61 && u <= 0x7A) || u == 0x5F || u == 0x24
        }

        /// After `=>`: a block ({...}) or an expression up to the next delimiter at the same depth.
        private mutating func skipArrowBody() {
            var j = i + 2
            while j < units.count, units[j] == 0x20 || units[j] == 0x0A || units[j] == 0x09 || units[j] == 0x0D { j += 1 }
            out.append(contentsOf: Array("=> 0".utf16))
            if j < units.count, units[j] == 0x7B, let close = PrototypeAudit.closing(of: units, open: j) { i = close + 1; return }
            i = PrototypeAudit.skipExpression(units, from: j)
        }

        /// `function ... (params) { ... }`; false when its body never closes, and the text is then copied as it is.
        private mutating func skipFunctionLiteral() -> Bool {
            var j = i + 8
            while j < units.count, units[j] != 0x28, units[j] != 0x7B { j += 1 }
            if j < units.count, units[j] == 0x28, let params = PrototypeAudit.closing(of: units, open: j) { j = params + 1 }
            while j < units.count, units[j] != 0x7B { j += 1 }
            guard j < units.count, let close = PrototypeAudit.closing(of: units, open: j) else { return false }
            out.append(contentsOf: Array("function(){}".utf16))
            i = close + 1
            return true
        }
    }

    /// The index after the expression that starts at `start`: the next `,` `;` or closing bracket at the same depth, or the end.
    private static func skipExpression(_ units: [UInt16], from start: Int) -> Int {
        var depth = 0
        let end = firstCodeUnit(in: units, from: start) { c in
            if opensBracket(c) {
                depth += 1
            } else if closesBracket(c) {
                if depth == 0 { return true }
                depth -= 1
            } else {
                return depth == 0 && (c == 0x2C || c == 0x3B)
            }
            return false
        }
        return end ?? units.count
    }

    /// The index of the bracket that closes the one at `open` (UTF-16 units), skipping strings and template literals; nil when it never closes.
    static func closing(of units: [UInt16], open: Int) -> Int? {
        guard open < units.count else { return nil }
        var depth = 0
        return firstCodeUnit(in: units, from: open) { c in
            if opensBracket(c) {
                depth += 1
            } else if closesBracket(c) {
                depth -= 1
                return depth == 0
            }
            return false
        }
    }

    /// The index of the first unit outside strings and template literals, from `start`, for which `stops` is true.
    private static func firstCodeUnit(in units: [UInt16], from start: Int, where stops: (UInt16) -> Bool) -> Int? {
        var quote: UInt16?
        var i = start
        while i < units.count {
            let c = units[i]
            if let open = quote {
                if c == 0x5C { i += 2; continue }          // backslash
                if c == open { quote = nil }
            } else if isQuote(c) {
                quote = c
            } else if stops(c) {
                return i
            }
            i += 1
        }
        return nil
    }

    private static func isQuote(_ c: UInt16) -> Bool { c == 0x22 || c == 0x27 || c == 0x60 }          // " ' `
    private static func opensBracket(_ c: UInt16) -> Bool { c == 0x28 || c == 0x7B || c == 0x5B }     // ( { [
    private static func closesBracket(_ c: UInt16) -> Bool { c == 0x29 || c == 0x7D || c == 0x5D }    // ) } ]
}
