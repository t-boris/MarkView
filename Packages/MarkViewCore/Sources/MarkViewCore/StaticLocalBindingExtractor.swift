// MARK: - Lightweight Local & Property Type Binding Extractor

struct LocalScopeInfo {
    var localTypes: [String: String]
    var localDeclaredNames: Set<String>

    /// Records a declared name; a type that could not be inferred leaves an earlier one in place.
    mutating func declare(_ name: String, type: String?) {
        localDeclaredNames.insert(name)
        if let type {
            localTypes[name] = type
        }
    }
}

enum StaticLocalBindingExtractor {
    private static let primitiveTypes: Set<String> = [
        "String", "Int", "Int8", "Int16", "Int32", "Int64", "UInt", "UInt8", "UInt16",
        "UInt32", "UInt64", "Double", "Float", "Bool", "Character", "Array",
        "Dictionary", "Set", "Optional", "Any", "AnyObject", "Void", "Never", "Error",
        "Result", "Data", "URL", "Date", "UUID", "Number", "Object", "Promise",
        "Boolean", "Function", "Map", "RegExp", "List", "Dict", "Tuple", "Sequence"
    ]

    static func extract(
        strippedLines: [String],
        language: StaticCodeLanguage,
        scopeRange: ClosedRange<Int>,
        signatureRange: ClosedRange<Int>?,
        containerProperties: [String: String]
    ) -> LocalScopeInfo {
        var scope = LocalScopeInfo(localTypes: containerProperties, localDeclaredNames: [])

        let low = max(1, scopeRange.lowerBound)
        let high = min(strippedLines.count, scopeRange.upperBound)
        guard low <= high else { return scope }

        // 1. Extract parameter names & types from the signature range
        if let sigRange = signatureRange {
            let sigLow = max(low, sigRange.lowerBound)
            let sigHigh = min(high, sigRange.upperBound)
            if sigLow <= sigHigh {
                let sigText = (sigLow...sigHigh).map { strippedLines[$0 - 1] }.joined(separator: " ")
                extractParameters(fromSignature: sigText, language: language, into: &scope)
            }
        }

        // 2. Scan body lines for local variable declarations and type bindings
        let bodyLow = signatureRange.map { $0.upperBound + 1 } ?? low
        if bodyLow <= high {
            for lineNum in bodyLow...high {
                let tokens = StaticLexer.tokenize(line: strippedLines[lineNum - 1])
                guard !tokens.isEmpty else { continue }
                extractLocalLineBindings(tokens: tokens, language: language, into: &scope)
            }
        }

        return scope
    }

    static func extractSelfPropertyBinding(tokens: [StaticToken]) -> (String, String)? {
        // Matches `self.prop = TypeName(...)` or `this.prop = new TypeName(...)`
        guard tokens.count >= 5,
              (tokens[0].kind == .identifier("self") || tokens[0].kind == .identifier("this")),
              tokens[1].kind == .dot,
              case .identifier(let propName) = tokens[2].kind,
              tokens[3].kind == .assign else { return nil }
        if let typeName = inferTypeFromRHS(tokens: tokens, rhsStart: 4) {
            return (propName, typeName)
        }
        return nil
    }

    static func inferPropertyTypeFromTokens(
        tokens: [StaticToken],
        propertyName: String,
        language: StaticCodeLanguage
    ) -> String? {
        guard let nameIdx = tokens.firstIndex(where: { $0.kind == .identifier(propertyName) }) else {
            return nil
        }
        if let inferred = inferTypeFromAssignment(tokens: tokens, nameIndex: nameIdx) {
            return inferred
        }
        // C/Java/C# `TypeName propName`
        if language == .cFamily && nameIdx >= 1,
           case .identifier(let typeCand) = tokens[nameIdx - 1].kind,
           isUserTypeName(typeCand) {
            return typeCand
        }
        return nil
    }

