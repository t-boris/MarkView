// REQ-001 and REQ-011: which projects are opened, and the session log.
import AppKit
import WebKit
import MarkViewCore
import XCTest
@testable import MarkView

/// Which projects UI Studio opens and what it says it cannot simulate (REQ-001).
@MainActor
func targetChecks() {
    let run = StudioTargetChecks()
    run.checkWebTargets()
    defer { try? run.fm.removeItem(at: run.base) }
    run.checkElectronAndServerTargets()
}

@MainActor
final class StudioTargetChecks {
    var fm: FileManager!
    var base: URL!

    func project(_ name: String, _ package: [String: Any], files: [String: String] = [:]) -> URL {
        let folder = base.appendingPathComponent(name)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: package) { try? data.write(to: folder.appendingPathComponent("package.json")) }
        for (path, text) in files {
            let url = folder.appendingPathComponent(path)
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
        return folder
    }
}

extension StudioTargetChecks {
    func checkWebTargets() {
        fm = FileManager.default
        base = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-targets-\(UUID().uuidString)").resolvingSymlinksInPath()

        let svelte = project("svelte-webpack", ["scripts": ["dev": "webpack serve --port 8085"],
                                                "dependencies": ["svelte": "^4.0.0"], "devDependencies": ["webpack": "^5.0.0"]])
        let svelteTarget = WebAppPreview.targets(root: svelte).first
        studioCheck("REQ-001 a project without React or Vite is opened (Svelte with webpack)",
              svelteTarget != nil && svelteTarget?.ports.first == 8085 && svelteTarget?.isElectron == false,
              "\(String(describing: svelteTarget))")
        studioCheck("REQ-001 a client-rendered target has nothing to disclose", svelteTarget.map(StudioTargetLimits.disclosures(for:))?.isEmpty == true)

        let next = project("next-app", ["scripts": ["dev": "next dev"], "dependencies": ["next": "15.0.0", "react": "19.0.0"]])
        let nextTarget = WebAppPreview.targets(root: next).first
        let nextNotes = nextTarget.map(StudioTargetLimits.disclosures(for:)) ?? []
        studioCheck("REQ-001 a framework that renders on the server is still opened", nextTarget != nil)
        studioCheck("REQ-001 server rendering is disclosed with what is simulated and what is not", nextNotes.contains { $0.contains("renders on the server")
              && $0.contains("Server connections") && $0.contains("not simulated") },
              nextNotes.joined(separator: " | "))
    }

    func checkElectronAndServerTargets() {
        let electron = project("electron-app", ["main": "main.js", "scripts": ["dev": "electron .", "dev:web": "vite --port 5199"],
                                                "devDependencies": ["electron": "^33.0.0", "vite": "^6.0.0"]],
                               files: ["src/preload.ts": "import { contextBridge } from 'electron'\ncontextBridge.exposeInMainWorld('desktop', { open: () => 1 })\n"])
        let electronTarget = WebAppPreview.targets(root: electron).first
        let electronNotes = electronTarget.map(StudioTargetLimits.disclosures(for:)) ?? []
        studioCheck("REQ-001 an Electron app runs its renderer as a web page, without Electron",
              electronTarget?.isElectron == true && electronTarget?.command.contains("dev:web") == true
                && electronTarget?.command.contains("electron .") == false, "\(String(describing: electronTarget))")
        studioCheck("REQ-016 the main process and preload are disclosed as not running, their bridge as simulated, synchronous IPC as not",
              electronNotes.contains { $0.contains("main process, preload scripts and native modules do not run")
                  && $0.contains("simulated like any other API") && $0.contains("http://electron.ipc/") && $0.contains("(sendSync) and native modules are not simulated") },
              electronNotes.joined(separator: " | "))
        studioCheck("REQ-016 the preload's globals are simulated under their real names", StudioTargetLimits.electronGlobals(in: electron) == ["desktop"])

        let django = base.appendingPathComponent("django")
        try? fm.createDirectory(at: django, withIntermediateDirectories: true)
        try? "".write(to: django.appendingPathComponent("manage.py"), atomically: true, encoding: .utf8)
        let djangoNotes = WebAppPreview.targets(root: django).first.map(StudioTargetLimits.disclosures(for:)) ?? []
        studioCheck("REQ-001 server-rendered pages disclose that the database is not simulated and the clock follows only Node servers",
              djangoNotes.contains { $0.contains("its database is not") && $0.contains("only Node servers") }, djangoNotes.joined(separator: " | "))
    }
}

