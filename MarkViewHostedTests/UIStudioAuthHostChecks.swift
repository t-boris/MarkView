// REQ-010: sign-in always passes in the mock-up.
import AppKit
import WebKit
import MarkViewCore
import XCTest
@testable import MarkView

@MainActor
func authChecks() async {
    let run = StudioAuthChecks()
    run.writeAuthProject()
    defer { try? run.fm.removeItem(at: run.root) }
    await run.checkSignedOutRedirect()
    await run.checkPasswordSignIn()
    await run.checkOAuthSignIn()
    await run.checkExternalProvider()
    await run.checkNavigateStepAndSecrets()
}

@MainActor
final class StudioAuthChecks {
    var fm: FileManager!
    var root: URL!
    var promptsBefore: Int = 0
    var port: Int = 0
    var session: StudioSession!

    func value(_ id: String) async -> String {
        ((try? await session.call("const e = document.getElementById(id); return e ? e.textContent : '';", ["id": id])) as? String) ?? ""
    }

    func waitFor(_ id: String) async -> String {
        var found = ""
        for _ in 0..<600 where found.isEmpty {
            found = await value(id)
            if found.isEmpty { try? await Task.sleep(nanoseconds: 50_000_000) }
        }
        return found
    }

    func click(_ id: String) async { _ = try? await session.call("document.getElementById(id).click(); return true;", ["id": id]) }

    func go(_ path: String) async {
        let target = URL(string: path, relativeTo: session.appURL)?.absoluteString ?? path
        _ = try? await session.call("location.href = target; return true;", ["target": target])
    }

    func path() -> String { session.webView.url?.path ?? "" }

    func runtime() async -> Bool { ((try? await session.call("return typeof window.__markviewStudio === 'object';")) as? Bool) == true }

    func callbacks() -> [[String: String]] {
        ((try? String(contentsOf: root.appendingPathComponent("callbacks.log"), encoding: .utf8)) ?? "").split(separator: "\n")
            .compactMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: String] }
    }

    func logged(_ text: String) -> Bool { session.sessionLog.entries.contains { $0.kind == .navigation && $0.text.contains(text) } }
}

