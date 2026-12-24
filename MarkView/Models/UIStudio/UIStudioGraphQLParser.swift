import Foundation

/// A GraphQL document reader: executable definitions only (operations and fragments), bounded in size and depth.
enum StudioGraphQLParser {
    static let maxLength = 100_000
    static let maxDepth = 40
    static let maxTokens = 50_000

    struct Failure: Error, Equatable {
        var message: String
        var code: String? = nil
    }

    enum Token: Equatable {
        case punctuator(Character)
        case spread
        case name(String)
        case number(Double)
        case string(String)
    }

    static func parse(_ text: String) throws -> StudioGraphQLDocument {
        var cursor = Cursor(tokens: try tokens(text))
        var operations: [StudioGraphQLDefinition] = []
        var fragments: [String: [StudioGraphQLSelection]] = [:]
        while let token = cursor.peek {
            switch token {
            case .punctuator("{"):
                operations.append(StudioGraphQLDefinition(kind: .query, name: nil, defaults: [:], selections: try selectionSet(&cursor)))
            case .name("query"), .name("mutation"), .name("subscription"):
                operations.append(try operationDefinition(&cursor))
            case .name("fragment"):
                let fragment = try fragmentDefinition(&cursor)
                fragments[fragment.name] = fragment.selections
            default:
                throw Failure(message: "Syntax Error: unexpected \(describe(token))")
            }
        }
        guard !operations.isEmpty else { throw Failure(message: "The document has no operation") }
        return StudioGraphQLDocument(operations: operations, fragments: fragments)
    }

    /// `query Name($id: ID = 1) @directive { … }`, from its keyword on.
    private static func operationDefinition(_ cursor: inout Cursor) throws -> StudioGraphQLDefinition {
        guard case .name(let word) = try cursor.next(), let kind = StudioGraphQLOperation.Kind(rawValue: word) else {
            throw Failure(message: "Unknown operation")
        }
        var name: String?
        if case .name(let given)? = cursor.peek { name = given; cursor.index += 1 }
        let defaults = try variableDefaults(&cursor)
        _ = try directives(&cursor)
        return StudioGraphQLDefinition(kind: kind, name: name, defaults: defaults, selections: try selectionSet(&cursor))
    }

    /// The default values of the declared variables; empty without a declaration.
    private static func variableDefaults(_ cursor: inout Cursor) throws -> [String: StudioGraphQLValue] {
        var defaults: [String: StudioGraphQLValue] = [:]
        guard cursor.take("(") else { return defaults }
        while !cursor.take(")") {
            try cursor.expect("$")
            let variable = try cursor.name()
            try cursor.expect(":")
            try skipType(&cursor)
            if cursor.take("=") { defaults[variable] = try value(&cursor) }
            _ = try directives(&cursor)
        }
        return defaults
    }

    private static func fragmentDefinition(_ cursor: inout Cursor) throws -> (name: String, selections: [StudioGraphQLSelection]) {
        cursor.index += 1
        let name = try cursor.name()
        guard name != "on", cursor.take(name: "on") else { throw Failure(message: "A fragment needs a name and a type condition") }
        _ = try cursor.name()
        _ = try directives(&cursor)
        return (name, try selectionSet(&cursor))
    }

    private struct Cursor {
        let tokens: [Token]
        var index = 0
        var depth = 0

        var peek: Token? { index < tokens.count ? tokens[index] : nil }

        mutating func next() throws -> Token {
            guard index < tokens.count else { throw Failure(message: "Syntax Error: unexpected end of the document") }
            index += 1
            return tokens[index - 1]
        }

        mutating func take(_ character: Character) -> Bool {
            guard peek == .punctuator(character) else { return false }
            index += 1
            return true
        }

        mutating func take(name: String) -> Bool {
            guard peek == .name(name) else { return false }
            index += 1
            return true
        }

        mutating func expect(_ character: Character) throws {
            guard take(character) else {
                throw Failure(message: "Syntax Error: expected \(character), found \(peek.map(StudioGraphQLParser.describe) ?? "the end")")
            }
        }

        mutating func name() throws -> String {
            guard case .name(let name) = try next() else { throw Failure(message: "Syntax Error: expected a name") }
            return name
        }

        mutating func enter() throws {
            depth += 1
            if depth > StudioGraphQLParser.maxDepth { throw Failure(message: "The document is nested too deeply") }
        }
    }

