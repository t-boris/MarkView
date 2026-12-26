// The development servers a project configures.
import AppKit
import WebKit
import MarkViewCore
import XCTest
@testable import MarkView

/// A configured server with an ephemeral port reports JSON readiness, and the session owns and stops it.
@MainActor
func dynamicServerChecks() async {
    let run = StudioDynamicServerChecks()
    let startDynamicServerSucceeded = await run.startDynamicServer()
    defer { try? run.fm.removeItem(at: run.root) }
    guard startDynamicServerSucceeded else { return }
    await run.checkDynamicServer()
}

@MainActor
final class StudioDynamicServerChecks {
    var fm: FileManager!
    var root: URL!
    var session: StudioSession!
    var target: WebAppTarget!
    var ready: Bool = false
}

extension StudioDynamicServerChecks {
    func startDynamicServer() async -> Bool {
        watchdog.reached("A configured server with an ephemeral port")
        fm = FileManager.default
        root = fm.temporaryDirectory.appendingPathComponent("markview-studio-dynamic-\(UUID().uuidString)").resolvingSymlinksInPath()
        try? fm.createDirectory(at: root.appendingPathComponent(".markview"), withIntermediateDirectories: true)
        let config = #"{"command":"python3 server.py","ports":[],"reuseRunningServer":false}"#
        try? config.write(to: root.appendingPathComponent(".markview/preview.json"), atomically: true, encoding: .utf8)
        let python = """
        import http.server, json
        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                is_api = self.path == '/api/value'
                body = b'{"value":"separate database"}' if is_api else b'<html><body><h1>Dynamic server</h1></body></html>'
                self.send_response(200)
                self.send_header('Content-Type', 'application/json' if is_api else 'text/html')
                self.end_headers()
                self.wfile.write(body)
        class FastHTTPServer(http.server.HTTPServer):
            def server_bind(self):
                import socketserver
                socketserver.TCPServer.server_bind(self)
                self.server_name, self.server_port = self.server_address[:2]
        server = FastHTTPServer(('127.0.0.1', 0), Handler)
        print(json.dumps({'ready': True, 'port': server.server_port}), flush=True)
        server.serve_forever()
        """
        try? python.write(to: root.appendingPathComponent("server.py"), atomically: true, encoding: .utf8)
        session = StudioSession(root: root)
        guard let targetValue = WebAppPreview.targets(root: root).first else { studioCheck("dynamic server is discovered", false); return false }
        self.target = targetValue
        target.usesIsolatedBackend = true
        session.start(target)
        ready = await studioWaitUntil(90) { [.ready, .degraded, .failed].contains(session.state) }
            return true
    }

    func checkDynamicServer() async {
        let text = (try? await session.call("return document.querySelector('h1')?.textContent;")) as? String
        let value = (try? await session.call("return (await (await fetch('/api/value')).json()).value;")) as? String
        let port = session.appURL?.port
        studioCheck("an owned isolated backend serves its API", value == "separate database" && session.requests.contains { $0.contract == "GET /api/value" && $0.outcome == "allowed" })
        studioCheck("a discovered dynamic server opens its page", ready && session.state != .failed && session.ownsServer && text == "Dynamic server",
              "\(session.state) \(session.stateDetail) \(text ?? "nil")")
        if let port {
            let second = StudioSession(root: root)
            var busy: WebAppTarget = target
            busy.ports = [port]
            second.start(busy)
            let failed = await studioWaitUntil(10) { second.state == .failed }
            studioCheck("a non-reusing target refuses an occupied port", failed && !second.ownsServer && second.stateDetail.contains("already in use"))
            await second.close()
        }
        await session.close()
        if let port {
            let listening = await WebAppPreview.isListening(port)
            studioCheck("the dynamic server stops when the session closes", !listening)
        } else { studioCheck("the dynamic server reported its port", false) }
    }
}

/// BUG-155: UI Studio opens a project whose `.markview/preview.json` names one "port", the word its own message uses,
/// and a file it cannot use is named with the reason instead of being asked for again.
@MainActor
func previewConfigurationChecks() async {
    let run = StudioPreviewConfigurationChecks()
    await run.checkOnePortConfiguration()
    defer { try? run.fm.removeItem(at: run.root) }
    await run.checkUnusableConfiguration()
    try? run.fm.removeItem(at: run.bare)
    try? run.fm.removeItem(at: run.broken)
}

@MainActor
final class StudioPreviewConfigurationChecks {
    var fm: FileManager!
    var root: URL!
    var broken: URL!
    var bare: URL!

    // Only the served project has a page: an index.html alone would be found as a static site.
    func project(_ name: String, config: String?, page: Bool = false) -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent("markview-studio-\(name)-\(UUID().uuidString)").resolvingSymlinksInPath()
        try? fm.createDirectory(at: root.appendingPathComponent(".markview"), withIntermediateDirectories: true)
        if page { try? "<!doctype html><title>One port</title><h1>One port</h1>".write(to: root.appendingPathComponent("index.html"), atomically: true, encoding: .utf8) }
        if let config { try? config.write(to: root.appendingPathComponent(".markview/preview.json"), atomically: true, encoding: .utf8) }
        return root
    }
}

extension StudioPreviewConfigurationChecks {
    func checkOnePortConfiguration() async {
        watchdog.reached("A preview.json with one port")
        fm = FileManager.default
        let port = studioFreePort()
        root = project("one-port", config: #"{"command": "python3 -m http.server \#(port) --bind 127.0.0.1", "port": \#(port)}"#, page: true)
        let session = StudioSession(root: root)
        session.start()
        let settled = await studioWaitUntil(90) { [.ready, .degraded, .failed].contains(session.state) }
        let heading = (try? await session.call("return document.querySelector('h1')?.textContent;")) as? String
        studioCheck("BUG-155 a preview.json with one \"port\" starts its command and opens the page",
              settled && session.state != .failed && session.ownsServer && session.appURL?.port == port && heading == "One port",
              "\(session.state) \(session.stateDetail) \(heading ?? "nil")")
        await session.close()
        let stopped = await WebAppPreview.isListening(port)
        studioCheck("BUG-155 the server it started stops with the session", !stopped)
    }

    func checkUnusableConfiguration() async {
        broken = project("broken-port", config: #"{"command": "node server/dev.js", "port": "3000"}"#)
        let refused = StudioSession(root: broken)
        refused.start()
        let failed = await studioWaitUntil(20) { refused.state == .failed }
        studioCheck("BUG-155 a preview.json that cannot be used is named with its reason and the expected form",
              failed && refused.stateDetail.contains("\"port\" is not a number") && refused.stateDetail.contains(WebAppPreview.configurationExample)
              && !refused.stateDetail.contains("No web application"), refused.stateDetail)
        await refused.close()

        bare = project("no-config", config: nil)
        let none = StudioSession(root: bare)
        none.start()
        let missing = await studioWaitUntil(20) { none.state == .noApplication }
        studioCheck("BUG-155, BUG-159 a project with nothing to show is not a failure, and the message shows the form to write",
              missing && none.stateDetail.contains("This project has neither") && none.stateDetail.contains(WebAppPreview.configurationExample), none.stateDetail)
        await none.close()
    }
}
