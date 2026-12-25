
/// What a line declares, as the language detectors report it to the brace scanner.
struct StaticDeclaration {
    let name: String
    let kind: StaticSymbol.Kind
    var explicitContainer: String?
    var isTypeContainer = false
    var isExtension = false
    var isDefaultExport = false
    /// For stored properties or expression-bodied arrow functions that may not open `{ ... }`.
    var expressionBodyStartColumn: Int?
    var requiresBraceBody = true

    /// A declaration without a brace body: its expression starts at `column`.
    static func expression(
        _ name: String, kind: StaticSymbol.Kind, column: Int?, isDefaultExport: Bool = false
    ) -> StaticDeclaration {
        StaticDeclaration(
            name: name, kind: kind, isDefaultExport: isDefaultExport,
            expressionBodyStartColumn: column, requiresBraceBody: false)
    }

    /// A type that owns a brace body when `{` is on its line, and is a one-line declaration otherwise.
    static func type(_ name: String, line: String) -> StaticDeclaration {
        guard StaticDeclarationSyntax.topLevelOpenBraceColumn(in: line) != nil else {
            return .expression(name, kind: .type, column: line.utf8.count)
        }
        return StaticDeclaration(name: name, kind: .type, isTypeContainer: true)
    }

    /// A block that only names the container of what is inside it (extension, `impl`, `mod`, namespace).
    static func containerBlock(_ name: String) -> StaticDeclaration {
        StaticDeclaration(
            name: name, kind: .type, explicitContainer: name, isTypeContainer: true, isExtension: true)
    }
}

extension Array where Element == StaticToken {
    /// The kind of the token at `index`, or nil outside the line.
    func kind(at index: Int) -> StaticToken.Kind? {
        indices.contains(index) ? self[index].kind : nil
    }

    /// The word at `index` when that token is an identifier.
    func identifier(at index: Int) -> String? {
        guard case .identifier(let word) = kind(at: index) else { return nil }
        return word
    }
}

/// Token and line reading shared by the symbol scanners and declaration detectors.
enum StaticDeclarationSyntax {
    /// How deep a token sits in the brackets opened since the reading began.
    private struct BracketDepth {
        private var parens = 0
        private var brackets = 0
        private var braces = 0
        private(set) var angles = 0

        var isOutsideBrackets: Bool { parens == 0 && brackets == 0 && braces == 0 }

        mutating func read(_ kind: StaticToken.Kind) {
            switch kind {
            case .lparen: parens += 1
            case .rparen: parens = max(0, parens - 1)
            case .lbracket: brackets += 1
            case .rbracket: brackets = max(0, brackets - 1)
            case .lbrace: braces += 1
            case .rbrace: braces = max(0, braces - 1)
            case .langle: angles += 1
            case .rangle: angles = max(0, angles - 1)
            default: break
            }
        }
    }

    /// The index after the group that starts at `start`, or the token count when it never closes.
    static func skipBalancedGroup(
        tokens: [StaticToken],
        start: Int,
        open: StaticToken.Kind,
        close: StaticToken.Kind
    ) -> Int {
        var depth = 0
        var i = start
        while i < tokens.count {
            if tokens[i].kind == open {
                depth += 1
            } else if tokens[i].kind == close {
                depth -= 1
                if depth == 0 { return i + 1 }
            }
            i += 1
        }
        return tokens.count
    }

    /// `index` moved past a `(...)` group when one starts there.
    static func skippingParentheses(tokens: [StaticToken], at index: Int) -> Int {
        guard tokens.kind(at: index) == .lparen else { return index }
        return skipBalancedGroup(tokens: tokens, start: index, open: .lparen, close: .rparen)
    }

    /// The index after `@Attribute` or `@Attribute(...)` starting at `index`, or nil when there is none.
    static func indexAfterAnnotation(tokens: [StaticToken], at index: Int, lineBytes: [UInt8]) -> Int? {
        guard tokens[index].kind == .other,
              tokens[index].utf8Start < lineBytes.count,
              lineBytes[tokens[index].utf8Start] == 0x40, // '@'
              tokens.identifier(at: index + 1) != nil else { return nil }
        return skippingParentheses(tokens: tokens, at: index + 2)
    }

    static func firstTopLevelAssign(tokens: [StaticToken], from start: Int = 0) -> Int? {
        var depth = BracketDepth()
        for i in stride(from: start, to: tokens.count, by: 1) {
            if tokens[i].kind == .assign && depth.isOutsideBrackets && depth.angles == 0 {
                return i
            }
            depth.read(tokens[i].kind)
        }
        return nil
    }

    /// Like `firstTopLevelAssign` for `=>`, where angle brackets do not nest the arrow.
    static func firstTopLevelArrow(tokens: [StaticToken], from start: Int) -> Int? {
        var depth = BracketDepth()
        for i in stride(from: start, to: tokens.count, by: 1) {
            if tokens[i].kind == .arrow && depth.isOutsideBrackets {
                return i
            }
            depth.read(tokens[i].kind)
        }
        return nil
    }

    /// The column of the first `{` that is not inside parentheses or square brackets.
    static func topLevelOpenBraceColumn(in line: String) -> Int? {
        var parens = 0
        var brackets = 0
        for (column, byte) in line.utf8.enumerated() {
            switch byte {
            case 0x28: parens += 1
            case 0x29: parens = max(0, parens - 1)
            case 0x5B: brackets += 1
            case 0x5D: brackets = max(0, brackets - 1)
            case 0x7B:
                if parens == 0 && brackets == 0 { return column }
            default:
                break
            }
        }
        return nil
    }

    static func bracketBalanceDelta(_ line: String) -> Int {
        var delta = 0
        for byte in line.utf8 {
            if byte == 0x28 || byte == 0x5B || byte == 0x7B {
                delta += 1
            } else if byte == 0x29 || byte == 0x5D || byte == 0x7D {
                delta -= 1
            }
        }
        return delta
    }

    /// The 1-based line on which the expression starting at `startIndex` ends.
    static func expressionEndLine(strippedLines: [String], startIndex: Int) -> Int {
        var balance = 0
        var idx = startIndex
        while idx < strippedLines.count {
            let line = strippedLines[idx]
            balance += bracketBalanceDelta(line)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            // A string literal is blank here, so `var name = ""` also ends in `=`: what follows continues it only
            // when it is indented further.
            let dangling = trimmed.hasSuffix("=") && idx + 1 < strippedLines.count
                && indentation(strippedLines[idx + 1]) > indentation(strippedLines[startIndex])
            let continues = balance > 0
                || dangling
                || trimmed.hasSuffix("=>")
                || trimmed.hasSuffix("\\")
            if !continues {
                return idx + 1
            }
            idx += 1
        }
        return strippedLines.count
    }

    private static func indentation(_ line: String) -> Int { line.prefix { $0 == " " || $0 == "\t" }.count }

    static func suffix(of line: String, fromUTF8Column column: Int) -> String {
        let bytes = Array(line.utf8)
        guard column < bytes.count else { return "" }
        return String(decoding: bytes[column...], as: UTF8.self)
    }
}
