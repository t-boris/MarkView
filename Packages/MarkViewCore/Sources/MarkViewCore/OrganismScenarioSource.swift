import Foundation

/// A bounded index of control syntax. Sites with richer call, transport or state
/// evidence are resolved by the same indexes used to draw the selected snapshot.
public struct OrganismScenarioSource: Codable, Equatable, Sendable {
    public struct Parameter: Codable, Equatable, Sendable {
        public let name: String
        public let type: String
    }

    public struct Step: Codable, Equatable, Sendable {
        public let kind: String
        public let source: OrganismSourceLocation
        public var expression: String?
        public var binding: String?
        public var target: String?
        public var candidates: [String]?
        public var dynamic: Bool?
        public var supportedExpression: Bool?
    }

    // Keep positional argument order. Older snapshots can still be explored
    // without claiming to know parameter types or assignment destinations.
    public var arguments: [String: [Parameter]]?
    public var bodies: [String: [Step]] = [:]
    public var inline: [String: [Int: [Step]]] = [:]

    static func scan(_ documents: [OrganismSystemSites.Document], ports: [OrganismSystemSites.Port],
                     calls: OrganismMessageCodeIndex) -> Self {
        var result = Self(arguments: [:])
        let inline = Dictionary(grouping: ports.filter { $0.inlineHandler == true }, by: { $0.source.filePath })
        let supported = documents.filter { ["go", "javascript", "typescript", "swift"].contains($0.file.language) }
        let packages = Dictionary(grouping: supported.filter { $0.file.language == "go" }, by: { $0.file.moduleId })
        for doc in supported {
            let local = Dictionary(grouping: doc.functions.filter { $0.enclosingType == nil }, by: \.name)
            let siblings = packages[doc.file.moduleId] ?? []
            for fn in doc.functions {
                guard let end = fn.sourceLocation.endLine else { continue }
                let start = fn.sourceLocation.line - 1
                guard doc.code.indices.contains(start) else { continue }
                let params = parameters(doc.code[start], language: doc.file.language)
                result.arguments?[fn.id] = params
                let body = read(doc, header: start, end: end) { expression, bindings in
                    let name = expression.split(separator: ".")
                    guard let base = name.first else { return ([], false) }
                    if name.count == 1 && bindings.contains(String(base)) { return ([], true) }
                    if doc.file.language == "go" {
                        if name.count == 2, bindings.contains(String(base)) {
                            return (implementations(of: String(name[1]), named: params.first { $0.name == base }?.type, in: siblings), true)
                        }
                        let matches = calls.candidates(expression, fileId: fn.fileId, home: fn.moduleId)
                        return (matches, matches.count != 1 && name.count > 1)
                    }
                    let matches = local[expression] ?? []
                    return (matches, name.count > 1 || matches.count > 1)
                }
                if let body { result.bodies[fn.id] = body }
            }
            for port in inline[doc.file.filePath] ?? [] {
                guard let end = port.handlerEndLine else { continue }
                if let body = read(doc, header: port.source.line - 1, end: end, resolve: { name, bindings in
                    (bindings.contains(name) ? [] : local[name] ?? [], bindings.contains(name) || name.contains("."))
                }) {
                    result.inline[doc.file.filePath, default: [:]][port.source.line] = body
                }
            }
        }
        return result
    }

