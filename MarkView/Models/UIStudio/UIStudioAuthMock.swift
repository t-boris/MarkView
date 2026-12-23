import Foundation
import os

// The mock-up policy of UI Studio for sign-in and forms (REQ-010, DEC-007): whatever was typed, signing in, signing up,
// verifying, resetting a password and signing out succeed and sign in the scenario's test user, and no real service is
// contacted.
// - `StudioAuthMock` answers Supabase Auth (GoTrue) itself, with signed test JWTs, for the page and for the development
//   server's own requests through a simulated connection.
// - `StudioPlaceholders` gives the fixed answers of other providers' rules the same test user, token and times.
// - `StudioExternalPage` stands in for a site outside the application (an OAuth provider, a checkout) and returns to the
//   application as if the person had signed in or paid there.

/// A built-in Supabase Auth (GoTrue) for a project that uses Supabase (REQ-010). The simulator asks it before any rule. It
/// answers the `/auth/v1/` endpoints of the project's simulated Supabase connections, and those of hosted Supabase
/// (`https://<ref>.supabase.co`) unless the person keeps that address real. Every sign-in passes with any input: the
/// session is the scenario's test user's, its access token a `StudioTestJWT` valid from the test time for a year.
struct StudioAuthMock: Equatable, Sendable {
    /// The name answers carry in place of a rule's id.
    static let ruleID = "builtin-supabase-auth"
    /// How the Environment panel lists it.
    static let dependencyID = "Supabase Auth — built-in mock-up"
    /// The authorization code every simulated OAuth sign-in returns.
    static let code = "markview-test-code"
    static let refreshToken = "markview-test-refresh-token"
    static let sessionID = "markview-test-session"
    /// How long a session is valid from the scenario's test time.
    static let lifetime: Double = 365 * 24 * 3600

    /// `<origin><path>/auth/v1` of each simulated Supabase address, the public one first.
    var bases: [String] = []
    /// The tokens' `iss`: GoTrue names its public address, whichever address a client used.
    var issuer: String?
    /// Origins of Supabase connections the person switched to Real: never answered, hosted or not.
    var realOrigins: [String] = []
    /// What the application changed of the test user in the current generation (sign-up data, `PUT /user`).
    private(set) var state = State()

    struct State: Equatable, Sendable {
        var generation = 0
        var metadata: [String: StudioJSON] = [:]
        var email: String?
        var phone: String?
    }

    /// The mock for a server's connections: the simulated ones whose variable names Supabase (`NEXT_PUBLIC_SUPABASE_URL`,
    /// `SUPABASE_INTERNAL_URL`). Without any (a server started outside MarkView) it still answers hosted Supabase.
    init(connections: [StudioServerConnection]) {
        let supabase = connections.filter { $0.variable.uppercased().contains("SUPABASE") }
        let simulated = supabase.filter { $0.mode == .simulated }
            .sorted { ($0.variable.contains("PUBLIC") ? 0 : 1, $0.variable) < ($1.variable.contains("PUBLIC") ? 0 : 1, $1.variable) }
        var seen = Set<String>()
        bases = simulated.map { Self.authBase(origin: $0.origin, basePath: $0.basePath) }.filter { seen.insert($0).inserted }
        issuer = bases.first
        realOrigins = supabase.filter { $0.mode == .real }.map(\.origin)
    }

    static func authBase(origin: String, basePath: String) -> String {
        basePath.hasSuffix("/auth/v1") ? origin + basePath : origin + basePath + "/auth/v1"
    }

    /// The same addresses answered, whatever the state.
    func sameConfiguration(_ other: StudioAuthMock?) -> Bool {
        guard let other else { return false }
        return bases == other.bases && issuer == other.issuer && realOrigins == other.realOrigins
    }

    // MARK: Addresses

    /// The GoTrue endpoint `url` names (`/token`, `/user`…) and the base it was reached at; nil when it is not this mock's.
    func endpoint(of url: URL) -> (path: String, base: String)? {
        guard let origin = StudioBridge.Origin(url: url) else { return nil }
        let path = url.path
        for base in bases {
            guard let baseURL = URL(string: base), let baseOrigin = StudioBridge.Origin(url: baseURL), baseOrigin == origin else { continue }
            let prefix = baseURL.path
            if path.hasPrefix(prefix + "/") { return (String(path.dropFirst(prefix.count)), base) }
        }
        let host = origin.host
        let hosted = origin.scheme == "https" && (host.hasSuffix(".supabase.co") || host.hasSuffix(".supabase.in"))
        let real = realOrigins.contains { URL(string: $0).flatMap(StudioBridge.Origin.init(url:)) == origin }
        guard hosted, !real, path.hasPrefix("/auth/v1/") else { return nil }
        return (String(path.dropFirst("/auth/v1".count)), origin.text + "/auth/v1")
    }

