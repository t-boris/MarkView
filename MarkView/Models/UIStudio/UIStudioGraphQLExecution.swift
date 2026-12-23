import Foundation

// MARK: - Requests

/// A GraphQL request over HTTP: the document, the chosen operation and its variables.
struct StudioGraphQLRequest: Equatable {
    var document: StudioGraphQLDocument
    var operation: StudioGraphQLDefinition
    var variables: [String: StudioJSON]

    /// nil: the request is not GraphQL. A failure: a GraphQL request that cannot be read, answered with `errors`.
    /// GraphQL is recognised by a document in `query` (POST JSON, `application/graphql`, or GET `?query=`) that starts like
    /// one, or by an endpoint whose path names GraphQL.
    static func read(_ request: StudioHTTPRequest) -> Result<StudioGraphQLRequest, StudioGraphQLParser.Failure>? {
        let endpoint = request.path.lowercased().contains("graphql")
        var query: String?
        var variables: StudioJSON?
        var name: String?
        var persisted = false
        if request.method == "GET" {
            let items = request.query
            query = items["query"]
            variables = items["variables"].flatMap { StudioJSON(text: $0) }
            name = items["operationName"]
            persisted = items["extensions"]?.contains("persistedQuery") == true
        } else if request.method == "POST" {
            if request.headers["content-type"]?.lowercased().hasPrefix("application/graphql") == true {
                query = request.body
            } else if let body = request.jsonBody?.objectValue {
                query = body["query"]?.stringValue
                variables = body["variables"]
                name = body["operationName"]?.stringValue
                persisted = body["extensions"]?["persistedQuery"] != nil
            }
        }
        guard let query, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            // Automatic persisted queries send a hash first; this answer makes the client send the whole document.
            if endpoint, persisted {
                return .failure(StudioGraphQLParser.Failure(message: "PersistedQueryNotFound", code: "PERSISTED_QUERY_NOT_FOUND"))
            }
            return nil
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let looksLikeGraphQL = trimmed.range(of: #"^(query|mutation|subscription|fragment)\b|^\{"#, options: .regularExpression) != nil
        guard looksLikeGraphQL || endpoint else { return nil }
        return parse(query, variables: variables, operationName: name)
    }

    /// Reads a document with its variables (a JSON object, or JSON text of one) and picks the operation to run.
    static func parse(_ query: String, variables: StudioJSON?, operationName: String?) -> Result<StudioGraphQLRequest, StudioGraphQLParser.Failure> {
        let document: StudioGraphQLDocument
        do { document = try StudioGraphQLParser.parse(query) } catch let failure as StudioGraphQLParser.Failure {
            return .failure(failure)
        } catch {
            return .failure(StudioGraphQLParser.Failure(message: "The document could not be read"))
        }
        let name = operationName?.isEmpty == true ? nil : operationName
        let operation: StudioGraphQLDefinition
        if let name {
            guard let named = document.operations.first(where: { $0.name == name }) else {
                return .failure(StudioGraphQLParser.Failure(message: "Unknown operation named \"\(name)\""))
            }
            operation = named
        } else {
            guard document.operations.count == 1 else {
                return .failure(StudioGraphQLParser.Failure(message: "Must provide operation name if query contains multiple operations"))
            }
            operation = document.operations[0]
        }
        var given = variables ?? .null
        if case .string(let text) = given { given = StudioJSON(text: text) ?? .null }
        return .success(StudioGraphQLRequest(document: document, operation: operation, variables: given.objectValue ?? [:]))
    }

    /// The variables with the operation's defaults for those not given.
    var resolvedVariables: [String: StudioJSON] {
        var result = variables
        for (name, value) in operation.defaults where result[name] == nil {
            result[name] = StudioGraphQLExecutor.json(value, variables: [:])
        }
        return result
    }

    /// The root fields of the operation, fragments spread and `@skip`/`@include` applied.
    var rootFields: [StudioGraphQLField] {
        StudioGraphQLExecutor.fields(operation.selections, fragments: document.fragments, variables: resolvedVariables)
    }
}

// MARK: - Execution

/// Answers GraphQL fields from records: arguments, selection sets, `__typename`, related records and Relay connections.
enum StudioGraphQLExecutor {
    /// Argument names that page or order a list instead of filtering it.
    static let pagingArguments: Set<String> = ["first", "last", "limit", "take", "offset", "skip", "after", "before", "page", "perPage",
                                                "orderBy", "order_by", "order", "sort", "sortBy", "where", "filter", "distinct_on"]

