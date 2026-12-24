import Foundation

/// Finding the lines that use a subject.
extension OrganismMessagingAnalyzer {

    /// One source line that does something with a subject.
    struct Occurrence {
        let pattern: String
        let symbol: SubjectSymbol?
        let file: OrganismFile
        let line: Int
        let role: OrganismMessageRole
        let snippet: String
    }

    struct SubjectUseScanner {
        private let symbols: [String: [SubjectSymbol]]
        private let symbolHashes: Set<UInt64>
        private let use: TechnologyUse
        private let routeIndex: OrganismMessageCodeIndex

        init(symbols: [String: [SubjectSymbol]], use: TechnologyUse, routeIndex: OrganismMessageCodeIndex) {
            var hashes = Set<UInt64>()
            hashes.reserveCapacity(symbols.count)
            for name in symbols.keys { hashes.insert(fnv1a(Array(name.utf8)[...])) }
            self.symbols = symbols
            self.symbolHashes = hashes
            self.use = use
            self.routeIndex = routeIndex
        }

        /// One file as the scan reads it. `codeLines` is the masked source of a Go NATS file, else empty.
        private struct ScannedFile {
            let file: OrganismFile
            let lines: [String]
            let codeLines: [String]
            let symbolHits: [Int: [String]]
            let isNats: Bool
            let isMessaging: Bool
        }

        func occurrences(in file: OrganismFile, lines: [String], text: String) -> [Occurrence] {
            let inMessagingFile = use.byFile[file.filePath] != nil
            let symbolHits = symbols.isEmpty ? [:] : scanSymbolHits(in: text, hashes: symbolHashes, symbols: symbols)
            let technology = use.byFile[file.filePath] ?? use.byModule[file.moduleId] ?? (symbolHits.isEmpty ? nil : use.dominant)
            let nats = file.language == "go" && technology == "nats"
            if symbolHits.isEmpty && !inMessagingFile && !nats { return [] }

            let codeLines = nats ? StaticDependencyTracer.stripCommentsAndStrings(text, language: .go) : []
            let scanned = ScannedFile(file: file, lines: lines, codeLines: codeLines, symbolHits: symbolHits,
                                      isNats: nats, isMessaging: inMessagingFile)
            return candidateLines(of: scanned).sorted()
                .filter { $0 < lines.count }
                .flatMap { occurrences(atLine: $0, of: scanned) }
        }

        /// Lines worth reading: symbol uses, quoted strings of a messaging file and direct NATS operations.
        private func candidateLines(of scanned: ScannedFile) -> Set<Int> {
            var candidates = Set(scanned.symbolHits.keys)
            if scanned.isMessaging {
                for (idx, rawLine) in scanned.lines.enumerated() where rawLine.utf8.contains(where: isQuoteByte) {
                    candidates.insert(idx)
                }
            }
            if scanned.isNats {
                let operations = [".Publish(", ".Subscribe(", ".QueueSubscribe(", ".Request("]
                for (idx, line) in scanned.codeLines.enumerated() where OrganismTextScan.containsAny(line, operations) {
                    candidates.insert(idx)
                }
            }
            return candidates
        }

        private func occurrences(atLine idx: Int, of scanned: ScannedFile) -> [Occurrence] {
            let rawLine = scanned.lines[idx]
            guard rawLine.utf8.count < 600 else { return [] }
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || isCommentLine(trimmed) { return [] }

            // For a direct NATS operation only the first argument is a subject.
            // A dotted group name or a payload literal must never become a topic.
            if scanned.isNats, let call = trimmed.firstMatch(of: #/\.(Publish|Subscribe|QueueSubscribe|Request)\(\s*([^,]+),/#) {
                let operation = natsOccurrence(operation: call.1, argument: call.2, atLine: idx, of: scanned)
                return operation.map { [$0] } ?? []
            }
            // The operation above already accounts for NATS assignments. Do not
            // promote a local variable's initializer to a second publication.
            if scanned.isNats, trimmed.contains("="), !trimmed.contains("FilterSubject") { return [] }
            return mentions(atLine: idx, of: scanned, trimmed: trimmed)
        }

