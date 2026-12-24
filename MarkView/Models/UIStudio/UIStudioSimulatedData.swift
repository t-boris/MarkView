import Foundation

/// Paging of a simulated list (BUG-078): the common query names for a page size and an offset, applied after filtering.
enum StudioPaging {
    static let sizes = ["limit", "per_page", "perpage", "page_size", "pagesize", "size", "take", "first"]
    static let offsets = ["offset", "skip", "start"]
    static let pages = ["page", "page_number", "pagenumber"]
    static let parameters = Set(sizes + offsets + pages + ["cursor", "after", "before", "sort", "order", "order_by", "orderby", "sort_by", "q", "search"])

    /// Search text fields and sort scalar fields before slicing the result. Equal and missing values keep their seed order.
    static func searchAndSort(_ list: [StudioJSON], query: [String: String]) -> [StudioJSON] {
        let query = Dictionary(query.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
        let found = search(list, term: (query["q"] ?? query["search"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
        guard let order = sortOrder(query), found.contains(where: { $0[order.field] != nil }) else { return found }
        return found.enumerated().sorted { left, right in
            let comparison = compare(left.element[order.field], right.element[order.field])
            if comparison == .orderedSame { return left.offset < right.offset }
            return order.descending ? comparison == .orderedDescending : comparison == .orderedAscending
        }.map(\.element)
    }

    private static func search(_ list: [StudioJSON], term: String) -> [StudioJSON] {
        guard !term.isEmpty else { return list }
        return list.filter { record in
            (record.objectValue ?? [:]).values.contains { value in
                guard case .string(let text) = value else { return false }
                return text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        }
    }

    /// The field and direction a query sorts by: `sort=name&order=desc`, `sort=-name` or `sort=name.desc`.
    private static func sortOrder(_ query: [String: String]) -> (field: String, descending: Bool)? {
        guard var field = query["sort"] ?? query["sort_by"] ?? query["order_by"] ?? query["orderby"], !field.isEmpty else { return nil }
        var descending = query["order"]?.lowercased() == "desc"
        if field.hasPrefix("-") { descending = true; field.removeFirst() }
        if field.lowercased().hasSuffix(".desc") { descending = true; field = String(field.dropLast(5)) }
        else if field.lowercased().hasSuffix(".asc") { descending = false; field = String(field.dropLast(4)) }
        return field.isEmpty ? nil : (field, descending)
    }

    /// Numbers by value and texts as a person reads them; across types, numbers come first and everything else last.
    private static func compare(_ a: StudioJSON?, _ b: StudioJSON?) -> ComparisonResult {
        func rank(_ value: StudioJSON?) -> Int {
            switch value { case .some(.number): return 0; case .some(.string): return 1; default: return 2 }
        }
        switch (a, b) {
        case (.some(.number(let x)), .some(.number(let y))): return ordered(x, y)
        case (.some(.string(let x)), .some(.string(let y))): return x.localizedStandardCompare(y)
        default: return ordered(rank(a), rank(b))
        }
    }

    private static func ordered<Value: Comparable>(_ x: Value, _ y: Value) -> ComparisonResult {
        x == y ? .orderedSame : (x < y ? .orderedAscending : .orderedDescending)
    }

    static func page(_ list: [StudioJSON], query: [String: String]) -> [StudioJSON] {
        let lowered = Dictionary(query.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
        func number(_ names: [String]) -> Int? { names.lazy.compactMap { lowered[$0].flatMap { Int($0) } }.first }
        let size = number(sizes).map { max(0, $0) }
        var offset = number(offsets).map { max(0, $0) } ?? 0
        if number(offsets) == nil, let page = number(pages), let size, page > 0 { offset = (page - 1) * size }
        guard offset > 0 || size != nil else { return list }
        let start = min(offset, list.count)
        let end = size.map { min(list.count, start + $0) } ?? list.count
        return Array(list[start..<end])
    }
}

/// The `document` operation: one stored JSON document per key, which the application reads and saves as a whole (settings,
/// preferences, a profile). A record holds it as `{ "<idField>": key, "value": document, "revision": n }`; a seed record
/// without `value` is the document itself (its id field aside). Saves change what later reads return.
enum StudioDocument {
    static let defaultKey = "default"

    static func action(_ rule: StudioRule, method: String) -> StudioRule.DocumentAction {
        if let action = rule.documentAction { return action }
        switch method.uppercased() {
        case "GET", "HEAD": return .read
        case "PATCH": return .merge
        case "DELETE": return .reset
        default: return .replace
        }
    }

    /// The document a record holds, and its revision.
    static func value(of record: StudioJSON, idField: String) -> (StudioJSON, Int) {
        guard var fields = record.objectValue else { return (record, 0) }
        let revision = fields["revision"]?.numberValue.map { Int($0) } ?? 0
        if let value = fields["value"], Set(fields.keys).isSubset(of: [idField, "value", "revision"]) { return (value, revision) }
        fields[idField] = nil
        return (.object(fields), 0)
    }

    /// RFC 7386 JSON merge patch: objects merge key by key, `null` removes a key, anything else replaces.
    static func merge(_ target: StudioJSON, _ patch: StudioJSON) -> StudioJSON {
        guard let changes = patch.objectValue else { return patch }
        var fields = target.objectValue ?? [:]
        for (name, value) in changes {
            if value.isNull { fields[name] = nil } else { fields[name] = merge(fields[name] ?? .null, value) }
        }
        return .object(fields)
    }

    static func apply(_ application: inout StudioRuleApplication) -> StudioSimResponse {
        let rule = application.rule, entity = application.entityName, idField = application.idField
        var records = application.state[entity] ?? []
        // Only a named key parameter selects the document: other path parameters (an expected revision) are not keys.
        let key = application.parameters[rule.idParam ?? "id"] ?? defaultKey
        let index = records.firstIndex { $0[idField]?.identityKey == key }
        let current = index.map { value(of: records[$0], idField: idField) }
        let action = action(rule, method: application.request.method)
        if action == .read {
            guard let current else {
                if rule.response != nil { return answer(rule, document: .null, revision: 0) }
                return .json(404, .object(["error": .string("\(entity) \(key) was not found")]))
            }
            return answer(rule, document: current.0, revision: current.1)
        }
        let seeded = (application.seed[entity] ?? []).first { $0[idField]?.identityKey == key }.map { value(of: $0, idField: idField).0 }
        let next: StudioJSON?
        switch write(action, over: current?.0, seeded: seeded, body: application.request.jsonBody) {
        case .refused(let reason): return .json(400, .object(["error": .string(reason)]))
        case .document(let document): next = document
        }
        let revision = (current?.1 ?? 0) + 1
        if let next {
            let record = StudioJSON.object([idField: .string(key), "value": next, "revision": .number(Double(revision))])
            if let index { records[index] = record } else { records.append(record) }
        } else if let index {
            records.remove(at: index)
        }
        application.state[entity] = records
        return answer(rule, document: next ?? .null, revision: revision)
    }

    /// What a write leaves: the document (none when it is removed), or why the request is refused.
    private enum Written {
        case document(StudioJSON?)
        case refused(String)
    }

    private static func write(_ action: StudioRule.DocumentAction, over current: StudioJSON?, seeded: StudioJSON?,
                              body: StudioJSON?) -> Written {
        switch action {
        case .replace:
            guard let body else { return .refused("The request body must be the document as JSON") }
            return .document(body)
        case .merge:
            guard let body else { return .refused("The request body must be a JSON merge patch") }
            return .document(merge(current ?? .object([:]), body))
        case .read, .reset:
            return .document(reset(current, to: seeded, body: body))
        }
    }

    /// A list of names resets those keys of the document to the seed; otherwise the whole document is.
    private static func reset(_ document: StudioJSON?, to seeded: StudioJSON?, body: StudioJSON?) -> StudioJSON? {
        guard let names = body?.arrayValue?.compactMap(\.stringValue), !names.isEmpty, var fields = document?.objectValue else { return seeded }
        for name in names { fields[name] = seeded?[name] }
        return .object(fields)
    }

    /// The document itself (in `envelope` when set), or the rule's template with `{{studio.document}}` and
    /// `{{studio.revision}}` filled in.
    static func answer(_ rule: StudioRule, document: StudioJSON, revision: Int) -> StudioSimResponse {
        guard let template = rule.response else {
            return .json(rule.status ?? 200, rule.envelope.map { .object([$0: document]) } ?? document)
        }
        var response = StudioSimResponse.json(rule.status ?? template.status, fill(template.body ?? .null, document: document, revision: revision))
        for (name, value) in template.headers ?? [:] { response.headers[name.lowercased()] = value }
        return response
    }

    static func fill(_ json: StudioJSON, document: StudioJSON, revision: Int) -> StudioJSON {
        switch json {
        case .string(let text):
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            if trimmed.range(of: #"^\{\{\s*studio\.document\s*\}\}$"#, options: .regularExpression) != nil { return document }
            if trimmed.range(of: #"^\{\{\s*studio\.revision\s*\}\}$"#, options: .regularExpression) != nil { return .string(String(revision)) }
            return .string(text.replacingOccurrences(of: #"\{\{\s*studio\.revision\s*\}\}"#, with: String(revision), options: .regularExpression))
        case .array(let items): return .array(items.map { fill($0, document: document, revision: revision) })
        case .object(let fields): return .object(fields.mapValues { fill($0, document: document, revision: revision) })
        default: return json
        }
    }
}
