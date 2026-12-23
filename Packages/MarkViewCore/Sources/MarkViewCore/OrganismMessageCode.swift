import Foundation

/// A supported write to a package map, with both the storage declaration and the operation.
public struct OrganismStateMutation: Codable, Hashable, Sendable {
    public let name: String
    public let declaration: OrganismSourceLocation
    public let expression: String
    public let source: OrganismSourceLocation
}

/// Line evidence in the enclosing snapshot. A registration and its callback are distinct sites.
/// Older snapshots contain only the endpoint and its snippet.
public struct OrganismMessageCode: Codable, Hashable, Sendable {
    /// One field of a message struct, with the line that declares it.
    public struct Field: Codable, Hashable, Sendable {
        public let name: String
        public let type: String
        public let source: OrganismSourceLocation
    }

    /// A direct conversion of one field of a function parameter to bytes.
    public struct Projection: Codable, Hashable, Sendable {
        public let parameter: String
        public let type: String
        public let declaration: OrganismSourceLocation
        public let fields: [Field]
        public let sentField: String
    }

    /// A call made from a message handler or a function, resolved to its target when that is unique.
    public struct Call: Codable, Hashable, Sendable {
        /// What the call does with the message the handler received.
        public enum Use: String, Codable, Sendable { case stringFromData, forwardMessage }
        public let expression: String
        public let source: OrganismSourceLocation
        public let functionId: String?
        public let use: Use?
        public var candidateIds: [String]?
    }

    public var subjectDefinition: OrganismSourceLocation?
    public var subjectExpression: String?
    public var connection: OrganismSourceLocation?
    public var broker: String?
    public var payload: String?
    public var projection: Projection?
    public var sendsParameterData: Bool?
    public var callback: String?
    public var queueGroup: String?
    public var independentSubscription: Bool?
    public var handlerId: String?
    public var handlerCandidateIds: [String]?
    public var calls: [Call]?
}

/// Narrow source analysis for Go message sites. Resolve only unique package functions and imports
/// confirmed by the model. Stop propagating arguments at the first unsupported statement.
final class OrganismMessageCodeIndex {
    private let files: [String: String]
    let paths: [String: [OrganismFile]]
    let functions: [String: [OrganismFunction]]
    let methods: [String: [OrganismFunction]]
    private let imports: [String: [OrganismFileDependency]]
    private var code: [String: [String]] = [:]
    private var connectionSites: [String: [Int: OrganismSystemSites.Port]] = [:]

    init(model: OrganismProgramModel, files: [String: String]) {
        self.files = files
        paths = Dictionary(grouping: model.files.filter { $0.language == "go" }, by: \.moduleId)
        functions = Dictionary(grouping: model.functions.filter { $0.language == "go" && $0.enclosingType == nil }, by: \.moduleId)
        methods = Dictionary(grouping: model.functions.filter { $0.language == "go" }, by: \.moduleId)
        imports = Dictionary(grouping: model.fileDependencies.filter { $0.confidence == .confirmed }, by: \.sourceFileId)
    }

    func lines(_ path: String) -> [String] {
        if let cached = code[path] { return cached }
        let stripped = StaticDependencyTracer.stripCommentsAndStrings(files[path] ?? "", language: .go)
        code[path] = stripped
        return stripped
    }

