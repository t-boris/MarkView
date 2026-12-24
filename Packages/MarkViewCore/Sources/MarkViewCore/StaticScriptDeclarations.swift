import Foundation

/// Declaration detection for JavaScript and TypeScript.
enum StaticScriptDeclarations {
    private static let modifiers: Set<String> = [
        "export", "default", "declare", "abstract", "async",
        "public", "private", "protected", "readonly", "static", "override"
    ]

    private static let controlWords: Set<String> = [
        "if", "else", "for", "while", "switch", "try", "catch", "finally",
        "return", "throw", "case", "break", "continue", "delete", "typeof", "new"
    ]

    static func detect(tokens: [StaticToken], line: String, container: String?) -> StaticDeclaration? {
        var index = 0
        var isDefault = false
        while let word = tokens.identifier(at: index), modifiers.contains(word) {
            if word == "default" { isDefault = true }
            index += 1
        }
        guard let keyword = tokens.identifier(at: index) else { return nil }

        switch keyword {
        case "class", "interface", "enum", "namespace":
            return type(tokens: tokens, keywordIndex: index, isDefault: isDefault)
        case "function":
            var declaration = function(tokens: tokens, keywordIndex: index, container: container)
            declaration?.isDefaultExport = isDefault
            return declaration
        case "const", "let", "var":
            guard container == nil else { break }
            var declaration = binding(tokens: tokens, nameIndex: index + 1)
            declaration?.isDefaultExport = isDefault
            return declaration
        default:
            break
        }
        return container != nil ? member(tokens: tokens, at: index, line: line) : nil
    }

    /// `export default foo` or `module.exports = foo`.
    static func defaultExportReference(tokens: [StaticToken]) -> String? {
        if tokens.kind(at: 0) == .identifier("export"),
           tokens.kind(at: 1) == .identifier("default"),
           let name = tokens.identifier(at: 2),
           name != "function" && name != "class" && name != "async" && name != "abstract" {
            return name
        }
        if tokens.kind(at: 0) == .identifier("module"),
           tokens.kind(at: 1) == .dot,
           tokens.kind(at: 2) == .identifier("exports"),
           tokens.kind(at: 3) == .assign {
            return tokens.identifier(at: 4)
        }
        return nil
    }

    /// class / interface / enum / namespace
    private static func type(tokens: [StaticToken], keywordIndex: Int, isDefault: Bool) -> StaticDeclaration? {
        guard let name = tokens.identifier(at: keywordIndex + 1) else { return nil }
        return StaticDeclaration(
            name: name,
            kind: .type,
            isTypeContainer: true,
            isExtension: tokens.identifier(at: keywordIndex) == "namespace",
            isDefaultExport: isDefault
        )
    }

    /// `function [ * ] name(...)`
    private static func function(tokens: [StaticToken], keywordIndex: Int, container: String?) -> StaticDeclaration? {
        var nameIndex = keywordIndex + 1
        if tokens.kind(at: nameIndex) == .other { nameIndex += 1 } // generator `*`
        guard let name = tokens.identifier(at: nameIndex) else { return nil }
        return StaticDeclaration(name: name, kind: container != nil ? .method : .function)
    }

    /// A top-level `const / let / var name = ...`.
    private static func binding(tokens: [StaticToken], nameIndex: Int) -> StaticDeclaration? {
        guard let name = tokens.identifier(at: nameIndex),
              let assign = StaticDeclarationSyntax.firstTopLevelAssign(tokens: tokens, from: nameIndex + 1)
        else { return nil }
        if let arrow = arrowDeclaration(name, kind: .function, tokens: tokens, after: assign) {
            return arrow
        }
        // `= [async] function(...) { ... }`
        var value = assign + 1
        if tokens.kind(at: value) == .identifier("async") { value += 1 }
        if tokens.kind(at: value) == .identifier("function") {
            return StaticDeclaration(name: name, kind: .function)
        }
        return .expression(name, kind: .property, column: tokens[assign].utf8End)
    }

    /// `= (...) => ...`, `= async (...) => ...` or `= x => ...` after the `=` at `assign`.
    private static func arrowDeclaration(
        _ name: String, kind: StaticSymbol.Kind, tokens: [StaticToken], after assign: Int
    ) -> StaticDeclaration? {
        guard let arrow = StaticDeclarationSyntax.firstTopLevelArrow(tokens: tokens, from: assign + 1) else {
            return nil
        }
        if tokens.kind(at: arrow + 1) == .lbrace {
            return StaticDeclaration(name: name, kind: kind)
        }
        return .expression(name, kind: kind, column: tokens[arrow].utf8End)
    }

    /// A member of a JS/TS class: a method, an initialized field or a typed field.
    private static func member(tokens: [StaticToken], at index: Int, line: String) -> StaticDeclaration? {
        var nameIndex = index
        if let keyword = tokens.identifier(at: index), keyword == "get" || keyword == "set",
           tokens.identifier(at: index + 1) != nil {
            nameIndex += 1
        }
        guard let name = tokens.identifier(at: nameIndex), !controlWords.contains(name) else { return nil }

        if isMethodSignature(tokens: tokens, afterName: nameIndex) {
            return StaticDeclaration(name: name, kind: .method)
        }
        // `memberName [: Type] = ...`
        if let assign = StaticDeclarationSyntax.firstTopLevelAssign(tokens: tokens, from: nameIndex + 1) {
            return arrowDeclaration(name, kind: .method, tokens: tokens, after: assign)
                ?? .expression(name, kind: .property, column: tokens[assign].utf8End)
        }
        // TypeScript typed field without initializer: `private engine: BillingEngine;`
        if tokens.kind(at: nameIndex + 1) == .colon {
            return .expression(name, kind: .property, column: line.utf8.count)
        }
        return nil
    }

    /// `memberName[<T>](`
    private static func isMethodSignature(tokens: [StaticToken], afterName nameIndex: Int) -> Bool {
        var next = nameIndex + 1
        if tokens.kind(at: next) == .langle {
            next = StaticDeclarationSyntax.skipBalancedGroup(tokens: tokens, start: next, open: .langle, close: .rangle)
        }
        return tokens.kind(at: next) == .lparen
    }
}