    private static func parameters(_ header: String, language: String) -> [Parameter] {
        // The Go method receiver, when present, precedes the actual parameter list.
        let parts = header.matches(of: #/\(([^()]*)\)/#)
        guard let params = parts.dropFirst(header.contains(#/^\s*func\s*\(/#) ? 1 : 0).first else { return [] }
        var result: [Parameter] = []
        for part in params.1.split(separator: ",") {
            let pattern = language == "go" ? #/^\s*(\w+)\s+\*?([\w.]+)/# : #/^\s*(\w+)\s*:?\s*([\w.]*)/#
            if let param = part.firstMatch(of: pattern) {
                result.append(Parameter(name: String(param.1), type: String(param.2)))
            }
        }
        return result
    }

    private static func implementations(of method: String, named type: String?,
                                        in files: [OrganismSystemSites.Document]) -> [OrganismFunction] {
        guard let type else { return [] }
        // Only a directly declared, single-method interface is indexed here.
        // Compare the supported signature rather than treating same-name methods as evidence.
        var signatures: [String] = []
        for doc in files {
            for (i, line) in doc.code.enumerated() where line.contains("interface") {
                let words = line.split { $0.isWhitespace || $0 == "{" }
                guard words.elementsEqual(["type", Substring(type), "interface"]),
                      i + 2 < doc.code.count, doc.code[i + 2].trimmingCharacters(in: .whitespaces) == "}",
                      let signature = doc.code[i + 1].wholeMatch(of: #/\s*(\w+)\s*(\([^()]*\)\s*[\w.*]*)\s*/#),
                      signature.1 == method else { continue }
                signatures.append(signature.2.filter { !$0.isWhitespace })
            }
        }
        guard signatures.count == 1, let signature = signatures.first else { return [] }
        return files.flatMap { doc in
            doc.functions.filter { fn in
                let offset = fn.sourceLocation.line - 1
                return fn.enclosingType != nil && fn.name == method && doc.code.indices.contains(offset) &&
                    doc.code[offset].firstMatch(of: #/^\s*func\s*\([^()]*\)\s*\w+\s*(\([^()]*\)\s*[\w.*]*)\s*\{/#)
                        .map { $0.1.filter { !$0.isWhitespace } == signature } == true
            }
        }.sorted { $0.id < $1.id }
    }

    private typealias Resolve = (String, Set<String>) -> ([OrganismFunction], Bool)

    // The lexer masks every literal byte so braces inside a string cannot
    // change the parsed branches. Restore only the matched condition, leaving
    // comments, the inline exit and request arguments outside it behind.
    private static func predicate(_ part: Substring, in doc: OrganismSystemSites.Document, at index: Int) -> String {
        let masked = part.trimmingCharacters(in: .whitespaces)
        guard doc.lines.indices.contains(index) else { return masked }
        let start = part.base[..<part.startIndex].utf8.count
        let bytes = doc.lines[index].utf8.dropFirst(start).prefix(part.utf8.count)
        let raw = String(decoding: bytes, as: UTF8.self)
        let language = OrganismModelBuilder.staticCodeLanguage(for: doc.file.language)
        let condition = StaticDependencyTracer.stripCommentsOnly(raw, language: language).first ?? masked
        return condition.trimmingCharacters(in: .whitespaces)
    }

    private static func read(_ doc: OrganismSystemSites.Document, header: Int, end: Int, resolve: Resolve) -> [Step]? {
        guard doc.code.indices.contains(header), end <= doc.code.count, header < end,
              let brace = doc.code[header].lastIndex(of: "{"),
              doc.code[header][doc.code[header].index(after: brace)...].allSatisfy(\.isWhitespace) else { return nil }
        var bindings = Set(parameters(doc.code[header], language: doc.file.language).map(\.name))
        var steps: [Step] = []
        var unsupportedDepth = 0
        for index in (header + 1)..<end {
            let line = doc.code[index].trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let source = doc.address(index)
            if steps.count >= 240 || line.utf8.count > 2048 {
                steps.append(Step(kind: "Limit", source: source))
                break
            }
            let balance = line.utf8.reduce(0) { $0 + ($1 == 123 ? 1 : $1 == 125 ? -1 : 0) }
            if unsupportedDepth > 0 {
                unsupportedDepth = max(0, unsupportedDepth + balance)
                continue
            }
            let code = doc.code[index]
            if let inline = code.wholeMatch(of: #/\s*if\b([^{}]+)\{\s*(return\b[^{}]*|throw\b[^{}]*)\}\s*;?\s*/#) {
                steps.append(Step(kind: "Decision", source: source, expression: predicate(inline.1, in: doc, at: index)))
                steps.append(statement(String(inline.2), source: source, bindings: &bindings, resolve: resolve))
                steps.append(Step(kind: "End", source: source))
            } else if let guardExit = code.wholeMatch(of: #/\s*guard\b([^{}]+)\s+else\s*\{\s*(return\b[^{}]*|throw\b[^{}]*)\}\s*;?\s*/#) {
                steps.append(Step(kind: "Decision", source: source, expression: "!(" + predicate(guardExit.1, in: doc, at: index) + ")"))
                steps.append(statement(String(guardExit.2), source: source, bindings: &bindings, resolve: resolve))
                steps.append(Step(kind: "End", source: source))
            } else if let branch = code.wholeMatch(of: #/\s*if\b([^{}]+)\{\s*/#) {
                steps.append(Step(kind: "Decision", source: source, expression: predicate(branch.1, in: doc, at: index)))
            } else if line.contains(#/^\}\s*else\s*\{$/#) {
                steps.append(Step(kind: "Else", source: source))
            } else if line == "}" || line == "};" || line == "})" || line == "});" {
                if index < end - 1 { steps.append(Step(kind: "End", source: source)) }
            } else {
                if line.hasPrefix("} else") {
                    steps.append(Step(kind: "Else", source: source))
                    unsupportedDepth = max(0, balance + 1)
                } else {
                    unsupportedDepth = max(0, balance)
                }
                steps.append(statement(line, source: source, bindings: &bindings, resolve: resolve))
                if line.hasPrefix("} else") { steps.append(Step(kind: "End", source: source)) }
            }
        }
        return steps
    }

    private static func statement(_ line: String, source: OrganismSourceLocation, bindings: inout Set<String>,
                                  resolve: Resolve) -> Step {
        let returns = line.contains(#/^return\b/#)
        let throwsError = line.contains(#/^throw\b/#)
        let bound = line.firstMatch(of: #/^(?:(?:let|var|const)\s+([\w, ]+)\s*(?::\s*[\w.<>]+\s*)?=|([\w, ]+)\s*:=|(\w+\s*,\s*\w+)\s*=(?=\s*http\.(?:Get|Post)\())\s*/#)
        let lhs = bound?.1 ?? bound?.2 ?? bound?.3
        let isLocalValue = lhs != nil
        let rhs = bound.map { String(line[$0.range.upperBound...]) }
            ?? (returns ? String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces) : line)
        let call = rhs.firstMatch(of: #/^(?:await\s+)?([\w]+(?:\.\w+){0,3})\s*\(/#)
        let (matches, dynamic) = call.map { resolve(String($0.1), bindings) } ?? ([], false)
        if let lhs { bindings.formUnion(lhs.split { $0 == "," || $0.isWhitespace }.map(String.init)) }
        let plain = rhs.trimmingCharacters(in: CharacterSet(charactersIn: "; "))
        let simple = plain.isEmpty || plain.contains(#/^(?:-?\d+(?:\.\d+)?|true|false|nil|null|undefined|\w+(?:\.\w+)?|\w+\[\w+\])$/#)
        let conversion = plain.contains(#/^(?:string|\[\]byte)\(\w+(?:\.\w+)?\)$/#)
        let concrete = isLocalValue && plain.contains(#/^&?\w+(?:\.\w+)?\{\s*\}$/#)
        let kind: String
        if throwsError { kind = "Error" }
        else if returns { kind = "Return" }
        else if simple && isLocalValue || conversion || concrete { kind = "Transform" }
        else { kind = "Operation" }
        return Step(kind: kind, source: source, expression: String((rhs.isEmpty ? line : rhs).prefix(240)),
                    binding: lhs?.trimmingCharacters(in: .whitespaces),
                    target: matches.count == 1 && !dynamic ? matches[0].id : nil,
                    candidates: matches.isEmpty || (!dynamic && matches.count == 1) ? nil : matches.map(\.id),
                    dynamic: dynamic ? true : nil, supportedExpression: returns ? simple || conversion : nil)
    }
}
