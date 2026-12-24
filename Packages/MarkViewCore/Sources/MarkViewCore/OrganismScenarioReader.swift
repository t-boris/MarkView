import Foundation

/// Reads the control syntax of one body into scenario steps, line by line.
struct OrganismScenarioReader {
    typealias Step = OrganismScenarioSource.Step
    typealias Resolve = (String, Set<String>) -> ([OrganismFunction], Bool)

    private let doc: OrganismSystemSites.Document
    private let resolve: Resolve
    private var bindings: Set<String>
    private var steps: [Step] = []
    /// Brace depth inside a construct that is kept as one step instead of being parsed.
    private var unsupportedDepth = 0

    /// Nil when the header at `header` does not open a multi-line body.
    static func read(_ doc: OrganismSystemSites.Document, header: Int, end: Int, resolve: Resolve) -> [Step]? {
        guard doc.code.indices.contains(header), end <= doc.code.count, header < end,
              let brace = doc.code[header].lastIndex(of: "{"),
              doc.code[header][doc.code[header].index(after: brace)...].allSatisfy(\.isWhitespace) else { return nil }
        let parameters = OrganismScenarioSource.parameters(doc.code[header], language: doc.file.language)
        return withoutActuallyEscaping(resolve) { resolve in
            var reader = Self(doc: doc, resolve: resolve, bindings: Set(parameters.map(\.name)))
            for index in (header + 1)..<end {
                guard reader.readLine(at: index, end: end) else { break }
            }
            return reader.steps
        }
    }

    private init(doc: OrganismSystemSites.Document, resolve: @escaping Resolve, bindings: Set<String>) {
        self.doc = doc
        self.resolve = resolve
        self.bindings = bindings
    }