// Constants live above the entry point below: a top-level `let` after it is not initialized yet when `run()` starts.
/// REQ-020: an application that sends every page to its sign-in page until the form is submitted (a cookie then signs the user in).
let signInServer = #"""
import http.server, sys
class Handler(http.server.BaseHTTPRequestHandler):
    def page(self, status, body, location=None):
        self.send_response(status)
        if location:
            self.send_header('Location', location)
        self.send_header('Content-Type', 'text/html; charset=utf-8')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def do_GET(self):
        signed = 'session=ok' in (self.headers.get('Cookie') or '')
        if self.path.startswith('/auth/login'):
            return self.page(200, b'<!doctype html><html><head><title>Sign in</title></head><body><input id="email"><input id="password" type="password"><button id="go" type="button" onclick="document.cookie=\'session=ok; path=/\'; location.href=\'/dashboard\'">Sign in</button></body></html>')
        if not signed:
            return self.page(302, b'', '/auth/login')
        self.page(200, b'<!doctype html><html><head><title>Dashboard</title></head><body><p id="dash">Dashboard</p></body></html>')
    def log_message(self, *args):
        pass
server = http.server.HTTPServer(('127.0.0.1', int(sys.argv[1])), Handler)
print('http://127.0.0.1:%s/' % sys.argv[1], flush=True)
server.serve_forever()
"""#

/// REQ-011: the session log shows what could not be seen before: a server redirect to the sign-in page, rule preparations that
/// ran out of time and the server's output, in the drawer and in `.dde/studio/session.log`, and never the project's real
/// secret, which the server prints.
@MainActor
func logChecks() async {
    let run = StudioLogChecks()
    await run.startLoggedSession()
    defer { try? run.fm.removeItem(at: run.root) }
    await run.checkRedirectLog()
    await run.checkLogContents()
}

@MainActor
final class StudioLogChecks {
    var fm: FileManager!
    var root: URL!
    var session: StudioSession!

    func logFile() -> String { (try? String(contentsOf: StudioStore.logURL(root), encoding: .utf8)) ?? "" }
}

extension StudioLogChecks {
    func startLoggedSession() async {
        watchdog.reached("The session log keeps redirects, preparations and server output, without the secret")
        fm = FileManager.default
        root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-log-\(UUID().uuidString)").resolvingSymlinksInPath()
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        try? ratesServer.write(to: root.appendingPathComponent("server.py"), atomically: true, encoding: .utf8)
        try? "API_URL=http://rates.example.test/v2\nAPI_SECRET=\(fakeServerSecret)\n".write(to: root.appendingPathComponent(".env.local"), atomically: true, encoding: .utf8)
        // The agent takes longer than the session's preparation deadline: the preparation ahead of the page and the one for the
        // server's request both time out.
        studioAssistant.answer = { _ in
            try await Task.sleep(nanoseconds: 1_600_000_000)
            return try CLICompletion.Result(text: "", structured: ["rules": [], "assumptions": []], inputTokens: 1, outputTokens: 1, costUSD: 0)
        }
        let limits = StudioSession.preparationLimits
        StudioSession.preparationLimits = StudioPreparationLimits(deadline: 1, aheadDeadline: 1, queueWait: 10, maxAttempts: 1, maxConcurrent: 2, maxContracts: 40)
        let port = studioFreePort()
        session = StudioSession(root: root)
        StudioSession.preparationLimits = limits
        session.start(WebAppTarget(folder: root, label: "rates", command: "python3 server.py \(port) verbose", ports: [port]))
        _ = await studioWaitUntil(90) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
        studioCheck("REQ-011 the session with a slow agent opens", session.appURL != nil, "\(session.state) \(session.stateDetail)")
        // The first render ends when the server's request was answered without a rule.
        var rate = ""
        for _ in 0..<150 where rate.isEmpty {
            rate = ((try? await session.call("return document.getElementById('rate') ? document.getElementById('rate').textContent : '';")) as? String) ?? ""
            if rate.isEmpty { try? await Task.sleep(nanoseconds: 200_000_000) }
        }
        studioCheck("REQ-011 the page renders without the rule that timed out", rate == "error", rate)
    }

    func checkRedirectLog() async {
        // The server sends the page elsewhere; the person sees only the sign-in page.
        let account = URL(string: "/account", relativeTo: session.appURL)?.absoluteString ?? ""
        _ = try? await session.call("location.href = target; return true;", ["target": account])
        let redirected = await studioWaitUntil(30) { logFile().contains("Server redirect") }
        let redirect = logFile().split(separator: "\n").first { $0.contains("Server redirect") }.map(String.init) ?? ""
        studioCheck("REQ-011 the log file has the server redirect from the page to the sign-in page", redirected
              && redirect.contains("/account → ") && redirect.contains("/auth/login") && redirect.contains(StudioLogFormat.tag(.navigation, problem: true)), redirect)
        studioCheck("REQ-011 the drawer has the redirect, counted as a problem", session.sessionLog.entries.contains {
            $0.kind == .navigation && $0.problem && $0.text.contains("/auth/login") } && session.sessionLog.problems > 0)
    }

    func checkLogContents() async {
        _ = await studioWaitUntil(30) { logFile().contains("GET http://rates.example.test/v2/rates: timedOut") }
        let lines = logFile().split(separator: "\n").map(String.init)
        func tagged(_ kind: StudioLogEntry.Kind, _ problem: Bool, _ text: String) -> Bool {
            lines.contains { $0.contains(StudioLogFormat.tag(kind, problem: problem) + text) }
        }
        let ahead = lines.first { $0.contains("Page /: server requests: timedOut after") } ?? ""
        studioCheck("REQ-011 the log has the preparation ahead of the page timing out, with its message", ahead.contains(StudioLogFormat.tag(.preparation, problem: true))
              && ahead.contains("did not finish within 1 s"), lines.filter { $0.contains("preparation") }.joined(separator: "\n"))
        studioCheck("REQ-011 the log has the start of a preparation", tagged(.preparation, false, "Preparing Page /: server requests"))
        studioCheck("REQ-011 the log has the server request's preparation timing out",
              tagged(.preparation, true, "GET http://rates.example.test/v2/rates: timedOut after"))
        studioCheck("REQ-011 the log has the server's own request and how it was answered",
              tagged(.request, false, "GET http://rates.example.test/v2/rates · server · preparing"))
        studioCheck("REQ-011 the log has the page loads", tagged(.navigation, false, "Loading http://"))
        studioCheck("REQ-011 the log has the server's output, an error line as a problem", tagged(.server, false, "loaded the key ")
              && tagged(.server, true, "Error: the rates service is not configured"), lines.filter { $0.contains(" server ") }.joined(separator: "\n"))
        let everything = logFile() + session.sessionLog.entries.map(\.text).joined(separator: "\n")
        studioCheck("REQ-011 the real secret the server printed reaches neither the log file nor the drawer", !everything.contains(fakeServerSecret)
              && lines.contains { $0.contains("loaded the key [redacted:API_SECRET] from .env.local") }
              && lines.contains { $0.contains("/rates?key=[redacted:API_SECRET]") }, lines.filter { $0.contains("key") }.joined(separator: "\n"))
        await session.close()
    }
}