    // MARK: Answers

    /// Whom a request signs in, when, and in whose name the tokens are issued.
    private struct SignIn {
        var role: StudioRole
        var testTime: Date
        var issuer: String
    }

    /// The answer to `request`, or nil when it is not a request for this mock (it then goes to the rules).
    mutating func answer(_ request: StudioHTTPRequest, role: StudioRole, testTime: Date, generation: Int,
                         appOrigin: String?) -> StudioSimResponse? {
        guard let (endpoint, base) = endpoint(of: request.url) else { return nil }
        if state.generation != generation { state = State(generation: generation) }
        let signIn = SignIn(role: role, testTime: testTime, issuer: self.issuer ?? base)
        let body = request.jsonBody?.objectValue ?? [:]

        switch (request.method.uppercased(), endpoint) {
        case ("POST", "/token"), ("POST", "/verify"):
            // Every grant (password, refresh_token, pkce, id_token…) and every one-time code pass.
            return session(signIn)
        case ("POST", "/signup"):
            merge(metadata: body)
            // Auto-confirmed, so the application gets a session at once.
            return session(signIn)
        case ("GET", "/verify"):
            return confirmationLink(request.query, appOrigin: appOrigin, signIn)
        case ("GET", "/user"):
            return currentUser(request.headers["authorization"], signIn)
        case ("PUT", "/user"):
            return update(body, signIn)
        case ("GET", "/authorize"):
            return authorize(request.query, appOrigin: appOrigin, signIn)
        case (let method, let path):
            return Self.fixedAnswer(method, path, body: body)
        }
    }

    /// `GET /user`: the test user, for a request that carries a user's token.
    private func currentUser(_ authorization: String?, _ signIn: SignIn) -> StudioSimResponse {
        Self.bearerRefusal(authorization) ?? .json(200, user(role: signIn.role, testTime: signIn.testTime))
    }

    private func session(_ signIn: SignIn) -> StudioSimResponse {
        let signedIn = user(role: signIn.role, testTime: signIn.testTime)
        return .json(200, Self.session(user: signedIn, issuer: signIn.issuer, testTime: signIn.testTime))
    }

    private mutating func merge(metadata body: [String: StudioJSON]) {
        if let data = body["data"]?.objectValue { state.metadata.merge(data) { $1 } }
    }

    private mutating func update(_ body: [String: StudioJSON], _ signIn: SignIn) -> StudioSimResponse {
        merge(metadata: body)
        if let email = body["email"]?.stringValue, !email.isEmpty { state.email = email }
        if let phone = body["phone"]?.stringValue, !phone.isEmpty { state.phone = phone }
        // A new password is accepted and never kept.
        return .json(200, user(role: signIn.role, testTime: signIn.testTime))
    }

    /// Where an OAuth or e-mail link returns: `redirect_to`, else the application.
    private static func returnTarget(_ query: [String: String], appOrigin: String?) -> URL? {
        query["redirect_to"].flatMap(httpURL) ?? appOrigin.flatMap { URL(string: $0 + "/") }
    }

    /// The link of a confirmation or magic-link e-mail.
    private func confirmationLink(_ query: [String: String], appOrigin: String?, _ signIn: SignIn) -> StudioSimResponse {
        guard let target = Self.returnTarget(query, appOrigin: appOrigin) else { return session(signIn) }
        let pkce = (query["token"] ?? query["token_hash"] ?? "").hasPrefix("pkce_")
        return redirect(303, to: target, pkce: pkce, signIn)
    }

    /// OAuth: no provider is asked; the application gets its code (PKCE) or its tokens (implicit flow) at once.
    private func authorize(_ query: [String: String], appOrigin: String?, _ signIn: SignIn) -> StudioSimResponse {
        guard let target = Self.returnTarget(query, appOrigin: appOrigin) else {
            return .json(400, .object(["code": .number(400), "error_code": .string("validation_failed"), "msg": .string("redirect_to is missing")]))
        }
        let pkce = query["code_challenge"] != nil || query["flow_type"] == "pkce"
        return redirect(302, to: target, pkce: pkce, signIn)
    }

    /// The endpoints whose answer does not depend on the user; nil for one the mock does not have.
    private static func fixedAnswer(_ method: String, _ endpoint: String, body: [String: StudioJSON]) -> StudioSimResponse? {
        switch (method, endpoint) {
        case ("POST", "/logout"):
            return StudioSimResponse(status: 204, headers: [:], body: nil)
        case ("POST", "/otp"), ("POST", "/recover"), ("POST", "/magiclink"), ("POST", "/resend"):
            return .json(200, .object(body["phone"] == nil ? [:] : ["message_id": .string("markview-test-message")]))
        case ("GET", "/settings"):
            return .json(200, settings)
        case ("GET", "/.well-known/jwks.json"):
            // The tokens are HS256: clients verify them through GET /user, and no asymmetric key is published.
            return .json(200, .object(["keys": .array([])]))
        default:
            return nil
        }
    }

