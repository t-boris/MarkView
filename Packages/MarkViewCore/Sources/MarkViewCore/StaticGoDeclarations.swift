import Foundation

/// Declaration detection for Go.
enum StaticGoDeclarations {
    static func detect(tokens: [StaticToken], line: String) -> StaticDeclaration? {
        switch tokens.identifier(at: 0) {
        case "type":
            guard tokens.count >= 3, let name = tokens.identifier(at: 1) else { return nil }
            return .type(name, line: line)
        case "func":
            // Receiver method: `func (r *RecvType) MethodName(...)`
            if tokens.kind(at: 1) == .lparen { return receiverMethod(tokens: tokens) }
            return tokens.identifier(at: 1).map { StaticDeclaration(name: $0, kind: .function) }
        case "const", "var":
            guard let name = tokens.identifier(at: 1) else { return nil }
            let assign = StaticDeclarationSyntax.firstTopLevelAssign(tokens: tokens, from: 2)
            return .expression(name, kind: .property, column: assign.map { tokens[$0].utf8End } ?? line.utf8.count)
        default:
            return nil
        }
    }

    private static func receiverMethod(tokens: [StaticToken]) -> StaticDeclaration? {
        let afterReceiver = StaticDeclarationSyntax.skipBalancedGroup(
            tokens: tokens, start: 1, open: .lparen, close: .rparen)
        guard let name = tokens.identifier(at: afterReceiver) else { return nil }
        let receiver = receiverType(tokens: tokens, closingIndex: afterReceiver - 1)
        return StaticDeclaration(
            name: name, kind: receiver != nil ? .method : .function, explicitContainer: receiver)
    }

    /// The last identifier of the receiver before its `)`, ignoring type parameters `[T]`.
    private static func receiverType(tokens: [StaticToken], closingIndex: Int) -> String? {
        var type: String?
        var j = 2
        while j < closingIndex {
            if tokens[j].kind == .lbracket {
                j = StaticDeclarationSyntax.skipBalancedGroup(
                    tokens: tokens, start: j, open: .lbracket, close: .rbracket)
                continue
            }
            type = tokens.identifier(at: j) ?? type
            j += 1
        }
        return type
    }
}
