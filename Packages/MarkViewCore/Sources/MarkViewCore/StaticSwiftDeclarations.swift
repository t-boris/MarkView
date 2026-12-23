import Foundation

/// Declaration detection for Swift.
enum StaticSwiftDeclarations {
    static func detect(tokens: [StaticToken], line: String, container: String?) -> StaticDeclaration? {
        let index = keywordIndex(tokens: tokens, lineBytes: Array(line.utf8))
        guard let keyword = tokens.identifier(at: index) else { return nil }

        switch keyword {
        case "class", "struct", "enum", "protocol", "actor":
            guard let name = tokens.identifier(at: index + 1) else { return nil }
            return StaticDeclaration(name: name, kind: .type, isTypeContainer: true)
        case "extension":
            return dottedName(tokens: tokens, at: index + 1).map(StaticDeclaration.containerBlock)
        case "func":
            guard let name = tokens.identifier(at: index + 1) else { return nil }
            return StaticDeclaration(name: name, kind: container != nil ? .method : .function)
        case "init":
            return container.map { _ in StaticDeclaration(name: "init", kind: .method) }
        case "let", "var":
            return property(tokens: tokens, nameIndex: index + 1)
        default:
            return nil
        }
    }

    /// The declaring keyword: after the modifiers, and after the `class` of `class func` / `class var` / `class let`.
    private static func keywordIndex(tokens: [StaticToken], lineBytes: [UInt8]) -> Int {
        let index = indexAfterModifiers(tokens: tokens, lineBytes: lineBytes)
        guard tokens.identifier(at: index) == "class",
              let next = tokens.identifier(at: index + 1),
              next == "func" || next == "var" || next == "let" else { return index }
        return index + 1
    }

    private static func property(tokens: [StaticToken], nameIndex: Int) -> StaticDeclaration? {
        guard let name = tokens.identifier(at: nameIndex) else { return nil }
        let assign = StaticDeclarationSyntax.firstTopLevelAssign(tokens: tokens, from: nameIndex + 1)
        return .expression(name, kind: .property, column: assign.map { tokens[$0].utf8End })
    }

    /// `A` or `A.B.C` starting at `index`.
    private static func dottedName(tokens: [StaticToken], at index: Int) -> String? {
        guard let first = tokens.identifier(at: index) else { return nil }
        var parts = [first]
        var cursor = index
        while tokens.kind(at: cursor + 1) == .dot, let next = tokens.identifier(at: cursor + 2) {
            parts.append(next)
            cursor += 2
        }
        return parts.joined(separator: ".")
    }

    private static let modifiers: Set<String> = [
        "public", "private", "fileprivate", "internal", "open", "package",
        "static", "final", "override", "mutating", "nonmutating", "async",
        "convenience", "required", "lazy", "weak", "unowned", "nonisolated",
        "indirect", "dynamic", "optional", "distributed", "consuming", "borrowing"
    ]

    /// The index of the first token that is neither an attribute nor a modifier.
    private static func indexAfterModifiers(tokens: [StaticToken], lineBytes: [UInt8]) -> Int {
        var i = 0
        while i < tokens.count {
            if let next = StaticDeclarationSyntax.indexAfterAnnotation(tokens: tokens, at: i, lineBytes: lineBytes) {
                i = next
            } else if let word = tokens.identifier(at: i), modifiers.contains(word) {
                // `private(set)`, `internal(set)`, `unowned(safe)`, etc.
                i = StaticDeclarationSyntax.skippingParentheses(tokens: tokens, at: i + 1)
            } else {
                break
            }
        }
        return i
    }
}