extension StudioAuthChecks {
    func writeAuthProject() {
        watchdog.reached("Sign-in always passes in the mock-up (REQ-010)")
        fm = FileManager.default
        root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-auth-\(UUID().uuidString)").resolvingSymlinksInPath()
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        try? authServer.write(to: root.appendingPathComponent("server.py"), atomically: true, encoding: .utf8)
        try? #"{"name":"auth-fixture","private":true,"dependencies":{"@supabase/ssr":"0.8.0","@supabase/supabase-js":"2.99.3"}}"#
            .write(to: root.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        try? ("NEXT_PUBLIC_SUPABASE_URL=http://supabase.example.test\nNEXT_PUBLIC_SUPABASE_ANON_KEY=\(authFixtureAnonKey)\n"
              + "SUPABASE_JWT_SECRET=\(authFixtureJWTSecret)\n").write(to: root.appendingPathComponent(".env.local"), atomically: true, encoding: .utf8)
        let assistant = Assistant()
        assistant.proposal = ["rules": [], "assumptions": ["Nothing else is needed."]]
        studioAssistant.answer = { request in try assistant.respond(request) }
        promptsBefore = studioAssistant.requests.count
        port = studioFreePort()
        session = StudioSession(root: root)
    }

    func checkSignedOutRedirect() async {
        session.start(WebAppTarget(folder: root, label: "auth", command: "python3 server.py \(port)", ports: [port]))
        _ = await studioWaitUntil(90) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
        studioCheck("REQ-010 a Supabase project opens with the built-in Supabase Auth in the Environment panel", session.appURL != nil
              && session.dependencies.contains { $0.id == StudioAuthMock.dependencyID && $0.mode == .simulated },
              "\(session.state) \(session.stateDetail) \(session.dependencies.map(\.id))")

        // The protected page sends a signed-out visitor to sign in.
        await go("/account")
        let login = await waitFor("login")
        studioCheck("REQ-010 the server's session check sends a signed-out visitor to the sign-in page", login == "Sign in" && path() == "/auth/login",
              "\(login) at \(path())")
    }

    func checkPasswordSignIn() async {
        // A password sign-in with made-up credentials.
        await click("password")
        let email = await waitFor("email")
        let refused = await value("login")
        studioCheck("REQ-010 any e-mail and password sign in, and the server's check (GET /user) lets the test user in",
              email == "tester@example.test" && path() == "/account", "\(email) at \(path()) · \(refused)")
        studioCheck("REQ-010 a server that verifies the access token with its JWT secret accepts it", await value("verified") == "True")
        studioCheck("REQ-010 the scenario's role is the user's app_metadata role", await value("role") == "member")
        studioCheck("REQ-010 the session cookie is in @supabase/ssr's format", Int(await value("chunks")) ?? 0 >= 1)
        studioCheck("REQ-010 the server's own auth requests are simulated", session.requests.contains {
            $0.transport == "server" && $0.contract == "GET http://supabase.example.test/auth/v1/user" && $0.outcome == "simulated" && $0.status == 200
        }, session.requests.map { "\($0.transport) \($0.contract) \($0.outcome)" }.joined(separator: " | "))
    }

    func checkOAuthSignIn() async {
        // OAuth: the simulated /authorize returns to the application's callback, whose server exchanges the code.
        await go("/signout")
        _ = await waitFor("login")
        await click("google")
        let oauthEmail = await waitFor("email")
        studioCheck("REQ-010 OAuth: the simulated /authorize lands on the app callback with the code, and its exchange signs in",
              oauthEmail == "tester@example.test" && path() == "/account" && callbacks().last == ["code": StudioAuthMock.code, "verifier": "fixture-verifier"],
              "\(oauthEmail) at \(path()) · \(callbacks())")
        studioCheck("REQ-010 the navigation to /authorize and its redirect are in the session log",
              logged("/auth/v1/authorize?provider=google") && logged("Simulated redirect 302") && logged("back into the application"),
              session.sessionLog.entries.filter { $0.kind == .navigation }.suffix(6).map(\.text).joined(separator: "\n"))

        // The same from a server redirect (a server action's signInWithOAuth).
        await go("/signout")
        _ = await waitFor("login")
        await go("/auth/server-oauth")
        let serverEmail = await waitFor("email")
        studioCheck("REQ-010 a server redirect to /authorize is followed the same way", serverEmail == "tester@example.test"
              && callbacks().last == ["code": StudioAuthMock.code, "verifier": "server-verifier"], "\(serverEmail) at \(path()) · \(callbacks())")
        studioCheck("REQ-010 the redirect the session took over is not reported as a page that did not load",
              !session.sessionLog.entries.contains { $0.text.contains("did not load") } && session.notice == nil,
              session.sessionLog.entries.filter { $0.problem }.map(\.text).joined(separator: "\n"))
    }

    func checkExternalProvider() async {
        // An external provider: a local stand-in page, then back with a code and the state.
        await go("/auth/login")
        _ = await waitFor("login")
        await click("external")
        let proceed = await waitFor("continue")
        let title = ((try? await session.call("return document.title;")) as? String) ?? ""
        studioCheck("REQ-010 an external sign-in page is a local stand-in that sends nothing", proceed == "Continue as Test User"
              && session.webView.url?.host == "accounts.idp.example" && title.contains("nothing is sent"), "\(proceed) \(title) \(session.webView.url?.absoluteString ?? "")")
        studioCheck("REQ-010 the stand-in page runs without the page runtime", !(await runtime()))
        await click("continue")
        let code = await waitFor("code")
        let state = await value("state")
        studioCheck("REQ-010 Continue as Test User returns to redirect_uri with a code and the state", code == StudioAuthMock.code
              && state == "st-42" && path() == "/oauth/callback", "\(code) \(state) at \(path())")
        studioCheck("REQ-010 the application's page has the runtime again, and no page message was rejected", await runtime() && session.rejectedMessages == 0,
              "rejected \(session.rejectedMessages)")
        studioCheck("REQ-010 the external page is in the session log", logged("leaves the application: a simulated external page is shown"))
    }

    func checkNavigateStepAndSecrets() async {
        // A navigate step must hit the server, not just change the address in browser history: middleware redirects it.
        await go("/signout")
        _ = await waitFor("login")
        let originalScenario = session.scenario
        var protectedNavigation = originalScenario
        protectedNavigation.route = "/auth/login"
        protectedNavigation.steps = [StudioStep(action: .navigate, text: "/account")]
        protectedNavigation.expectedPath = "/auth/login"
        session.activate(protectedNavigation)
        _ = await studioWaitUntil(60) { session.busy == nil }
        let redirectedLogin = await value("login")
        studioCheck("a navigate step follows the server's authentication redirect", path() == "/auth/login" && redirectedLogin == "Sign in",
              "at \(path())")

        // BUG-177: on a page React hydrates, a step waits until React has taken its element over. The button is in the page at
        // once and listens only 1.5 s later; a click made before that reaches nobody.
        var hydrating = originalScenario
        hydrating.route = "/hydrates"
        hydrating.steps = [StudioStep(action: .click, selector: "#send")]
        hydrating.expectedPath = "/hydrates"
        session.activate(hydrating)
        _ = await studioWaitUntil(60) { session.busy == nil }
        let heard = await value("out")
        studioCheck("BUG-177 a step waits until the page's code listens to its element", heard == "heard" && path() == "/hydrates"
              && session.sessionLog.entries.contains { $0.text.contains("until the page's code listened to its element") },
              "\(heard) at \(path()) · \(session.restoreProblem ?? "restored")")

        let everything = session.sessionLog.entries.map(\.text).joined() + session.requests.map(\.url).joined()
            + studioAssistant.requests.dropFirst(promptsBefore).map(\.prompt).joined() + session.serverLog
        studioCheck("REQ-010 the fixture's real key and JWT secret reach no log or prompt", !everything.contains(authFixtureAnonKey)
              && !everything.contains(authFixtureJWTSecret))
        await session.close()
    }
}

/// No real anon key is present, as in a fresh checkout of the master portal. Discovery must still give the server and the
/// browser a valid-shaped test key; the app refuses to call Auth when that key is malformed.
@MainActor
func authWithoutRealKeyChecks() async {
    let run = StudioKeylessAuthChecks()
    await run.openKeylessProject()
    defer { try? run.fm.removeItem(at: run.root) }
    await run.checkMockSignIn()
    await run.checkSimulatedAuthRequests()
}

@MainActor
final class StudioKeylessAuthChecks {
    var fm: FileManager!
    var root: URL!
    var session: StudioSession!
    var email: String = ""
}

extension StudioKeylessAuthChecks {
    func openKeylessProject() async {
        watchdog.reached("Supabase sign-in without a real anon key")
        fm = FileManager.default
        root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-no-auth-key-\(UUID().uuidString)").resolvingSymlinksInPath()
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        try? authServer.write(to: root.appendingPathComponent("server.py"), atomically: true, encoding: .utf8)
        try? #"{"name":"auth-no-key-fixture","private":true,"dependencies":{"@supabase/ssr":"0.8.0"}}"#
            .write(to: root.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        try? "NEXT_PUBLIC_SUPABASE_URL=http://supabase.example.test\n".write(to: root.appendingPathComponent(".env.local"), atomically: true, encoding: .utf8)
        let assistant = Assistant()
        assistant.proposal = ["rules": [], "assumptions": ["Nothing else is needed."]]
        studioAssistant.answer = { request in try assistant.respond(request) }
        let port = studioFreePort()
        session = StudioSession(root: root)
        session.start(WebAppTarget(folder: root, label: "auth without key", command: "python3 server.py \(port)", ports: [port]))
        _ = await studioWaitUntil(90) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
    }

    func checkMockSignIn() async {
        let loginURL = URL(string: "/auth/login", relativeTo: session.appURL)?.absoluteString ?? ""
        _ = try? await session.call("location.href = target; return true;", ["target": loginURL])
        for _ in 0..<600 {
            if (try? await session.call("return !!document.getElementById('password');")) as? Bool == true { break }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        _ = try? await session.call("document.getElementById('password')?.click(); return true;")
        email = ""
        for _ in 0..<600 {
            email = (try? await session.call("return document.getElementById('email')?.textContent || '';")) as? String ?? ""
            if !email.isEmpty { break }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    func checkSimulatedAuthRequests() async {
        let page = session.webView.url?.path ?? ""
        let authRequests = session.requests.filter { $0.contract.contains("/auth/v1/") && $0.outcome == "simulated" }
        studioCheck("a project with no real Supabase key signs in through the mock and passes server authentication",
              email == "tester@example.test" && page == "/account"
              && authRequests.contains { $0.method == "POST" && $0.status == 200 }
              && authRequests.contains { $0.method == "GET" && $0.transport == "server" && $0.status == 200 },
              "\(email) at \(page); simulated auth requests: \(authRequests.count)")
        await session.close()
    }
}
