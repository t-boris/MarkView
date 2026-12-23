import Foundation

// MARK: - Operation rules

/// A simulated GraphQL root field (REQ-015): which operation on the scenario state answers `query { posts }` or
/// `mutation { createPost(input: …) }` at an endpoint. Declarative, like `StudioRule`; never code an agent wrote.
struct StudioGraphQLOperation: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable, CaseIterable { case query, mutation, subscription }
    enum Action: String, Codable, Sendable, CaseIterable { case list, get, create, update, delete, respond }

    var id: String
    /// The endpoint: `/graphql` on the application's origin, or a full URL (`https://api.example.com/graphql`).
    var path = "/graphql"
    var kind = Kind.query
    /// The root field the operation answers: `posts`, `post`, `createPost`, `onPostAdded`.
    var field: String
    var action = Action.respond
    var entity: String? = nil
    /// The argument holding the record id (default `id`, then `where.id`).
    var idArgument: String? = nil
    /// The argument holding a create's or an update's fields (default `input`, `data`, `object`, `_set`; else all arguments).
    var inputArgument: String? = nil
    /// A list answered as a Relay connection: `edges { node cursor }`, `nodes`, `pageInfo`, `totalCount`.
    var connection: Bool? = nil
    /// A list wrapped in an object: `{ items: [...], total }`.
    var envelope: String? = nil
    /// `__typename` of the records (default: the entity's name, singular and capitalised).
    var typeName: String? = nil
    /// The answer of a `respond` operation; `{{args.name}}` placeholders take the field's arguments.
    var response: StudioJSON? = nil
    /// A subscription's writes of `entity` that push an answer (default: all of them).
    var on: [StudioChannelWrite]? = nil
    var include: [StudioInclude]? = nil
    var evidence: [StudioEvidence] = []
    var origin = StudioRule.Origin.agent
}

/// Lenient, because one damaged operation must not make environment.json unreadable: unknown values fall back to their
/// defaults, and an operation without an id or a field is ignored where operations are used.
extension StudioGraphQLOperation {
    private enum Keys: String, CodingKey {
        case id, path, kind, field, action, entity, idArgument, inputArgument, connection, envelope, typeName, response, on, include,
             evidence, origin
    }

    init(from decoder: Decoder) throws {
        let read = StudioLenient<Keys>(decoder)
        id = read.value(.id) ?? ""
        path = read.value(.path) ?? "/graphql"
        kind = read.value(.kind) ?? .query
        field = read.value(.field) ?? ""
        action = read.value(.action) ?? .respond
        entity = read.value(.entity)
        idArgument = read.value(.idArgument)
        inputArgument = read.value(.inputArgument)
        connection = read.value(.connection)
        envelope = read.value(.envelope)
        typeName = read.value(.typeName)
        response = read.value(.response)
        on = read.list(.on)
        include = read.list(.include)
        evidence = read.list(.evidence)
        origin = read.value(.origin) ?? .agent
    }

    var isUsable: Bool { !id.isEmpty && !field.isEmpty }
}

/// Reads the fields of a lenient value: a missing or damaged field is nil, a damaged element of a list is left out.
struct StudioLenient<Key: CodingKey> {
    private let container: KeyedDecodingContainer<Key>?

    init(_ decoder: Decoder) { container = try? decoder.container(keyedBy: Key.self) }

    /// The value is a JSON object. Parts of a rule that are not are left out of their list instead of becoming empty
    /// (an empty reply would answer every message).
    var isObject: Bool { container != nil }

    func value<T: Decodable>(_ key: Key) -> T? { (try? container?.decodeIfPresent(T.self, forKey: key)) ?? nil }

    func list<T: Decodable>(_ key: Key) -> [T] {
        ((try? container?.decodeIfPresent([StudioLossy<T>].self, forKey: key)) ?? nil)?.compactMap(\.value) ?? []
    }
}

enum StudioLenientError: Error { case notAnObject }

/// An element of a list that decodes to nil instead of failing the whole list.
struct StudioLossy<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}

// MARK: - Documents

/// A value in a GraphQL document: a variable, a constant, or a list or object of values.
enum StudioGraphQLValue: Equatable, Sendable {
    case variable(String)
    case constant(StudioJSON)
    case list([StudioGraphQLValue])
    case object([String: StudioGraphQLValue])
}

struct StudioGraphQLDirective: Equatable, Sendable {
    var name: String
    var arguments: [String: StudioGraphQLValue]
}

struct StudioGraphQLField: Equatable, Sendable {
    var alias: String?
    var name: String
    var arguments: [String: StudioGraphQLValue] = [:]
    var directives: [StudioGraphQLDirective] = []
    var selections: [StudioGraphQLSelection] = []

    var responseKey: String { alias ?? name }
}

enum StudioGraphQLSelection: Equatable, Sendable {
    case field(StudioGraphQLField)
    /// `...name`
    case spread(String, [StudioGraphQLDirective])
    /// `... on Type { … }`
    case inline(String?, [StudioGraphQLDirective], [StudioGraphQLSelection])
}

struct StudioGraphQLDefinition: Equatable, Sendable {
    var kind: StudioGraphQLOperation.Kind
    var name: String?
    /// Declared variables and their default values.
    var defaults: [String: StudioGraphQLValue]
    var selections: [StudioGraphQLSelection]
}

struct StudioGraphQLDocument: Equatable, Sendable {
    var operations: [StudioGraphQLDefinition]
    var fragments: [String: [StudioGraphQLSelection]]
}
