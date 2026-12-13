import CryptoKit
import Foundation

/// Snapshot-local facts. Membership and the distinction between local and shared are
/// projected after applying boundary edits. No route here represents an observed event.
public struct OrganismSystemSites: Codable, Equatable, Sendable {
    public struct Site: Codable, Equatable, Sendable {
        public let role: String
        public let source: OrganismSourceLocation
    }

    public struct Declaration: Codable, Equatable, Sendable {
        public let name: String
        public let kind: String
        public let source: OrganismSourceLocation
        public let isPrivate: Bool
        public let members: [Site]
        public var uses: [Site] = []
        var bridgeName: String?
    }

    public struct Port: Codable, Equatable, Sendable {
        public let mechanism: String
        public let operation: String
        public let direction: String
        public let source: OrganismSourceLocation
        public var destination: String?
        public var handler: String?
        public var inlineHandler: Bool?
        public var handlerEndLine: Int?
        public var contractSource: OrganismSourceLocation?
        public var request: String?
        public var response: String?
        public var pattern: String?
        public var argument: String?
        public var inputType: String?
        public var format: String?
        public var binding: String?
    }

    public var ports: [Port] = []
    public var declarations: [Declaration] = []
    public var returns: [String: [OrganismSourceLocation]] = [:]

    public var checks: [Check]?
    public var behavior: OrganismBehavior?
    public var scenario: OrganismScenarioSource?
    private var sourceDigests: [String: String]?
    public private(set) var processes: [ProcessGraph]?

    /// Attach only for presentation. Saved workflows can change independently of a cached
    /// revision. Every cited file, including edge-only evidence, must match that revision.
    public mutating func bindProcesses(_ scenarios: [ProcessScenario]) {
        guard let sourceDigests else { return }
        processes = scenarios.compactMap { scenario in
            let sources = scenario.graph.sources
            guard !sources.isEmpty, sources.allSatisfy({ source in
                guard let expected = scenario.sourceHashes[source.path] else { return false }
                return source.isProjectRelative && expected == sourceDigests[source.path]
            }) else { return nil }
            return scenario.graph
        }
    }

    struct Document {
        let file: OrganismFile
        let code: [String]
        let lines: [String]
        let functions: [OrganismFunction]
        let targets: Set<String>

        func address(_ index: Int) -> OrganismSourceLocation {
            OrganismSourceLocation(filePath: file.filePath, line: index + 1)
        }
    }

