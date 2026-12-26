// REQ-007: the development server's own requests.
import AppKit
import WebKit
import MarkViewCore
import XCTest
@testable import MarkView

/// A server that was already running is used and left running (AC-18).
@MainActor
func externalServerCheck() async {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-external-\(UUID().uuidString)").resolvingSymlinksInPath()
    try? fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    try? "<!doctype html><title>External</title><p>External</p>".write(to: root.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
    let port = studioFreePort()
    let external = Process()
    external.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    external.arguments = ["python3", "-m", "http.server", String(port), "--bind", "127.0.0.1"]
    external.currentDirectoryURL = root
    external.standardOutput = FileHandle.nullDevice
    external.standardError = FileHandle.nullDevice
    try? external.run()
    var answering = false
    for _ in 0..<80 where !answering {
        answering = await WebAppPreview.firstAnswering([port], timeout: 0.5) != nil
        if !answering { try? await Task.sleep(nanoseconds: 250_000_000) }
    }
    studioCheck("the external server answers before the session opens", answering)
    let session = StudioSession(root: root)
    session.start(WebAppTarget(folder: root, label: "external", command: "python3 -m http.server \(port)", ports: [port]))
    _ = await studioWaitUntil(60) { [.ready, .degraded, .failed].contains(session.state) }
    studioCheck("AC-18 an already running server is used, not started again", session.appURL != nil && !session.ownsServer,
          "\(session.state) \(session.stateDetail) owns=\(session.ownsServer)")
    await session.close()
    let still = await WebAppPreview.firstAnswering([port], timeout: 1)
    studioCheck("AC-18 closing the session leaves an external server running", still != nil)
    external.terminate()
}

/// REQ-007, DEC-006: a server-rendered target whose server calls another service itself. The server loads `.env.local` like
/// dotenv (the environment wins), calls `API_URL/rates` with `Bearer $API_SECRET` and renders the rate; it writes only booleans
/// about what it saw to `seen.json`. REQ-011: `/account` answers 307 to the sign-in page `/auth/login`, and with `verbose` the
/// server prints the file's real secret in the shapes a log line takes (alone, as a bearer value, in a query).
let ratesServer = #"""
import json, os, sys, urllib.request
from http.server import BaseHTTPRequestHandler, HTTPServer
from_file = {}
for line in open('.env.local'):
    line = line.strip()
    if line and not line.startswith('#') and '=' in line:
        key, value = line.split('=', 1)
        from_file[key.strip()] = value.strip()
        os.environ.setdefault(key.strip(), value.strip())
if sys.argv[2:] == ['verbose']:
    real = from_file.get('API_SECRET', '')
    print('loaded the key ' + real + ' from .env.local', flush=True)
    print('Authorization: Bearer ' + real, flush=True)
    print('calling ' + from_file.get('API_URL', '') + '/rates?key=' + real, flush=True)
    print('Error: the rates service is not configured for ' + real, flush=True)
class Handler(BaseHTTPRequestHandler):
    def page(self, status, body, location=None):
        self.send_response(status)
        if location:
            self.send_header('Location', location)
        self.send_header('Content-Type', 'text/html; charset=utf-8')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def do_GET(self):
        if self.path.startswith('/account'):
            return self.page(307, b'', '/auth/login')
        if self.path.startswith('/auth/login'):
            return self.page(200, b'<!doctype html><html><head><title>Sign in</title></head><body><p id="login">Sign in</p></body></html>')
        base = os.environ.get('API_URL', '')
        try:
            request = urllib.request.Request(base + '/rates', headers={'Authorization': 'Bearer ' + os.environ.get('API_SECRET', '')})
            with urllib.request.urlopen(request, timeout=3) as answer:
                rate = str(json.loads(answer.read()).get('rate'))
        except Exception:
            rate = 'error'
        with open('renders.log', 'a') as renders:
            renders.write(self.path + '\n')
        with open('seen.json', 'w') as seen:
            json.dump({'simulated': base.startswith('http://127.0.0.1:'), 'testSecret': os.environ.get('API_SECRET', '').startswith('markview-test-'),
                       'clock': bool(os.environ.get('MARKVIEW_STUDIO_CLOCK')), 'noProxy': '127.0.0.1' in os.environ.get('NO_PROXY', '')}, seen)
        body = ('<!doctype html><html><head><title>Rates</title></head><body><p id="rate">%s</p><p id="pid">%d</p></body></html>' % (rate, os.getpid())).encode()
        self.send_response(200)
        self.send_header('Content-Type', 'text/html; charset=utf-8')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def log_message(self, *args):
        pass
class FastHTTPServer(HTTPServer):
    def server_bind(self):
        import socketserver
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address[:2]
server = FastHTTPServer(('127.0.0.1', int(sys.argv[1])), Handler)
print('http://127.0.0.1:%s/' % sys.argv[1], flush=True)
server.serve_forever()
"""#

/// The real value of the rates server's `API_SECRET` in its `.env.local`; it must reach no prompt, log or saved file.
let fakeServerSecret = "real-secret-do-not-leak-4711"

@MainActor
func serverRequestChecks() async {
    let run = StudioServerRequestChecks()
    await run.prepareRatesProject()
    defer { try? run.fm.removeItem(at: run.root) }
    await run.checkServerIsFound()
    await run.checkResetAndGateway()
    await run.checkErrorScenario()
    await run.checkSwitchToReal()
}

@MainActor
final class StudioServerRequestChecks {
    var fm: FileManager!
    var root: URL!
    var secret: String = ""
    var promptsBefore: Int = 0
    var port: Int = 0
    var session: StudioSession!

    func text(_ script: String) async -> String? { (try? await session.call(script)) as? String }

    func seen() -> [String: Bool] {
        (try? Data(contentsOf: root.appendingPathComponent("seen.json"))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Bool] } ?? [:]
    }
}

extension StudioServerRequestChecks {
    func prepareRatesProject() async {
        watchdog.reached("The development server's own requests are simulated")
        fm = FileManager.default
        root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-server-\(UUID().uuidString)").resolvingSymlinksInPath()
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        secret = fakeServerSecret
        try? ratesServer.write(to: root.appendingPathComponent("server.py"), atomically: true, encoding: .utf8)
        try? "API_URL=http://rates.example.test/v2\nAPI_SECRET=\(secret)\n".write(to: root.appendingPathComponent(".env.local"), atomically: true, encoding: .utf8)
        let assistant = Assistant()
        assistant.proposal = ["rules": [["id": "rates", "method": "GET", "path": "http://rates.example.test/v2/rates", "operation": "respond",
                                         "responseStatus": 200, "responseBody": #"{"rate":1.23}"#,
                                         "evidence": [["kind": "observation", "detail": "Requested by the server"]]]],
                              "assumptions": ["The rates service returns a rate."]]
        // The agent needs longer than the server gives its call (3 s): a rule prepared when the request arrives comes too late
        // for that render, so the page must be prepared ahead (BUG-074).
        studioAssistant.answer = { request in
            try await Task.sleep(nanoseconds: 4_000_000_000)
            return try assistant.respond(request)
        }
        promptsBefore = studioAssistant.requests.count
        port = studioFreePort()
        session = StudioSession(root: root)
    }

    func checkServerIsFound() async {
        session.start(WebAppTarget(folder: root, label: "rates", command: "python3 server.py \(port)", ports: [port]))
        _ = await studioWaitUntil(90) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
        studioCheck("REQ-007 the server MarkView starts is found and opened", session.ownsServer && session.appURL != nil, "\(session.state) \(session.stateDetail)")
        studioCheck("REQ-007 the service address is found in the env file", session.serverConnections.map(\.variable) == ["API_URL"]
              && session.serverConnections.first?.origin == "http://rates.example.test" && session.serverConnections.first?.basePath == "/v2",
              "\(session.serverConnections)")
        // The page's services were prepared before it loaded, so its first render is already simulated (BUG-074).
        let rate = await text("return document.getElementById('rate') ? document.getElementById('rate').textContent : '';")
        // The server was found listening: no probe rendered the page (and made its requests) before the first load (BUG-076).
        let renders = ((try? String(contentsOf: root.appendingPathComponent("renders.log"), encoding: .utf8)) ?? "").split(separator: "\n")
        studioCheck("BUG-076 the server is found without rendering the page: one render, the first load", renders.count == 1,
              renders.joined(separator: " "))
        studioCheck("BUG-074 the first render is simulated although the agent is slower than the server's own deadline", rate == "1.23", rate ?? "nil")
        let ahead = studioAssistant.requests.dropFirst(promptsBefore).filter { $0.label == "ui-studio:prepare" }
        studioCheck("BUG-074 the page is prepared ahead, with the service's address and variable", ahead.first?.prompt.contains("before it loads") == true
              && ahead.first?.prompt.contains("API_URL → http://rates.example.test/v2") == true, ahead.first.map { String($0.prompt.prefix(400)) } ?? "no prompt")
        studioCheck("BUG-074 the prepared route is saved, so later sessions do not ask again",
              StudioStore.loadEnvironment(root)?.preparedRoutes == ["/"], "\(String(describing: StudioStore.loadEnvironment(root)?.preparedRoutes))")
    }

    func checkResetAndGateway() async {
        let callsAfterStart = studioAssistant.requests.count
        session.reset()
        _ = await studioWaitUntil(60) { session.busy == nil && [.ready, .degraded, .failed].contains(session.state) }
        studioCheck("BUG-074 a Reset does not prepare the page again", studioAssistant.requests.count == callsAfterStart,
              "\(studioAssistant.requests.count - callsAfterStart) more calls")
        let view = seen()
        studioCheck("REQ-007 the server ran with the gateway address, a test secret, no proxy and the clock file",
              view["simulated"] == true && view["testSecret"] == true && view["noProxy"] == true && view["clock"] == true, "\(view)")
        studioCheck("REQ-007 the request keeps the service's address and is shown as the server's",
              session.requests.contains { $0.transport == "server" && $0.contract == "GET http://rates.example.test/v2/rates" },
              session.requests.map { "\($0.transport) \($0.contract)" }.joined(separator: " | "))
        let prompts = studioAssistant.requests.dropFirst(promptsBefore).filter { $0.label == "ui-studio:prepare" }
        studioCheck("REQ-007 the assistant is told the server makes the requests", prompts.contains { $0.prompt.contains("The development server renders this page")
              && $0.prompt.contains("API_URL") }, prompts.last.map { String($0.prompt.prefix(300)) } ?? "no prompt")
        let environment = (try? String(contentsOf: StudioStore.environmentURL(root), encoding: .utf8)) ?? ""
        let everything = studioAssistant.requests.map(\.prompt).joined() + session.requests.map(\.url).joined() + session.serverLog + environment
            + session.serverNotes.joined() + "\(session.serverConnections)"
        studioCheck("REQ-007 the real secret appears in no prompt, log or saved file", !everything.contains(secret))
    }

    func checkErrorScenario() async {
        // An error scenario reaches the server's request too.
        var failing = session.scenario
        failing.id = "rates-error"
        failing.name = "Rates fail"
        failing.overrides = [StudioOverride(ruleId: "rates", status: 500)]
        session.activate(failing)
        _ = await studioWaitUntil(60) { session.busy == nil }
        let failed = await text("return document.getElementById('rate') ? document.getElementById('rate').textContent : '';")
        studioCheck("REQ-007 a scenario's error answers the server's request", failed == "error", failed ?? "nil")
    }

    func checkSwitchToReal() async {
        // Switching the address to Real restarts the server MarkView started, without the gateway.
        let oldPid = Int32(await text("return document.getElementById('pid').textContent;") ?? "") ?? 0
        session.setConnectionMode("API_URL", .real)
        _ = await studioWaitUntil(90) { session.busy == nil && [.ready, .degraded, .failed].contains(session.state) }
        let newPid = Int32(await text("return document.getElementById('pid') ? document.getElementById('pid').textContent : '';") ?? "") ?? 0
        studioCheck("REQ-007 switching to Real restarts the server, and the old one is gone", oldPid > 0 && newPid > 0 && newPid != oldPid
              && kill(oldPid, 0) != 0, "\(oldPid) → \(newPid)")
        studioCheck("REQ-007 a real address is not redirected", seen()["simulated"] == false && session.state != .failed, "\(seen()) \(session.state)")
        studioCheck("REQ-007 the choice is kept in the environment", StudioStore.loadEnvironment(root)?.serverConnections?.first?.mode == .real)
        await session.close()
    }
}

/// BUG-074: a server request the page ahead did not cover gets its rule after its page rendered without it (the server
/// gave up after 3 s); the rule is kept and the page reloads once by itself, so it shows the simulation without a Reset.
@MainActor
func lateRuleChecks() async {
    watchdog.reached("Rules that arrive after the server gave up reload the page")
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-late-\(UUID().uuidString)").resolvingSymlinksInPath()
    try? fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    try? ratesServer.write(to: root.appendingPathComponent("server.py"), atomically: true, encoding: .utf8)
    try? "API_URL=http://rates.example.test/v2\nAPI_SECRET=late-secret-4712\n".write(to: root.appendingPathComponent(".env.local"), atomically: true, encoding: .utf8)
    let rates: [String: Any] = ["rules": [["id": "rates", "method": "GET", "path": "http://rates.example.test/v2/rates", "operation": "respond",
                                           "responseStatus": 200, "responseBody": #"{"rate":4.56}"#,
                                           "evidence": [["kind": "observation", "detail": "Requested by the server"]]]], "assumptions": []]
    // The page ahead finds nothing; the request itself is prepared, slower than the server waits.
    studioAssistant.answer = { request in
        if request.prompt.contains("before it loads") {
            return try CLICompletion.Result(text: "", structured: ["rules": [], "assumptions": []], inputTokens: 1, outputTokens: 1, costUSD: 0)
        }
        try await Task.sleep(nanoseconds: 4_000_000_000)
        return try CLICompletion.Result(text: "", structured: rates, inputTokens: 1, outputTokens: 1, costUSD: 0)
    }
    let promptsBefore = studioAssistant.requests.count
    let port = studioFreePort()
    let session = StudioSession(root: root)
    func text(_ script: String) async -> String? { (try? await session.call(script)) as? String }
    session.start(WebAppTarget(folder: root, label: "rates", command: "python3 server.py \(port)", ports: [port]))
    _ = await studioWaitUntil(90) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
    var rate = ""
    let deadline = Date().addingTimeInterval(30)
    while Date() < deadline {
        rate = await text("return document.getElementById('rate') ? document.getElementById('rate').textContent : '';") ?? ""
        if rate == "4.56" { break }
        try? await Task.sleep(nanoseconds: 300_000_000)
    }
    studioCheck("BUG-074 a rule that arrives after the server gave up reloads the page, which then shows the simulation", rate == "4.56"
          && !session.rulesArrivedLate, "\(rate) \(session.state) \(session.stateDetail)")
    let prompts = studioAssistant.requests.dropFirst(promptsBefore).filter { $0.label == "ui-studio:prepare" }
    studioCheck("REQ-007 the assistant is told the server made the request", prompts.contains { $0.prompt.contains("Made by the development server")
          && $0.prompt.contains("API_URL") }, prompts.map { String($0.prompt.prefix(120)) }.joined(separator: " | "))
    studioCheck("BUG-074 the late rule is kept for later sessions", StudioStore.loadEnvironment(root)?.rules.contains { $0.id == "rates" } == true)
    await session.close()
}

/// DEC-006: a Node server MarkView starts renders with the scenario's clock, the same clock the page has, so a date it
/// renders (a footer's year) matches the page's and hydration does not fail.
let clockServer = #"""
const http = require('http');
http.createServer((req, res) => {
  res.setHeader('Content-Type', 'text/html; charset=utf-8');
  res.end('<!doctype html><title>Clock</title><p id="server">' + Date.now() + '</p><p id="year">' + new Date().getFullYear() + '</p>');
}).listen(Number(process.argv[2]), '127.0.0.1');
"""#

@MainActor
func serverClockChecks() async {
    let fm = FileManager.default
    guard studioShell("command -v node", in: fm.temporaryDirectory).0 == 0 else {
        print("skip DEC-006 server clock checks: node is not installed")
        return
    }
    watchdog.reached("The development server runs on the scenario's clock")
    let root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-clock-\(UUID().uuidString)").resolvingSymlinksInPath()
    try? fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    try? clockServer.write(to: root.appendingPathComponent("server.js"), atomically: true, encoding: .utf8)
    let port = studioFreePort()
    let session = StudioSession(root: root)
    func number(_ script: String) async -> Double? { (try? await session.call(script)) as? Double }
    session.start(WebAppTarget(folder: root, label: "clock", command: "node server.js \(port)", ports: [port]))
    _ = await studioWaitUntil(90) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
    let testTime = session.scenario.testTime.timeIntervalSince1970 * 1000
    let server = await number("return Number(document.getElementById('server').textContent);") ?? 0
    let page = await number("return Date.now();") ?? 0
    studioCheck("DEC-006 the Node server renders with the scenario's test time", abs(server - testTime) < 120_000,
          "\(Int(server)) vs test \(Int(testTime)), \(session.state) \(session.stateDetail)")
    studioCheck("DEC-006 the server's clock and the page's clock agree", server > 0 && abs(page - server) < 30_000, "\(Int(page)) vs \(Int(server))")
    // A restore moves the server's clock back with the page's.
    try? await Task.sleep(nanoseconds: 2_000_000_000)
    session.reset()
    _ = await studioWaitUntil(60) { session.busy == nil }
    let again = await number("return Number(document.getElementById('server').textContent);") ?? 0
    studioCheck("DEC-006 a restore moves the server's clock back to the test time", again > 0 && again - testTime < server - testTime + 1_500,
          "\(Int(again - testTime)) after vs \(Int(server - testTime)) before")
    await session.close()
}