    /// The test user as GoTrue describes a user, with what the application changed in this generation.
    func user(role: StudioRole, testTime: Date) -> StudioJSON { Self.user(role: role, state: state, testTime: testTime) }

    /// The state that holds for `generation`: a new generation starts from the scenario's user again.
    func state(for generation: Int) -> State { state.generation == generation ? state : State(generation: generation) }

    static func user(role: StudioRole, state: State, testTime: Date) -> StudioJSON {
        let given = role.user.objectValue ?? [:]
        let id = given["id"]?.identityKey ?? "user-1"
        let email = state.email ?? given["email"]?.stringValue ?? "tester@example.test"
        let phone = state.phone ?? given["phone"]?.stringValue ?? ""
        let time = StudioJSON.string(iso(testTime))
        var app = given["app_metadata"]?.objectValue ?? ["provider": .string("email"), "providers": .array([.string("email")])]
        // The scenario's role is the application's role, which only the server sets (app_metadata).
        if given["app_metadata"] == nil, let appRole = given["role"], appRole.stringValue != nil { app["role"] = appRole }
        var metadata = given["user_metadata"]?.objectValue ?? defaultMetadata(given, id: id, email: email)
        metadata.merge(state.metadata) { $1 }
        let identity = StudioJSON.object([
            "identity_id": .string("markview-test-identity"), "id": .string(id), "user_id": .string(id), "provider": .string("email"),
            "identity_data": .object(["email": .string(email), "email_verified": .bool(true), "phone_verified": .bool(false), "sub": .string(id)]),
            "email": .string(email), "last_sign_in_at": time, "created_at": time, "updated_at": time,
        ])
        return .object([
            "id": .string(id), "aud": .string("authenticated"), "role": .string("authenticated"), "email": .string(email),
            "phone": .string(phone), "email_confirmed_at": time, "confirmed_at": time, "last_sign_in_at": time,
            "created_at": time, "updated_at": time, "app_metadata": .object(app), "user_metadata": .object(metadata),
            "identities": .array([identity]), "is_anonymous": .bool(false),
        ])
    }

    /// The scenario user's own fields (first name, avatar…) as sign-up data, with the names Supabase uses.
    private static func defaultMetadata(_ given: [String: StudioJSON], id: String, email: String) -> [String: StudioJSON] {
        let reserved: Set<String> = ["id", "email", "phone", "role", "app_metadata", "user_metadata", "token", "password"]
        var metadata = given.filter { !reserved.contains($0.key) }
        if let name = given["name"], name.stringValue != nil, metadata["full_name"] == nil { metadata["full_name"] = name }
        metadata["email"] = .string(email)
        metadata["email_verified"] = .bool(true)
        metadata["sub"] = .string(id)
        return metadata
    }

    static func session(user: StudioJSON, issuer: String, testTime: Date) -> StudioJSON {
        .object([
            "access_token": .string(accessToken(user: user, issuer: issuer, testTime: testTime)), "token_type": .string("bearer"),
            "expires_in": .number(lifetime), "expires_at": .number(expiresAt(testTime)), "refresh_token": .string(refreshToken),
            "user": user,
        ])
    }

    /// A Supabase access token of `user`: the claims GoTrue writes, signed by `StudioTestJWT`. It depends only on the user,
    /// the issuer and the test time, so every answer of a generation carries the same token.
    static func accessToken(user: StudioJSON, issuer: String, testTime: Date) -> String {
        let issued = seconds(testTime)
        return StudioTestJWT.make([
            "iss": .string(issuer), "sub": user["id"] ?? .string("user-1"), "aud": .string("authenticated"),
            "exp": .number(issued + lifetime), "iat": .number(issued), "email": user["email"] ?? .string(""),
            "phone": user["phone"] ?? .string(""), "app_metadata": user["app_metadata"] ?? .object([:]),
            "user_metadata": user["user_metadata"] ?? .object([:]), "role": .string("authenticated"), "aal": .string("aal1"),
            "amr": .array([.object(["method": .string("password"), "timestamp": .number(issued)])]),
            "session_id": .string(sessionID), "is_anonymous": .bool(false),
        ])
    }

    static func seconds(_ date: Date) -> Double { floor(date.timeIntervalSince1970) }
    /// A year after the test time: the page's clock and a server on the scenario's clock both accept the session.
    static func expiresAt(_ testTime: Date) -> Double { seconds(testTime) + lifetime }

