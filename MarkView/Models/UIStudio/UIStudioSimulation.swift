import Foundation

/// A request the page made through fetch or XMLHttpRequest, as the simulation sees it.
struct StudioHTTPRequest: Equatable {
    var method: String
    /// The full URL as the page asked for it.
    var url: URL
    /// Lower-cased header names.
    var headers: [String: String] = [:]
    var body: String? = nil
    /// Set by the page runtime for every call: a write is applied at most once per id (SIM-09).
    var requestId: String

    var path: String { url.path.isEmpty ? "/" : url.path }
    var query: [String: String] {
        var items: [String: String] = [:]
        for item in URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [] { items[item.name] = item.value ?? "" }
        return items
    }
    var jsonBody: StudioJSON? { body.flatMap { StudioJSON(text: $0) } }
    /// The client's own idempotency key, when it sends one.
    var idempotencyKey: String? { headers["idempotency-key"] ?? headers["x-idempotency-key"] }
    var isWrite: Bool { !["GET", "HEAD", "OPTIONS"].contains(method) }
}

/// An answer of the simulation.
extension StudioEnvelope {
    /// `response` of a rule that generates its body, in the envelope: success `{...successFields, resultKey: body}`, failure the
    /// `failure` template. A 204 has no body and becomes a 200 whose result is null, because the application reads JSON.
    func wrap(_ response: StudioSimResponse, rule: StudioRule) -> StudioSimResponse {
        var wrapped = response
        let body = response.body.flatMap { StudioJSON(text: $0) }
        if (200..<300).contains(response.status) {
            var object = successFields
            if rule.envelope == resultKey, let inner = body?.objectValue {
                // The rule's list is already under the result key.
                for (name, value) in inner { object[name] = value }
            } else {
                object[resultKey] = body ?? .null
            }
            wrapped.body = StudioJSON.object(object).text
            if response.status == 204 { wrapped.status = 200 }
            return wrapped
        }
        guard let failure else { return response }
        wrapped.body = Self.fill(failure, status: response.status, message: Self.message(of: body)).text
        return wrapped
    }

    /// What a plain error body says: its `error` or `message` text, or its validation `errors` joined.
    static func message(of body: StudioJSON?) -> String {
        guard let object = body?.objectValue else { return body?.stringValue ?? "" }
        if let text = object["error"]?.stringValue ?? object["message"]?.stringValue { return text }
        if case .array(let errors)? = object["errors"] { return errors.compactMap(\.stringValue).joined(separator: " ") }
        return ""
    }

    /// `{{status}}` and `{{message}}` in every string of the template, however deep.
    static func fill(_ template: StudioJSON, status: Int, message: String) -> StudioJSON {
        switch template {
        case .string(let text):
            return .string(text.replacingOccurrences(of: "{{status}}", with: String(status)).replacingOccurrences(of: "{{message}}", with: message))
        case .array(let items): return .array(items.map { fill($0, status: status, message: message) })
        case .object(let fields): return .object(fields.mapValues { fill($0, status: status, message: message) })
        default: return template
        }
    }
}

struct StudioSimResponse: Equatable, Codable {
    var status: Int
    var headers: [String: String] = ["content-type": "application/json"]
    var body: String?
    var delayMs = 0
    /// The page keeps the request pending (the loading state).
    var hang = false

    static func json(_ status: Int, _ value: StudioJSON?, delayMs: Int = 0) -> StudioSimResponse {
        StudioSimResponse(status: status, body: value?.text, delayMs: delayMs)
    }

    /// What an unknown request gets when it cannot be answered (SIM-08): a controlled error, never the real service.
    static func unresolved(_ contract: String, reason: String) -> StudioSimResponse {
        var response = json(503, .object([
            "error": .string("markview_simulation_unresolved"),
            "contract": .string(contract),
            "message": .string("MarkView UI Studio has no simulation rule for \(contract): \(reason) The request did not reach any real service."),
        ]))
        response.headers["x-markview-simulation"] = "unresolved"
        return response
    }

    /// The answer of a page's request whose rule is still being prepared (BUG-089): the page gets it at once instead of
    /// waiting a minute or more, and is loaded again when the rule is ready. It is not a simulated answer of the application.
    static func preparing(_ contract: String) -> StudioSimResponse {
        var response = json(503, .object([
            "error": .string("markview_simulation_preparing"),
            "contract": .string(contract),
            "message": .string("MarkView UI Studio is still preparing the simulation rule for \(contract); the page is loaded again when it is ready. "
                               + "The request did not reach any real service.")
        ]))
        response.headers["x-markview-simulation"] = "preparing"
        response.headers["retry-after"] = "2"
        return response
    }

