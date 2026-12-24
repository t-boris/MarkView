import Foundation

extension OrganismSystemSites {
    /// The `package` and `service` a protobuf file is inside at the current line.
    private struct ProtobufScope {
        private var service: String?
        private var namespace = ""

        /// The port an `rpc` line declares.
        mutating func port(in code: String, at site: OrganismSourceLocation) -> Port? {
            if let package = code.firstMatch(of: #/\bpackage\s+([\w.]+)\s*;/#) { namespace = package.1 + "." }
            if let found = code.firstMatch(of: #/\bservice\s+(\w+)/#) { service = namespace + found.1 }
            defer {
                if code.hasPrefix("}") { service = nil }
            }
            guard let service, let rpc = code.firstMatch(of: #/\brpc\s+(\w+)\s*\(\s*(stream\s+)?([.\w]+)\s*\)\s*returns\s*\(\s*(stream\s+)?([.\w]+)\s*\)/#) else { return nil }
            let pattern = rpc.2 == nil ? (rpc.4 == nil ? "Unary" : "Server stream") :
                (rpc.4 == nil ? "Client stream" : "Bidirectional stream")
            return Port(mechanism: "gRPC", operation: "Service signature", direction: "interface",
                        source: site, destination: service + "/" + rpc.1, request: String(rpc.3),
                        response: String(rpc.5), pattern: pattern)
        }
    }

    mutating func read(_ doc: Document) {
        for fn in doc.functions {
            readExits(of: fn, in: doc)
        }
        var protobuf = ProtobufScope()
        for (offset, code) in doc.code.enumerated() where !code.isEmpty && code.utf8.count <= 2048 {
            guard doc.lines.indices.contains(offset) else { continue }
            let site = doc.address(offset)
            if OrganismTextScan.containsAny(code, ["type ", "struct ", "protocol ", "interface ", "class ", "enum ", "message "]),
               let decl = declaration(doc, at: offset) { declarations.append(decl) }
            if doc.file.language == "protobuf" {
                if let port = protobuf.port(in: code, at: site) { ports.append(port) }
            } else if let port = Self.port(code, raw: doc.lines[offset], at: site) ??
                        Self.localPort(code, raw: doc.lines[offset], at: site) {
                ports.append(completed(port, in: doc))
            }
        }
    }

    /// Guard exits and `return` lines of one function body.
    private mutating func readExits(of fn: OrganismFunction, in doc: Document) {
        let start = fn.sourceLocation.line - 1
        let stop = min(fn.sourceLocation.endLine ?? (start + 1), doc.code.count)
        guard start >= 0, start < stop else { return }
        checks?.append(contentsOf: Self.checks(in: doc, entry: fn.sourceLocation, end: stop, id: fn.id))
        for offset in start..<stop where doc.code[offset].contains("return") {
            if doc.code[offset].contains(#/\breturn\b/#) {
                returns[fn.id, default: []].append(doc.address(offset))
            }
        }
    }

    /// Adds what the surrounding file tells about a port found on one line.
    private mutating func completed(_ found: Port, in doc: Document) -> Port {
        var port = found
        let site = port.source
        if let type = Self.handlerInputType(of: port, in: doc) { port.inputType = type }
        if port.inlineHandler == true {
            port.handlerEndLine = Self.inlineEnd(doc, after: site.line)
            checks?.append(contentsOf: Self.checks(in: doc, entry: site, end: port.handlerEndLine ?? site.line, id: nil))
        }
        if let type = Self.argumentType(of: port, in: doc) { port.inputType = type }
        return port
    }

    /// The first parameter type of the one TypeScript function an HTTP port names as handler.
    private static func handlerInputType(of port: Port, in doc: Document) -> String? {
        guard port.mechanism == "HTTP", let name = port.handler, doc.file.language == "typescript" else { return nil }
        let matches = doc.functions.filter { $0.name == name && $0.enclosingType == nil }
        guard matches.count == 1, let fn = matches.first, doc.code.indices.contains(fn.sourceLocation.line - 1),
              let param = doc.code[fn.sourceLocation.line - 1].firstMatch(of: #/\(\s*\w+\s*:\s*(\w+)/#) else { return nil }
        return String(param.1)
    }

    /// The declared type of a sent argument, read from the enclosing TypeScript function's header.
    private static func argumentType(of port: Port, in doc: Document) -> String? {
        let line = port.source.line
        guard let argument = port.argument, doc.file.language == "typescript",
              let function = doc.functions.first(where: {
                  $0.sourceLocation.line <= line && line <= ($0.sourceLocation.endLine ?? $0.sourceLocation.line)
              }) else { return nil }
        let header = doc.code[function.sourceLocation.line - 1]
        let pairs = header.matches(of: #/(\w+)\s*:\s*(\w+)/#).filter { $0.1 == argument }
        return pairs.last.map { String($0.2) }
    }

    private func declaration(_ doc: Document, at index: Int) -> Declaration? {
        let line = doc.code[index]
        guard let match = line.firstMatch(of: #/^\s*(?:(?:public|internal|final|export|open|private|fileprivate|indirect|sealed)\s+)*(?:type\s+(\w+)\s+(struct|interface)|(struct|class|protocol|interface|enum|message)\s+(\w+))\b/#),
              let name = match.1 ?? match.4, let kind = match.2 ?? match.3 else { return nil }
        let hidden = line.contains("private ") || (doc.file.language == "go" && name.first?.isLowercase == true)
        let body = line.contains("{") ? Self.declarationBody(doc, from: index) : (members: [], bridgeName: nil)
        return Declaration(name: String(name), kind: String(kind), source: doc.address(index), isPrivate: hidden,
                           members: body.members, bridgeName: body.bridgeName)
    }

    /// Member lines of a flat body, and the message name of a Swift bridge payload.
    private static func declarationBody(_ doc: Document, from index: Int) -> (members: [Site], bridgeName: String?) {
        let isBridgePayload = doc.file.language == "swift" && doc.code[index].contains("BridgePayload")
        var members: [Site] = []
        var bridgeName: String?
        for offset in index..<min(doc.code.count, index + 160) {
            let row = doc.code[offset]
            let body = offset == index ? String(row.drop(while: { $0 != "{" }).dropFirst()) : row
            let member = body.prefix { $0 != "}" && $0 != "{" }.trimmingCharacters(in: .whitespaces)
            if isBridgePayload, let value = messageType(declaredBy: member, in: doc, at: offset) {
                bridgeName = value
            } else if !member.isEmpty, member.count <= 180 {
                members.append(Site(role: member, source: doc.address(offset)))
            }
            if body.contains("}") || body.contains("{") { break }
        }
        return (members, bridgeName)
    }

    private static func messageType(declaredBy member: String, in doc: Document, at offset: Int) -> String? {
        guard member.contains("static let messageType"), doc.lines.indices.contains(offset),
              let value = doc.lines[offset].firstMatch(of: #/messageType\s*=\s*"([\w.-]+)"/#) else { return nil }
        return String(value.1)
    }

    mutating func link(_ doc: Document, names: [String: [Int]], modules: [String: String]) {
        // Match tokens only in code. Do not infer a declaration from a common spelling
        // in an unrelated package or choose one of several candidates.
        for (offset, line) in doc.code.enumerated() where !line.isEmpty && line.utf8.count <= 2048 {
            if OrganismTextScan.containsAny(line, ["import ", "require("]) { continue }
            var seen = Set<Int>()
            for name in Self.identifiers(in: line) {
                guard let options = names[name],
                      let id = onlyDeclaration(among: options, visibleFrom: doc, modules: modules),
                      seen.insert(id).inserted, declarations[id].source != doc.address(offset) else { continue }
                declarations[id].uses.append(Site(role: Self.useRole(of: name, in: line), source: doc.address(offset)))
            }
        }
    }

    private static func identifiers(in line: String) -> [String] {
        line.utf8.split { byte in
            !(byte == 95 || (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte))
        }.map { String(decoding: $0, as: UTF8.self) }
    }

    private func onlyDeclaration(among options: [Int], visibleFrom doc: Document, modules: [String: String]) -> Int? {
        let matching = options.filter { key in
            let item = declarations[key]
            guard let module = modules[item.source.filePath], doc.targets.contains(module) else { return false }
            return !item.isPrivate || doc.file.moduleId == module
        }
        return matching.count == 1 ? matching.first : nil
    }

    private static func useRole(of name: String, in line: String) -> String {
        if line.contains("implements " + name) || line.contains(": " + name) &&
            line.contains(#/\b(?:struct|class|extension|enum)\s+\w+\s*:/#) {
            return "Implements"
        }
        if line.contains(name + "{") || line.contains(name + "(") || line.contains("-> " + name) {
            return "Produces"
        }
        if line.contains("func ") || line.contains("function ") || line.contains("rpc ") {
            return "Signature"
        }
        return "References"
    }
}
