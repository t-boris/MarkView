import Foundation

/// Finding the constants and helper functions that define subjects, and telling a subject from other strings.
extension OrganismMessagingAnalyzer {

    private static let subjectNameHints = ["subject", "topic", "routingkey", "queuename", "channelname"]
    private static let subjectPathHints = ["subjects", "topics"]
    private static let subjectNameHintBytes: [[UInt8]] = subjectNameHints.map { Array($0.utf8) }

    /// True when the text names a subject hint in any letter case. It runs over every line of the repository, so it
    /// compares bytes instead of making a lower-case copy or asking Foundation for a case-insensitive search.
    static func namesSubjectHint(_ text: String) -> Bool {
        var copy = text
        return copy.withUTF8 { bytes in
            subjectNameHintBytes.contains { containsIgnoringCase(bytes, needle: $0) }
        }
    }

    /// `needle` must be lower-case ASCII letters.
    private static func containsIgnoringCase(_ bytes: UnsafeBufferPointer<UInt8>, needle: [UInt8]) -> Bool {
        let length = needle.count
        guard bytes.count >= length else { return false }
        let first = needle[0]
        for start in 0...(bytes.count - length) where bytes[start] | 0x20 == first {
            var offset = 1
            while offset < length && bytes[start + offset] | 0x20 == needle[offset] { offset += 1 }
            if offset == length { return true }
        }
        return false
    }

    static func collectSubjectSymbols(files: [OrganismFile], linesByFile: [String: [String]], texts: [String: String]) -> [String: [SubjectSymbol]] {
        guard var collector = SubjectSymbolCollector() else { return [:] }
        for file in files {
            guard let lines = linesByFile[file.filePath] else { continue }
            let lowerPath = file.filePath.lowercased()
            let pathHinted = subjectPathHints.contains { lowerPath.contains($0) }
            if !pathHinted {
                guard let text = texts[file.filePath], namesSubjectHint(text) else { continue }
            }
            // Only package constants have a stable Go subject value. Track depth
            // on masked source so strings and comments cannot introduce scopes.
            let code = file.language == "go"
                ? StaticDependencyTracer.stripCommentsAndStrings(texts[file.filePath] ?? "", language: .go) : []
            collector.collect(SymbolSource(file: file, lines: lines, code: code, pathHinted: pathHinted))
        }
        return collector.symbols
    }

    /// One file being searched for subject definitions. `code` is the masked source of a Go file, else empty.
    private struct SymbolSource {
        let file: OrganismFile
        let lines: [String]
        let code: [String]
        let pathHinted: Bool

        var isGo: Bool { file.language == "go" }
    }

    /// Where a Go line stands: brace depth and whether a `const (` block is open.
    private struct GoScope {
        private var depth = 0
        private var inConstants = false

        enum Line {
            case irrelevant
            case constant
            case function
        }

