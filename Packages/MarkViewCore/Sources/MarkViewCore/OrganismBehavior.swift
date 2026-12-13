import Foundation

/// Source evidence only. An access never names a preceding write. Recordings and
/// modeled examples have their own occurrence IDs and version evidence.
public struct OrganismBehavior: Codable, Equatable, Sendable {
    typealias Document = OrganismSystemSites.Document
    typealias Location = OrganismSourceLocation

    public struct Action: Codable, Equatable, Sendable {
        public let kind: String
        public let label: String
        public let source: OrganismSourceLocation
        public var target: String?
        public var lane: String?
        public var condition: String?
        public var basis: String?
    }

    public struct Access: Codable, Equatable, Sendable {
        public let role: String
        public let operation: String
        public let source: OrganismSourceLocation
        public let functionId: String?
        public var key: String?
        public var transaction: [OrganismSystemSites.Site]?
        public var handler: String?
    }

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
        for doc in documents where ["go", "typescript", "javascript"].contains(doc.file.language) {
            storage.declare(doc)
        }
        for doc in documents where ["go", "typescript", "javascript"].contains(doc.file.language) {
            let local = Dictionary(grouping: doc.functions.filter { $0.enclosingType == nil }, by: \.name)
            func resolve(_ name: String) -> String? {
                let candidates = doc.file.language == "go"
                    ? calls.candidates(name, fileId: doc.file.id, home: doc.file.moduleId)
                    : local[name] ?? []
                return candidates.count == 1 ? candidates[0].id : nil
            }
            for (offset, code) in doc.code.enumerated() where code.utf8.count <= 2048 {
                if let timer = code.firstMatch(of: #/^\s*(setInterval|setTimeout|time\.AfterFunc)\(\s*(\w+)\s*,\s*(\w+)\s*\)/#) {
                    let name = String(timer.1 == "time.AfterFunc" ? timer.3 : timer.2)
                    result.triggers.append(Action(kind: "Timer", label: timer.1 + " → " + name,
                                                  source: doc.address(offset), target: resolve(name)))
                }
                if let watch = code.firstMatch(of: #/^\s*fs\.watch\(\s*(\w+)\s*,\s*(\w+)\s*\)/#) {
                    let handler = resolve(String(watch.2))
                    let access = Access(role: "Subscribe", operation: "fs.watch", source: doc.address(offset),
                                        functionId: nil, handler: handler)
                    storage.append(access, name: String(watch.1), in: doc, kind: "File")
                    result.triggers.append(Action(kind: "File change", label: "fs.watch → " + watch.2,
                                                  source: access.source, target: handler))
                }
            }
            for fn in doc.functions {
                let start = fn.sourceLocation.line
                let end = min(fn.sourceLocation.endLine ?? start, doc.code.count)
                guard start > 0, start < end else { continue }
                // A parameter or local binding can shadow a top-level resource or
                // callback. Keep the reference unresolved when lexical scope is unclear.
                var bindings = Set<String>()
                if let params = doc.code[start - 1].firstMatch(of: #/\(([^()]*)\)/#) {
                    for part in params.1.split(separator: ",") {
                        if let name = part.firstMatch(of: #/^\s*(\w+)/#) { bindings.insert(String(name.1)) }
                    }
                }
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
                    storage.read(doc, index, line: line, fn: fn, bindings: bindings, transaction: &transaction)
                }
                if !path.actions.isEmpty { result.paths[fn.id] = path.actions }
            }
        }
        result.resources = storage.resources.filter { !$0.accesses.isEmpty }
        return result
    }

    private struct Path {
        var actions: [Action] = []
        var resume: String?
        var branches: [(level: Int, condition: String)] = []
        var condition: String? { branches.isEmpty ? nil : branches.map(\.condition).joined(separator: " · ") }
        var depth = 0

        mutating func read(_ line: String, at source: Location, resolve: (String) -> String?) {
            defer {
                for byte in line.utf8 where byte == 123 || byte == 125 { depth += byte == 123 ? 1 : -1 }
                while let last = branches.last, last.level > depth { branches.removeLast() }
            }
            if line.hasPrefix("}") {
                resume = nil
                if line.contains("else"), branches.last?.level == depth {
                    branches[branches.count - 1].condition = "Otherwise"
                }
                return
            }
            if let resume {
                actions.append(Action(kind: "Resume", label: "Continue after " + resume, source: source,
                                      condition: condition, basis: "Next statement after a successful await"))
                self.resume = nil
            }
            if let branch = line.firstMatch(of: #/^(if|switch|while|for)\b([^{}]{0,160})\{/#) {
                let repeatable = branch.1 == "while" || branch.1 == "for"
                let label = String(branch.1 + branch.2).trimmingCharacters(in: .whitespaces)
                actions.append(Action(kind: repeatable ? "Repeat" : "Decision", label: label, source: source,
                                      condition: condition, basis: repeatable ? "Loop back while the condition holds" : nil))
                branches.append((depth + 1, label))
                return
            }
            if let all = line.wholeMatch(of: #/await\s+Promise\.all\(\s*\[([\w(),. ]+)\]\s*\)\s*;?/#) {
                let parts = all.1.split(separator: ",")
                let names = parts.compactMap { $0.wholeMatch(of: #/\s*(\w+)\([^()]*\)\s*/#).map { String($0.1) } }
                guard names.count > 1, names.count == parts.count else { return }
                actions.append(Action(kind: "Fork", label: "Promise.all", source: source, condition: condition))
                for (index, name) in names.enumerated() {
                    actions.append(Action(kind: "Task", label: name, source: source, target: resolve(name),
                                          lane: "L\(source.line).\(index + 1)", condition: condition))
                }
                actions.append(Action(kind: "Wait", label: "await Promise.all", source: source, condition: condition))
                actions.append(Action(kind: "Join", label: "Successful fulfillment", source: source, condition: condition,
                                      basis: "Promise.all requires every input to fulfill. Rejection does not wait for the others."))
                resume = "Promise.all"
                return
            }
            if let deferred = line.firstMatch(of: #/^(?:queueMicrotask\(\s*(\w+)\s*\)|go\s+([\w.]+)\()/#),
               let target = deferred.1 ?? deferred.2 {
                actions.append(Action(kind: "Enqueue", label: String(target), source: source, target: resolve(String(target)),
                                      lane: "L\(source.line)", condition: condition,
                                      basis: deferred.1 == nil ? "Go statement" : "queueMicrotask"))
                return
            }
            if let call = line.firstMatch(of: #/^(?:return\s+)?(await\s+)?(\w+(?:\.\w+)?)\(/#) {
                let name = String(call.2)
                if let id = resolve(name) {
                    actions.append(Action(kind: "Call", label: name, source: source, target: id, condition: condition))
                }
                if call.1 != nil {
                    actions.append(Action(kind: "Wait", label: "await " + name, source: source, condition: condition))
                    if !line.hasPrefix("return ") { resume = name }
                }
            }
            if line.contains(#/^return\b/#) {
                actions.append(Action(kind: "Return", label: "Return to caller", source: source, condition: condition))
            }
        }
    }
}

extension OrganismBehavior {
    private struct Transaction {
        let client: String
        let begin: Location
        var members: [(resource: Int, access: Int)] = []
    }

    private struct Storage {
        var resources: [Resource] = []
        var ids: [String: Int] = [:]

        private func identity(_ kind: String, _ name: String, _ doc: Document) -> String {
            // A package variable is shared within Go's package. A JS binding is
            // file-local. A literal SQL name is a possible shared table, never a row ID.
            let scope = kind == "Database" ? "" : (kind == "Memory" ? doc.file.moduleId : doc.file.id)
            return kind + "|" + scope + "|" + name
        }

        mutating func resource(_ kind: String, _ name: String, _ doc: Document, label: String? = nil) -> Int {
            let key = identity(kind, name, doc)
            if let existing = ids[key] { return existing }
            ids[key] = resources.count
            resources.append(Resource(kind: kind, name: label ?? name))
            return resources.count - 1
        }

        mutating func declare(_ doc: Document) {
            var depth = 0
            for (i, code) in doc.code.enumerated() {
                defer {
                    for byte in code.utf8 where byte == 123 || byte == 125 { depth += byte == 123 ? 1 : -1 }
                }
                guard depth == 0, code.utf8.count <= 2048, doc.lines.indices.contains(i) else { continue }
                let index: Int
                if doc.file.language == "go", let map = code.firstMatch(of: #/^\s*var\s+(\w+)\s*(?:=\s*)?map\[/#) {
                    index = resource("Memory", String(map.1), doc)
                } else if let cache = code.firstMatch(of: #/^\s*const\s+(\w+)\s*=\s*new\s+(?:LRUCache|NodeCache)\(/#) {
                    index = resource("Cache", String(cache.1), doc)
                } else if code.contains(#/^\s*const\s+\w+\s*=\s*;?\s*$/#),
                          let file = doc.lines[i].wholeMatch(of: #/\s*const\s+(\w+)\s*=\s*["']([\w./-]+\.[\w]+)["'];?\s*/#) {
                    index = resource("File", String(file.1), doc, label: String(file.2))
                } else { continue }
                resources[index].declarations.append(doc.address(i))
            }
        }

        mutating func append(_ access: Access, name: String, in doc: Document, kind: String) {
            guard let index = ids[identity(kind, name, doc)], resources[index].declarations.count == 1 else { return }
            resources[index].accesses.append(access)
        }

        mutating func read(_ doc: Document, _ index: Int, line: String, fn: OrganismFunction,
                           bindings: Set<String>, transaction: inout Transaction?) {
            let source = doc.address(index)
            if line.contains(#/\b\w+\.(?:exec|query|Exec|Query|QueryRow)\(/#),
               let call = doc.lines[index].wholeMatch(of:
                #/\s*(?:(?:(?:const|let|var)\s+\w+\s*=|\w+\s*:=)\s*(?:await\s+)?)?(\w+)\.(?:exec|query|Exec|Query|QueryRow)\(\s*["'`]([^"'`;]+);?["'`]\s*\);?\s*/#) {
                sql(String(call.2), client: String(call.1), source: source, fn: fn, doc: doc, transaction: &transaction)
                return
            }
            // Do not span unsupported statements, branches or nested transactions.
            transaction = nil
            if doc.file.language == "go" {
                if let change = fn.mutations?.first(where: { $0.source == source }) {
                    let key = change.expression.firstMatch(of: #/\[(\w+)\]/#).map { String($0.1) }
                    append(Access(role: "Write", operation: change.expression, source: source, functionId: fn.id,
                                  key: key), name: change.name, in: doc, kind: "Memory")
                } else if let read = line.wholeMatch(of: #/return\s+(\w+)\[(\w+)\]/#),
                          let params = doc.code[fn.sourceLocation.line - 1].firstMatch(of: #/^\s*func\s+\w+\(([^()]*)\)/#),
                          !params.1.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "_" }).contains(read.1),
                          doc.code[fn.sourceLocation.line..<index].allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                    append(Access(role: "Read", operation: line, source: source, functionId: fn.id, key: String(read.2)),
                           name: String(read.1), in: doc, kind: "Memory")
                }
                return
            }
            if let file = line.firstMatch(of: #/\bfs\.(readFileSync|writeFileSync|readFile|writeFile)\(\s*(\w+)\s*[,)]/#),
               !bindings.contains(String(file.2)), !bindings.contains("fs") {
                let role = file.1.hasPrefix("read") ? "Read" : "Write"
                append(Access(role: role, operation: "fs." + file.1, source: source, functionId: fn.id),
                       name: String(file.2), in: doc, kind: "File")
            }
            for hit in line.matches(of: #/\b(\w+)\.(get|set|delete|has)\(\s*(\w+)\s*[,)]/#) {
                guard !bindings.contains(String(hit.1)) else { continue }
                let role = hit.2 == "get" || hit.2 == "has" ? "Read" : "Write"
                append(Access(role: role, operation: hit.1 + "." + hit.2, source: source, functionId: fn.id,
                              key: String(hit.3)), name: String(hit.1), in: doc, kind: "Cache")
            }
        }

        mutating func sql(_ statement: String, client: String, source: Location, fn: OrganismFunction,
                          doc: Document, transaction: inout Transaction?) {
            let sql = statement.trimmingCharacters(in: .whitespaces)
            if transaction?.client != client { transaction = nil }
            if sql.uppercased() == "BEGIN" {
                transaction = Transaction(client: client, begin: source)
                return
            }
            if ["COMMIT", "ROLLBACK"].contains(sql.uppercased()), let tx = transaction {
                for (table, index) in tx.members {
                    resources[table].accesses[index].transaction = [
                        .init(role: "BEGIN", source: tx.begin), .init(role: sql.uppercased(), source: source)
                    ]
                }
                transaction = nil
                return
            }
            guard let command = sql.firstMatch(of: #/(?i)^(CREATE\s+TABLE|INSERT\s+INTO|UPDATE|DELETE\s+FROM|SELECT\s+[\w.*, ]+?\s+FROM)\s+([\w.]+)(?=\s|\(|$)/#),
                  !sql.contains(#/(?i)\b(?:join|union|or)\b/#) else { transaction = nil; return }
            let table = resource("Database", client + "|" + command.2, doc, label: String(command.2))
            resources[table].client = client
            let op = String(command.1.prefix { !$0.isWhitespace }).uppercased()
            if op == "CREATE" {
                resources[table].declarations.append(source)
                return
            }
            var key: String?
            if let whereKey = sql.firstMatch(of: #/(?i)\bWHERE\s+((?:\w+_)?id)\s*=\s*(\d+)\s*$/#) {
                key = whereKey.1 + "=" + whereKey.2
            } else if op == "INSERT", let insert = sql.firstMatch(of: #/(?i)\(\s*((?:\w+_)?id)\s*(?:,[^()]*)?\)\s*VALUES\s*\(\s*(\d+)\s*(?:,[^()]*)?\)\s*$/#) {
                key = insert.1 + "=" + insert.2
            }
            transaction?.members.append((table, resources[table].accesses.count))
            resources[table].accesses.append(Access(role: op == "SELECT" ? "Read" : "Write",
                operation: op, source: source, functionId: fn.id, key: key))
        }
    }
}