    /// What the records a selection shapes are: their `__typename` and the entity they belong to.
    struct Shape {
        var type: String
        var entity: String?
        /// An envelope object around a list (`{ items, total }`), whose children are records of `type` and `entity`.
        var wrapper = false
    }

    struct Context {
        var spec: StudioEnvironmentSpec
        var state: [String: [StudioJSON]]
        var fragments: [String: [StudioGraphQLSelection]]
        var variables: [String: StudioJSON]
    }

    /// The fields a selection set asks for, in order, with fragments spread, `@skip`/`@include` applied and fields with the
    /// same response key merged.
    static func fields(_ selections: [StudioGraphQLSelection], fragments: [String: [StudioGraphQLSelection]],
                       variables: [String: StudioJSON], depth: Int = 0) -> [StudioGraphQLField] {
        guard depth < StudioGraphQLParser.maxDepth else { return [] }
        var result: [StudioGraphQLField] = []
        func add(_ field: StudioGraphQLField) {
            if let index = result.firstIndex(where: { $0.responseKey == field.responseKey }) {
                result[index].selections += field.selections
            } else {
                result.append(field)
            }
        }
        for selection in selections {
            switch selection {
            case .field(let field):
                if included(field.directives, variables: variables) { add(field) }
            case .spread(let name, let directives):
                guard included(directives, variables: variables), let spread = fragments[name] else { continue }
                fields(spread, fragments: fragments, variables: variables, depth: depth + 1).forEach(add)
            case .inline(_, let directives, let nested):
                guard included(directives, variables: variables) else { continue }
                fields(nested, fragments: fragments, variables: variables, depth: depth + 1).forEach(add)
            }
        }
        return result
    }

    private static func included(_ directives: [StudioGraphQLDirective], variables: [String: StudioJSON]) -> Bool {
        for directive in directives {
            let condition = directive.arguments["if"].map { json($0, variables: variables).boolValue ?? false }
            if directive.name == "skip", condition == true { return false }
            if directive.name == "include", condition == false { return false }
        }
        return true
    }

    static func json(_ value: StudioGraphQLValue, variables: [String: StudioJSON]) -> StudioJSON {
        switch value {
        case .variable(let name): return variables[name] ?? .null
        case .constant(let json): return json
        case .list(let items): return .array(items.map { json($0, variables: variables) })
        case .object(let fields): return .object(fields.mapValues { json($0, variables: variables) })
        }
    }

    static func arguments(_ field: StudioGraphQLField, variables: [String: StudioJSON]) -> [String: StudioJSON] {
        field.arguments.mapValues { json($0, variables: variables) }
    }

