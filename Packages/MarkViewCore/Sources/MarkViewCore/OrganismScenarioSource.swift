import Foundation

/// A bounded index of control syntax. Sites with richer call, transport or state
/// evidence are resolved by the same indexes used to draw the selected snapshot.
public struct OrganismScenarioSource: Codable, Equatable, Sendable {
    /// One declared parameter of a function, as spelled in its header.
    public struct Parameter: Codable, Equatable, Sendable {
        public let name: String
        public let type: String
    }

    /// One line of control syntax in a function or inline handler body.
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
            let scope = DocumentScope(doc: doc, siblings: packages[doc.file.moduleId] ?? [], calls: calls)
            for fn in doc.functions {
                result.readBody(of: fn, in: scope)
            }
            for port in inline[doc.file.filePath] ?? [] {
                result.readInlineHandler(of: port, in: scope)
            }
        }
        return result
    }

    /// What a call written in one file can be resolved against.
    private struct DocumentScope {
        let doc: OrganismSystemSites.Document
        let local: [String: [OrganismFunction]]
        let siblings: [OrganismSystemSites.Document]
        let calls: OrganismMessageCodeIndex

        init(doc: OrganismSystemSites.Document, siblings: [OrganismSystemSites.Document], calls: OrganismMessageCodeIndex) {
            self.doc = doc
            local = Dictionary(grouping: doc.functions.filter { $0.enclosingType == nil }, by: \.name)
            self.siblings = siblings
            self.calls = calls
        }

        /// The functions a call in `fn`'s body may reach, and whether the target is only known at run time.
        func resolve(_ expression: String, bindings: Set<String>, in fn: OrganismFunction,
                     params: [Parameter]) -> ([OrganismFunction], Bool) {
            let name = expression.split(separator: ".")
            guard let base = name.first else { return ([], false) }
            if name.count == 1 && bindings.contains(String(base)) { return ([], true) }
            if doc.file.language == "go" {
                if name.count == 2, bindings.contains(String(base)) {
                    let type = params.first { $0.name == base }?.type
                    return (implementations(of: String(name[1]), named: type, in: siblings), true)
                }
                let matches = calls.candidates(expression, fileId: fn.fileId, home: fn.moduleId)
                return (matches, matches.count != 1 && name.count > 1)
            }
            let matches = local[expression] ?? []
            return (matches, name.count > 1 || matches.count > 1)
        }

        /// An inline handler has no parameter types, so only unbound local names resolve.
        func resolveInline(_ name: String, bindings: Set<String>) -> ([OrganismFunction], Bool) {
            (bindings.contains(name) ? [] : local[name] ?? [], bindings.contains(name) || name.contains("."))
        }
    }

    private mutating func readBody(of fn: OrganismFunction, in scope: DocumentScope) {
        guard let end = fn.sourceLocation.endLine else { return }
        let start = fn.sourceLocation.line - 1
        guard scope.doc.code.indices.contains(start) else { return }
        let params = Self.parameters(scope.doc.code[start], language: scope.doc.file.language)
        arguments?[fn.id] = params
        let body = OrganismScenarioReader.read(scope.doc, header: start, end: end) { expression, bindings in
            scope.resolve(expression, bindings: bindings, in: fn, params: params)
        }
        if let body { bodies[fn.id] = body }
    }

    private mutating func readInlineHandler(of port: OrganismSystemSites.Port, in scope: DocumentScope) {
        guard let end = port.handlerEndLine else { return }
        let body = OrganismScenarioReader.read(scope.doc, header: port.source.line - 1, end: end) { name, bindings in
            scope.resolveInline(name, bindings: bindings)
        }
        if let body { inline[scope.doc.file.filePath, default: [:]][port.source.line] = body }
    }

    static func parameters(_ header: String, language: String) -> [Parameter] {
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
        let signatures = files.flatMap { interfaceSignatures(of: method, in: $0, interface: type) }
        guard signatures.count == 1, let signature = signatures.first else { return [] }
        return files.flatMap { doc in
            doc.functions.filter { fn in
                fn.enclosingType != nil && fn.name == method && receiverSignature(of: fn, in: doc) == signature
            }
        }.sorted { $0.id < $1.id }
    }

    private static func interfaceSignatures(of method: String, in doc: OrganismSystemSites.Document,
                                            interface type: String) -> [String] {
        doc.code.enumerated().compactMap { i, line in
            guard line.contains("interface") else { return nil }
            let words = line.split { $0.isWhitespace || $0 == "{" }
            guard words.elementsEqual(["type", Substring(type), "interface"]),
                  i + 2 < doc.code.count, doc.code[i + 2].trimmingCharacters(in: .whitespaces) == "}",
                  let signature = doc.code[i + 1].wholeMatch(of: #/\s*(\w+)\s*(\([^()]*\)\s*[\w.*]*)\s*/#),
                  signature.1 == method else { return nil }
            return signature.2.filter { !$0.isWhitespace }
        }
    }

    /// Parameters and result of a Go method with a receiver, without whitespace.
    private static func receiverSignature(of fn: OrganismFunction, in doc: OrganismSystemSites.Document) -> String? {
        let offset = fn.sourceLocation.line - 1
        guard doc.code.indices.contains(offset) else { return nil }
        let header = #/^\s*func\s*\([^()]*\)\s*\w+\s*(\([^()]*\)\s*[\w.*]*)\s*\x7B/#
        return doc.code[offset].firstMatch(of: header).map { $0.1.filter { !$0.isWhitespace } }
    }
}
