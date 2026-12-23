import Foundation

// MARK: - Sign-in cookies

/// Which cookies keep an application signed in (BUG-088): a restore for the same test user carries these over, so that a scenario
/// switch does not send the page back to its sign-in page. Consent, preferences and analytics are cleared as before (REQ-008).
enum StudioSignInCookies {
    static func isSignIn(name: String) -> Bool {
        let lower = name.lowercased()
        if ["consent", "gdpr", "cookiebanner", "analytics", "_ga", "_gid", "locale", "lang", "theme", "tracking"].contains(where: lower.contains) { return false }
        return ["auth", "session", "sess", "token", "jwt", "sb-", "sid", "login", "access", "refresh", "csrf", "xsrf"].contains { lower.contains($0) }
    }
}

// MARK: - Placeholders

/// `{{studio.*}}` in the fixed answers of rules (REQ-010): other providers' sign-ins and forms answer with the scenario's
/// test user and the same signed test token as the built-in Supabase Auth.
/// - `{{studio.token}}`, `{{studio.refreshToken}}`;
/// - `{{studio.user}}` and `{{studio.user.<field>}}` (dotted for nested fields), from the scenario's user;
/// - `{{studio.now}}` and `{{studio.expiresAt}}` as ISO 8601 times, `{{studio.nowSeconds}}` and `{{studio.expiresAtSeconds}}`
///   as Unix seconds.
/// A JSON string that is only a placeholder becomes the value itself (a number, an object); inside other text it is written
/// as text. An unknown placeholder is left as it is.
enum StudioPlaceholders {
    struct Values {
        var token: String
        var refreshToken: String
        var user: [String: StudioJSON]
        var now: Date
        var expiresAt: Date
    }

    /// What the preparation prompt says about sign-in answers (`StudioPrompts.preparationSystem`).
    static let promptGuide = "- Sign-in is a mock-up too (REQ-010). When the project uses Supabase, MarkView answers its Supabase Auth "
        + "(`/auth/v1/...`) itself: add no rules for it. For another provider's sign-in, sign-up, token refresh or current "
        + "user, write a respond rule whose fixed body uses these placeholders, which MarkView fills with the scenario's test "
        + "user: `{{studio.token}}` (a signed test JWT), `{{studio.refreshToken}}`, `{{studio.user}}` or "
        + "`{{studio.user.<field>}}` (for example `{{studio.user.email}}`), `{{studio.now}}` and `{{studio.expiresAt}}` (ISO 8601; "
        + "`{{studio.nowSeconds}}` and `{{studio.expiresAtSeconds}}` in Unix seconds). A string that is only a placeholder "
        + "becomes that value."

    private static let pattern = try? NSRegularExpression(pattern: #"\{\{\s*studio\.([A-Za-z0-9_.\-]+)\s*\}\}"#)

    static func mayContain(_ text: String) -> Bool { text.contains("{{") && text.contains("studio.") }

    static func mayContain(_ response: StudioSimResponse) -> Bool {
        (response.body.map(mayContain) ?? false) || response.headers.values.contains(where: mayContain)
    }

    static func value(_ name: String, in values: Values) -> StudioJSON? {
        switch name {
        case "token": return .string(values.token)
        case "refreshToken": return .string(values.refreshToken)
        case "now": return .string(StudioAuthMock.iso(values.now))
        case "nowSeconds": return .number(StudioAuthMock.seconds(values.now))
        case "expiresAt": return .string(StudioAuthMock.iso(values.expiresAt))
        case "expiresAtSeconds": return .number(StudioAuthMock.seconds(values.expiresAt))
        case "user": return .object(values.user)
        default:
            guard name.hasPrefix("user.") else { return nil }
            var current: StudioJSON? = .object(values.user)
            for part in name.dropFirst("user.".count).split(separator: ".") { current = current?[String(part)] }
            return current ?? .null
        }
    }

    static func substitute(_ response: StudioSimResponse, _ values: Values) -> StudioSimResponse {
        var next = response
        for (name, value) in response.headers where mayContain(value) {
            // A header value never gets a line break from a value.
            next.headers[name] = substitute(text: value, values).components(separatedBy: .newlines).joined(separator: " ")
        }
        if let body = response.body, mayContain(body) {
            next.body = StudioJSON(text: body).map { substitute($0, values).text } ?? substitute(text: body, values)
        }
        return next
    }

    static func substitute(_ json: StudioJSON, _ values: Values) -> StudioJSON {
        switch json {
        case .string(let text):
            guard mayContain(text) else { return json }
            if let name = wholeName(text), let value = value(name, in: values) { return value }
            return .string(substitute(text: text, values))
        case .array(let items): return .array(items.map { substitute($0, values) })
        case .object(let fields): return .object(fields.mapValues { substitute($0, values) })
        default: return json
        }
    }

    static func substitute(text: String, _ values: Values) -> String {
        guard mayContain(text), let pattern else { return text }
        var result = ""
        var rest = text.startIndex
        for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text), let nameRange = Range(match.range(at: 1), in: text) else { continue }
            result += text[rest..<range.lowerBound]
            result += value(String(text[nameRange]), in: values).map(inline) ?? String(text[range])
            rest = range.upperBound
        }
        return result + text[rest...]
    }

    /// The placeholder's name when `text` is that placeholder and nothing else.
    private static func wholeName(_ text: String) -> String? {
        guard let pattern, let match = pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.range == NSRange(text.startIndex..., in: text), let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    private static func inline(_ value: StudioJSON) -> String {
        switch value {
        case .string(let text): return text
        case .null: return ""
        case .number, .bool: return value.identityKey ?? ""
        case .array, .object: return value.text
        }
    }
}

extension StudioSimulator {
    /// The built-in Supabase Auth's answer (REQ-010), asked before any rule; nil when the request is not for it.
    mutating func authAnswer(_ request: StudioHTTPRequest) -> StudioSimOutcome? {
        guard var mock = authMock,
              let response = mock.answer(request, role: scenario.role, testTime: scenario.testTime, generation: generation, appOrigin: appOrigin)
        else { return nil }
        authMock = mock
        return .respond(response, rule: StudioAuthMock.ruleID)
    }

    /// The scenario's test values for `{{studio.*}}`: the token is the one the built-in Supabase Auth issues now.
    var placeholderValues: StudioPlaceholders.Values {
        let role = scenario.role, testTime = scenario.testTime
        let user = StudioAuthMock.user(role: role, state: authMock?.state(for: generation) ?? StudioAuthMock.State(), testTime: testTime)
        let token = StudioAuthMock.accessToken(user: user, issuer: authMock?.issuer ?? "markview-test", testTime: testTime)
        return StudioPlaceholders.Values(token: token, refreshToken: StudioAuthMock.refreshToken, user: role.user.objectValue ?? [:],
                                         now: testTime, expiresAt: Date(timeIntervalSince1970: StudioAuthMock.expiresAt(testTime)))
    }

    /// `response` with the `{{studio.*}}` placeholders of its body and headers replaced (REQ-010).
    func withPlaceholders(_ response: StudioSimResponse) -> StudioSimResponse {
        StudioPlaceholders.mayContain(response) ? StudioPlaceholders.substitute(response, placeholderValues) : response
    }
}