        private func natsOccurrence(operation: Substring, argument: Substring, atLine idx: Int,
                                    of scanned: ScannedFile) -> Occurrence? {
            guard scanned.codeLines.indices.contains(idx), scanned.codeLines[idx].contains("." + operation + "(") else { return nil }
            let expression = argument.trimmingCharacters(in: .whitespaces)
            let role: OrganismMessageRole = operation == "Publish" ? .publish : operation == "Request" ? .request : .subscribe
            let literal = expression.wholeMatch(of: #/["`]([\w.*>/-]+)["`]/#).map { String($0.1) }
            let symbol = routeIndex.subject(expression, file: scanned.file, line: idx + 1, symbols: symbols)
            let trimmed = scanned.lines[idx].trimmingCharacters(in: .whitespaces)
            return Occurrence(
                pattern: literal ?? symbol?.pattern ?? "Dynamic · " + String(expression.prefix(80)),
                symbol: symbol, file: scanned.file, line: idx + 1, role: role, snippet: String(trimmed.prefix(256))
            )
        }

        /// A subject named on a line, with the text that named it.
        private struct Mention {
            let pattern: String
            let symbol: SubjectSymbol?
            let token: String
        }

        private func mentions(atLine idx: Int, of scanned: ScannedFile, trimmed: String) -> [Occurrence] {
            var found: [Mention] = (scanned.symbolHits[idx] ?? []).compactMap { ident in
                guard let symbol = symbol(named: ident, atLine: idx, of: scanned),
                      !(symbol.filePath == scanned.file.filePath && symbol.line == idx + 1) else { return nil }
                return Mention(pattern: symbol.pattern, symbol: symbol, token: ident)
            }
            if found.isEmpty, scanned.isMessaging {
                found = literalMentions(in: trimmed)
            }
            let snippet = trimmed.count > 140 ? String(trimmed.prefix(137)) + "..." : trimmed
            return found.compactMap { hit in
                guard let role = resolveRole(lines: scanned.lines, index: idx, token: hit.token, isLiteral: hit.symbol == nil) else { return nil }
                return Occurrence(pattern: hit.pattern, symbol: hit.symbol, file: scanned.file, line: idx + 1,
                                  role: role, snippet: snippet)
            }
        }

        private func literalMentions(in line: String) -> [Mention] {
            stringLiterals(in: line).compactMap { literal in
                let pattern = normalizeSubjectPattern(literal)
                return looksLikeSubject(pattern, requireDots: 1) ? Mention(pattern: pattern, symbol: nil, token: literal) : nil
            }
        }

        private func symbol(named ident: String, atLine idx: Int, of scanned: ScannedFile) -> SubjectSymbol? {
            guard scanned.isNats else {
                guard let options = symbols[ident], options.count == 1 else { return nil }
                return options.first
            }
            guard scanned.codeLines.indices.contains(idx) else { return nil }
            let refs = scanned.codeLines[idx].matches(of: #/\b(?:\w+\.)?(\w+)\b/#).filter { $0.1 == ident }
            guard refs.count == 1, let ref = refs.first else { return nil }
            return routeIndex.subject(String(ref.0), file: scanned.file, line: idx + 1, symbols: symbols)
        }
    }

    // MARK: - Role Resolution

    private static let subscribeVerbs = [
        "subscribe", "filtersubject", "consume", "listen", "addhandler", "handlefunc", "onmessage", "@kafkalistener",
        "@rabbitlistener", "bindqueue", "queuebind",
    ]
    private static let requestVerbs = ["request("]
    private static let publishVerbs = ["publish", "emit(", "produce", "sendmessage", "send(", "writemessages", "basicpublish"]
    private static let assignmentRegex = try? NSRegularExpression(
        pattern: #"^\s*(?:const\s+|let\s+|var\s+|final\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*(?::\s*[\w.\[\]<>?]+\s*)?(?::=|=)\s*"#
    )

    /// Decides what the line at `index` does with the subject named by `token`: the verb on the line itself,
    /// else the verb used with the variable the subject is assigned to, else the verb opening the enclosing list.
    private static func resolveRole(lines: [String], index: Int, token: String, isLiteral: Bool) -> OrganismMessageRole? {
        let line = lines[index]
        if let role = verbRole(in: line, before: token) { return role }

        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("case ") && trimmed.hasSuffix(":") { return .subscribe }

        if let variable = assignedVariable(in: line), variable.count >= 2, variable != token {
            // A literal assigned to a variable is a subject only when the variable says so:
            // `event := NewEnvelope("svc", "order.submitted")` carries an event type, not a subject.
            if isLiteral {
                let lowerVariable = variable.lowercased()
                guard lowerVariable.contains("subj") || lowerVariable.contains("topic") else { return nil }
            }
            return roleOfVariable(variable, after: index, in: lines)
        }
        return enclosingListRole(above: index, in: lines)
    }

    private static func assignedVariable(in line: String) -> String? {
        guard let assignmentRegex,
              let match = assignmentRegex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let nameRange = Range(match.range(at: 1), in: line) else { return nil }
        return String(line[nameRange])
    }

    /// The first messaging verb used with `variable` in the following lines of the same function.
    private static func roleOfVariable(_ variable: String, after index: Int, in lines: [String]) -> OrganismMessageRole? {
        for candidate in lines.dropFirst(index + 1).prefix(60) {
            if candidate.hasPrefix("func ") || candidate.hasPrefix("}") { break }
            guard identifiers(in: candidate).contains(variable) else { continue }
            if let role = verbRole(in: candidate, before: variable) { return role }
        }
        return nil
    }

    /// A bare entry of a multi-line list: `FilterSubjects: []string{` a few lines above.
    private static func enclosingListRole(above index: Int, in lines: [String]) -> OrganismMessageRole? {
        for line in lines[..<index].reversed().prefix(14) {
            let candidate = line.trimmingCharacters(in: .whitespaces)
            if candidate.isEmpty || candidate.hasPrefix("func ") || candidate == "}" || candidate == "}," { break }
            if candidate.hasSuffix("{") || candidate.hasSuffix("(") || candidate.hasSuffix("[") {
                return verbRole(in: candidate, before: nil)
            }
        }
        return nil
    }

    /// The messaging verb on `line`, ignoring `token` itself (a subject may be called `SubjectMarketdataSubscribe`).
    private static func verbRole(in line: String, before token: String?) -> OrganismMessageRole? {
        var lower = line.lowercased()
        if let token, !token.isEmpty {
            lower = lower.replacingOccurrences(of: token.lowercased(), with: " ")
        }
        func lastIndex(of verbs: [String]) -> String.Index? {
            verbs.compactMap { lower.range(of: $0, options: .backwards)?.lowerBound }.max()
        }
        let sub = lastIndex(of: subscribeVerbs)
        let req = lastIndex(of: requestVerbs)
        let pub = lastIndex(of: publishVerbs)
        let candidates: [(OrganismMessageRole, String.Index)] = [
            sub.map { (.subscribe, $0) }, req.map { (.request, $0) }, pub.map { (.publish, $0) },
        ].compactMap { $0 }
        return candidates.max { $0.1 < $1.1 }?.0
    }
}