    func module(_ qualifier: String?, in fileId: String, home: String) -> String? {
        guard let qualifier else { return home }
        var matches = Set<String>()
        for edge in imports[fileId] ?? [] {
            for evidence in edge.evidence {
                guard let spec = evidence.snippet.firstMatch(of: #/^\s*(?:import\s+)?(?:(\w+)\s+)?"([^"]+)"/#) else { continue }
                if (spec.1 ?? spec.2.split(separator: "/").last ?? "") == qualifier { matches.insert(edge.targetModuleId) }
            }
        }
        return matches.count == 1 ? matches.first : nil
    }

    func candidates(_ name: String, fileId: String, home: String) -> [OrganismFunction] {
        let parts = name.split(separator: ".").map(String.init)
        guard let last = parts.last, parts.count <= 2,
              let id = module(parts.count == 2 ? parts.first : nil, in: fileId, home: home) else { return [] }
        return functions[id]?.filter { $0.name == last } ?? []
    }

    // Resolve the complete expression, including the qualifier. The same
    // spelling in a different package is not a fallback for a missing import.
    func subject(
        _ expression: String, file: OrganismFile, line: Int,
        symbols: [String: [OrganismMessagingAnalyzer.SubjectSymbol]]
    ) -> OrganismMessagingAnalyzer.SubjectSymbol? {
        guard let ref = expression.wholeMatch(of: #/(?:(\w+)\.)?(\w+)(\([^()]*\))?/#),
              let declarations = symbols[String(ref.2)],
              let target = module(ref.1.map(String.init), in: file.id, home: file.moduleId),
              ref.1 == nil || ref.2.first?.isUppercase == true else { return nil }
        let matches = declarations.filter { $0.moduleId == target && $0.filePath.hasSuffix(".go") }
        guard matches.count == 1, let match = matches.first, match.helper == (ref.3 != nil),
              let owner = methods[file.moduleId]?.first(where: {
                  $0.filePath == file.filePath && $0.sourceLocation.line <= line && line <= ($0.sourceLocation.endLine ?? $0.sourceLocation.line)
              }),
              isUnbound(ref.1 ?? ref.2, in: owner, through: line) else { return nil }
        return match
    }

    // Any potential local binding makes a package resolution unsafe,
    // including a parameter or short declaration in a nested block.
    private func isUnbound(_ name: Substring, in owner: OrganismFunction, through line: Int) -> Bool {
        let body = lines(owner.filePath)
        let start = owner.sourceLocation.line - 1
        guard body.indices.contains(start), body[start].contains("{") else { return false }
        for offset in start..<line where body.indices.contains(offset) && body[offset].contains(name) {
            let source = body[offset]
            guard source.utf8.count <= 2048 else { return false }
            for binding in source.matches(of: #/\b(?:const|var|type)\s+([\w,\s]+)|(?:^|[;\x7B])\s*([\w, \t]+)\s*:?=[^=]|\bfunc\b([^\x7B]*)/#) {
                let names = binding.1 ?? binding.2 ?? binding.3 ?? ""
                if Self.words(names).contains(name) { return false }
            }
        }
        return true
    }

    private static func words(_ text: Substring) -> [Substring] {
        text.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "_" })
    }

    static func braceBalance(_ row: String) -> Int {
        row.reduce(0) { $1 == "{" ? $0 + 1 : $1 == "}" ? $0 - 1 : $0 }
    }