    static func scan(model: OrganismProgramModel, files: [String: String], calls: OrganismMessageCodeIndex) -> Self {
        let functions = Dictionary(grouping: model.functions, by: \.fileId)
        let edges = Dictionary(grouping: model.fileDependencies, by: \.sourceFileId)
        var result = Self()
        result.checks = []
        var documents: [Document] = []
        for file in model.files where ["go", "swift", "typescript", "javascript", "protobuf", "python"].contains(file.language) {
            guard let text = files[file.filePath] else { continue }
            let language = OrganismModelBuilder.staticCodeLanguage(for: file.language)
            let document = Document(
                file: file, code: StaticDependencyTracer.stripCommentsAndStrings(text, language: language),
                lines: RevisionFileContent.normalizedLines(text), functions: functions[file.id] ?? [],
                targets: Set((edges[file.id] ?? []).map(\.targetModuleId) + [file.moduleId])
            )
            result.read(document)
            documents.append(document)
        }
        result.sourceDigests = files.mapValues { text in
            SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        result.behavior = OrganismBehavior.scan(documents, calls: calls)
        let names = Dictionary(grouping: result.declarations.indices, by: { result.declarations[$0].name })
        let modules = Dictionary(uniqueKeysWithValues: model.files.map { ($0.filePath, $0.moduleId) })
        for doc in documents {
            result.link(doc, names: names, modules: modules)
        }
        // A typed Swift registration names a payload, not the message sent by the page.
        // Resolve only a unique declaration in the handler's own module.
        for i in result.ports.indices {
            let port = result.ports[i]
            guard port.mechanism == "Bridge", let type = port.inputType else { continue }
            let matches = (names[type] ?? []).map { result.declarations[$0] }.filter {
                $0.bridgeName != nil && modules[$0.source.filePath] == modules[port.source.filePath]
            }
            guard matches.count == 1, let declaration = matches.first else { continue }
            result.ports[i].destination = declaration.bridgeName
            result.ports[i].contractSource = declaration.source
            result.ports[i].request = type
        }
        result.scenario = OrganismScenarioSource.scan(documents, ports: result.ports, calls: calls)
        return result
    }

    private mutating func read(_ doc: Document) {
        for fn in doc.functions {
            let start = fn.sourceLocation.line - 1
            let stop = min(fn.sourceLocation.endLine ?? (start + 1), doc.code.count)
            guard start >= 0, start < stop else { continue }
            checks?.append(contentsOf: Self.checks(in: doc, entry: fn.sourceLocation, end: stop, id: fn.id))
            for offset in start..<stop where doc.code[offset].contains("return") {
                if doc.code[offset].contains(#/\breturn\b/#) {
                    returns[fn.id, default: []].append(doc.address(offset))
                }
            }
        }
        var service: String?
        var namespace = ""
        for (offset, code) in doc.code.enumerated() where !code.isEmpty && code.utf8.count <= 2048 {
            guard doc.lines.indices.contains(offset) else { continue }
            let site = doc.address(offset)
            if OrganismTextScan.containsAny(code, ["type ", "struct ", "protocol ", "interface ", "class ", "enum ", "message "]),
               let decl = declaration(doc, at: offset) { declarations.append(decl) }
            if doc.file.language == "protobuf" {
                if let package = code.firstMatch(of: #/\bpackage\s+([\w.]+)\s*;/#) { namespace = package.1 + "." }
                if let found = code.firstMatch(of: #/\bservice\s+(\w+)/#) { service = namespace + found.1 }
                if let service, let rpc = code.firstMatch(of: #/\brpc\s+(\w+)\s*\(\s*(stream\s+)?([.\w]+)\s*\)\s*returns\s*\(\s*(stream\s+)?([.\w]+)\s*\)/#) {
                    let pattern = rpc.2 == nil ? (rpc.4 == nil ? "Unary" : "Server stream") :
                        (rpc.4 == nil ? "Client stream" : "Bidirectional stream")
                    ports.append(Port(mechanism: "gRPC", operation: "Service signature", direction: "interface",
                                      source: site, destination: service + "/" + rpc.1, request: String(rpc.3),
                                      response: String(rpc.5), pattern: pattern))
                }
                if code.hasPrefix("}") { service = nil }
            } else if var port = Self.port(code, raw: doc.lines[offset], at: site) ??
                        Self.localPort(code, raw: doc.lines[offset], at: site) {
                if port.mechanism == "HTTP", let name = port.handler, doc.file.language == "typescript" {
                    let matches = doc.functions.filter { $0.name == name && $0.enclosingType == nil }
                    if matches.count == 1, let fn = matches.first, doc.code.indices.contains(fn.sourceLocation.line - 1),
                       let param = doc.code[fn.sourceLocation.line - 1].firstMatch(of: #/\(\s*\w+\s*:\s*(\w+)/#) {
                        port.inputType = String(param.1)
                    }
                }
                if port.inlineHandler == true {
                    port.handlerEndLine = Self.inlineEnd(doc, after: site.line)
                    checks?.append(contentsOf: Self.checks(in: doc, entry: site, end: port.handlerEndLine ?? site.line, id: nil))
                }
                if let argument = port.argument, doc.file.language == "typescript",
                   let function = doc.functions.first(where: {
                       $0.sourceLocation.line <= site.line && site.line <= ($0.sourceLocation.endLine ?? $0.sourceLocation.line)
                   }) {
                    let header = doc.code[function.sourceLocation.line - 1]
                    for pair in header.matches(of: #/(\w+)\s*:\s*(\w+)/#) where pair.1 == argument {
                        port.inputType = String(pair.2)
                    }
                }
                ports.append(port)
            }
        }
    }

    private func declaration(_ doc: Document, at index: Int) -> Declaration? {
        let line = doc.code[index]
        guard let match = line.firstMatch(of: #/^\s*(?:(?:public|internal|final|export|open|private|fileprivate|indirect|sealed)\s+)*(?:type\s+(\w+)\s+(struct|interface)|(struct|class|protocol|interface|enum|message)\s+(\w+))\b/#),
              let name = match.1 ?? match.4, let kind = match.2 ?? match.3 else { return nil }
        let hidden = line.contains("private ") || (doc.file.language == "go" && name.first?.isLowercase == true)
        var members: [Site] = []
        var bridgeName: String?
        if line.contains("{") {
            for offset in index..<min(doc.code.count, index + 160) {
                let row = doc.code[offset]
                let body = offset == index ? String(row.drop(while: { $0 != "{" }).dropFirst()) : row
                let member = body.prefix { $0 != "}" && $0 != "{" }.trimmingCharacters(in: .whitespaces)
                if doc.file.language == "swift", line.contains("BridgePayload"), member.contains("static let messageType"),
                   doc.lines.indices.contains(offset),
                   let value = doc.lines[offset].firstMatch(of: #/messageType\s*=\s*"([\w.-]+)"/#) {
                    bridgeName = String(value.1)
                } else if !member.isEmpty, member.count <= 180 {
                    members.append(Site(role: member, source: doc.address(offset)))
                }
                if body.contains("}") || body.contains("{") { break }
            }
        }
        return Declaration(name: String(name), kind: String(kind), source: doc.address(index), isPrivate: hidden,
                           members: members, bridgeName: bridgeName)
    }

    private mutating func link(_ doc: Document, names: [String: [Int]], modules: [String: String]) {
        // Match tokens only in code. Do not infer a declaration from a common spelling
        // in an unrelated package or choose one of several candidates.
        for (offset, line) in doc.code.enumerated() where !line.isEmpty && line.utf8.count <= 2048 {
            if OrganismTextScan.containsAny(line, ["import ", "require("]) { continue }
            let tokens = line.utf8.split { byte in
                !(byte == 95 || (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte))
            }
            var seen = Set<Int>()
            for token in tokens {
                let name = String(decoding: token, as: UTF8.self)
                guard let options = names[name] else { continue }
                let matching = options.filter { key in
                    let item = declarations[key]
                    guard let module = modules[item.source.filePath], doc.targets.contains(module) else { return false }
                    return !item.isPrivate || doc.file.moduleId == module
                }
                guard matching.count == 1, let id = matching.first, seen.insert(id).inserted,
                      declarations[id].source != doc.address(offset) else { continue }
                let role: String
                if line.contains("implements " + name) || line.contains(": " + name) &&
                    line.contains(#/\b(?:struct|class|extension|enum)\s+\w+\s*:/#) {
                    role = "Implements"
                } else if line.contains(name + "{") || line.contains(name + "(") || line.contains("-> " + name) {
                    role = "Produces"
                } else if line.contains("func ") || line.contains("function ") || line.contains("rpc ") {
                    role = "Signature"
                } else {
                    role = "References"
                }
                declarations[id].uses.append(Site(role: role, source: doc.address(offset)))
            }
        }
    }

    // Keep only an address with no credentials, path or query. The transport
    // index uses this same port when it can follow a connection variable.
    static func natsConnection(_ code: String, raw: String, at site: OrganismSourceLocation) -> Port? {
        guard code.contains(".Connect(") else { return nil }
        let broker = raw.firstMatch(of: #/\.Connect\(\s*"nats://([\w.-]+(?::\d+)?)"\s*[,)]/#)
        guard code.contains("nats.Connect(") || broker != nil else { return nil }
        var port = Port(mechanism: "NATS", operation: "Open bus connection", direction: "provider",
                        source: site, destination: broker.map { $0.1.lowercased() })
        let assignment = code.firstMatch(of: #/^\s*(?:var\s+)?(\w+)\s*(?:,\s*\w+\s*)?:?=\s*\w+\.Connect\(/#)
        port.binding = assignment.map { String($0.1) }
        return port
    }

    // Use the stripped line to gate each operation. Read only the routing token and
    // simple argument names from the original. Never persist headers, query or body text.
    private static func port(_ code: String, raw: String, at site: OrganismSourceLocation) -> Port? {
        guard code.utf8.contains(40), OrganismTextScan.containsAny(code, [
            "fetch(", "http.", "axios.", "app.", "router.", "mvBridge.", "messages.on", "messageHandlers.",
            "ipc.", "ipcMain.", "ipcRenderer.", "queue.", "sendToQueue(", ".consume(", "net.Dial(",
            "net.Listen(", "nats.Connect(", ".Invoke(", ".NewStream(", "grpc.", "res.json(", ".Encode(",
            ".json(", ".text(", ".Decode(", ".Connect(", "res.sendStatus(", "res.status("
        ]) else { return nil }
        func make(_ kind: String, _ op: String, _ direction: String, _ name: String? = nil) -> Port {
            Port(mechanism: kind, operation: op, direction: direction, source: site, destination: name)
        }
        let first = raw.firstMatch(of: #/(?:fetch|http\.(?:Get|Post|HandleFunc|Handle)|(?:axios|router|app)\.\w+|grpc\.Dial|mvBridge\.send|messages\.on|(?:ipcRenderer|ipcMain|ipc|queue|channel|ch)\.\w+)\(\s*["']([a-zA-Z0-9_./: -]+)(?:[?#][^"']*)?["']/#).map { String($0.1) }
        if let connection = natsConnection(code, raw: raw, at: site) { return connection }
        if code.contains("mvBridge.send(") { return make("Bridge", "Send", "outbound", first) }
        if code.contains("messages.on(") {
            var result = make("Bridge", "Register handler", "inbound", first)
            if let type = code.firstMatch(of: #/messages\.on\((?:\w+\.)*(\w+)\.self\)/#) {
                result.inputType = String(type.1)
            }
            if code.contains(#/messages\.on\([^)]*\)\s*\{/#) { result.inlineHandler = true }
            return result
        }
        if let m = code.firstMatch(of: #/messageHandlers\.(\w+)\.postMessage\(/#) {
            return make("Bridge", "Post message", "outbound", String(m.1))
        }
        if let match = code.firstMatch(of: #/\b(ipcRenderer|ipcMain|ipc|queue|channel|ch)\.(sendToQueue|consume|invoke|send|on|handle|enqueue|dequeue)\(/#) {
            let method = String(match.2)
            let kind = match.1.hasPrefix("ipc") ? "IPC" : "Queue"
            let input = ["consume", "on", "handle", "dequeue"].contains(method)
            var result = make(kind, method, input ? "inbound" : "outbound", first)
            if input {
                result.handler = code.firstMatch(of: #/\(\s*,\s*(\w+)\s*\)/#).map { String($0.1) }
            } else if kind == "IPC", let argument = code.firstMatch(of: #/\(\s*,\s*([\w.]+)\s*\)/#) {
                result.request = String(argument.1)
            }
            return result
        }
        if let socket = code.firstMatch(of: #/net\.(Dial|Listen)\(/#) {
            let path = raw.firstMatch(of: #/net\.\w+\(\s*"(unix|tcp|udp)"\s*,\s*"([\w./:-]+)"/#)
            return make("IPC", String(socket.1), socket.1 == "Dial" ? "outbound" : "inbound",
                        path.map { String($0.1) + " " + $0.2 })
        }
        if let call = code.firstMatch(of: #/\.(Invoke|NewStream)\(/#),
           let path = raw.firstMatch(of: #/"\/((?:\w+\.)*\w+\/\w+)"/#) {
            var result = make("gRPC", String(call.1), "outbound", String(path.1))
            result.pattern = call.1 == "Invoke" ? "Unary" : "Stream"
            return result
        }
        if code.contains("grpc.Dial(") { return make("gRPC", "Dial", "outbound", first) }
        if let status = code.firstMatch(of: #/res\.(sendStatus|status)\(([1-5]\d\d)\)(?:\.(json|send|end)\()?/#),
           status.1 == "sendStatus" || status.3 != nil {
            var result = make("HTTP", "Send status", "response")
            result.response = "HTTP " + status.2 + (status.3 == "json" ? " · JSON" : "")
            return result
        }
        if code.contains("res.json(") && !code.contains("res.json()") || code.contains("json.NewEncoder(") && code.contains(".Encode(") {
            var result = make("HTTP", "Encode JSON response", "response")
            result.response = code.firstMatch(of: #/(?:res\.json|\.Encode)\(\s*([\w.]+)\s*\)/#).map { "JSON · " + $0.1 } ?? "JSON"
            return result
        }
        let reader = code.firstMatch(of: #/(\w+)\.(?:json|text)\(\s*\)/#)
        if reader != nil || code.contains("res.Body).Decode(") {
            var result = make("HTTP", "Read response", "response")
            result.binding = reader.map { String($0.1) } ?? "res"
            let format = code.contains(".text(") ? "Text" : code.contains(".json(") ? "JSON" : "Decoded value"
            let value = code.firstMatch(of: #/(?:const|let|var)\s+(\w+(?:\s*:\s*\w+)?)\s*=/#)
            result.response = value.map { format + " · " + $0.1 } ?? format
            return result
        }
        let handler = code.contains("http.HandleFunc(") || code.contains("http.Handle(")
        let fetch = code.contains("fetch(")
        let method = code.firstMatch(of: #/\b(axios|app|router|http)\.(get|post|put|delete|patch|Get|Post)\(/#)
        guard handler || fetch || method != nil else { return nil }
        let inbound = handler || method?.1 == "app" || method?.1 == "router"
        var verb = method.map { $0.2.uppercased() } ?? "Method unknown"
        if fetch {
            verb = raw.firstMatch(of: #/method\s*:\s*["']([a-zA-Z]+)["']/#).map { $0.1.uppercased() } ??
                (raw.contains(",") ? "Method unknown" : "GET")
        }
        var route = first
        if handler, let parts = first?.split(separator: " "), parts.count == 2 {
            verb = String(parts[0])
            route = String(parts[1])
        }
        var result = make("HTTP", verb, inbound ? "inbound" : "outbound", route)
        if !inbound {
            result.binding = code.firstMatch(of: #/(\w+)(?:\s*,\s*\w+)?\s*:?=\s*(?:await\s+)?(?:fetch|http\.\w+|axios\.\w+)\(/#).map { String($0.1) }
        } else {
            result.handler = code.firstMatch(of: #/\(\s*,\s*(\w+)\s*\)/#).map { String($0.1) }
            if code.contains(#/\(\s*,\s*(?:async\s+)?(?:\([^)]*\)\s*=>|func\s*\([^)]*\))\s*\{\s*$/#) {
                result.inlineHandler = true
            }
        }
        if let arg = code.firstMatch(of: #/JSON\.stringify\(\s*(\w+)\s*\)/#) {
            result.argument = String(arg.1)
            result.request = "JSON.stringify(" + arg.1 + ")"
        }
        return result
    }
}