    static func inferTypeFromAssignment(tokens: [StaticToken], nameIndex: Int) -> String? {
        // Check explicit annotation `name: TypeName`
        if nameIndex + 2 < tokens.count && tokens[nameIndex + 1].kind == .colon {
            var typeIdx = nameIndex + 2
            while typeIdx < tokens.count && tokens[typeIdx].kind == .other { typeIdx += 1 }
            if typeIdx < tokens.count, case .identifier(let typeCand) = tokens[typeIdx].kind {
                if isUserTypeName(typeCand) {
                    return typeCand
                }
            }
        }
        // Check RHS constructor `name ... = [new] TypeName(...)` or `TypeName.shared`
        for idx in (nameIndex + 1)..<tokens.count where tokens[idx].kind == .assign {
            return inferTypeFromRHS(tokens: tokens, rhsStart: idx + 1)
        }
        return nil
    }

    private static func inferTypeFromRHS(tokens: [StaticToken], rhsStart: Int) -> String? {
        guard rhsStart < tokens.count else { return nil }
        var idx = rhsStart
        if tokens[idx].kind == .identifier("await") || tokens[idx].kind == .identifier("try") {
            idx += 1
        }
        if idx < tokens.count && tokens[idx].kind == .identifier("new") {
            idx += 1
        }
        guard idx < tokens.count, case .identifier(let cand) = tokens[idx].kind, isUserTypeName(cand) else {
            return nil
        }
        // `TypeName(...)` or `TypeName<T>(...)` or `TypeName{}` or `TypeName.shared`
        let next = indexAfterGenericArguments(tokens: tokens, at: idx + 1)
        return constructsOrReadsSingleton(tokens: tokens, at: next) ? cand : nil
    }

    /// The index after the `<...>` that opens at `start`, or `start` when none opens there.
    private static func indexAfterGenericArguments(tokens: [StaticToken], at start: Int) -> Int {
        guard start < tokens.count, tokens[start].kind == .langle else { return start }
        var depth = 0
        for index in start..<tokens.count {
            if tokens[index].kind == .langle { depth += 1 }
            if tokens[index].kind == .rangle {
                depth -= 1
                if depth == 0 { return index + 1 }
            }
        }
        return tokens.count
    }

    /// Whether what follows a type name makes a value of that type: a call, a literal, or a shared instance.
    private static func constructsOrReadsSingleton(tokens: [StaticToken], at index: Int) -> Bool {
        guard index < tokens.count else { return false }
        if tokens[index].kind == .lparen || tokens[index].kind == .lbrace { return true }
        guard tokens[index].kind == .dot, index + 1 < tokens.count,
              case .identifier(let member) = tokens[index + 1].kind else { return false }
        return ["shared", "default", "current", "standard", "instance"].contains(member)
    }

    private static func extractParameters(
        fromSignature signature: String,
        language: StaticCodeLanguage,
        into scope: inout LocalScopeInfo
    ) {
        let tokens = StaticLexer.tokenize(line: signature)
        for segment in parameterSegments(tokens) {
            guard let parameter = parameterBinding(segment, language: language) else { continue }
            scope.declare(parameter.name, type: parameter.type)
        }
    }

    /// The parameter list of a signature, split on its top-level commas.
    private static func parameterSegments(_ tokens: [StaticToken]) -> [[StaticToken]] {
        guard let openIdx = tokens.firstIndex(where: { $0.kind == .lparen }) else { return [] }
        let closeIdx = closingParenthesis(tokens, openingAt: openIdx)
        guard openIdx + 1 < closeIdx else { return [] }

        var segments: [[StaticToken]] = []
        var current: [StaticToken] = []
        var nested = 0
        for tok in tokens[(openIdx + 1)..<closeIdx] {
            if tok.kind == .comma && nested == 0 {
                if !current.isEmpty { segments.append(current); current = [] }
                continue
            }
            nested = max(0, nested + nestingChange(tok.kind))
            current.append(tok)
        }
        if !current.isEmpty { segments.append(current) }
        return segments
    }

    /// The index of the `)` matching the `(` at `openIdx`, or the token count when it is not closed.
    private static func closingParenthesis(_ tokens: [StaticToken], openingAt openIdx: Int) -> Int {
        var depth = 0
        for i in openIdx..<tokens.count {
            if tokens[i].kind == .lparen { depth += 1 }
            if tokens[i].kind == .rparen {
                depth -= 1
                if depth == 0 { return i }
            }
        }
        return tokens.count
    }