    private static func describe(_ token: Token) -> String {
        switch token {
        case .punctuator(let character): return "\"\(character)\""
        case .spread: return "\"...\""
        case .name(let name): return "\"\(name)\""
        case .number(let number): return "\(number)"
        case .string: return "a string"
        }
    }

    private static func skipType(_ cursor: inout Cursor) throws {
        if cursor.take("[") {
            try cursor.enter()
            try skipType(&cursor)
            try cursor.expect("]")
            cursor.depth -= 1
        } else {
            _ = try cursor.name()
        }
        _ = cursor.take("!")
    }

    private static func selectionSet(_ cursor: inout Cursor) throws -> [StudioGraphQLSelection] {
        try cursor.expect("{")
        try cursor.enter()
        var selections: [StudioGraphQLSelection] = []
        while !cursor.take("}") {
            let isSpread = cursor.peek == .spread
            selections.append(try isSpread ? spreadSelection(&cursor) : fieldSelection(&cursor))
        }
        cursor.depth -= 1
        guard !selections.isEmpty else { throw Failure(message: "Syntax Error: a selection set is empty") }
        return selections
    }

    /// `...name` or `... on Type { … }`.
    private static func spreadSelection(_ cursor: inout Cursor) throws -> StudioGraphQLSelection {
        cursor.index += 1
        if case .name(let name)? = cursor.peek, name != "on" {
            cursor.index += 1
            return .spread(name, try directives(&cursor))
        }
        var type: String?
        if cursor.take(name: "on") { type = try cursor.name() }
        let given = try directives(&cursor)
        return .inline(type, given, try selectionSet(&cursor))
    }

    private static func fieldSelection(_ cursor: inout Cursor) throws -> StudioGraphQLSelection {
        var name = try cursor.name()
        var alias: String?
        if cursor.take(":") {
            alias = name
            name = try cursor.name()
        }
        var field = StudioGraphQLField(alias: alias, name: name)
        if cursor.peek == .punctuator("(") { field.arguments = try arguments(&cursor) }
        field.directives = try directives(&cursor)
        if cursor.peek == .punctuator("{") { field.selections = try selectionSet(&cursor) }
        return .field(field)
    }

    private static func arguments(_ cursor: inout Cursor) throws -> [String: StudioGraphQLValue] {
        try cursor.expect("(")
        var result: [String: StudioGraphQLValue] = [:]
        while !cursor.take(")") {
            let name = try cursor.name()
            try cursor.expect(":")
            result[name] = try value(&cursor)
        }
        return result
    }

    private static func directives(_ cursor: inout Cursor) throws -> [StudioGraphQLDirective] {
        var result: [StudioGraphQLDirective] = []
        while cursor.take("@") {
            let name = try cursor.name()
            let given = cursor.peek == .punctuator("(") ? try arguments(&cursor) : [:]
            result.append(StudioGraphQLDirective(name: name, arguments: given))
        }
        return result
    }

    private static func value(_ cursor: inout Cursor) throws -> StudioGraphQLValue {
        switch try cursor.next() {
        case .punctuator("$"): return .variable(try cursor.name())
        case .number(let number): return .constant(.number(number))
        case .string(let text): return .constant(.string(text))
        case .name(let name): return constant(named: name)
        case .punctuator("["): return try listValue(&cursor)
        case .punctuator("{"): return try objectValue(&cursor)
        case let token:
            throw Failure(message: "Syntax Error: unexpected \(describe(token))")
        }
    }

    /// `true`, `false`, `null`, or an enum value, which reads as its name.
    private static func constant(named name: String) -> StudioGraphQLValue {
        switch name {
        case "true": return .constant(.bool(true))
        case "false": return .constant(.bool(false))
        case "null": return .constant(.null)
        default: return .constant(.string(name))
        }
    }

    /// The rest of a list, after `[`.
    private static func listValue(_ cursor: inout Cursor) throws -> StudioGraphQLValue {
        try cursor.enter()
        var items: [StudioGraphQLValue] = []
        while !cursor.take("]") { items.append(try value(&cursor)) }
        cursor.depth -= 1
        return .list(items)
    }

    /// The rest of an object, after `{`.
    private static func objectValue(_ cursor: inout Cursor) throws -> StudioGraphQLValue {
        try cursor.enter()
        var fields: [String: StudioGraphQLValue] = [:]
        while !cursor.take("}") {
            let name = try cursor.name()
            try cursor.expect(":")
            fields[name] = try value(&cursor)
        }
        cursor.depth -= 1
        return .object(fields)
    }
}