    /// `__typename` of an entity's records: `posts` → `Post`, `categories` → `Category`.
    static func typeName(entity: String) -> String {
        var name = entity
        if name.hasSuffix("ies"), name.count > 3 { name = String(name.dropLast(3)) + "y" }
        else if name.hasSuffix("s"), !name.hasSuffix("ss"), name.count > 1 { name = String(name.dropLast()) }
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    // MARK: Projection

    /// `value` shaped by a selection set: only the fields asked for, under their aliases, related records looked up when a
    /// record has only their id, `null` for what is missing.
    static func project(_ value: StudioJSON, _ selections: [StudioGraphQLSelection], as shape: Shape, context: Context,
                        depth: Int = 0) -> StudioJSON {
        guard !selections.isEmpty, depth < StudioGraphQLParser.maxDepth else { return value }
        switch value {
        case .array(let items):
            let element = Shape(type: shape.type, entity: shape.entity)
            return .array(items.map { project($0, selections, as: element, context: context, depth: depth + 1) })
        case .object(let object):
            var result: [String: StudioJSON] = [:]
            for field in fields(selections, fragments: context.fragments, variables: context.variables) {
                if field.name == "__typename" {
                    result[field.responseKey] = .string(shape.wrapper ? shape.type + "List" : shape.type)
                    continue
                }
                let child = childValue(field.name, of: object, shape: shape, context: context)
                result[field.responseKey] = project(child.value, field.selections, as: child.shape, context: context, depth: depth + 1)
            }
            return .object(result)
        default:
            return value
        }
    }

    /// A field's value in a record and the shape of that value.
    private static func childValue(_ name: String, of object: [String: StudioJSON], shape: Shape,
                                   context: Context) -> (value: StudioJSON, shape: Shape) {
        if shape.wrapper { return (object[name] ?? .null, Shape(type: shape.type, entity: shape.entity)) }
        var child = object[name]
        var relatedEntity: String?
        if child == nil, let related = relation(name, of: object, entity: shape.entity, context: context) {
            child = related.value
            relatedEntity = related.entity
        }
        let (type, entity) = childShape(name, parentType: shape.type, parentEntity: shape.entity, related: relatedEntity)
        return (child ?? .null, Shape(type: type, entity: entity))
    }

    private static func childShape(_ name: String, parentType: String, parentEntity: String?, related: String?) -> (String, String?) {
        if let related { return (typeName(entity: related), related) }
        if parentType.hasSuffix("Connection") {
            let base = String(parentType.dropLast("Connection".count))
            switch name {
            case "edges": return (base + "Edge", parentEntity)
            case "nodes": return (base, parentEntity)
            case "pageInfo": return ("PageInfo", nil)
            default: break
            }
        }
        if parentType.hasSuffix("Edge"), name == "node" { return (String(parentType.dropLast("Edge".count)), parentEntity) }
        return (typeName(entity: name), nil)
    }

    /// A related record a record names only by id (`authorId` → `author`), or the records of an entity that point at it
    /// (`comments` whose `postId` is the post's id).
    private static func relation(_ name: String, of record: [String: StudioJSON], entity: String?,
                                 context: Context) -> (value: StudioJSON, entity: String)? {
        let spec = context.spec
        for key in [name + "Id", name + "_id", name + "ID"] {
            guard let id = record[key]?.identityKey else { continue }
            let declared = entity.flatMap { spec.entity($0)?.fields.first { $0.name == key }?.references }
            let candidates = [declared, name, name + "s", name + "es"].compactMap { $0 }
            for target in candidates {
                guard let records = context.state[target] else { continue }
                let idField = spec.entity(target)?.idField ?? "id"
                return (records.first { $0[idField]?.identityKey == id } ?? .null, target)
            }
        }
        guard let entity, let records = context.state[name] else { return nil }
        let idField = spec.entity(entity)?.idField ?? "id"
        guard let id = record[idField]?.identityKey else { return nil }
        let singular = typeName(entity: entity)
        let lower = singular.prefix(1).lowercased() + singular.dropFirst()
        for key in [lower + "Id", lower + "_id", lower + "ID"] where records.contains(where: { $0[key] != nil }) {
            return (.array(records.filter { $0[key]?.identityKey == id }), name)
        }
        return nil
    }

    // MARK: Lists

    /// The records of a list field: equality filters from scalar arguments and `where`/`filter` objects, ordering, paging.
    static func list(_ records: [StudioJSON], arguments: [String: StudioJSON], entity: StudioEntity?) -> (page: [StudioJSON], total: Int, start: Int) {
        var list = filtered(records, arguments: arguments, entity: entity)
        sort(&list, arguments: arguments)
        let window = pageWindow(of: list, arguments: arguments, entity: entity)
        return (Array(list[window]), list.count, window.lowerBound)
    }

    private static func filtered(_ records: [StudioJSON], arguments: [String: StudioJSON], entity: StudioEntity?) -> [StudioJSON] {
        var list = records
        func filter(_ name: String, _ wanted: StudioJSON) {
            var expected = wanted
            if let object = wanted.objectValue {
                guard let equal = object["_eq"] ?? object["eq"] ?? object["equals"] else { return }
                expected = equal
            }
            guard let key = expected.identityKey, entity?.fields.contains(where: { $0.name == name }) == true
                    || records.contains(where: { $0[name] != nil }) else { return }
            list = list.filter { $0[name]?.identityKey == key }
        }
        for (name, value) in arguments where !pagingArguments.contains(name) && value.objectValue == nil && value.arrayValue == nil {
            filter(name, value)
        }
        for name in ["where", "filter"] {
            for (field, value) in arguments[name]?.objectValue ?? [:] { filter(field, value) }
        }
        return list
    }

    private static func sort(_ list: inout [StudioJSON], arguments: [String: StudioJSON]) {
        guard let order = arguments["orderBy"] ?? arguments["order_by"] ?? arguments["sort"],
              let (field, direction) = (order.arrayValue?.first ?? order).objectValue?.first else { return }
        let descending = direction.stringValue?.lowercased().hasPrefix("desc") == true
        list.sort { a, b in
            let x = a[field], y = b[field]
            let less: Bool
            if let p = x?.numberValue, let q = y?.numberValue { less = p < q } else { less = (x?.identityKey ?? "") < (y?.identityKey ?? "") }
            return descending ? !less && x != y : less
        }
    }

    /// The records of one page: `offset`/`skip` or `after` where it starts, `first`/`limit`/`take` and `last` how long it is.
    private static func pageWindow(of list: [StudioJSON], arguments: [String: StudioJSON], entity: StudioEntity?) -> Range<Int> {
        var start = 0
        if let offset = (arguments["offset"] ?? arguments["skip"])?.numberValue { start = max(0, Int(offset)) }
        if let after = arguments["after"]?.identityKey, let index = list.firstIndex(where: { cursor(of: $0, entity: entity) == after }) {
            start = index + 1
        }
        start = min(start, list.count)
        var end = list.count
        if let size = (arguments["first"] ?? arguments["limit"] ?? arguments["take"])?.numberValue { end = min(list.count, start + max(0, Int(size))) }
        if let last = arguments["last"]?.numberValue, arguments["first"] == nil { start = max(start, end - max(0, Int(last))) }
        return start..<end
    }

    /// A record's cursor in a connection: its id.
    static func cursor(of record: StudioJSON, entity: StudioEntity?) -> String {
        record[entity?.idField ?? "id"]?.identityKey ?? ""
    }

    /// A page of records as a Relay connection.
    static func connection(_ page: [StudioJSON], total: Int, start: Int, entity: StudioEntity?) -> StudioJSON {
        let cursors = page.map { cursor(of: $0, entity: entity) }
        return .object([
            "edges": .array(zip(page, cursors).map { .object(["node": $0, "cursor": .string($1)]) }),
            "nodes": .array(page),
            "totalCount": .number(Double(total)),
            "pageInfo": .object([
                "hasNextPage": .bool(start + page.count < total), "hasPreviousPage": .bool(start > 0),
                "startCursor": cursors.first.map { .string($0) } ?? .null, "endCursor": cursors.last.map { .string($0) } ?? .null,
            ]),
        ])
    }

    static func error(_ message: String, path: [String] = [], code: String? = nil) -> StudioJSON {
        var object: [String: StudioJSON] = ["message": .string(message)]
        if !path.isEmpty { object["path"] = .array(path.map { .string($0) }) }
        if let code { object["extensions"] = .object(["code": .string(code)]) }
        return .object(object)
    }
}
