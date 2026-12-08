import Foundation

// MARK: - Static Dependency Tracer (Public Entry Point)

/// Deterministic, traceable static dependency chain engine for indirect PR workflow impact (`DEC-003`).
public enum StaticDependencyTracer {

    // MARK: 1. Comment & String Stripping

    /// Replaces every non-newline byte of comments and string/char/template literals with ASCII spaces
    /// while preserving every `\n` 1-to-1 so line numbers match `RevisionFileContent.lines` exactly.
    public static func stripCommentsAndStrings(_ text: String, language: StaticCodeLanguage) -> [String] {
        stripLexicalTrivia(text, language: language, stripStrings: true)
    }

    static func stripCommentsOnly(_ text: String, language: StaticCodeLanguage) -> [String] {
        stripLexicalTrivia(text, language: language, stripStrings: false)
    }

    private static func stripLexicalTrivia(
        _ text: String,
        language: StaticCodeLanguage,
        stripStrings: Bool
    ) -> [String] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let bytes = Array(normalized.utf8)
        let n = bytes.count
        var out: [UInt8] = []
        out.reserveCapacity(n)

        let nl: UInt8 = 0x0A
        let space: UInt8 = 0x20
        let slash: UInt8 = 0x2F
        let star: UInt8 = 0x2A
        let hash: UInt8 = 0x23
        let dquote: UInt8 = 0x22
        let squote: UInt8 = 0x27
        let backtick: UInt8 = 0x60
        let backslash: UInt8 = 0x5C

        @inline(__always)
        func emit(_ byte: UInt8, mask: Bool) {
            if mask && byte != nl {
                out.append(space)
            } else {
                out.append(byte)
            }
        }

        var i = 0
        while i < n {
            let b = bytes[i]

            // Python '#' line comments
            if language.usesHashLineComments && b == hash {
                while i < n && bytes[i] != nl {
                    out.append(space)
                    i += 1
                }
                continue
            }

            // C-style '//' line comments
            if !language.usesHashLineComments && b == slash && i + 1 < n && bytes[i + 1] == slash {
                while i < n && bytes[i] != nl {
                    out.append(space)
                    i += 1
                }
                continue
            }

            // C-style '/* ... */' block comments (with nesting for Swift and Rust)
            if !language.usesHashLineComments && b == slash && i + 1 < n && bytes[i + 1] == star {
                out.append(space)
                out.append(space)
                i += 2
                var depth = 1
                while i < n && depth > 0 {
                    if language.supportsNestedBlockComments && bytes[i] == slash && i + 1 < n && bytes[i + 1] == star {
                        depth += 1
                        out.append(space)
                        out.append(space)
                        i += 2
                    } else if bytes[i] == star && i + 1 < n && bytes[i + 1] == slash {
                        depth -= 1
                        out.append(space)
                        out.append(space)
                        i += 2
                    } else {
                        emit(bytes[i], mask: true)
                        i += 1
                    }
                }
                continue
            }

            // Swift extended/raw strings: #"..."# and #"""..."""#
            if language == .swift && b == hash {
                var hashCount = 0
                while i + hashCount < n && bytes[i + hashCount] == hash {
                    hashCount += 1
                }
                if i + hashCount < n && bytes[i + hashCount] == dquote {
                    let qStart = i + hashCount
                    let isTriple = qStart + 2 < n && bytes[qStart + 1] == dquote && bytes[qStart + 2] == dquote
                    let openLen = hashCount + (isTriple ? 3 : 1)
                    for _ in 0..<openLen {
                        emit(bytes[i], mask: stripStrings)
                        i += 1
                    }
                    while i < n {
                        if bytes[i] == backslash {
                            var escHashes = 0
                            while i + 1 + escHashes < n && bytes[i + 1 + escHashes] == hash {
                                escHashes += 1
                            }
                            if escHashes == hashCount && i + 1 + escHashes < n {
                                let step = min(n - i, 2 + escHashes)
                                for _ in 0..<step {
                                    emit(bytes[i], mask: stripStrings)
                                    i += 1
                                }
                                continue
                            }
                        }
                        if isTriple {
                            if bytes[i] == dquote && i + 2 + hashCount < n
                                && bytes[i + 1] == dquote && bytes[i + 2] == dquote
                                && (0..<hashCount).allSatisfy({ bytes[i + 3 + $0] == hash }) {
                                for _ in 0..<(3 + hashCount) {
                                    emit(bytes[i], mask: stripStrings)
                                    i += 1
                                }
                                break
                            }
                        } else {
                            if bytes[i] == nl {
                                break
                            }
                            if bytes[i] == dquote && i + hashCount < n
                                && (0..<hashCount).allSatisfy({ bytes[i + 1 + $0] == hash }) {
                                for _ in 0..<(1 + hashCount) {
                                    emit(bytes[i], mask: stripStrings)
                                    i += 1
                                }
                                break
                            }
                        }
                        emit(bytes[i], mask: stripStrings)
                        i += 1
                    }
                    continue
                }
                // Not a raw string (e.g. #if, #selector); emit '#' verbatim.
                out.append(b)
                i += 1
                continue
            }

            // Rust raw strings: r"..." / r#"..."#
            if language == .rust && b == UInt8(ascii: "r") {
                let prevIsIdent = i > 0 && StaticLexer.isIdentContinue(bytes[i - 1])
                if !prevIsIdent {
                    var j = i + 1
                    while j < n && bytes[j] == hash { j += 1 }
                    let hashCount = j - (i + 1)
                    if j < n && bytes[j] == dquote {
                        let openEnd = j + 1
                        while i < openEnd {
                            emit(bytes[i], mask: stripStrings)
                            i += 1
                        }
                        while i < n {
                            if bytes[i] == dquote && i + hashCount < n
                                && (0..<hashCount).allSatisfy({ bytes[i + 1 + $0] == hash }) {
                                for _ in 0..<(1 + hashCount) {
                                    emit(bytes[i], mask: stripStrings)
                                    i += 1
                                }
                                break
                            }
                            emit(bytes[i], mask: stripStrings)
                            i += 1
                        }
                        continue
                    }
                }
            }

            // Triple-quoted strings """...""" (Swift, Python, C-family) and '''...''' (Python)
            if (b == dquote && (language == .swift || language == .python || language == .cFamily))
                || (b == squote && language == .python) {
                if i + 2 < n && bytes[i + 1] == b && bytes[i + 2] == b {
                    let quote = b
                    for _ in 0..<3 {
                        emit(bytes[i], mask: stripStrings)
                        i += 1
                    }
                    while i < n {
                        if bytes[i] == backslash && i + 1 < n {
                            emit(bytes[i], mask: stripStrings)
                            emit(bytes[i + 1], mask: stripStrings)
                            i += 2
                            continue
                        }
                        if bytes[i] == quote && i + 2 < n && bytes[i + 1] == quote && bytes[i + 2] == quote {
                            for _ in 0..<3 {
                                emit(bytes[i], mask: stripStrings)
                                i += 1
                            }
                            break
                        }
                        emit(bytes[i], mask: stripStrings)
                        i += 1
                    }
                    continue
                }
            }

            // Standard double-quoted string "..."
            if b == dquote {
                emit(bytes[i], mask: stripStrings)
                i += 1
                while i < n {
                    if bytes[i] == backslash && i + 1 < n {
                        emit(bytes[i], mask: stripStrings)
                        emit(bytes[i + 1], mask: stripStrings)
                        i += 2
                        continue
                    }
                    if bytes[i] == dquote {
                        emit(bytes[i], mask: stripStrings)
                        i += 1
                        break
                    }
                    if bytes[i] == nl && language != .rust {
                        break
                    }
                    emit(bytes[i], mask: stripStrings)
                    i += 1
                }
                continue
            }

            // Backtick template/raw string `...` (JS, TS, Go only — Swift uses backticks for escaped identifiers)
            if b == backtick && (language == .javascript || language == .typescript || language == .go) {
                let supportsEscape = (language != .go)
                emit(bytes[i], mask: stripStrings)
                i += 1
                while i < n {
                    if supportsEscape && bytes[i] == backslash && i + 1 < n {
                        emit(bytes[i], mask: stripStrings)
                        emit(bytes[i + 1], mask: stripStrings)
                        i += 2
                        continue
                    }
                    if bytes[i] == backtick {
                        emit(bytes[i], mask: stripStrings)
                        i += 1
                        break
                    }
                    emit(bytes[i], mask: stripStrings)
                    i += 1
                }
                continue
            }

            // Single-quoted string/char literal '...' (not Swift; cautious for Rust lifetimes like 'a / 'static)
            if b == squote && language != .swift {
                if language == .rust {
                    // Only treat as char literal if a closing quote appears within a short char-literal window.
                    if let closeIdx = rustCharLiteralEnd(bytes: bytes, start: i) {
                        while i <= closeIdx {
                            emit(bytes[i], mask: stripStrings)
                            i += 1
                        }
                        continue
                    }
                    out.append(b)
                    i += 1
                    continue
                }
                emit(bytes[i], mask: stripStrings)
                i += 1
                while i < n {
                    if bytes[i] == backslash && i + 1 < n {
                        emit(bytes[i], mask: stripStrings)
                        emit(bytes[i + 1], mask: stripStrings)
                        i += 2
                        continue
                    }
                    if bytes[i] == squote {
                        emit(bytes[i], mask: stripStrings)
                        i += 1
                        break
                    }
                    if bytes[i] == nl {
                        break
                    }
                    emit(bytes[i], mask: stripStrings)
                    i += 1
                }
                continue
            }

            out.append(b)
            i += 1
        }

