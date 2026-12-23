import Foundation

/// Declaration detection for Rust.
enum StaticRustDeclarations {
    static func detect(tokens: [StaticToken], line: String, container: String?) -> StaticDeclaration? {
        let index = indexAfterModifiers(tokens: tokens)
        guard let keyword = tokens.identifier(at: index) else { return nil }
        if keyword == "impl" {
            return implementedType(tokens: tokens, from: index + 1).map(StaticDeclaration.containerBlock)
        }
        guard let name = tokens.identifier(at: index + 1) else { return nil }

        switch keyword {
        case "struct", "enum", "trait":
            return .type(name, line: line)
        case "mod":
            guard StaticDeclarationSyntax.topLevelOpenBraceColumn(in: line) != nil else { return nil }
            return .containerBlock(name)
        case "fn":
            return StaticDeclaration(name: name, kind: container != nil ? .method : .function)
        case "const", "static":
            let assign = StaticDeclarationSyntax.firstTopLevelAssign(tokens: tokens, from: index + 2)
            return .expression(name, kind: .property, column: assign.map { tokens[$0].utf8End } ?? line.utf8.count)
        default:
            return nil
        }
    }

    /// The index of the first token after `pub(...)`, `async`, `unsafe`, `extern`, `default` and `const fn`.
    private static func indexAfterModifiers(tokens: [StaticToken]) -> Int {
        var index = 0
        while let word = tokens.identifier(at: index) {
            if word == "pub" {
                index = StaticDeclarationSyntax.skippingParentheses(tokens: tokens, at: index + 1)
            } else if isPlainModifier(word, next: tokens.kind(at: index + 1)) {
                index += 1
            } else {
                break
            }
        }
        return index
    }

    private static func isPlainModifier(_ word: String, next: StaticToken.Kind?) -> Bool {
        if word == "async" || word == "unsafe" || word == "extern" || word == "default" { return true }
        return word == "const" && next == .identifier("fn")
    }

    /// The type an `impl` block is for: the name after `for` (a trait impl), else the first type name.
    private static func implementedType(tokens: [StaticToken], from start: Int) -> String? {
        var j = indexAfterTypeArguments(tokens: tokens, at: start)
        var target: String?
        var sawFor = false
        while j < tokens.count {
            if tokens[j].kind == .lbrace || tokens[j].kind == .identifier("where") { break }
            if tokens[j].kind == .langle {
                j = indexAfterTypeArguments(tokens: tokens, at: j)
                continue
            }
            if tokens[j].kind == .identifier("for") {
                sawFor = true
                target = nil
            } else if let word = tokens.identifier(at: j), sawFor || target == nil {
                target = word
            }
            j += 1
        }
        return target
    }

    private static func indexAfterTypeArguments(tokens: [StaticToken], at index: Int) -> Int {
        guard tokens.kind(at: index) == .langle else { return index }
        return StaticDeclarationSyntax.skipBalancedGroup(tokens: tokens, start: index, open: .langle, close: .rangle)
    }
}