    private func connection(for site: OrganismMessageEndpoint) -> OrganismSystemSites.Port? {
        let path = site.filePath, body = lines(path), end = site.line - 1
        guard body.indices.contains(end),
              let receiver = body[end].firstMatch(of: #/(?:^|[^\w.])(\w+)\.(?:Publish|Subscribe|QueueSubscribe|Request)\(/#)?.1,
              let fn = methods[site.moduleId]?.first(where: { $0.id == site.functionId }) else { return nil }
        return connection(String(receiver), in: fn, before: end, followArgument: true)
    }

    // Associate a simple receiver with its own last assignment. A rebinding or
    // control-flow ambiguity must not inherit a previous broker address.
    private func connection(_ receiver: String, in fn: OrganismFunction, before end: Int,
                            followArgument: Bool) -> OrganismSystemSites.Port? {
        guard fn.sourceLocation.line <= end else { return nil }
        let body = lines(fn.filePath), ports = connectionPorts(in: fn.filePath)
        var connection: OrganismSystemSites.Port?
        var rebound = false
        var depth = 0
        for offset in fn.sourceLocation.line..<end {
            let row = body[offset]
            if let rebinding = rebinding(of: receiver, in: row, connecting: ports[offset]) {
                rebound = true
                connection = depth == 0 ? rebinding.port : nil
            }
            depth += Self.braceBalance(row)
        }
        if rebound || !followArgument { return connection }
        return forwardedConnection(receiver, to: fn)
    }

    private func connectionPorts(in path: String) -> [Int: OrganismSystemSites.Port] {
        if let cached = connectionSites[path] { return cached }
        let body = lines(path)
        let raw = RevisionFileContent.normalizedLines(files[path] ?? "")
        var ports: [Int: OrganismSystemSites.Port] = [:]
        for index in body.indices where body[index].contains(".Connect(") && raw.indices.contains(index) {
            ports[index] = OrganismSystemSites.natsConnection(body[index], raw: raw[index], at: .init(filePath: path, line: index + 1))
        }
        connectionSites[path] = ports
        return ports
    }

    /// A row that gives the receiver a new value; `port` is nil when that value is not a known connection.
    private struct Rebinding {
        let port: OrganismSystemSites.Port?
    }

    private func rebinding(of receiver: String, in row: String, connecting port: OrganismSystemSites.Port?) -> Rebinding? {
        guard row.contains(receiver) else { return nil }
        if let port, port.binding == receiver { return Rebinding(port: port) }
        guard let binding = row.firstMatch(of: #/(?:^|[;\x7B])\s*([\w, \t]+)(?:\s*:?=[^=]|\s*$)/#),
              binding.1.split(whereSeparator: { $0 == "," || $0.isWhitespace }).contains(Substring(receiver)) else { return nil }
        return Rebinding(port: nil)
    }

    // A private helper such as submit(nc, order) may receive the connection
    // from its only caller. Stop at a second use, escape or indirect call.
    private func forwardedConnection(_ receiver: String, to fn: OrganismFunction) -> OrganismSystemSites.Port? {
        guard fn.enclosingType == nil, fn.name.first?.isLowercase == true,
              parameters(of: fn)?[receiver] != nil,
              let first = lines(fn.filePath)[fn.sourceLocation.line - 1].firstMatch(of: #/\(\s*(\w+)\s+/#),
              first.1 == receiver, let call = soleCall(to: fn) else { return nil }
        return connection(call.argument, in: call.caller, before: call.offset, followArgument: false)
    }

    private struct ForwardingCall {
        let argument: String
        let caller: OrganismFunction
        let offset: Int
    }

    private func soleCall(to fn: OrganismFunction) -> ForwardingCall? {
        var call: ForwardingCall?
        for file in paths[fn.moduleId] ?? [] {
            for (offset, row) in lines(file.filePath).enumerated() where row.contains(fn.name) {
                if file.id == fn.fileId && offset + 1 == fn.sourceLocation.line { continue }
                guard Self.words(row[...]).contains(Substring(fn.name)) else { continue }
                guard call == nil, let use = row.wholeMatch(of: #/\s*(\w+)\(\s*(\w+)\s*(?:,.*)?\)\s*/#),
                      use.1 == fn.name, let caller = methods[fn.moduleId]?.first(where: {
                          $0.fileId == file.id && $0.sourceLocation.line <= offset && offset < ($0.sourceLocation.endLine ?? 0)
                      }) else { return nil }
                call = ForwardingCall(argument: String(use.2), caller: caller, offset: offset)
            }
        }
        return call
    }

    func evidence(for site: OrganismMessageEndpoint, symbol: OrganismMessagingAnalyzer.SubjectSymbol?) -> OrganismMessageCode? {
        var result = OrganismMessageCode()
        result.subjectDefinition = symbol.map { OrganismSourceLocation(filePath: $0.filePath, line: $0.line) }
        guard site.filePath.hasSuffix(".go") else { return symbol == nil ? nil : result }
        let body = lines(site.filePath)
        let offset = site.line - 1
        if let port = connection(for: site) {
            result.connection = port.source
            result.broker = port.destination
        }
        guard body.indices.contains(offset), body[offset].contains("."),
              let match = site.snippet.firstMatch(of: #/\.(Publish|Subscribe|QueueSubscribe|Request)\(\s*([^,]+),\s*(.+)\)\s*(?://.*)?$/#)
        else { return result }
        result.subjectExpression = match.2.trimmingCharacters(in: .whitespaces)
        let argument = match.3.trimmingCharacters(in: .whitespaces)
        if match.1 == "Subscribe" || match.1 == "QueueSubscribe" {
            addSubscription(argument, queued: match.1 == "QueueSubscribe", at: site, to: &result)
        } else {
            addPublication(argument, isRequest: match.1 == "Request", at: site, to: &result)
        }
        return result
    }

    private func addSubscription(_ arguments: String, queued: Bool, at site: OrganismMessageEndpoint,
                                 to result: inout OrganismMessageCode) {
        var callback = arguments
        result.independentSubscription = !queued
        if queued {
            let parts = arguments.split(separator: ",", maxSplits: 1)
            guard parts.count == 2 else { return }
            if let group = parts[0].wholeMatch(of: #/\s*"([\w.-]+)"\s*/#) { result.queueGroup = String(group.1) }
            callback = parts[1].trimmingCharacters(in: .whitespaces)
        }
        result.callback = callback
        let matches = candidates(callback, fileId: site.fileId, home: site.moduleId)
        if matches.count > 1 { result.handlerCandidateIds = matches.map(\.id) }
        if matches.count == 1, let handler = matches.first {
            result.handlerId = handler.id
            result.calls = calls(in: handler)
        }
    }

    private func addPublication(_ arguments: String, isRequest: Bool, at site: OrganismMessageEndpoint,
                                to result: inout OrganismMessageCode) {
        let payload = isRequest ? String(arguments.prefix { $0 != "," }) : arguments
        result.payload = payload
        let body = lines(site.filePath), offset = site.line - 1
        guard let fn = functions[site.moduleId]?.first(where: { $0.id == site.functionId }),
              let parameters = parameters(of: fn), fn.sourceLocation.line <= offset,
              body[fn.sourceLocation.line..<offset].allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty })
        else { return }
        if let selector = payload.wholeMatch(of: #/\[\]byte\(\s*(\w+)\.(\w+)\s*\)/#) {
            let variable = String(selector.1)
            if let type = parameters[variable] {
                result.projection = projection(type: type, parameter: variable, field: String(selector.2), in: fn)
            }
        } else if let parameter = parameters.keys.first, parameters.count == 1, payload == parameter + ".Data" {
            result.sendsParameterData = true
        }
    }

    func parameters(of function: OrganismFunction) -> [String: String]? {
        let source = lines(function.filePath), start = function.sourceLocation.line - 1
        guard source.indices.contains(start),
              let header = source[start].wholeMatch(of: #/\s*func\s+\w+\s*\(([^()]*)\)\s*\x7B\s*/#) else { return nil }
        var result: [String: String] = [:]
        for part in header.1.split(separator: ",") {
            guard let p = part.wholeMatch(of: #/\s*(\w+)\s+\*?([\w.]+)\s*/#) else { return nil }
            result[String(p.1)] = String(p.2)
        }
        return result
    }

    private func projection(type: String, parameter: String, field: String, in fn: OrganismFunction) -> OrganismMessageCode.Projection? {
        let parts = type.split(separator: ".").map(String.init)
        guard let name = parts.last, parts.count <= 2,
              let package = module(parts.count == 2 ? parts.first : nil, in: fn.fileId, home: fn.moduleId) else { return nil }
        var found: OrganismMessageCode.Projection?
        for file in paths[package] ?? [] {
            let body = lines(file.filePath)
            for (index, line) in body.enumerated() where line.contains(name) {
                guard let decl = line.wholeMatch(of: #/\s*type\s+(\w+)\s+struct\s*\x7B\s*/#), decl.1 == name else { continue }
                if found != nil { return nil }
                guard let fields = structFields(of: file.filePath, after: index),
                      fields.contains(where: { $0.name == field && $0.type == "string" }) else { return nil }
                found = .init(parameter: parameter, type: type, declaration: .init(filePath: file.filePath, line: index + 1),
                              fields: fields, sentField: field)
            }
        }
        return found
    }

    /// The plain fields of the struct declared at `index`; nil when a member is anything else.
    private func structFields(of path: String, after index: Int) -> [OrganismMessageCode.Field]? {
        let body = lines(path)
        var fields: [OrganismMessageCode.Field] = []
        for offset in (index + 1)..<body.count {
            let text = body[offset].trimmingCharacters(in: .whitespaces)
            if text == "}" { break }
            if text.isEmpty { continue }
            guard let member = text.wholeMatch(of: #/(\w+)\s+([\w.]+)/#) else { return nil }
            fields.append(.init(name: String(member.1), type: String(member.2),
                                source: .init(filePath: path, line: offset + 1)))
        }
        return fields
    }
}
