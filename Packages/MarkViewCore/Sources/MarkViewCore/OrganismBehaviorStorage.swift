import Foundation

extension OrganismBehavior {
    /// An open SQL transaction and the accesses made inside it.
    struct Transaction {
        let client: String
        let begin: Location
        var members: [(resource: Int, access: Int)] = []
    }

    /// One line of a function body, with the names that are local where it stands.
    struct BodyLine {
        let doc: Document
        let index: Int
        let text: String
        let fn: OrganismFunction
        let bindings: Set<String>

        var source: Location { doc.address(index) }
    }

    /// The resources the scanned files declare and the accesses found on them.
    struct Storage {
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

        mutating func read(_ body: BodyLine, transaction: inout Transaction?) {
            if body.text.contains(#/\b\w+\.(?:exec|query|Exec|Query|QueryRow)\(/#),
               let call = body.doc.lines[body.index].wholeMatch(of:
                #/\s*(?:(?:(?:const|let|var)\s+\w+\s*=|\w+\s*:=)\s*(?:await\s+)?)?(\w+)\.(?:exec|query|Exec|Query|QueryRow)\(\s*["'`]([^"'`;]+);?["'`]\s*\);?\s*/#) {
                sql(String(call.2), client: String(call.1), at: body, transaction: &transaction)
                return
            }
            // Do not span unsupported statements, branches or nested transactions.
            transaction = nil
            if body.doc.file.language == "go" {
                readPackageMemory(body)
                return
            }
            readFileAccess(body)
            readCacheAccess(body)
        }

        private mutating func readPackageMemory(_ body: BodyLine) {
            let source = body.source
            if let change = body.fn.mutations?.first(where: { $0.source == source }) {
                let key = change.expression.firstMatch(of: #/\[(\w+)\]/#).map { String($0.1) }
                append(Access(role: "Write", operation: change.expression, source: source, functionId: body.fn.id,
                              key: key), name: change.name, in: body.doc, kind: "Memory")
                return
            }
            let header = body.fn.sourceLocation.line
            guard let read = body.text.wholeMatch(of: #/return\s+(\w+)\[(\w+)\]/#),
                  let params = body.doc.code[header - 1].firstMatch(of: #/^\s*func\s+\w+\(([^()]*)\)/#),
                  !params.1.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "_" }).contains(read.1),
                  body.doc.code[header..<body.index].allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty })
            else { return }
            append(Access(role: "Read", operation: body.text, source: source, functionId: body.fn.id, key: String(read.2)),
                   name: String(read.1), in: body.doc, kind: "Memory")
        }

        private mutating func readFileAccess(_ body: BodyLine) {
            guard let file = body.text.firstMatch(of: #/\bfs\.(readFileSync|writeFileSync|readFile|writeFile)\(\s*(\w+)\s*[,)]/#),
                  !body.bindings.contains(String(file.2)), !body.bindings.contains("fs") else { return }
            let role = file.1.hasPrefix("read") ? "Read" : "Write"
            append(Access(role: role, operation: "fs." + file.1, source: body.source, functionId: body.fn.id),
                   name: String(file.2), in: body.doc, kind: "File")
        }

        private mutating func readCacheAccess(_ body: BodyLine) {
            for hit in body.text.matches(of: #/\b(\w+)\.(get|set|delete|has)\(\s*(\w+)\s*[,)]/#) {
                guard !body.bindings.contains(String(hit.1)) else { continue }
                let role = hit.2 == "get" || hit.2 == "has" ? "Read" : "Write"
                append(Access(role: role, operation: hit.1 + "." + hit.2, source: body.source, functionId: body.fn.id,
                              key: String(hit.3)), name: String(hit.1), in: body.doc, kind: "Cache")
            }
        }

        private mutating func sql(_ statement: String, client: String, at body: BodyLine,
                                  transaction: inout Transaction?) {
            let sql = statement.trimmingCharacters(in: .whitespaces)
            let source = body.source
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
            let table = resource("Database", client + "|" + command.2, body.doc, label: String(command.2))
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
                operation: op, source: source, functionId: body.fn.id, key: key))
        }
    }
}
