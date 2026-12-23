import Foundation

/// Source evidence only. An access never names a preceding write. Recordings and
/// modeled examples have their own occurrence IDs and version evidence.
public struct OrganismBehavior: Codable, Equatable, Sendable {
    typealias Document = OrganismSystemSites.Document
    typealias Location = OrganismSourceLocation

    /// One step of a local body, or something that starts one, as the source states it.
    public struct Action: Codable, Equatable, Sendable {
        public let kind: String
        public let label: String
        public let source: OrganismSourceLocation
        public var target: String?
        public var lane: String?
        public var condition: String?
        public var basis: String?
    }

    /// One place where the source reads, writes or subscribes to a resource.
    public struct Access: Codable, Equatable, Sendable {
        public let role: String
        public let operation: String
        public let source: OrganismSourceLocation
        public let functionId: String?
        public var key: String?
        public var transaction: [OrganismSystemSites.Site]?
        public var handler: String?
    }

    /// Something that holds data (memory, cache, file or table) and the places that touch it.
    public struct Resource: Codable, Equatable, Sendable {
        public let kind: String
        public let name: String
        public var client: String?
        public var declarations: [OrganismSourceLocation] = []
        public var accesses: [Access] = []
    }

    public var paths: [String: [Action]] = [:]
    public var triggers: [Action] = []
    public var resources: [Resource] = []

    static func scan(_ documents: [Document], calls: OrganismMessageCodeIndex) -> Self {
        var result = Self()
        var storage = Storage()
        let scanned = documents.filter { ["go", "typescript", "javascript"].contains($0.file.language) }
        for doc in scanned {
            storage.declare(doc)
        }
        for doc in scanned {
            let resolve = resolver(for: doc, calls: calls)
            result.scanTriggers(in: doc, storage: &storage, resolve: resolve)
            for fn in doc.functions {
                result.scanBody(of: fn, in: doc, storage: &storage, resolve: resolve)
            }
        }
        result.resources = storage.resources.filter { !$0.accesses.isEmpty }
        return result
    }

    /// The id of the one function a name in `doc` can mean, or nil when it is unknown or ambiguous.
    private static func resolver(for doc: Document, calls: OrganismMessageCodeIndex) -> (String) -> String? {
        let local = Dictionary(grouping: doc.functions.filter { $0.enclosingType == nil }, by: \.name)
        return { name in
            let candidates = doc.file.language == "go"
                ? calls.candidates(name, fileId: doc.file.id, home: doc.file.moduleId)
                : local[name] ?? []
            return candidates.count == 1 ? candidates[0].id : nil
        }
    }

    /// Timers and file watches that start a function by themselves.
    private mutating func scanTriggers(in doc: Document, storage: inout Storage, resolve: (String) -> String?) {
        for (offset, code) in doc.code.enumerated() where code.utf8.count <= 2048 {
            if let timer = code.firstMatch(of: #/^\s*(setInterval|setTimeout|time\.AfterFunc)\(\s*(\w+)\s*,\s*(\w+)\s*\)/#) {
                let name = String(timer.1 == "time.AfterFunc" ? timer.3 : timer.2)
                triggers.append(Action(kind: "Timer", label: timer.1 + " → " + name,
                                       source: doc.address(offset), target: resolve(name)))
            }
            if let watch = code.firstMatch(of: #/^\s*fs\.watch\(\s*(\w+)\s*,\s*(\w+)\s*\)/#) {
                let handler = resolve(String(watch.2))
                let access = Access(role: "Subscribe", operation: "fs.watch", source: doc.address(offset),
                                    functionId: nil, handler: handler)
                storage.append(access, name: String(watch.1), in: doc, kind: "File")
                triggers.append(Action(kind: "File change", label: "fs.watch → " + watch.2,
                                       source: access.source, target: handler))
            }
        }
    }

    /// The steps and resource accesses of one function body.
    private mutating func scanBody(
        of fn: OrganismFunction, in doc: Document, storage: inout Storage, resolve: (String) -> String?
    ) {
        let start = fn.sourceLocation.line
        let end = min(fn.sourceLocation.endLine ?? start, doc.code.count)
        guard start > 0, start < end else { return }
        // A parameter or local binding can shadow a top-level resource or
        // callback. Keep the reference unresolved when lexical scope is unclear.
        var bindings = Self.parameterNames(of: doc.code[start - 1])
        var path = Path()
        var transaction: Transaction?
        for index in start..<end {
            let line = doc.code[index].trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            guard line.utf8.count <= 2048, doc.lines.indices.contains(index) else {
                transaction = nil
                path.resume = nil
                continue
            }
            let source = doc.address(index)
            if let binding = line.firstMatch(of: #/^(?:(?:let|var|const)\s+(\w+)\b|(\w+)\s*:=)/#),
               let name = binding.1 ?? binding.2 { bindings.insert(String(name)) }
            path.read(line, at: source) { bindings.contains($0) ? nil : resolve($0) }
            storage.read(BodyLine(doc: doc, index: index, text: line, fn: fn, bindings: bindings),
                         transaction: &transaction)
        }
        if !path.actions.isEmpty { paths[fn.id] = path.actions }
    }

    private static func parameterNames(of header: String) -> Set<String> {
        guard let params = header.firstMatch(of: #/\(([^()]*)\)/#) else { return [] }
        return Set(params.1.split(separator: ",").compactMap { part in
            part.firstMatch(of: #/^\s*(\w+)/#).map { String($0.1) }
        })
    }
}
