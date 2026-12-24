
/// Declaration detection for the C family (C, C++, Objective-C, Java, C#, Kotlin) and unknown languages.
enum StaticCFamilyDeclarations {
    private static let modifiers: Set<String> = [
        "public", "private", "protected", "internal", "static", "final",
        "abstract", "virtual", "override", "sealed", "open", "data",
        "inline", "suspend", "async", "extern", "constexpr", "const",
        "readonly", "volatile", "synchronized", "native", "partial"
    ]

    private static let statementWords: Set<String> = [
        "if", "else", "for", "while", "switch", "catch", "return", "do",
        "case", "throw", "try", "new", "delete", "using", "import", "package", "break", "continue"
    ]

    private static let typeWords: Set<String> = [
        "class", "interface", "struct", "enum", "record", "object", "namespace"
    ]

    static func detect(tokens: [StaticToken], line: String, container: String?) -> StaticDeclaration? {
        if let method = objectiveCMethod(tokens: tokens, line: line) { return method }
        let index = indexAfterModifiers(tokens: tokens, lineBytes: Array(line.utf8))
        guard let first = tokens.identifier(at: index), !statementWords.contains(first) else { return nil }
        if typeWords.contains(first) {
            return type(tokens: tokens, keywordIndex: index, line: line)
        }
        return kotlinFunction(tokens: tokens, keywordIndex: index, container: container)
            ?? kotlinProperty(tokens: tokens, keywordIndex: index, line: line)
            ?? function(tokens: tokens, from: index, container: container)
            ?? field(tokens: tokens, from: index)
    }

    private static func indexAfterModifiers(tokens: [StaticToken], lineBytes: [UInt8]) -> Int {
        var index = 0
        while index < tokens.count {
            if let next = StaticDeclarationSyntax.indexAfterAnnotation(tokens: tokens, at: index, lineBytes: lineBytes) {
                index = next
            } else if let word = tokens.identifier(at: index), modifiers.contains(word) {
                index += 1
            } else {
                break
            }
        }
        return index
    }

    /// class / interface / struct / enum / record / object / namespace
    private static func type(tokens: [StaticToken], keywordIndex: Int, line: String) -> StaticDeclaration? {
        guard let name = tokens.identifier(at: keywordIndex + 1) else { return nil }
        var declaration = StaticDeclaration.type(name, line: line)
        if tokens.identifier(at: keywordIndex) == "namespace" {
            declaration.explicitContainer = name
            declaration.isExtension = true
        }
        return declaration
    }

    /// Kotlin `fun [<T>] [Recv.]name(...)`
    private static func kotlinFunction(
        tokens: [StaticToken], keywordIndex: Int, container: String?
    ) -> StaticDeclaration? {
        guard tokens.identifier(at: keywordIndex) == "fun" else { return nil }
        var j = keywordIndex + 1
        if tokens.kind(at: j) == .langle {
            j = StaticDeclarationSyntax.skipBalancedGroup(tokens: tokens, start: j, open: .langle, close: .rangle)
        }
        if let receiver = tokens.identifier(at: j), tokens.kind(at: j + 1) == .dot,
           let name = tokens.identifier(at: j + 2) {
            return StaticDeclaration(name: name, kind: .method, explicitContainer: receiver)
        }
        return tokens.identifier(at: j).map {
            StaticDeclaration(name: $0, kind: container != nil ? .method : .function)
        }
    }

    /// Kotlin `val`/`var` property
    private static func kotlinProperty(tokens: [StaticToken], keywordIndex: Int, line: String) -> StaticDeclaration? {
        let keyword = tokens.identifier(at: keywordIndex)
        guard keyword == "val" || keyword == "var",
              let name = tokens.identifier(at: keywordIndex + 1) else { return nil }
        let assign = StaticDeclarationSyntax.firstTopLevelAssign(tokens: tokens, from: keywordIndex + 2)
        return .expression(name, kind: .property, column: assign.map { tokens[$0].utf8End } ?? line.utf8.count)
    }

    /// Objective-C `- (ReturnType)part:(Type)name part:(Type)name {`: the method is named by its selector, `part:part:`, or
    /// by its one word when it takes no argument. A declaration in an `@interface` ends with `;` and is not a body.
    private static func objectiveCMethod(tokens: [StaticToken], line: String) -> StaticDeclaration? {
        let mark = line.utf8.first { $0 != 0x20 && $0 != 0x09 }
        guard mark == 0x2D || mark == 0x2B, tokens.first?.kind == .other, tokens.kind(at: 1) == .lparen,
              !tokens.contains(where: { $0.kind == .semicolon }) else { return nil }
        var index = StaticDeclarationSyntax.skipBalancedGroup(tokens: tokens, start: 1, open: .lparen, close: .rparen)
        guard let first = tokens.identifier(at: index) else { return nil }
        var parts: [String] = []
        while let part = tokens.identifier(at: index), tokens.kind(at: index + 1) == .colon {
            parts.append(part + ":")
            index += 2
            if tokens.kind(at: index) == .lparen {
                index = StaticDeclarationSyntax.skipBalancedGroup(tokens: tokens, start: index, open: .lparen, close: .rparen)
            }
            // The argument's own name.
            index += 1
        }
        return StaticDeclaration(name: parts.isEmpty ? first : parts.joined(), kind: .method)
    }

    /// C / C++ / Java / C# method or function declaration: `[ReturnType] [Class::]name(...) {`
    private static func function(tokens: [StaticToken], from index: Int, container: String?) -> StaticDeclaration? {
        guard let paren = tokens.firstIndex(where: { $0.kind == .lparen }), paren >= index + 1 else { return nil }
        // An `=` before `(` is a field initialized by a call, not a function declaration.
        let assignsBeforeParen = tokens[index..<paren].contains { $0.kind == .assign }
        let hasSemicolon = tokens.contains { $0.kind == .semicolon }
        guard !assignsBeforeParen, !hasSemicolon,
              let name = tokens.identifier(at: paren - 1), !statementWords.contains(name) else { return nil }
        let owner = tokens.kind(at: paren - 2) == .dot ? tokens.identifier(at: paren - 3) : nil
        let isMethod = owner != nil || container != nil
        return StaticDeclaration(name: name, kind: isMethod ? .method : .function, explicitContainer: owner)
    }

    /// C / Java / C# constant or field declaration: `Type fieldName = expr;`
    private static func field(tokens: [StaticToken], from index: Int) -> StaticDeclaration? {
        guard let assign = StaticDeclarationSyntax.firstTopLevelAssign(tokens: tokens, from: index + 1),
              assign >= index + 2,
              let name = tokens.identifier(at: assign - 1) else { return nil }
        return .expression(name, kind: .property, column: tokens[assign].utf8End)
    }
}