    /// SDKs and other dependencies the simulation cannot serve (DEC-004), named in `reason`.
    static func unsupported(_ contract: String, reason: String) -> StudioSimResponse {
        var response = json(501, .object([
            "error": .string("markview_simulation_unsupported"),
            "contract": .string(contract),
            "message": .string("MarkView UI Studio does not simulate \(reason). The request did not reach any real service."),
            "errors": .array([.object(["message": .string("\(reason) is not simulated by MarkView UI Studio")])]),
        ]))
        response.headers["x-markview-simulation"] = "unsupported"
        return response
    }
}

/// What the simulation decided for a request.
enum StudioSimOutcome: Equatable {
    case respond(StudioSimResponse, rule: String)
    /// No rule matches: prepare one (or answer with a controlled error).
    case unknown(contract: String)
    /// A dependency the simulation cannot serve (a GraphQL subscription over HTTP), named in `reason`.
    case unsupported(contract: String, reason: String)
}

/// Route patterns and contract keys.
enum StudioRoute {
    /// Path and origin of a pattern: `/api/x` (same origin as the app) or `https://host/api/x`.
    static func split(_ pattern: String) -> (origin: String?, path: String) {
        if let url = URL(string: pattern), let scheme = url.scheme, let host = url.host, ["http", "https"].contains(scheme) {
            let origin = "\(scheme)://\(host)" + (url.port.map { ":\($0)" } ?? "")
            return (origin, url.path.isEmpty ? "/" : url.path)
        }
        return (nil, pattern)
    }

    static func segments(_ path: String) -> [String] { path.split(separator: "/").map(String.init) }

    /// Parameters of `path` when it matches `pattern`; nil when it does not. `:name` takes one segment, `*` the rest.
    static func match(pattern: String, path: String) -> [String: String]? {
        let wanted = segments(pattern), given = segments(path)
        var parameters: [String: String] = [:]
        for (index, part) in wanted.enumerated() {
            if part == "*" { return parameters }
            guard index < given.count else { return nil }
            if part.hasPrefix(":") {
                guard !given[index].isEmpty else { return nil }
                parameters[String(part.dropFirst())] = given[index].removingPercentEncoding ?? given[index]
            } else if part != given[index] {
                return nil
            }
        }
        return wanted.count == given.count ? parameters : nil
    }

    /// Literal segments count more than parameters, so `/api/projects/archived` wins over `/api/projects/:id`.
    static func specificity(_ pattern: String) -> Int {
        segments(split(pattern).path).reduce(0) { $0 + ($1 == "*" ? 0 : $1.hasPrefix(":") ? 1 : 3) }
    }

    /// The contract an unknown request stands for: method and path with ids replaced by `:id` (SIM-07 de-duplicates by it).
    static func contractKey(method: String, url: URL, appOrigin: String?) -> String {
        let origin = url.scheme.flatMap { scheme in url.host.map { "\(scheme)://\($0)" + (url.port.map { ":\($0)" } ?? "") } }
        let path = segments(url.path).map { isIdentifier($0) ? ":id" : $0 }.joined(separator: "/")
        let prefix = origin == nil || origin == appOrigin ? "" : origin!
        return "\(method.uppercased()) \(prefix)/\(path)"
    }

    /// Numbers, UUIDs, long hex strings and slugs that carry a number look like record ids.
    static func isIdentifier(_ segment: String) -> Bool {
        if segment.allSatisfy(\.isNumber) && !segment.isEmpty { return true }
        if segment.range(of: #"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"#, options: .regularExpression) != nil { return true }
        if segment.count >= 12, segment.range(of: #"^[0-9a-fA-F]+$"#, options: .regularExpression) != nil { return true }
        if segment.count >= 3, segment.contains(where: \.isNumber), segment.contains(where: \.isLetter),
           segment.range(of: #"^[A-Za-z]+[-_][0-9]+$|^[a-z0-9]{20,}$"#, options: .regularExpression) != nil { return true }
        return false
    }

    /// `pattern` (an allowed-request entry) covers `url`: a full URL prefix with `*`, or a path pattern on the app's origin.
    static func allows(_ pattern: String, url: URL, appOrigin: String?) -> Bool {
        let text = url.absoluteString
        if pattern.contains("://") {
            if pattern.hasSuffix("*") { return text.hasPrefix(String(pattern.dropLast())) }
            return text == pattern || text.hasPrefix(pattern.hasSuffix("/") ? pattern : pattern + "/") || text.hasPrefix(pattern + "?")
        }
        let origin = url.scheme.flatMap { scheme in url.host.map { "\(scheme)://\($0)" + (url.port.map { ":\($0)" } ?? "") } }
        guard origin == appOrigin else { return false }
        if pattern.hasSuffix("*") { return url.path.hasPrefix(String(pattern.dropLast())) }
        return match(pattern: pattern, path: url.path) != nil
    }
}