        mutating func read(_ syntax: String, length: Int) -> Line {
            let top = depth == 0
            for character in syntax where character == "{" || character == "}" { depth += character == "{" ? 1 : -1 }
            guard top, length < 400 else { return .irrelevant }
            if syntax.contains(#/^\s*const\s*\(/#) { inConstants = true; return .irrelevant }
            if syntax.contains(#/^\s*\)/#) { inConstants = false; return .irrelevant }
            guard inConstants || syntax.contains(#/^\s*(?:const|func)\s+\w/#) else { return .irrelevant }
            return syntax.contains(#/^\s*func\s+\w/#) ? .function : .constant
        }
    }

    private struct SubjectSymbolCollector {
        private(set) var symbols: [String: [SubjectSymbol]] = [:]
        private let constantRegex: NSRegularExpression
        private let functionRegex: NSRegularExpression
        private let returnLiteralRegex: NSRegularExpression

        init?() {
            guard let constant = try? NSRegularExpression(
                      pattern: #"\b([A-Za-z_][A-Za-z0-9_]*)\s*(?::\s*[A-Za-z_][\w.\[\]<>?]*)?\s*=\s*(?:f|String\.format\(|fmt\.Sprintf\()?(["'`])([^"'`\s]{3,160})\2"#
                  ),
                  let function = try? NSRegularExpression(
                      pattern: #"^\s*(?:export\s+)?(?:public\s+|private\s+|internal\s+|static\s+)*(?:func|function|def|fn|fun)\s+(?:\([^)]*\)\s*)?([A-Za-z_][A-Za-z0-9_]*)\s*[(<]"#
                  ),
                  let returnLiteral = try? NSRegularExpression(
                      pattern: #"\breturn\b[^"'`]*(["'`])([^"'`\s]{3,160})\1(.*)$"#
                  ) else { return nil }
            constantRegex = constant
            functionRegex = function
            returnLiteralRegex = returnLiteral
        }

        mutating func collect(_ source: SymbolSource) {
            var scope = GoScope()
            for (idx, line) in source.lines.enumerated() {
                if source.isGo {
                    guard source.code.indices.contains(idx) else { continue }
                    switch scope.read(source.code[idx], length: line.utf8.count) {
                    case .irrelevant: continue
                    case .constant: recordGoConstant(at: idx, of: source); continue
                    case .function: break
                    }
                }
                guard line.utf8.count < 400 else { continue }
                // Cheap gate before any regular expression: this loop sees every line of the repository.
                guard source.pathHinted || namesSubjectHint(line) else { continue }
                recordConstant(at: idx, of: source)
                recordHelper(at: idx, of: source)
            }
        }

        private mutating func recordGoConstant(at idx: Int, of source: SymbolSource) {
            guard let value = source.lines[idx].wholeMatch(of: #/\s*(?:const\s+)?(\w+)(?:\s+string)?\s*=\s*["`]([\w.*>-]+)["`]\s*(?://.*)?/#),
                  source.code[idx].contains(value.1) else { return }
            record(SubjectDefinition(name: String(value.1), rawValue: String(value.2), line: idx + 1, helper: false), in: source)
        }

        private mutating func recordConstant(at idx: Int, of source: SymbolSource) {
            let line = source.lines[idx]
            let hasQuote = line.contains("\"") || line.contains("'") || line.contains("`")
            guard !source.isGo, hasQuote, line.contains("=") else { return }
            let range = NSRange(line.startIndex..., in: line)
            guard let match = constantRegex.firstMatch(in: line, range: range),
                  let nameRange = Range(match.range(at: 1), in: line),
                  let valueRange = Range(match.range(at: 3), in: line) else { return }
            record(SubjectDefinition(name: String(line[nameRange]), rawValue: String(line[valueRange]),
                                     line: idx + 1, helper: false), in: source)
        }

        // A helper that builds a subject: `func SubjectOrderCancel(id string) string { return fmt.Sprintf("cmd.order.cancel.%s", id) }`.
        private mutating func recordHelper(at idx: Int, of source: SymbolSource) {
            let line = source.lines[idx]
            guard line.contains("func") || line.contains("def ") || line.contains("fn ") || line.contains("fun ") else { return }
            let range = NSRange(line.startIndex..., in: line)
            guard let match = functionRegex.firstMatch(in: line, range: range),
                  let nameRange = Range(match.range(at: 1), in: line),
                  let body = returnLine(ofHelperAt: idx, in: source),
                  let value = returnedSubject(in: body) else { return }
            record(SubjectDefinition(name: String(line[nameRange]), rawValue: value, line: idx + 1, helper: true), in: source)
        }

        private func returnLine(ofHelperAt idx: Int, in source: SymbolSource) -> String? {
            for bodyIdx in idx...min(source.lines.count - 1, idx + 3) {
                let body = source.lines[bodyIdx]
                if source.isGo {
                    // Only a direct, unconditional return belongs to a
                    // helper. Stop before another function or branch.
                    guard source.code.indices.contains(bodyIdx) else { return nil }
                    let code = source.code[bodyIdx]
                    let statement = bodyIdx == idx ? code.drop(while: { $0 != "{" }).dropFirst() : code[...]
                    if statement.allSatisfy(\.isWhitespace) { continue }
                    guard statement.contains(#/^\s*return\b/#) else { return nil }
                }
                if body.contains("return") { return body }
            }
            return nil
        }

        private func returnedSubject(in body: String) -> String? {
            let bodyRange = NSRange(body.startIndex..., in: body)
            guard let ret = returnLiteralRegex.firstMatch(in: body, range: bodyRange),
                  let valueRange = Range(ret.range(at: 2), in: body) else { return nil }
            var value = String(body[valueRange])
            // `"exec." + id` or `"exec." + id + ".send"`: what is appended is a run-time token.
            if let restRange = Range(ret.range(at: 3), in: body), body[restRange].contains("+") {
                value += value.hasSuffix(".") ? "*" : ""
                for tail in stringLiterals(in: String(body[restRange])) where tail.hasPrefix(".") {
                    value += tail.hasSuffix(".") ? tail + "*" : tail
                }
            }
            return value
        }

        /// A name and value that may define a subject, found on `line`.
        private struct SubjectDefinition {
            let name: String
            let rawValue: String
            let line: Int
            let helper: Bool
        }

        private mutating func record(_ definition: SubjectDefinition, in source: SymbolSource) {
            let name = definition.name
            guard name.count >= 6 else { return }
            let pattern = normalizeSubjectPattern(definition.rawValue)
            let lowerName = name.lowercased()
            let nameHinted = subjectNameHints.contains { lowerName.contains($0) }
            // A plain dotted string is a subject only when its name says so, or when it is an exported constant of a
            // subjects file: `version = "1.2.3"`, `eventType = "risk.approved"` and `file = "a.b.json"` are not subjects.
            let exported = name.first?.isUppercase == true
            guard nameHinted || (source.pathHinted && exported) else { return }
            guard looksLikeSubject(pattern, requireDots: lowerName.contains("topic") || lowerName.contains("queue") ? 0 : 1) else { return }
            symbols[name, default: []].append(SubjectSymbol(name: name, pattern: pattern, moduleId: source.file.moduleId,
                                                            filePath: source.file.filePath, line: definition.line,
                                                            helper: definition.helper))
        }
    }

    private static let placeholderRegex = try? NSRegularExpression(
        pattern: #"%[-+0-9.]*[sdvqxXfgt]|\$\{[^}]*\}|\{[^}]*\}|<[A-Za-z_]+>|:[A-Za-z_]+\b"#
    )

    /// Replaces format placeholders (`%s`, `${id}`, `{id}`) with the `*` wildcard.
    static func normalizeSubjectPattern(_ raw: String) -> String {
        guard let placeholderRegex else { return raw }
        let range = NSRange(raw.startIndex..., in: raw)
        return placeholderRegex.stringByReplacingMatches(in: raw, range: range, withTemplate: "*")
    }

    private static let nonSubjectSuffixes: Set<String> = [
        "go", "ts", "tsx", "js", "jsx", "json", "yaml", "yml", "md", "txt", "swift", "py", "rs", "java", "kt", "html",
        "css", "png", "jpg", "svg", "log", "db", "sql", "proto", "sh", "toml", "lock", "com", "org", "io", "net", "dev",
        "app", "csv", "xml", "pdf", "zip", "gz", "env", "conf", "ini", "sock", "pid", "tmp", "bak", "exe", "mjs", "cjs",
    ]

    /// A subject is dot-separated tokens of word characters, with `*` and `>` wildcards.
    static func looksLikeSubject(_ value: String, requireDots: Int) -> Bool {
        guard value.utf8.count >= 3, value.utf8.count <= 160 else { return false }
        let tokens = value.split(separator: ".", omittingEmptySubsequences: false)
        guard tokens.count - 1 >= requireDots,
              tokens.allSatisfy(isSubjectToken),
              tokens.contains(where: containsASCIILetter) else { return false }
        return !looksLikeFileOrMember(tokens)
    }

    private static func isSubjectToken(_ token: Substring) -> Bool {
        if token.isEmpty { return false }
        if token == "*" || token == ">" { return true }
        return token.unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            return (v >= 0x30 && v <= 0x39) || isASCIILetter(scalar) || v == 0x5F || v == 0x2D || v == 0x2A || v == 0x3A
        }
    }

    private static func isASCIILetter(_ scalar: Unicode.Scalar) -> Bool {
        (scalar.value >= 0x41 && scalar.value <= 0x5A) || (scalar.value >= 0x61 && scalar.value <= 0x7A)
    }

    private static func containsASCIILetter(_ token: Substring) -> Bool {
        token.unicodeScalars.contains(where: isASCIILetter)
    }

    /// `main.go`, `example.com` or `Type.member` rather than a subject.
    private static func looksLikeFileOrMember(_ tokens: [Substring]) -> Bool {
        if tokens.count >= 2, let last = tokens.last, nonSubjectSuffixes.contains(last.lowercased()) { return true }
        return tokens.count == 2 && tokens.first?.first?.isUppercase == true
    }
}
