import Foundation

/// What Go functions do as far as a straight reading shows: the calls they make and the package maps they write.
extension OrganismMessageCodeIndex {
    /// Only infer package ownership for unshadowed writes in a straight-line function.
    /// Avoid copying free-form literals or guessing order across branches and goroutines.
    func attachBehavior(to declarations: inout [OrganismFunction]) {
        let maps = packageMaps()
        for index in declarations.indices where declarations[index].language == "go" {
            let fn = declarations[index]
            let direct = calls(in: fn) + receiverCalls(in: fn)
            if !direct.isEmpty { declarations[index].directCalls = direct }
            guard let globals = maps[fn.moduleId], let params = parameters(of: fn) else { continue }
            let writes = mapWrites(in: fn, globals: globals, parameters: params)
            if !writes.isEmpty { declarations[index].mutations = writes }
        }
    }

    /// Package-level map variables by module and name, with every line that declares each.
    private func packageMaps() -> [String: [String: [OrganismSourceLocation]]] {
        var maps: [String: [String: [OrganismSourceLocation]]] = [:]
        for (module, members) in paths {
            for file in members {
                for map in mapDeclarations(in: file.filePath) {
                    maps[module, default: [:]][map.name, default: []].append(map.source)
                }
            }
        }
        return maps
    }

    private func mapDeclarations(in path: String) -> [(name: String, source: OrganismSourceLocation)] {
        var declarations: [(name: String, source: OrganismSourceLocation)] = []
        var depth = 0
        for (offset, line) in lines(path).enumerated() {
            if depth == 0, let match = line.firstMatch(of: #/^\s*var\s+(\w+)\s*(?:=\s*)?map\[/#) {
                declarations.append((String(match.1), .init(filePath: path, line: offset + 1)))
            }
            depth += Self.braceBalance(line)
        }
        return declarations
    }

    private func mapWrites(in fn: OrganismFunction, globals: [String: [OrganismSourceLocation]],
                           parameters params: [String: String]) -> [OrganismStateMutation] {
        let body = lines(fn.filePath), start = fn.sourceLocation.line
        let end = min(fn.sourceLocation.endLine ?? start, body.count)
        guard start < end else { return [] }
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
        return writes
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

    func calls(in handler: OrganismFunction) -> [OrganismMessageCode.Call] {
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
            let use = Self.use(of: call.2, message: &message)
            calls.append(.init(expression: expression, source: .init(filePath: handler.filePath, line: offset + 1),
                               functionId: target?.id, use: use,
                               candidateIds: matches.count > 1 ? matches.map(\.id) : nil))
        }
        return calls
    }

    /// What a call does with the received message. The message is followed only until a call uses it
    /// as anything but its data read as a string.
    private static func use(of argument: Substring, message: inout String?) -> OrganismMessageCode.Call.Use? {
        guard let name = message else { return nil }
        if argument == "string(\(name).Data)" { return .stringFromData }
        message = nil
        return argument == name ? .forwardMessage : nil
    }
}