    // The formatter stays behind its lock while independent page and server requests use it.
    private static let isoFormatter: OSAllocatedUnfairLock<ISO8601DateFormatter> = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return OSAllocatedUnfairLock(uncheckedState: formatter)
    }()

    static func iso(_ date: Date) -> String { isoFormatter.withLock { $0.string(from: date) } }

    private func redirect(_ status: Int, to target: URL, pkce: Bool, _ signIn: SignIn) -> StudioSimResponse {
        guard var components = URLComponents(url: target, resolvingAgainstBaseURL: false) else {
            return .json(400, .object(["code": .number(400), "error_code": .string("validation_failed"), "msg": .string("redirect_to is not an address")]))
        }
        if pkce {
            components.percentEncodedQuery = [components.percentEncodedQuery, "code=" + Self.code].compactMap { $0 }.filter { !$0.isEmpty }
                .joined(separator: "&")
        } else {
            let signedIn = user(role: signIn.role, testTime: signIn.testTime)
            let token = Self.accessToken(user: signedIn, issuer: signIn.issuer, testTime: signIn.testTime)
            components.percentEncodedFragment = "access_token=\(token)&expires_at=\(Int(Self.expiresAt(signIn.testTime)))&expires_in=\(Int(Self.lifetime))"
                + "&refresh_token=\(Self.refreshToken)&token_type=bearer&type=signup"
        }
        let location = components.url?.absoluteString ?? target.absoluteString
        return StudioSimResponse(status: status, headers: ["location": location, "content-type": "text/html; charset=utf-8"], body: nil)
    }

    /// GoTrue's answer to `GET /user` without a user's token: signed out, or an API key in place of a session.
    private static func bearerRefusal(_ header: String?) -> StudioSimResponse? {
        let token = header.flatMap { $0.lowercased().hasPrefix("bearer ") ? String($0.dropFirst(7)).trimmingCharacters(in: .whitespaces) : nil } ?? ""
        guard !token.isEmpty else {
            return .json(401, .object(["code": .number(401), "error_code": .string("no_authorization"),
                                       "msg": .string("This endpoint requires a valid Bearer token")]))
        }
        guard StudioTestJWT.claims(of: token)?["sub"]?.identityKey?.isEmpty == false else {
            return .json(403, .object(["code": .number(403), "error_code": .string("bad_jwt"), "msg": .string("invalid claim: missing sub claim")]))
        }
        return nil
    }

    private static func httpURL(_ text: String) -> URL? {
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host != nil else { return nil }
        return url
    }

    /// Every sign-in method enabled, sign-up open and auto-confirmed.
    static let settings: StudioJSON = .object([
        "external": .object(Dictionary(uniqueKeysWithValues: [
            "anonymous_users", "apple", "azure", "bitbucket", "discord", "email", "facebook", "figma", "github", "gitlab", "google",
            "kakao", "keycloak", "linkedin", "linkedin_oidc", "notion", "phone", "slack", "slack_oidc", "spotify", "twitch", "twitter",
            "workos", "zoom",
        ].map { ($0, StudioJSON.bool(true)) })),
        "disable_signup": .bool(false), "mailer_autoconfirm": .bool(true), "phone_autoconfirm": .bool(true),
        "sms_provider": .string("twilio"), "saml_enabled": .bool(false),
    ])

    // MARK: Project

    /// Whether the app at `appFolder` uses Supabase: it, or a workspace package it depends on, depends on a `@supabase/`
    /// package (`@supabase/supabase-js`, `@supabase/ssr`, the auth helpers). Reads files: call it off the main thread.
    static func usesSupabase(appFolder: URL, root: URL) -> Bool {
        func depends(_ folder: URL) -> Bool {
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("package.json")), data.count <= 1_000_000,
                  let manifest = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
            return ["dependencies", "devDependencies", "peerDependencies"].contains { key in
                ((manifest[key] as? [String: Any]) ?? [:]).keys.contains { $0.hasPrefix("@supabase/") }
            }
        }
        return depends(appFolder) || StudioConnections.workspacePackages(of: appFolder, root: root).contains(where: depends)
    }

    /// The test value of a variable holding the secret JWTs are signed with (`SUPABASE_JWT_SECRET`, `JWT_SECRET`): the test
    /// signing key, so a server that verifies the mock's access tokens itself accepts them; nil for other variables.
    static func signingSecretTestValue(for name: String) -> String? {
        let upper = name.uppercased()
        return upper.contains("JWT") && upper.contains("SECRET") ? StudioTestJWT.key : nil
    }

    /// What the Environment panel says about the mock.
    var note: String {
        let addresses = bases.isEmpty ? "hosted Supabase" : bases.joined(separator: ", ") + " and hosted Supabase"
        return "Sign-in, sign-up, verification, password reset, OAuth and sign-out at \(addresses) succeed with any input and sign "
            + "in the scenario's test user, with test tokens. Nothing reaches Supabase."
    }
}