    /// False once the step or line-length limit ends the reading.
    private mutating func readLine(at index: Int, end: Int) -> Bool {
        let line = doc.code[index].trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return true }
        let source = doc.address(index)
        if steps.count >= 240 || line.utf8.count > 2048 {
            steps.append(Step(kind: "Limit", source: source))
            return false
        }
        let balance = line.utf8.reduce(0) { $0 + ($1 == 123 ? 1 : $1 == 125 ? -1 : 0) }
        if unsupportedDepth > 0 {
            unsupportedDepth = max(0, unsupportedDepth + balance)
            return true
        }
        if !readOneLineExit(at: index) && !readBranchSyntax(line, at: index, end: end) {
            readStatement(line, source: source, balance: balance)
        }
        return true
    }

    /// `if condition { return }` and `guard condition else { return }` written on one line.
    private mutating func readOneLineExit(at index: Int) -> Bool {
        let code = doc.code[index]
        if let inline = code.wholeMatch(of: #/\s*if\b([^{}]+)\x7B\s*(return\b[^{}]*|throw\b[^{}]*)\x7D\s*;?\s*/#) {
            appendExit(condition: predicate(inline.1, at: index), body: String(inline.2), at: index)
            return true
        }
        if let guardExit = code.wholeMatch(of: #/\s*guard\b([^{}]+)\s+else\s*\x7B\s*(return\b[^{}]*|throw\b[^{}]*)\x7D\s*;?\s*/#) {
            appendExit(condition: "!(" + predicate(guardExit.1, at: index) + ")", body: String(guardExit.2), at: index)
            return true
        }
        return false
    }

    private mutating func appendExit(condition: String, body: String, at index: Int) {
        let source = doc.address(index)
        steps.append(Step(kind: "Decision", source: source, expression: condition))
        steps.append(statement(body, source: source))
        steps.append(Step(kind: "End", source: source))
    }

    /// A branch opening, a plain `else`, or a closing brace.
    private mutating func readBranchSyntax(_ line: String, at index: Int, end: Int) -> Bool {
        let source = doc.address(index)
        if let branch = doc.code[index].wholeMatch(of: #/\s*if\b([^{}]+)\x7B\s*/#) {
            steps.append(Step(kind: "Decision", source: source, expression: predicate(branch.1, at: index)))
        } else if line.contains(#/^\x7D\s*else\s*\x7B$/#) {
            steps.append(Step(kind: "Else", source: source))
        } else if ["}", "};", "})", "});"].contains(line) {
            // The body's own closing brace ends no decision.
            if index < end - 1 { steps.append(Step(kind: "End", source: source)) }
        } else {
            return false
        }
        return true
    }

    private mutating func readStatement(_ line: String, source: OrganismSourceLocation, balance: Int) {
        let continuesElse = line.hasPrefix("} else")
        if continuesElse {
            steps.append(Step(kind: "Else", source: source))
            unsupportedDepth = max(0, balance + 1)
        } else {
            unsupportedDepth = max(0, balance)
        }
        steps.append(statement(line, source: source))
        if continuesElse { steps.append(Step(kind: "End", source: source)) }
    }

    // The lexer masks every literal byte so braces inside a string cannot
    // change the parsed branches. Restore only the matched condition, leaving
    // comments, the inline exit and request arguments outside it behind.
    private func predicate(_ part: Substring, at index: Int) -> String {
        let masked = part.trimmingCharacters(in: .whitespaces)
        guard doc.lines.indices.contains(index) else { return masked }
        let start = part.base[..<part.startIndex].utf8.count
        let bytes = doc.lines[index].utf8.dropFirst(start).prefix(part.utf8.count)
        let raw = String(decoding: bytes, as: UTF8.self)
        let language = OrganismModelBuilder.staticCodeLanguage(for: doc.file.language)
        let condition = StaticDependencyTracer.stripCommentsOnly(raw, language: language).first ?? masked
        return condition.trimmingCharacters(in: .whitespaces)
    }

    private mutating func statement(_ line: String, source: OrganismSourceLocation) -> Step {
        let parts = StatementParts(line)
        let call = parts.value.firstMatch(of: #/^(?:await\s+)?([\w]+(?:\.\w+){0,3})\s*\(/#)
        let (matches, dynamic) = call.map { resolve(String($0.1), bindings) } ?? ([], false)
        if let names = parts.bound {
            bindings.formUnion(names.split { $0 == "," || $0.isWhitespace }.map(String.init))
        }
        let unique = matches.count == 1 && !dynamic
        return Step(kind: parts.kind, source: source,
                    expression: String((parts.value.isEmpty ? line : parts.value).prefix(240)),
                    binding: parts.bound?.trimmingCharacters(in: .whitespaces),
                    target: unique ? matches[0].id : nil,
                    candidates: matches.isEmpty || unique ? nil : matches.map(\.id),
                    dynamic: dynamic ? true : nil,
                    supportedExpression: parts.returns ? parts.isSupportedReturnValue : nil)
    }

    /// A statement split into what it binds and the expression it evaluates.
    private struct StatementParts {
        let returns: Bool
        let throwsError: Bool
        /// The names on the left of a declaration or assignment.
        let bound: Substring?
        let value: String
        /// The value without its terminator.
        private let plain: String

        init(_ line: String) {
            returns = line.contains(#/^return\b/#)
            throwsError = line.contains(#/^throw\b/#)
            let binding = line.firstMatch(of: #/^(?:(?:let|var|const)\s+([\w, ]+)\s*(?::\s*[\w.<>]+\s*)?=|([\w, ]+)\s*:=|(\w+\s*,\s*\w+)\s*=(?=\s*http\.(?:Get|Post)\())\s*/#)
            bound = binding?.1 ?? binding?.2 ?? binding?.3
            value = binding.map { String(line[$0.range.upperBound...]) }
                ?? (returns ? String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces) : line)
            plain = value.trimmingCharacters(in: CharacterSet(charactersIn: "; "))
        }

        var kind: String {
            if throwsError { return "Error" }
            if returns { return "Return" }
            return isTransform ? "Transform" : "Operation"
        }

        /// A literal, name or plain conversion: all a return step can follow.
        var isSupportedReturnValue: Bool { isSimple || isConversion }

        private var isSimple: Bool {
            plain.isEmpty || plain.contains(#/^(?:-?\d+(?:\.\d+)?|true|false|nil|null|undefined|\w+(?:\.\w+)?|\w+\[\w+\])$/#)
        }

        private var isConversion: Bool {
            plain.contains(#/^(?:string|\[\]byte)\(\w+(?:\.\w+)?\)$/#)
        }

        /// Building a local value, as opposed to doing something.
        private var isTransform: Bool {
            let isLocalValue = bound != nil
            let buildsEmptyValue = plain.contains(#/^&?\w+(?:\.\w+)?\x7B\s*\x7D$/#)
            return isLocalValue && (isSimple || buildsEmptyValue) || isConversion
        }
    }
}