        return String(decoding: out, as: UTF8.self).components(separatedBy: "\n")
    }

    private static func rustCharLiteralEnd(bytes: [UInt8], start: Int) -> Int? {
        let n = bytes.count
        let squote: UInt8 = 0x27
        let backslash: UInt8 = 0x5C
        let nl: UInt8 = 0x0A
        guard start + 2 < n else { return nil }
        if bytes[start + 1] == backslash {
            let limit = min(n, start + 14)
            var j = start + 3
            while j < limit {
                if bytes[j] == nl { return nil }
                if bytes[j] == squote { return j }
                j += 1
            }
            return nil
        }
        // Single scalar char literal: '<1..4 UTF-8 bytes>'
        let limit = min(n, start + 6)
        var j = start + 2
        while j < limit {
            if bytes[j] == nl { return nil }
            if bytes[j] == squote { return j }
            j += 1
        }
        return nil
    }

    // MARK: 2. Call & Reference Extraction within a Line Range

    /// Extracts syntactic call and reference candidates strictly within `lineRange` (1-based inclusive).
    public static func extractEdgeCandidates(
        strippedLines: [String],
        language: StaticCodeLanguage,
        lineRange: ClosedRange<Int>,
        maskedSignaturePrefixes: [Int: Int] = [:],
        skippedLines: Set<Int> = [],
        importedNamespaces: Set<String> = [],
        knownTypedReceivers: Set<String> = []
    ) -> [StaticEdgeCandidate] {
        guard !strippedLines.isEmpty else { return [] }
        let low = max(1, lineRange.lowerBound)
        let high = min(strippedLines.count, lineRange.upperBound)
        guard low <= high else { return [] }

        var results: [StaticEdgeCandidate] = []
        for lineNumber in low...high {
            if skippedLines.contains(lineNumber) { continue }
            var line = strippedLines[lineNumber - 1]
            if let maskCols = maskedSignaturePrefixes[lineNumber] {
                line = maskUTF8Prefix(line, count: maskCols)
            }
            if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }

            let tokens = StaticLexer.tokenize(line: line)
            guard !tokens.isEmpty else { continue }
            if isImportOrPackageStatement(tokens: tokens, language: language) { continue }

            let hasTernary = tokens.contains { $0.kind == .question }
            var i = 0
            while i < tokens.count {
                guard case .identifier(let ident) = tokens[i].kind else {
                    i += 1
                    continue
                }

                // Collect full dotted chain starting at `i` (e.g. `a.b.c` or `self.engine.apply`)
                let chainStart = i
                var chain: [String] = [ident]
                var cursor = i
                while cursor + 2 < tokens.count,
                      tokens[cursor + 1].kind == .dot,
                      case .identifier(let nextIdent) = tokens[cursor + 2].kind {
                    chain.append(nextIdent)
                    cursor += 2
                }
                let chainEnd = cursor

                let precededByDot = chainStart > 0 && tokens[chainStart - 1].kind == .dot
                let prevKind: StaticToken.Kind? = chainStart > 0 ? tokens[chainStart - 1].kind : nil
                let isCall = isFollowedByCallParen(tokens: tokens, afterIndex: chainEnd)

                if chain.count >= 2 {
                    // Emit prefix qualified member references for chains like `TaxRules.defaultRate.rounded()`
                    if chain.count >= 3 && !precededByDot {
                        let first = chain[0]
                        if isQualifyingStaticOrNamespaceReceiver(
                            first,
                            importedNamespaces: importedNamespaces,
                            knownTypedReceivers: knownTypedReceivers
                        ) {
                            let prefixTarget = chain[1]
                            if !isSkippedKeyword(prefixTarget) {
                                results.append(
                                    StaticEdgeCandidate(
                                        line: lineNumber,
                                        receiver: first,
                                        receiverChain: [first],
                                        isMemberAccess: true,
                                        targetName: prefixTarget,
                                        kind: .reference,
                                        expression: "\(first).\(prefixTarget)"
                                    )
                                )
                            }
                        }
                    }

                    let targetName = chain[chain.count - 1]
                    let receiverChain = Array(chain.dropLast())
                    let immediateReceiver = receiverChain[receiverChain.count - 1]
                    if !isSkippedKeyword(targetName) {
                        if isCall {
                            results.append(
                                StaticEdgeCandidate(
                                    line: lineNumber,
                                    receiver: immediateReceiver,
                                    receiverChain: receiverChain,
                                    isMemberAccess: true,
                                    targetName: targetName,
                                    kind: .call,
                                    expression: "\(chain.joined(separator: "."))()"
                                )
                            )
                        } else {
                            let fullPrefix = receiverChain.joined(separator: ".")
                            let qualifies = isQualifyingStaticOrNamespaceReceiver(
                                immediateReceiver,
                                importedNamespaces: importedNamespaces,
                                knownTypedReceivers: knownTypedReceivers
                            ) || importedNamespaces.contains(fullPrefix)
                            if qualifies {
                                // Skip assignment target like `self.value = ...`
                                let nextKind: StaticToken.Kind? = (chainEnd + 1 < tokens.count) ? tokens[chainEnd + 1].kind : nil
                                if nextKind != .assign {
                                    results.append(
                                        StaticEdgeCandidate(
                                            line: lineNumber,
                                            receiver: immediateReceiver,
                                            receiverChain: receiverChain,
                                            isMemberAccess: true,
                                            targetName: targetName,
                                            kind: .reference,
                                            expression: chain.joined(separator: ".")
                                        )
                                    )
                                }
                            }
                        }
                    }
                    i = chainEnd + 1
                    continue
                }

                // Single identifier (`chain.count == 1`)
                if precededByDot {
                    // Chained call after closing paren/bracket: e.g. `getEngine().computeTax()`
                    if isCall && !isSkippedKeyword(ident) {
                        let beforeDot: StaticToken.Kind? = chainStart >= 2 ? tokens[chainStart - 2].kind : nil
                        if beforeDot == .rparen || beforeDot == .rbracket {
                            results.append(
                                StaticEdgeCandidate(
                                    line: lineNumber,
                                    receiver: nil,
                                    receiverChain: [],
                                    isMemberAccess: true,
                                    targetName: ident,
                                    kind: .call,
                                    expression: ".\(ident)()"
                                )
                            )
                        }
                    }
                    i = chainEnd + 1
                    continue
                }

                // Bare call or bare value reference
                if isCall {
                    if !isSkippedCallIdentifier(ident) && !isDeclarationKeywordToken(prevKind) {
                        results.append(
                            StaticEdgeCandidate(
                                line: lineNumber,
                                receiver: nil,
                                receiverChain: [],
                                isMemberAccess: false,
                                targetName: ident,
                                kind: .call,
                                expression: "\(ident)()"
                            )
                        )
                    }
                } else {
                    if !isSkippedReferenceIdentifier(ident) && !isDeclarationKeywordToken(prevKind) {
                        let nextKind: StaticToken.Kind? = (chainEnd + 1 < tokens.count) ? tokens[chainEnd + 1].kind : nil
                        let isAssignmentLHS = (nextKind == .assign)
                        let isLabelOrKey = (nextKind == .colon) && !hasTernary
                        if !isAssignmentLHS && !isLabelOrKey {
                            results.append(
                                StaticEdgeCandidate(
                                    line: lineNumber,
                                    receiver: nil,
                                    receiverChain: [],
                                    isMemberAccess: false,
                                    targetName: ident,
                                    kind: .reference,
                                    expression: ident
                                )
                            )
                        }
                    }
                }

                i = chainEnd + 1
            }
        }
        return results
    }

    // MARK: 3. BFS Indirect Impact Tracer

    /// Traces deterministic static call/reference chains from each verified workflow step range
    /// to changed symbols in the PR diff. Emits an indirect hit ONLY when every link in the chain
    /// and the supporting diff location can be shown; file-level dependencies alone emit no hit.
    public static func traceIndirectHits(
        verifiedRanges: [VerifiedSourceRange],
        parsedDiff: [UnifiedDiffFile],
        baseFiles: [String: RevisionFileContent],
        headFiles: [String: RevisionFileContent],
        directHits: [WorkflowImpactHit],
        maxDepth: Int = 6
    ) -> [WorkflowImpactHit] {
        guard !verifiedRanges.isEmpty, !parsedDiff.isEmpty else { return [] }
        let clampedMaxDepth = max(1, maxDepth)
        let maxVisitedPerStep = 200

        let headIndex: StaticSymbolIndex? = headFiles.isEmpty ? nil : StaticSymbolIndex(files: headFiles)
        let baseIndex: StaticSymbolIndex? = baseFiles.isEmpty ? nil : StaticSymbolIndex(files: baseFiles)

        let headChanged: [String: [WorkflowImpactHit.DiffLocation]] = headIndex.map { index in
            mapChangedSymbols(
                index: index,
                otherIndex: baseIndex,
                parsedDiff: parsedDiff,
                side: .head
            )
        } ?? [:]

        let baseChanged: [String: [WorkflowImpactHit.DiffLocation]] = baseIndex.map { index in
            mapChangedSymbols(
                index: index,
                otherIndex: headIndex,
                parsedDiff: parsedDiff,
                side: .base
            )
        } ?? [:]

        struct DirectKey: Hashable {
            let workflowID: String
            let stepID: String
            let path: String
            let line: Int
            let endLine: Int
        }
        let directKeys = Set(directHits.map {
            DirectKey(
                workflowID: $0.workflowID,
                stepID: $0.stepID,
                path: $0.diff.path,
                line: $0.diff.line,
                endLine: $0.diff.endLine
            )
        })

        struct IndirectDedupKey: Hashable {
            let workflowID: String
            let stepID: String
            let targetQualifiedName: String
            let diffPath: String
            let diffLine: Int
        }
        var bestByKey: [IndirectDedupKey: WorkflowImpactHit] = [:]

        var headOutgoingCache: [String: [(StaticEdgeCandidate, [StaticSymbol])]] = [:]
        var baseOutgoingCache: [String: [(StaticEdgeCandidate, [StaticSymbol])]] = [:]

        func considerHit(
            verified: VerifiedSourceRange,
            target: StaticSymbol,
            chain: [StaticChainLink],
            diff: WorkflowImpactHit.DiffLocation
        ) {
            guard isValidChain(chain) else { return }
            let dKey = DirectKey(
                workflowID: verified.workflowID,
                stepID: verified.stepID,
                path: diff.path,
                line: diff.line,
                endLine: diff.endLine
            )
            if directKeys.contains(dKey) { return }

            let hit = WorkflowImpactHit(
                id: "indirect|\(verified.workflowID)|\(verified.stepID)|\(target.qualifiedName)|\(diff.path)|\(diff.line)|\(diff.endLine)",
                kind: .indirect,
                workflowID: verified.workflowID,
                workflowTitle: verified.workflowTitle,
                stepID: verified.stepID,
                stepTitle: verified.stepTitle,
                stepSymbol: verified.stepSymbol,
                citedPath: verified.citedSource.path,
                citedLine: verified.citedSource.line,
                citedEndLine: verified.citedSource.endLine,
                verification: verified.verification,
                isStale: verified.isStale,
                evidenceNote: verified.evidenceNote,
                diff: diff,
                chain: chain,
                qaScenario: WorkflowImpactHit.QAScenarioLinkStatus(state: .noLink)
            )

            let dedupKey = IndirectDedupKey(
                workflowID: verified.workflowID,
                stepID: verified.stepID,
                targetQualifiedName: target.qualifiedName,
                diffPath: diff.path,
                diffLine: diff.line
            )
            if let existing = bestByKey[dedupKey] {
                if hit.chain.count < existing.chain.count {
                    bestByKey[dedupKey] = hit
                }
            } else {
                bestByKey[dedupKey] = hit
            }
        }

        // Trace head first (so equal-length chains prefer current head line numbers), then base (captures deletions/base-only hops).
        for verified in verifiedRanges {
            guard verified.verification != .unverified else { continue }

            if let headIndex,
               !headChanged.isEmpty,
               let headPath = verified.headPath,
               let headRange = verified.headRange {
                runBFSForVerifiedRange(
                    verified: verified,
                    startPath: headPath,
                    startRange: headRange,
                    index: headIndex,
                    changedSymbols: headChanged,
                    maxDepth: clampedMaxDepth,
                    maxVisited: maxVisitedPerStep,
                    outgoingCache: &headOutgoingCache,
                    onFound: considerHit
                )
            }

            if let baseIndex,
               !baseChanged.isEmpty,
               let basePath = verified.basePath,
               let baseRange = verified.baseRange {
                runBFSForVerifiedRange(
                    verified: verified,
                    startPath: basePath,
                    startRange: baseRange,
                    index: baseIndex,
                    changedSymbols: baseChanged,
                    maxDepth: clampedMaxDepth,
                    maxVisited: maxVisitedPerStep,
                    outgoingCache: &baseOutgoingCache,
                    onFound: considerHit
                )
            }
        }

        return bestByKey.values.sorted { lhs, rhs in
            if lhs.workflowTitle != rhs.workflowTitle { return lhs.workflowTitle < rhs.workflowTitle }
            if lhs.stepTitle != rhs.stepTitle { return lhs.stepTitle < rhs.stepTitle }
            if lhs.chain.count != rhs.chain.count { return lhs.chain.count < rhs.chain.count }
            if lhs.diff.path != rhs.diff.path { return lhs.diff.path < rhs.diff.path }
            if lhs.diff.line != rhs.diff.line { return lhs.diff.line < rhs.diff.line }
            if lhs.diff.endLine != rhs.diff.endLine { return lhs.diff.endLine < rhs.diff.endLine }
            if lhs.workflowID != rhs.workflowID { return lhs.workflowID < rhs.workflowID }
            if lhs.stepID != rhs.stepID { return lhs.stepID < rhs.stepID }
            return lhs.id < rhs.id
        }
    }

    // MARK: - BFS Engine Helpers

    private struct BFSState {
        let symbol: StaticSymbol
        let chain: [StaticChainLink]
    }

    private static func runBFSForVerifiedRange(
        verified: VerifiedSourceRange,
        startPath: String,
        startRange: ClosedRange<Int>,
        index: StaticSymbolIndex,
        changedSymbols: [String: [WorkflowImpactHit.DiffLocation]],
        maxDepth: Int,
        maxVisited: Int,
        outgoingCache: inout [String: [(StaticEdgeCandidate, [StaticSymbol])]],
        onFound: (VerifiedSourceRange, StaticSymbol, [StaticChainLink], WorkflowImpactHit.DiffLocation) -> Void
    ) {
        guard let strippedLines = index.strippedLines(for: startPath) else { return }
        let language = index.language(for: startPath)
        let imports = index.importsByPath[startPath] ?? .empty
        let fileSymbols = index.symbols(in: startPath)

        // Symbols overlapping the cited step range itself are direct scope, not indirect hops.
        let seedOverlappingIDs = Set(
            fileSymbols
                .filter { $0.kind != .type && ($0.startLine...$0.endLine).overlaps(startRange) }
                .map(\.id)
        )

        // Mask signature headers of any symbols whose declaration header overlaps `startRange`.
        var maskedPrefixes: [Int: Int] = [:]
        for sym in fileSymbols where (sym.startLine...sym.signatureEndLine).overlaps(startRange) {
            for line in sym.startLine...sym.signatureEndLine where startRange.contains(line) {
                let prefixLen: Int
                if line < sym.signatureEndLine {
                    prefixLen = (line >= 1 && line <= strippedLines.count) ? strippedLines[line - 1].utf8.count : 0
                } else {
                    prefixLen = sym.bodyStartColumn
                }
                maskedPrefixes[line] = max(maskedPrefixes[line] ?? 0, prefixLen)
            }
        }

        // Precompute local type bindings & local declarations per enclosing symbol touched by `startRange`.
        var localScopeCache: [String: LocalScopeInfo] = [:]
        let fallbackScope = StaticLocalBindingExtractor.extract(
            strippedLines: strippedLines,
            language: language,
            scopeRange: startRange,
            signatureRange: nil,
            containerProperties: [:]
        )

        func scopeInfo(for enclosing: StaticSymbol?) -> LocalScopeInfo {
            guard let enclosing else { return fallbackScope }
            if let cached = localScopeCache[enclosing.id] { return cached }
            let containerName = (enclosing.kind == .type) ? enclosing.qualifiedName : enclosing.container
            let containerProps = index.propertyTypes(forContainer: containerName)
            let sigRange: ClosedRange<Int>? = (enclosing.kind == .function || enclosing.kind == .method)
                ? (enclosing.startLine...enclosing.signatureEndLine)
                : nil
            let info = StaticLocalBindingExtractor.extract(
                strippedLines: strippedLines,
                language: language,
                scopeRange: enclosing.startLine...enclosing.endLine,
                signatureRange: sigRange,
                containerProperties: containerProps
            )
            localScopeCache[enclosing.id] = info
            return info
        }

        // Collect all known typed receivers across scopes overlapping `startRange` so member references are extracted.
        var allKnownReceivers = Set<String>(fallbackScope.localTypes.keys)
        for sym in fileSymbols where (sym.startLine...sym.endLine).overlaps(startRange) {
            let info = scopeInfo(for: sym)
            allKnownReceivers.formUnion(info.localTypes.keys)
        }

        let initialCandidates = extractEdgeCandidates(
            strippedLines: strippedLines,
            language: language,
            lineRange: startRange,
            maskedSignaturePrefixes: maskedPrefixes,
            skippedLines: imports.importLines,
            importedNamespaces: Set(imports.namespaceBindings.keys),
            knownTypedReceivers: allKnownReceivers
        )

        var visited = Set<String>()
        var queue: [BFSState] = []
        var queueIndex = 0

        // Seed BFS with depth-1 hops strictly from `startRange`.
        for candidate in initialCandidates {
            let enclosing = index.innermostSymbol(in: startPath, atLine: candidate.line)
            let enclosingContainer: String?
            let fromSymbol: String
            if let enclosing, enclosing.kind != .type {
                enclosingContainer = enclosing.container
                fromSymbol = enclosing.qualifiedName
            } else if let stepSym = verified.stepSymbol?.trimmingCharacters(in: .whitespacesAndNewlines), !stepSym.isEmpty {
                enclosingContainer = enclosing?.qualifiedName
                fromSymbol = stepSym
            } else if let enclosing {
                enclosingContainer = enclosing.qualifiedName
                fromSymbol = enclosing.qualifiedName
            } else {
                enclosingContainer = nil
                fromSymbol = verified.stepTitle
            }

            let scope = scopeInfo(for: enclosing)
            let targets = StaticTargetResolver.resolve(
                candidate: candidate,
                fromPath: startPath,
                fromLanguage: language,
                enclosingSymbolID: enclosing?.id,
                enclosingContainer: enclosingContainer,
                localTypes: scope.localTypes,
                localDeclaredNames: scope.localDeclaredNames,
                fileImports: imports,
                index: index
            )

            for target in targets {
                if seedOverlappingIDs.contains(target.id) { continue }
                if visited.contains(target.id) { continue }
                guard visited.count < maxVisited else { break }
                visited.insert(target.id)

                let link = StaticChainLink(
                    fromSymbol: fromSymbol,
                    fromPath: startPath,
                    fromLine: candidate.line,
                    toSymbol: target.qualifiedName,
                    toPath: target.path,
                    toLine: target.startLine,
                    kind: candidate.kind,
                    expression: candidate.expression
                )
                let chain = [link]

                if let diffs = changedSymbols[target.id] {
                    for diff in diffs {
                        onFound(verified, target, chain, diff)
                    }
                }
                if chain.count < maxDepth {
                    queue.append(BFSState(symbol: target, chain: chain))
                }
            }
        }

        // Expand BFS up to `maxDepth`.
        while queueIndex < queue.count {
            let current = queue[queueIndex]
            queueIndex += 1
            guard current.chain.count < maxDepth else { continue }

            let outgoing = outgoingEdges(for: current.symbol, index: index, cache: &outgoingCache)
            for (candidate, targets) in outgoing {
                for target in targets {
                    if seedOverlappingIDs.contains(target.id) { continue }
                    if visited.contains(target.id) { continue }
                    guard visited.count < maxVisited else { return }
                    visited.insert(target.id)

                    let link = StaticChainLink(
                        fromSymbol: current.symbol.qualifiedName,
                        fromPath: current.symbol.path,
                        fromLine: candidate.line,
                        toSymbol: target.qualifiedName,
                        toPath: target.path,
                        toLine: target.startLine,
                        kind: candidate.kind,
                        expression: candidate.expression
                    )
                    let nextChain = current.chain + [link]

                    if let diffs = changedSymbols[target.id] {
                        for diff in diffs {
                            onFound(verified, target, nextChain, diff)
                        }
                    }
                    if nextChain.count < maxDepth {
                        queue.append(BFSState(symbol: target, chain: nextChain))
                    }
                }
            }
        }
    }

    private static func outgoingEdges(
        for symbol: StaticSymbol,
        index: StaticSymbolIndex,
        cache: inout [String: [(StaticEdgeCandidate, [StaticSymbol])]]
    ) -> [(StaticEdgeCandidate, [StaticSymbol])] {
        if let cached = cache[symbol.id] {
            return cached
        }
        guard let strippedLines = index.strippedLines(for: symbol.path) else {
            cache[symbol.id] = []
            return []
        }

        let language = index.language(for: symbol.path)
        let imports = index.importsByPath[symbol.path] ?? .empty
        let fileSymbols = index.symbols(in: symbol.path)

        var skippedLines = imports.importLines
        var maskedPrefixes: [Int: Int] = [:]

        if symbol.kind == .type {
            // For a `.type` symbol, NEVER scan lines inside child methods/functions/nested types
            // (so referencing or instantiating a type never leaks calls from unrelated methods).
            for child in fileSymbols where child.id != symbol.id
                && child.startLine >= symbol.startLine
                && child.endLine <= symbol.endLine
                && child.kind != .property {
                for line in child.startLine...child.endLine {
                    skippedLines.insert(line)
                }
            }
            for line in symbol.startLine...symbol.signatureEndLine {
                let prefixLen: Int
                if line < symbol.signatureEndLine {
                    prefixLen = (line >= 1 && line <= strippedLines.count) ? strippedLines[line - 1].utf8.count : 0
                } else {
                    prefixLen = symbol.bodyStartColumn
                }
                maskedPrefixes[line] = max(maskedPrefixes[line] ?? 0, prefixLen)
            }
        } else {
            for line in symbol.startLine...symbol.signatureEndLine {
                let prefixLen: Int
                if line < symbol.signatureEndLine {
                    prefixLen = (line >= 1 && line <= strippedLines.count) ? strippedLines[line - 1].utf8.count : 0
                } else {
                    prefixLen = symbol.bodyStartColumn
                }
                maskedPrefixes[line] = max(maskedPrefixes[line] ?? 0, prefixLen)
            }
        }

        let enclosingContainer = (symbol.kind == .type) ? symbol.qualifiedName : symbol.container
        let containerProps = index.propertyTypes(forContainer: enclosingContainer)
        let sigRange: ClosedRange<Int>? = (symbol.kind == .function || symbol.kind == .method)
            ? (symbol.startLine...symbol.signatureEndLine)
            : nil
        let scope = StaticLocalBindingExtractor.extract(
            strippedLines: strippedLines,
            language: language,
            scopeRange: symbol.startLine...symbol.endLine,
            signatureRange: sigRange,
            containerProperties: containerProps
        )

        let candidates = extractEdgeCandidates(
            strippedLines: strippedLines,
            language: language,
            lineRange: symbol.signatureEndLine...symbol.endLine,
            maskedSignaturePrefixes: maskedPrefixes,
            skippedLines: skippedLines,
            importedNamespaces: Set(imports.namespaceBindings.keys),
            knownTypedReceivers: Set(scope.localTypes.keys)
        )

        var resolvedPairs: [(StaticEdgeCandidate, [StaticSymbol])] = []
        for candidate in candidates {
            let targets = StaticTargetResolver.resolve(
                candidate: candidate,
                fromPath: symbol.path,
                fromLanguage: language,
                enclosingSymbolID: symbol.id,
                enclosingContainer: enclosingContainer,
                localTypes: scope.localTypes,
                localDeclaredNames: scope.localDeclaredNames,
                fileImports: imports,
                index: index
            )
            if !targets.isEmpty {
                resolvedPairs.append((candidate, targets))
            }
        }

        cache[symbol.id] = resolvedPairs
        return resolvedPairs
    }

    // MARK: - Changed Symbol Mapping

    private enum DiffSide {
        case base
        case head
    }

    private static func mapChangedSymbols(
        index: StaticSymbolIndex,
        otherIndex: StaticSymbolIndex?,
        parsedDiff: [UnifiedDiffFile],
        side: DiffSide
    ) -> [String: [WorkflowImpactHit.DiffLocation]] {
        var result: [String: [WorkflowImpactHit.DiffLocation]] = [:]

        func appendLocation(_ location: WorkflowImpactHit.DiffLocation, for symbolID: String) {
            var existing = result[symbolID] ?? []
            if !existing.contains(location) {
                existing.append(location)
                result[symbolID] = existing
            }
        }

        for diffFile in parsedDiff {
            let revisionPath: String?
            switch side {
            case .base:
                revisionPath = diffFile.oldPath ?? (diffFile.isAdded ? nil : diffFile.path)
            case .head:
                revisionPath = diffFile.newPath ?? (diffFile.isDeleted ? nil : diffFile.path)
            }
            guard let revisionPath, !revisionPath.isEmpty else { continue }
            let fileSymbols = index.symbols(in: revisionPath)
            guard !fileSymbols.isEmpty else { continue }

            // Entirely deleted file on base revision: every symbol in the deleted file is changed.
            if side == .base && diffFile.isDeleted {
                let firstHunkHeader = diffFile.hunks.first?.header
                for sym in fileSymbols {
                    let matchingHunk = diffFile.hunks.first { hunk in
                        hunk.changeBlocks.contains { $0.overlapsBaseRange(sym.startLine...sym.endLine) }
                    }
                    let loc = WorkflowImpactHit.DiffLocation(
                        path: diffFile.path,
                        line: sym.startLine,
                        endLine: sym.endLine,
                        baseLine: sym.startLine,
                        baseEndLine: sym.endLine,
                        hunkHeader: matchingHunk?.header ?? firstHunkHeader,
                        deleted: true
                    )
                    appendLocation(loc, for: sym.id)
                }
                continue
            }

            // Entirely added file on head revision: every symbol in the added file is changed.
            if side == .head && diffFile.isAdded {
                let firstHunkHeader = diffFile.hunks.first?.header
                for sym in fileSymbols {
                    let matchingHunk = diffFile.hunks.first { hunk in
                        hunk.changeBlocks.contains { $0.overlapsHeadRange(sym.startLine...sym.endLine) }
                    }
                    let loc = WorkflowImpactHit.DiffLocation(
                        path: diffFile.path,
                        line: sym.startLine,
                        endLine: sym.endLine,
                        baseLine: nil,
                        baseEndLine: nil,
                        hunkHeader: matchingHunk?.header ?? firstHunkHeader,
                        deleted: false
                    )
                    appendLocation(loc, for: sym.id)
                }
                continue
            }

            let nonTypeSymbols = fileSymbols.filter { $0.kind != .type }
            let typeSymbols = fileSymbols.filter { $0.kind == .type }

            let otherPath: String? = (side == .base) ? diffFile.newPath : diffFile.oldPath
            let otherNonTypeSymbols: [StaticSymbol] = otherPath.flatMap { otherIndex?.symbols(in: $0) }
                .map { $0.filter { $0.kind != .type } } ?? []

            for hunk in diffFile.hunks {
                for block in hunk.changeBlocks {
                    let diffLocation = makeDiffLocation(diffFile: diffFile, block: block)

                    // 1. Mark all overlapping callable/property symbols.
                    for sym in nonTypeSymbols {
                        let range = sym.startLine...sym.endLine
                        let overlaps = (side == .base)
                            ? block.overlapsBaseRange(range)
                            : block.overlapsHeadRange(range)
                        if overlaps {
                            appendLocation(diffLocation, for: sym.id)
                        }
                    }

                    // 2. Only mark a `.type` container symbol if the change hits type-level lines
                    //    strictly outside all child member symbols (e.g., enum case / struct field).
                    for typeSym in typeSymbols {
                        let typeRange = typeSym.startLine...typeSym.endLine
                        let overlaps = (side == .base)
                            ? block.overlapsBaseRange(typeRange)
                            : block.overlapsHeadRange(typeRange)
                        guard overlaps else { continue }

                        let childSymbols = fileSymbols.filter {
                            $0.id != typeSym.id
                                && $0.startLine >= typeSym.startLine
                                && $0.endLine <= typeSym.endLine
                        }

                        if typeBlockTouchesOwnLines(
                            block: block,
                            side: side,
                            typeRange: typeRange,
                            childSymbols: childSymbols,
                            otherNonTypeSymbols: otherNonTypeSymbols
                        ) {
                            appendLocation(diffLocation, for: typeSym.id)
                        }
                    }
                }
            }
        }

        return result
    }

    private static func makeDiffLocation(
        diffFile: UnifiedDiffFile,
        block: UnifiedDiffChangeBlock
    ) -> WorkflowImpactHit.DiffLocation {
        if diffFile.isDeleted {
            let baseStart = block.deletedBaseLines?.lowerBound ?? 1
            let baseEnd = block.deletedBaseLines?.upperBound ?? baseStart
            return WorkflowImpactHit.DiffLocation(
                path: diffFile.path,
                line: baseStart,
                endLine: baseEnd,
                baseLine: baseStart,
                baseEndLine: baseEnd,
                hunkHeader: block.hunkHeader,
                deleted: true
            )
        }
        return WorkflowImpactHit.DiffLocation(
            path: diffFile.path,
            line: block.headAnchorLine,
            endLine: block.headAnchorEndLine,
            baseLine: block.deletedBaseLines?.lowerBound,
            baseEndLine: block.deletedBaseLines?.upperBound,
            hunkHeader: block.hunkHeader,
            deleted: block.addedHeadLines == nil && block.deletedBaseLines != nil
        )
    }

    private static func typeBlockTouchesOwnLines(
        block: UnifiedDiffChangeBlock,
        side: DiffSide,
        typeRange: ClosedRange<Int>,
        childSymbols: [StaticSymbol],
        otherNonTypeSymbols: [StaticSymbol]
    ) -> Bool {
        let changedRange: ClosedRange<Int>? = (side == .base) ? block.deletedBaseLines : block.addedHeadLines
        if let changedRange {
            let clampedLow = max(typeRange.lowerBound, changedRange.lowerBound)
            let clampedHigh = min(typeRange.upperBound, changedRange.upperBound)
            guard clampedLow <= clampedHigh else { return false }
            for line in clampedLow...clampedHigh {
                let coveredByChild = childSymbols.contains { $0.startLine <= line && line <= $0.endLine }
                if !coveredByChild {
                    return true
                }
            }
            return false
        }

        // Pure insertion (when side == .base) or pure deletion (when side == .head).
        let prevLine = (side == .base) ? block.prevOldLine : block.prevNewLine
        let nextLine = (side == .base) ? block.nextOldLine : block.nextNewLine
        // If the insertion/deletion point is strictly inside a child symbol, that child owns it.
        let insideChild = childSymbols.contains { prevLine >= $0.startLine && nextLine <= $0.endLine }
        if insideChild { return false }

        // If the opposite side's added/deleted lines are entirely covered by standalone methods/functions
        // (e.g., adding or deleting a whole method inside the class), do NOT mark the whole type changed.
        if let oppositeRange = (side == .base) ? block.addedHeadLines : block.deletedBaseLines,
           !otherNonTypeSymbols.isEmpty {
            let allLinesInOtherCallable = (oppositeRange.lowerBound...oppositeRange.upperBound).allSatisfy { line in
                otherNonTypeSymbols.contains {
                    ($0.kind == .method || $0.kind == .function) && $0.startLine <= line && line <= $0.endLine
                }
            }
            if allLinesInOtherCallable {
                return false
            }
        }
        return true
    }

    private static func isValidChain(_ chain: [StaticChainLink]) -> Bool {
        guard !chain.isEmpty else { return false }
        return chain.allSatisfy { link in
            !link.fromSymbol.isEmpty
                && !link.fromPath.isEmpty
                && link.fromLine > 0
                && !link.toSymbol.isEmpty
                && !link.toPath.isEmpty
                && link.toLine > 0
                && !link.expression.isEmpty
        }
    }

    // MARK: - Token Classification Helpers

    private static func maskUTF8Prefix(_ line: String, count: Int) -> String {
        guard count > 0 else { return line }
        var bytes = Array(line.utf8)
        let limit = min(count, bytes.count)
        for idx in 0..<limit where bytes[idx] != 0x0A {
            bytes[idx] = 0x20
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func isFollowedByCallParen(tokens: [StaticToken], afterIndex index: Int) -> Bool {
        let next = index + 1
        guard next < tokens.count else { return false }
        if tokens[next].kind == .lparen { return true }
        // Handle generic call syntax like `compute<Int>(x)` or `parse<Order, Error>(data)`
        if tokens[next].kind == .langle {
            var depth = 0
            var j = next
            while j < tokens.count {
                switch tokens[j].kind {
                case .langle:
                    depth += 1
                case .rangle:
                    depth -= 1
                    if depth == 0 {
                        return j + 1 < tokens.count && tokens[j + 1].kind == .lparen
                    }
                case .identifier, .dot, .comma, .question, .lbracket, .rbracket, .colon:
                    break
                default:
                    return false
                }
                j += 1
            }
        }
        return false
    }

    private static func isQualifyingStaticOrNamespaceReceiver(
        _ name: String,
        importedNamespaces: Set<String>,
        knownTypedReceivers: Set<String>
    ) -> Bool {
        if name == "self" || name == "this" || name == "Self" { return true }
        if importedNamespaces.contains(name) { return true }
        if knownTypedReceivers.contains(name) { return true }
        if let first = name.first, first.isUppercase { return true }
        return false
    }

    private static func isImportOrPackageStatement(tokens: [StaticToken], language: StaticCodeLanguage) -> Bool {
        guard case .identifier(let first) = tokens[0].kind else { return false }
        if first == "import" || first == "package" { return true }
        if language == .python && first == "from" {
            return tokens.contains { $0.kind == .identifier("import") }
        }
        if (language == .javascript || language == .typescript) && first == "export" {
            if tokens.contains(where: { $0.kind == .identifier("from") }) {
                return true
            }
        }
        if (language == .javascript || language == .typescript)
            && (first == "const" || first == "let" || first == "var") {
            if tokens.contains(where: { $0.kind == .identifier("require") }) {
                return true
            }
        }
        return false
    }

    private static func isDeclarationKeywordToken(_ kind: StaticToken.Kind?) -> Bool {
        guard case .identifier(let word) = kind else { return false }
        return declarationPrefixKeywords.contains(word)
    }

    private static func isSkippedKeyword(_ ident: String) -> Bool {
        controlAndLanguageKeywords.contains(ident)
    }

    private static func isSkippedCallIdentifier(_ ident: String) -> Bool {
        controlAndLanguageKeywords.contains(ident) || skippedBuiltinCalls.contains(ident)
    }

    private static func isSkippedReferenceIdentifier(_ ident: String) -> Bool {
        controlAndLanguageKeywords.contains(ident)
            || skippedBuiltinCalls.contains(ident)
            || skippedBuiltinTypesAndLiterals.contains(ident)
    }

    private static let declarationPrefixKeywords: Set<String> = [
        "func", "function", "def", "fn", "fun",
        "class", "struct", "enum", "protocol", "actor", "extension",
        "interface", "trait", "impl", "mod", "namespace", "record", "object",
        "let", "var", "const", "val", "type", "typealias",
        "import", "from", "as", "for", "catch", "case", "goto", "package"
    ]

    private static let controlAndLanguageKeywords: Set<String> = [
        "if", "else", "elif", "for", "while", "repeat", "do", "switch", "match",
        "guard", "return", "yield", "break", "continue", "fallthrough",
        "try", "catch", "except", "finally", "throw", "throws", "rethrows", "raise",
        "case", "default", "where", "when", "with", "defer", "pass", "del",
        "func", "function", "def", "fn", "fun", "init", "deinit", "subscript",
        "class", "struct", "enum", "protocol", "actor", "extension", "interface",
        "trait", "impl", "mod", "namespace", "record", "object", "type", "typealias",
        "let", "var", "const", "val", "mut", "static", "public", "private",
        "fileprivate", "internal", "open", "protected", "final", "override",
        "abstract", "virtual", "async", "await", "new", "delete", "typeof",
        "instanceof", "sizeof", "alignof", "super", "self", "Self", "this",
        "import", "export", "from", "as", "in", "is", "not", "and", "or",
        "true", "false", "True", "False", "nil", "null", "None", "undefined",
        "void", "Void", "some", "any", "Any", "inout", "get", "set", "willSet", "didSet",
        "lambda", "global", "nonlocal", "go", "chan", "select", "range", "pub", "use", "crate"
    ]

    private static let skippedBuiltinCalls: Set<String> = [
        "print", "println", "debugPrint", "dump", "assert", "assertionFailure",
        "precondition", "preconditionFailure", "fatalError", "NSLog", "console",
        "require", "len", "str", "int", "float", "bool", "list", "dict", "set", "tuple",
        "min", "max", "abs", "sum", "all", "zip", "enumerate", "sorted", "reversed",
        "isinstance", "issubclass", "hasattr", "getattr", "setattr", "delattr",
        "make", "append", "close", "panic", "recover", "cap", "copy", "complex",
        "String", "Int", "Int8", "Int16", "Int32", "Int64", "UInt", "UInt8", "UInt16",
        "UInt32", "UInt64", "Double", "Float", "Bool", "Character", "Array",
        "Dictionary", "Set", "Optional", "Error", "Result", "Data", "URL", "Date",
        "UUID", "Number", "Object", "Promise", "Math", "JSON", "Map", "RegExp",
        "Symbol", "BigInt", "Boolean", "Function", "ArrayBuffer", "Uint8Array",
        "parseInt", "parseFloat", "isNaN", "isFinite", "setTimeout", "setInterval",
        "clearTimeout", "clearInterval", "Vec", "Option", "Some", "Ok", "Err", "Box"
    ]

    private static let skippedBuiltinTypesAndLiterals: Set<String> = [
        "Int", "Double", "Float", "Bool", "String", "Character", "Array", "Dictionary",
        "Set", "Optional", "AnyObject", "AnyHashable", "Never", "Error", "Codable",
        "Equatable", "Hashable", "Sendable", "Comparable", "Identifiable", "CustomStringConvertible",
        "number", "string", "boolean", "unknown", "never", "object", "symbol", "bigint",
        "i8", "i16", "i32", "i64", "isize", "u8", "u16", "u32", "u64", "usize", "f32", "f64",
        "int8", "int16", "int32", "int64", "uint", "uint8", "uint16", "uint32", "uint64",
        "float32", "float64", "byte", "rune", "error", "char", "short", "long", "unsigned", "signed"
    ]
}