    private static func nestingChange(_ kind: StaticToken.Kind) -> Int {
        switch kind {
        case .lparen, .lbracket, .langle, .lbrace: return 1
        case .rparen, .rbracket, .rangle, .rbrace: return -1
        default: return 0
        }
    }

    private typealias Parameter = (name: String, type: String?)

    private static func parameterBinding(_ segment: [StaticToken], language: StaticCodeLanguage) -> Parameter? {
        // `name: Type` or `label name: Type` (Swift, TS, Python, Rust, Kotlin)
        if let colonIdx = segment.firstIndex(where: { $0.kind == .colon }), colonIdx >= 1 {
            return annotatedParameter(segment, colonAt: colonIdx)
        }
        switch language {
        case .go: return goParameter(segment)
        case .cFamily: return cFamilyParameter(segment)
        default: return untypedParameter(segment)
        }
    }

    private static func annotatedParameter(_ segment: [StaticToken], colonAt colonIdx: Int) -> Parameter? {
        guard case .identifier(let name) = segment[colonIdx - 1].kind,
              !["_", "self", "this"].contains(name) else { return nil }
        let typeToken = segment.dropFirst(colonIdx + 1).first { !isTypeModifier($0.kind) }
        return (name, userTypeName(typeToken))
    }

    private static func isTypeModifier(_ kind: StaticToken.Kind) -> Bool {
        if case .identifier(let word) = kind {
            return ["inout", "escaping", "some", "any", "mut"].contains(word)
        }
        return kind == .other
    }

    /// Go: `name *TypeName` or `name TypeName`.
    private static func goParameter(_ segment: [StaticToken]) -> Parameter? {
        guard segment.count >= 2, case .identifier(let name) = segment[0].kind else { return nil }
        return (name, userTypeName(segment.last))
    }

    /// Java/C#/C++: `TypeName paramName`.
    private static func cFamilyParameter(_ segment: [StaticToken]) -> Parameter? {
        guard segment.count >= 2, case .identifier(let name) = segment.last?.kind else { return nil }
        return (name, segment.dropLast().reversed().lazy.compactMap { userTypeName($0) }.first)
    }

    private static func untypedParameter(_ segment: [StaticToken]) -> Parameter? {
        guard let first = segment.first, case .identifier(let name) = first.kind,
              !["self", "this", "cls"].contains(name) else { return nil }
        return (name, nil)
    }

    private static func userTypeName(_ token: StaticToken?) -> String? {
        guard case .identifier(let name) = token?.kind, isUserTypeName(name) else { return nil }
        return name
    }

    private static func extractLocalLineBindings(
        tokens: [StaticToken],
        language: StaticCodeLanguage,
        into scope: inout LocalScopeInfo
    ) {
        guard let nameIndex = keywordDeclarationNameIndex(tokens) ?? shortAssignmentNameIndex(tokens, language: language),
              case .identifier(let name) = tokens[nameIndex].kind else { return }
        scope.declare(name, type: inferTypeFromAssignment(tokens: tokens, nameIndex: nameIndex))
    }

    /// `let x = ...`, `var x = ...`, `const x = ...`, `val x = ...`, `if let x = ...`, `guard let x = ...`
    private static func keywordDeclarationNameIndex(_ tokens: [StaticToken]) -> Int? {
        var idx = 0
        if case .identifier(let first) = tokens.first?.kind, ["if", "guard", "while"].contains(first) {
            idx += 1
        }
        guard idx + 1 < tokens.count,
              case .identifier(let keyword) = tokens[idx].kind, ["let", "var", "const", "val"].contains(keyword),
              case .identifier = tokens[idx + 1].kind else { return nil }
        return idx + 1
    }

    /// Python / Go short assignment: `name = TypeName(...)` or `name := TypeName{}`
    private static func shortAssignmentNameIndex(_ tokens: [StaticToken], language: StaticCodeLanguage) -> Int? {
        guard language == .python || language == .go, tokens.count >= 3,
              case .identifier = tokens[0].kind,
              tokens[1].kind == .assign || tokens[1].kind == .colon else { return nil }
        return 0
    }

    private static func isUserTypeName(_ name: String) -> Bool {
        guard let first = name.first, first.isUppercase else { return false }
        return !primitiveTypes.contains(name)
    }
}
