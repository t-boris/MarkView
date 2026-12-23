import Foundation

/// What candidate extraction leaves out of a line range, and which receivers it knows.
struct StaticCandidateFilter {
    /// Line number -> number of leading bytes that belong to a declaration header.
    var maskedSignaturePrefixes: [Int: Int] = [:]
    var skippedLines: Set<Int> = []
    var importedNamespaces: Set<String> = []
    var knownTypedReceivers: Set<String> = []
}

/// The call and reference candidates of one stripped line.
struct StaticLineCandidates {
    private let number: Int
    private let tokens: [StaticToken]
    private let filter: StaticCandidateFilter
    private let hasTernary: Bool
    private var results: [StaticEdgeCandidate] = []

    private init(number: Int, tokens: [StaticToken], filter: StaticCandidateFilter) {
        self.number = number
        self.tokens = tokens
        self.filter = filter
        self.hasTernary = tokens.contains { $0.kind == .question }
    }

    static func candidates(
        in line: String, number: Int, language: StaticCodeLanguage, filter: StaticCandidateFilter
    ) -> [StaticEdgeCandidate] {
        var text = line
        if let maskedCount = filter.maskedSignaturePrefixes[number] {
            text = maskUTF8Prefix(line, count: maskedCount)
        }
        if text.trimmingCharacters(in: .whitespaces).isEmpty { return [] }

        let tokens = StaticLexer.tokenize(line: text)
        guard !tokens.isEmpty, !isImportOrPackageStatement(tokens: tokens, language: language) else { return [] }
        var scan = StaticLineCandidates(number: number, tokens: tokens, filter: filter)
        scan.readAll()
        return scan.results
    }

    private mutating func readAll() {
        var i = 0
        while i < tokens.count {
            guard case .identifier(let identifier) = tokens[i].kind else {
                i += 1
                continue
            }
            // The full dotted chain starting here (e.g. `a.b.c` or `self.engine.apply`).
            var chain = [identifier]
            var end = i
            while tokens.kind(at: end + 1) == .dot, let next = tokens.identifier(at: end + 2) {
                chain.append(next)
                end += 2
            }
            if chain.count >= 2 {
                readMemberChain(chain, start: i, end: end)
            } else {
                readSingle(identifier, at: i)
            }
            i = end + 1
        }
    }

    private mutating func readMemberChain(_ chain: [String], start: Int, end: Int) {
        // A prefix reference for chains like `TaxRules.defaultRate.rounded()`.
        if chain.count >= 3 && tokens.kind(at: start - 1) != .dot && qualifies(chain[0])
            && !StaticKeywords.controlAndLanguage.contains(chain[1]) {
            emit(.reference, chain[1], access: .member(of: [chain[0]]), expression: "\(chain[0]).\(chain[1])")
        }

        let target = chain[chain.count - 1]
        if StaticKeywords.controlAndLanguage.contains(target) { return }
        let receivers = Array(chain.dropLast())
        let path = chain.joined(separator: ".")
        if isFollowedByCallParen(after: end) {
            emit(.call, target, access: .member(of: receivers), expression: "\(path)()")
            return
        }
        let isKnownReceiver = qualifies(receivers[receivers.count - 1])
            || filter.importedNamespaces.contains(receivers.joined(separator: "."))
        // An assignment target like `self.value = ...` is not a reference.
        if isKnownReceiver && tokens.kind(at: end + 1) != .assign {
            emit(.reference, target, access: .member(of: receivers), expression: path)
        }
    }

    private mutating func readSingle(_ identifier: String, at index: Int) {
        let isCall = isFollowedByCallParen(after: index)
        if tokens.kind(at: index - 1) == .dot {
            if isCall { readChainedCall(identifier, at: index) }
            return
        }

        if isDeclaredHere(at: index) { return }
        if isCall {
            if !StaticKeywords.isSkippedCall(identifier) {
                emit(.call, identifier, access: .bare, expression: "\(identifier)()")
            }
        } else if !StaticKeywords.isSkippedReference(identifier) && !isAssignedOrLabel(at: index) {
            emit(.reference, identifier, access: .bare, expression: identifier)
        }
    }

    /// A chained call after a closing paren or bracket: `getEngine().computeTax()`.
    private mutating func readChainedCall(_ identifier: String, at index: Int) {
        let beforeDot = tokens.kind(at: index - 2)
        guard !StaticKeywords.controlAndLanguage.contains(identifier),
              beforeDot == .rparen || beforeDot == .rbracket else { return }
        emit(.call, identifier, access: .chained, expression: ".\(identifier)()")
    }

    private func isDeclaredHere(at index: Int) -> Bool {
        guard let previous = tokens.identifier(at: index - 1) else { return false }
        return StaticKeywords.declarationPrefixes.contains(previous)
    }

    /// An assignment's left side, or an argument label or dictionary key.
    private func isAssignedOrLabel(at index: Int) -> Bool {
        let next = tokens.kind(at: index + 1)
        return next == .assign || (next == .colon && !hasTernary)
    }

    private mutating func emit(
        _ kind: StaticChainLink.LinkKind, _ target: String, access: StaticMemberAccess, expression: String
    ) {
        results.append(StaticEdgeCandidate(
            line: number, access: access, targetName: target, kind: kind, expression: expression))
    }

    /// Whether `name` looks like a type, a namespace, `self` or a variable of a known type.
    private func qualifies(_ name: String) -> Bool {
        if name == "self" || name == "this" || name == "Self" { return true }
        if filter.importedNamespaces.contains(name) { return true }
        if filter.knownTypedReceivers.contains(name) { return true }
        return name.first?.isUppercase == true
    }

    private func isFollowedByCallParen(after index: Int) -> Bool {
        switch tokens.kind(at: index + 1) {
        case .lparen: return true
        case .langle: return isGenericCall(openingAt: index + 1)
        default: return false
        }
    }

    /// Generic call syntax like `compute<Int>(x)` or `parse<Order, Error>(data)`.
    private func isGenericCall(openingAt start: Int) -> Bool {
        var depth = 0
        for j in start..<tokens.count {
            switch tokens[j].kind {
            case .langle:
                depth += 1
            case .rangle:
                depth -= 1
                if depth == 0 { return tokens.kind(at: j + 1) == .lparen }
            case .identifier, .dot, .comma, .question, .lbracket, .rbracket, .colon:
                break
            default:
                return false
            }
        }
        return false
    }

    private static func maskUTF8Prefix(_ line: String, count: Int) -> String {
        guard count > 0 else { return line }
        var bytes = Array(line.utf8)
        let limit = min(count, bytes.count)
        for idx in 0..<limit where bytes[idx] != 0x0A {
            bytes[idx] = 0x20
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func isImportOrPackageStatement(tokens: [StaticToken], language: StaticCodeLanguage) -> Bool {
        guard let first = tokens.identifier(at: 0) else { return false }
        if first == "import" || first == "package" { return true }
        switch language {
        case .python:
            return first == "from" && mentions("import", in: tokens)
        case .javascript, .typescript:
            return isModuleStatement(first: first, tokens: tokens)
        case .swift, .go, .rust, .cFamily, .other:
            return false
        }
    }

    /// A re-export (`export ... from`) or a CommonJS `const x = require(...)`.
    private static func isModuleStatement(first: String, tokens: [StaticToken]) -> Bool {
        if first == "export" { return mentions("from", in: tokens) }
        return (first == "const" || first == "let" || first == "var") && mentions("require", in: tokens)
    }

    private static func mentions(_ word: String, in tokens: [StaticToken]) -> Bool {
        tokens.contains { $0.kind == .identifier(word) }
    }
}
