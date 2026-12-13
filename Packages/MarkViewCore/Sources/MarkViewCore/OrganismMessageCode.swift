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

    public struct Call: Codable, Hashable, Sendable {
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
    private let paths: [String: [OrganismFile]]
    private let functions: [String: [OrganismFunction]]
    private let methods: [String: [OrganismFunction]]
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

    private func lines(_ path: String) -> [String] {
        if let cached = code[path] { return cached }
        let stripped = StaticDependencyTracer.stripCommentsAndStrings(files[path] ?? "", language: .go)
        code[path] = stripped
        return stripped
    }

    private func module(_ qualifier: String?, in fileId: String, home: String) -> String? {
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
              }) else { return nil }
        let body = lines(file.filePath)
        let root = ref.1 ?? ref.2
        // Any potential local binding makes a package resolution unsafe,
        // including a parameter or short declaration in a nested block.
        let start = owner.sourceLocation.line - 1
        guard body.indices.contains(start), body[start].contains("{") else { return nil }
        for offset in start..<line where body.indices.contains(offset) && body[offset].contains(root) {
            let source = body[offset]
            guard source.utf8.count <= 2048 else { return nil }
            for binding in source.matches(of: #/\b(?:const|var|type)\s+([\w,\s]+)|(?:^|[;{])\s*([\w, \t]+)\s*:?=[^=]|\bfunc\b([^{]*)/#) {
                let names = binding.1 ?? binding.2 ?? binding.3 ?? ""
                if names.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "_" }).contains(root) { return nil }
            }
        }
        return match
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
        let path = fn.filePath, body = lines(path)
        guard fn.sourceLocation.line <= end else { return nil }
        if connectionSites[path] == nil {
            let raw = RevisionFileContent.normalizedLines(files[path] ?? "")
            var ports: [Int: OrganismSystemSites.Port] = [:]
            for index in body.indices where body[index].contains(".Connect(") && raw.indices.contains(index) {
                ports[index] = OrganismSystemSites.natsConnection(body[index], raw: raw[index], at: .init(filePath: path, line: index + 1))
            }
            connectionSites[path] = ports
        }
        let ports = connectionSites[path] ?? [:]
        var connection: OrganismSystemSites.Port?
        var rebound = false
        var depth = 0
        for offset in fn.sourceLocation.line..<end {
            let row = body[offset]
            if row.contains(receiver) {
                if let port = ports[offset], port.binding == receiver {
                    rebound = true
                    connection = depth == 0 ? port : nil
                } else if let binding = row.firstMatch(of: #/(?:^|[;{])\s*([\w, \t]+)(?:\s*:?=[^=]|\s*$)/#),
                          binding.1.split(whereSeparator: { $0 == "," || $0.isWhitespace }).contains(Substring(receiver)) {
                    rebound = true
                    connection = nil
                }
            }
            for character in row where character == "{" || character == "}" { depth += character == "{" ? 1 : -1 }
        }
        if rebound || !followArgument { return connection }
        return forwardedConnection(receiver, to: fn)
    }

    // A private helper such as submit(nc, order) may receive the connection
    // from its only caller. Stop at a second use, escape or indirect call.
    private func forwardedConnection(_ receiver: String, to fn: OrganismFunction) -> OrganismSystemSites.Port? {
        guard fn.enclosingType == nil, fn.name.first?.isLowercase == true,
              parameters(of: fn)?[receiver] != nil,
              let first = lines(fn.filePath)[fn.sourceLocation.line - 1].firstMatch(of: #/\(\s*(\w+)\s+/#),
              first.1 == receiver else { return nil }
        var call: (String, OrganismFunction, Int)?
        for file in paths[fn.moduleId] ?? [] {
            for (offset, row) in lines(file.filePath).enumerated() where row.contains(fn.name) {
                if file.id == fn.fileId && offset + 1 == fn.sourceLocation.line { continue }
                guard row.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "_" }).contains(Substring(fn.name)) else { continue }
                guard call == nil, let use = row.wholeMatch(of: #/\s*(\w+)\(\s*(\w+)\s*(?:,.*)?\)\s*/#),
                      use.1 == fn.name, let caller = methods[fn.moduleId]?.first(where: {
                          $0.fileId == file.id && $0.sourceLocation.line <= offset && offset < ($0.sourceLocation.endLine ?? 0)
                      }) else { return nil }
                call = (String(use.2), caller, offset)
            }
        }
        guard let (argument, caller, offset) = call else { return nil }
        return connection(argument, in: caller, before: offset, followArgument: false)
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
        var argument = match.3.trimmingCharacters(in: .whitespaces)
        if match.1 == "Subscribe" || match.1 == "QueueSubscribe" {
            result.independentSubscription = match.1 == "Subscribe"
            if match.1 == "QueueSubscribe" {
                let parts = argument.split(separator: ",", maxSplits: 1)
                guard parts.count == 2 else { return result }
                if let group = parts[0].wholeMatch(of: #/\s*"([\w.-]+)"\s*/#) { result.queueGroup = String(group.1) }
                argument = parts[1].trimmingCharacters(in: .whitespaces)
            }
            result.callback = argument
            let matches = candidates(argument, fileId: site.fileId, home: site.moduleId)
            if matches.count > 1 { result.handlerCandidateIds = matches.map(\.id) }
            if matches.count == 1, let handler = matches.first {
                result.handlerId = handler.id
                result.calls = calls(in: handler)
            }
        } else {
            if match.1 == "Request" { argument = String(argument.prefix { $0 != "," }) }
            result.payload = argument
            guard let fn = functions[site.moduleId]?.first(where: { $0.id == site.functionId }),
                  let parameters = parameters(of: fn), fn.sourceLocation.line <= offset,
                  body[fn.sourceLocation.line..<offset].allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty })
            else { return result }
            if let selector = argument.wholeMatch(of: #/\[\]byte\(\s*(\w+)\.(\w+)\s*\)/#) {
                let variable = String(selector.1)
                if let type = parameters[variable] {
                    result.projection = projection(type: type, parameter: variable, field: String(selector.2), in: fn)
                }
            } else if let parameter = parameters.keys.first, parameters.count == 1, argument == parameter + ".Data" {
                result.sendsParameterData = true
            }
        }
        return result
    }

    private func parameters(of function: OrganismFunction) -> [String: String]? {
        let source = lines(function.filePath), start = function.sourceLocation.line - 1
        guard source.indices.contains(start),
              let header = source[start].wholeMatch(of: #/\s*func\s+\w+\s*\(([^()]*)\)\s*\{\s*/#) else { return nil }
        var result: [String: String] = [:]
        for part in header.1.split(separator: ",") {
            guard let p = part.wholeMatch(of: #/\s*(\w+)\s+\*?([\w.]+)\s*/#) else { return nil }
            result[String(p.1)] = String(p.2)
        }
        return result
    }

    /// Only infer package ownership for unshadowed writes in a straight-line function.
    /// Avoid copying free-form literals or guessing order across branches and goroutines.
    func attachBehavior(to declarations: inout [OrganismFunction]) {
        var maps: [String: [String: [OrganismSourceLocation]]] = [:]
        for (module, members) in paths {
            for file in members {
                var depth = 0
                for (offset, line) in lines(file.filePath).enumerated() {
                    if depth == 0, let match = line.firstMatch(of: #/^\s*var\s+(\w+)\s*(?:=\s*)?map\[/#) {
                        maps[module, default: [:]][String(match.1), default: []].append(
                            .init(filePath: file.filePath, line: offset + 1)
                        )
                    }
                    for char in line where char == "{" || char == "}" { depth += char == "{" ? 1 : -1 }
                }
            }
        }
        for index in declarations.indices where declarations[index].language == "go" {
            let fn = declarations[index]
            let direct = calls(in: fn) + receiverCalls(in: fn)
            if !direct.isEmpty { declarations[index].directCalls = direct }
            guard let globals = maps[fn.moduleId], let params = parameters(of: fn) else { continue }
            let body = lines(fn.filePath), start = fn.sourceLocation.line
            let end = min(fn.sourceLocation.endLine ?? start, body.count)
            guard start < end else { continue }
            var writes: [OrganismStateMutation] = []
            for offset in start..<end {
                let text = body[offset].trimmingCharacters(in: .whitespaces)
                if text.isEmpty { continue }
                guard let change = text.wholeMatch(of: #/(\w+)\[(\w+)\]\s*(?:\+\+|--|(?:\+|-)?=\s*\w+)/#),
                      let sites = globals[String(change.1)], sites.count == 1, let declaration = sites.first,
                      params[String(change.1)] == nil, params[String(change.2)] != nil else { break }
                writes.append(.init(name: String(change.1), declaration: declaration, expression: text,
                                    source: .init(filePath: fn.filePath, line: offset + 1)))
            }
            if !writes.isEmpty { declarations[index].mutations = writes }
        }
    }

    // An import alone is not a call. Resolve the short declaration followed by
    // a call on that concrete receiver, stopping at any intervening statement.
    private func receiverCalls(in fn: OrganismFunction) -> [OrganismMessageCode.Call] {
        let body = lines(fn.filePath), start = fn.sourceLocation.line
        let stop = min(fn.sourceLocation.endLine ?? start, body.count)
        guard start < stop else { return [] }
        var result: [OrganismMessageCode.Call] = []
        for offset in start..<stop where body[offset].contains(":=") && offset + 1 < stop {
            guard let value = body[offset].wholeMatch(of: #/\s*(\w+)\s*:=\s*&?(\w+)\.(\w+)\{\}\s*/#),
                  let id = module(String(value.2), in: fn.fileId, home: fn.moduleId),
                  let call = body[offset + 1].wholeMatch(of: #/\s*(?:return\s+)?(\w+)\.(\w+)\(([^()]*)\)\s*/#),
                  value.1 == call.1 else { continue }
            let matches = (methods[id] ?? []).filter { target in
                guard target.name == call.2 else { return false }
                let source = lines(target.filePath), index = target.sourceLocation.line - 1
                guard source.indices.contains(index),
                      let signature = source[index].firstMatch(of: #/^\s*func\s*\(\s*\w+\s+\*?(\w+)\s*\)/#) else { return false }
                return signature.1 == value.3
            }
            guard matches.count == 1 else { continue }
            result.append(.init(expression: "\(call.1).\(call.2)(\(call.3))",
                                source: .init(filePath: fn.filePath, line: offset + 2),
                                functionId: matches[0].id, use: nil))
        }
        return result
    }

    private func calls(in handler: OrganismFunction) -> [OrganismMessageCode.Call] {
        let body = lines(handler.filePath)
        let start = handler.sourceLocation.line, end = min(handler.sourceLocation.endLine ?? start, body.count)
        guard start < end else { return [] }
        let params = parameters(of: handler)
        var message = params?.count == 1 ? params?.keys.first : nil
        var calls: [OrganismMessageCode.Call] = []
        for offset in start..<end {
            let expression = body[offset].trimmingCharacters(in: .whitespaces)
            if expression.isEmpty { continue }
            guard expression.utf8.count <= 256,
                  let call = expression.wholeMatch(of: #/(\w+(?:\.\w+)?)\(\s*(.*?)\s*\)/#) else { break }
            let matches = candidates(String(call.1), fileId: handler.fileId, home: handler.moduleId)
            let target = matches.count == 1 ? matches.first : nil
            var use: OrganismMessageCode.Call.Use?
            if let name = message {
                if call.2 == "string(\(name).Data)" { use = .stringFromData }
                else {
                    if call.2 == name { use = .forwardMessage }
                    message = nil
                }
            }
            calls.append(.init(expression: expression, source: .init(filePath: handler.filePath, line: offset + 1),
                               functionId: target?.id, use: use,
                               candidateIds: matches.count > 1 ? matches.map(\.id) : nil))
        }
        return calls
    }

    private func projection(type: String, parameter: String, field: String, in fn: OrganismFunction) -> OrganismMessageCode.Projection? {
        let parts = type.split(separator: ".").map(String.init)
        guard let name = parts.last, parts.count <= 2,
              let package = module(parts.count == 2 ? parts.first : nil, in: fn.fileId, home: fn.moduleId) else { return nil }
        var found: OrganismMessageCode.Projection?
        for file in paths[package] ?? [] {
            let body = lines(file.filePath)
            for (index, line) in body.enumerated() where line.contains(name) {
                guard let decl = line.wholeMatch(of: #/\s*type\s+(\w+)\s+struct\s*\{\s*/#), decl.1 == name else { continue }
                if found != nil { return nil }
                var fields: [OrganismMessageCode.Field] = []
                for offset in (index + 1)..<body.count {
                    let text = body[offset].trimmingCharacters(in: .whitespaces)
                    if text == "}" { break }
                    if text.isEmpty { continue }
                    guard let member = text.wholeMatch(of: #/(\w+)\s+([\w.]+)/#) else { return nil }
                    fields.append(.init(name: String(member.1), type: String(member.2),
                                        source: .init(filePath: file.filePath, line: offset + 1)))
                }
                guard fields.contains(where: { $0.name == field && $0.type == "string" }) else { return nil }
                found = .init(parameter: parameter, type: type, declaration: .init(filePath: file.filePath, line: index + 1),
                              fields: fields, sentField: field)
            }
        }
        return found
    }
}
