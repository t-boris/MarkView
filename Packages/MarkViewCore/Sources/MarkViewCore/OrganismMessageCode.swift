import Foundation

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
    }

    public var subjectDefinition: OrganismSourceLocation?
    public var subjectExpression: String?
    public var payload: String?
    public var projection: Projection?
    public var sendsParameterData: Bool?
    public var callback: String?
    public var handlerId: String?
    public var calls: [Call]?
}

/// Narrow source analysis for Go message sites. Resolve only unique package functions and imports
/// confirmed by the model. Stop propagating arguments at the first unsupported statement.
final class OrganismMessageCodeIndex {
    private let files: [String: String]
    private let paths: [String: [OrganismFile]]
    private let functions: [String: [OrganismFunction]]
    private let imports: [String: [OrganismFileDependency]]
    private var code: [String: [String]] = [:]

    init(model: OrganismProgramModel, files: [String: String]) {
        self.files = files
        paths = Dictionary(grouping: model.files.filter { $0.language == "go" }, by: \.moduleId)
        functions = Dictionary(grouping: model.functions.filter { $0.language == "go" && $0.enclosingType == nil }, by: \.moduleId)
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

    private func resolve(_ name: String, fileId: String, home: String) -> OrganismFunction? {
        let parts = name.split(separator: ".").map(String.init)
        guard let last = parts.last, parts.count <= 2,
              let id = module(parts.count == 2 ? parts.first : nil, in: fileId, home: home) else { return nil }
        let candidates = functions[id]?.filter { $0.name == last } ?? []
        return candidates.count == 1 ? candidates.first : nil
    }

    func evidence(for site: OrganismMessageEndpoint, symbol: OrganismMessagingAnalyzer.SubjectSymbol?) -> OrganismMessageCode? {
        var result = OrganismMessageCode()
        result.subjectDefinition = symbol.map { OrganismSourceLocation(filePath: $0.filePath, line: $0.line) }
        guard site.filePath.hasSuffix(".go") else { return symbol == nil ? nil : result }
        let body = lines(site.filePath)
        let offset = site.line - 1
        guard body.indices.contains(offset), body[offset].contains("."),
              let match = site.snippet.wholeMatch(of: #/[\w.]+\.(Publish|Subscribe)\(\s*([^,]+),\s*([^,]+)\)\s*(?://.*)?/#)
        else { return result }
        result.subjectExpression = match.2.trimmingCharacters(in: .whitespaces)
        let argument = match.3.trimmingCharacters(in: .whitespaces)
        if match.1 == "Subscribe" {
            result.callback = argument
            if let handler = resolve(argument, fileId: site.fileId, home: site.moduleId) {
                result.handlerId = handler.id
                result.calls = calls(in: handler)
            }
        } else {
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
            let target = resolve(String(call.1), fileId: handler.fileId, home: handler.moduleId)
            var use: OrganismMessageCode.Call.Use?
            if let name = message {
                if call.2 == "string(\(name).Data)" { use = .stringFromData }
                else {
                    if call.2 == name { use = .forwardMessage }
                    message = nil
                }
            }
            calls.append(.init(expression: expression, source: .init(filePath: handler.filePath, line: offset + 1),
                               functionId: target?.id, use: use))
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
