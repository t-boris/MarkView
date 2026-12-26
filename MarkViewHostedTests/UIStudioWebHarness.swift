// The windowed WKWebView the UI Studio page runtime checks drive: the validated bridge answered by the simulator, a
// loopback server for served pages, and the watchdog that names the last step of a hung run.
import AppKit
import Network
import WebKit
import XCTest

@testable import MarkView

// CI runners give no clue when a windowed WebKit test hangs: print every line at once and stop with the last step reached.
final class UIStudioWebWatchdog: @unchecked Sendable {
    private let lock = NSLock()
    private var step = "start"
    private var timer: DispatchSourceTimer?
    func start(seconds: Double) {
        let timer = DispatchSource.makeTimerSource(queue: .global())
        timer.schedule(deadline: .now() + seconds)
        timer.setEventHandler { [self] in
            FileHandle.standardError.write(Data("TIMEOUT: UI Studio web test; last step: \(lock.withLock { step })\n".utf8))
            exit(1)
        }
        self.timer = timer
        timer.resume()
    }
    func stop() { timer?.cancel(); timer = nil }
    func reached(_ name: String) {
        lock.withLock { step = name }
        FileHandle.standardError.write(Data("--  \(name)\n".utf8))
    }
}
let uiStudioWebWatchdog = UIStudioWebWatchdog()

/// A group of checks of the page runtime: what every group shares with the run.
protocol StudioWebChecks {}

extension StudioWebChecks {
    static var watchdog: UIStudioWebWatchdog { uiStudioWebWatchdog }

    static func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") {
        if !condition { XCTFail("\(name): \(detail())") }
    }
}

/// Resumes a continuation the first time it is asked to, however often the listener's state changes.
private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Int?, Never>?
    init(_ continuation: CheckedContinuation<Int?, Never>) { self.continuation = continuation }
    func resume(_ value: Int?) {
        let pending = lock.withLock { () -> CheckedContinuation<Int?, Never>? in defer { continuation = nil }; return continuation }
        pending?.resume(returning: value)
    }
}

/// A minimal HTTP server on the loopback interface that answers every request with one HTML page. The port is chosen by the
/// system, so a check never collides with a development server running on the Mac.
final class LoopbackServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "ui-studio-harness-loopback")
    private let lock = NSLock()
    private var page = ""
    var html: String {
        get { lock.withLock { page } }
        set { lock.withLock { page = newValue } }
    }

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        listener = try NWListener(using: parameters)
    }

    /// Starts listening and returns the port.
    func start() async -> Int? {
        listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
        return await withCheckedContinuation { (continuation: CheckedContinuation<Int?, Never>) in
            let gate = ResumeOnce(continuation)
            listener.stateUpdateHandler = { [weak self] state in self?.report(state, to: gate) }
            listener.start(queue: queue)
        }
    }

    /// Answers the waiting `start` once the listener is ready or will never be.
    private func report(_ state: NWListener.State, to gate: ResumeOnce) {
        switch state {
        case .ready: gate.resume(listener.port.map { Int($0.rawValue) })
        case .failed, .cancelled: gate.resume(nil)
        default: break
        }
    }

    func stop() { listener.cancel() }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] _, _, _, _ in
            guard let self else { return connection.cancel() }
            let body = Data(self.html.utf8)
            let head = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
            connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}

/// The scenario settings a loaded page's runtime is configured with.
struct UIStudioPageSettings {
    var seed = 7
    var browser = StudioBrowserProfile()
    var keptStorage: [[String: String]] = []
    var clockAnchor: Double?
    var electronGlobals: [String]?
    var standIns: [String: Any]?
    var allowedFilters: [String]?
}

@MainActor
final class UIStudioWebHarness: NSObject, WKScriptMessageHandlerWithReply, WKNavigationDelegate {
    let token = "harness-session"
    let origin: StudioBridge.Origin
    /// When set, the page is served from this loopback server instead of being loaded as a string: only a served page loads under
    /// the connection policy's content rule list, as the application's own page does.
    var server: LoopbackServer?
    var simulator: StudioSimulator
    var events: [StudioBridge.Event] = []
    var rejected: [String] = []
    /// Simulated WebSocket and EventSource connections of the page (REQ-015), when a check sets it.
    var channelHub: StudioChannelHub?
    var channelMessages: [StudioBridge.Channel] = []
    var channelLog: [String] = []
    /// Calls of the Electron preload bridge (REQ-016), as they crossed the bridge.
    var ipcRequests: [StudioBridge.Request] = []
    var deliveries: Task<Void, Never>?
    var loaded: CheckedContinuation<Void, Never>?
    let window: NSWindow
    let host: StudioPreviewScrollView
    let webView: WKWebView
    let source: String

    init(source: String, port: Int = 5173, visible: Bool = true) {
        self.source = source
        origin = StudioBridge.Origin(scheme: "http", host: "localhost", port: port)
        var spec = StudioEnvironmentSpec()
        spec.entities = [StudioEntity(name: "items", fields: [StudioField(name: "name", type: "string", required: true)])]
        spec.seed = ["items": [.object(["id": .number(1), "name": .string("Alpha")]), .object(["id": .number(2), "name": .string("Beta")])]]
        spec.rules = [StudioRule(id: "list-items", method: "GET", path: "/api/items", operation: .list, entity: "items"),
                      StudioRule(id: "create-item", method: "POST", path: "/api/items", operation: .create, entity: "items")]
        simulator = StudioSimulator(spec: spec, scenario: StudioScenario(id: "populated", name: "Populated", kind: .populated),
                                    appOrigin: origin.text)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        host = StudioPreviewScrollView(webView: webView)
        window = NSWindow(contentRect: CGRect(x: 80, y: 80, width: 1000, height: 760), styleMask: [.titled, .resizable],
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        super.init()
        configuration.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: StudioBridge.handlerName)
        webView.navigationDelegate = self
        host.frame = window.contentView!.bounds
        host.autoresizingMask = [.width, .height]
        window.contentView!.addSubview(host)
        host.viewport = CGSize(width: 800, height: 600)
        host.zoom = 0.5
        if visible { window.orderFrontRegardless() }
    }

    func close() {
        deliveries?.cancel(); channelHub?.closeAll(); server = nil
        webView.stopLoading(); webView.navigationDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: StudioBridge.handlerName, contentWorld: .page)
        window.contentView = nil; window.close()
    }

    func load(_ html: String, _ page: UIStudioPageSettings = UIStudioPageSettings()) async {
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        // Stands in for the network under the runtime's own fetch, for requests the runtime passes through (BUG-070).
        // A check never reaches the Mac's location, camera, microphone or clipboard: these guards answer in their place
        // unless the runtime replaces them (REQ-008).
        controller.addUserScript(WKUserScript(source: """
            window.__NativeWebSocket = window.WebSocket; window.__NativeEventSource = window.EventSource;
            (function () { var real = window.fetch; window.__passed = [];
              window.fetch = function (input, init) { var r = new Request(input, init);
                if (r.url.indexOf('/__framework') < 0) return real.apply(this, arguments);
                window.__passed.push((r.headers.get('cache-control') || '') + '|' + (r.headers.get('rsc') || ''));
                return Promise.resolve(new Response('payload', { status: 200 })); }; })();
            (function () {
              var reached = function () { return Promise.reject(new DOMException('a real device API was reached', 'HarnessGuard')); };
              var geo = { getCurrentPosition: function (s, f) { if (f) f({ code: 99 }); }, watchPosition: function (s, f) { if (f) f({ code: 99 }); return 0; },
                clearWatch: function () {} };
              Object.defineProperty(Navigator.prototype, 'geolocation', { get: function () { return geo; }, configurable: true });
              if (navigator.mediaDevices) { navigator.mediaDevices.getUserMedia = reached; navigator.mediaDevices.enumerateDevices = reached; }
              if (navigator.clipboard) { navigator.clipboard.writeText = reached; navigator.clipboard.readText = reached; }
            })();
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        var settings: [String: Any] = ["session": token, "generation": simulator.generation, "seed": page.seed, "testTime": 1_767_225_600_000,
                                       "locale": "de-DE", "timeZone": "Europe/Berlin", "electron": page.electronGlobals != nil,
                                       "electronGlobals": page.electronGlobals ?? [], "browser": page.browser.runtimeConfig,
                                       "keptStorage": page.keptStorage,
                                       "redaction": ["fields": StudioRedactor.defaultConfidentialFields, "patterns": StudioRedactor.secretPatterns]]
        if let clockAnchor = page.clockAnchor { settings["clockAnchor"] = clockAnchor }
        if let standIns = page.standIns { settings["standIns"] = standIns }
        if let allowedFilters = page.allowedFilters { settings["allowedFilters"] = allowedFilters }
        let config = String(decoding: try! JSONSerialization.data(withJSONObject: settings), as: UTF8.self)
        controller.addUserScript(WKUserScript(source: source.replacingOccurrences(of: "__MARKVIEW_STUDIO_CONFIG__", with: config),
                                              injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            loaded = continuation
            if let server {
                server.html = html
                webView.load(URLRequest(url: URL(string: "http://localhost:\(origin.port)/")!))
            } else {
                webView.loadHTMLString(html, baseURL: URL(string: "http://localhost:5173/"))
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded?.resume()
        loaded = nil
        navigated?.resume(returning: nil)
        navigated = nil
    }

    var navigated: CheckedContinuation<NSError?, Never>?

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        navigated?.resume(returning: error as NSError)
        navigated = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        navigated?.resume(returning: error as NSError)
        navigated = nil
    }

    /// Loads `url` as the page and returns the error, if the load failed.
    func navigate(_ url: String) async -> NSError? {
        await withCheckedContinuation { (continuation: CheckedContinuation<NSError?, Never>) in
            navigated = continuation
            webView.load(URLRequest(url: URL(string: url)!, timeoutInterval: 8))
        }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        let security = message.frameInfo.securityOrigin
        let sender = StudioBridge.Origin(scheme: security.protocol, host: security.host, port: security.port == 0 ? 80 : security.port)
        let expected = StudioBridge.Expectation(session: token, generation: simulator.generation, origin: origin)
        switch StudioBridge.validate(message.body, isMainFrame: message.frameInfo.isMainFrame, origin: sender, expecting: expected) {
        case .failure(let rejection):
            if case .stale(let generation) = rejection {
                let kind = (message.body as? [String: Any])?["type"] as? String ?? "unknown"
                print("UI Studio fixture rejected stale generation \(generation), expected \(simulator.generation), type \(kind)")
            }
            rejected.append(rejection.description)
            replyHandler(nil, "rejected")
        case .success(.event(let event)):
            events.append(event)
            replyHandler(true, nil)
        case .success(.channel(let channel)):
            channelMessages.append(channel)
            handleChannel(channel, reply: replyHandler)
        case .success(.request(let request)):
            handleRequest(request, reply: replyHandler)
        }
    }

    /// Answers one request of the page from the pass-through rule, the channels' long-polling or the simulator.
    private func handleRequest(_ request: StudioBridge.Request, reply replyHandler: @escaping (Any?, String?) -> Void) {
        if request.transport == "ipc" { ipcRequests.append(request) }
        let http = StudioHTTPRequest(method: request.method, url: request.url, headers: request.headers, body: request.body,
                                     requestId: request.requestId)
        if request.url.path == "/__framework" {
            return replyHandler(StudioBridge.passThrough(adding: ["cache-control": "no-cache"]), nil)
        }
        if let hub = channelHub, hub.poll(http, source: "page", shown: http.url.absoluteString, reply: { replyHandler(StudioBridge.reply($0), nil) }) {
            return
        }
        let before = simulator.state
        let outcome = simulator.handle(http)
        channelHub?.entitiesChanged(StudioEntityChange.diff(before: before, after: simulator.state, spec: simulator.spec))
        if case .respond(let response, _) = outcome {
            replyHandler(StudioBridge.reply(response), nil)
        } else {
            replyHandler(StudioBridge.reply(.unresolved("\(request.method) \(request.url.path)", reason: "no rule")), nil)
        }
    }

    func js(_ script: String, _ arguments: [String: Any] = [:]) async -> Any? {
        do {
            return try await webView.callAsyncJavaScript(script, arguments: arguments, in: nil, contentWorld: .page)
        } catch {
            print("     script error: \(error.localizedDescription)")
            return nil
        }
    }

    /// The view a click at `point` (window coordinates) lands on, found by hit testing through the zoomed container, when it
    /// is the web view or inside it.
    private func target(at point: NSPoint) -> NSView? {
        guard let content = window.contentView else { return nil }
        let inSuperview = content.superview?.convert(point, from: nil) ?? point
        guard let view = content.hitTest(inSuperview), view === webView || view.isDescendant(of: webView) else {
            print("     a click at \(point) in the window does not reach the web view")
            return nil
        }
        return view
    }

    /// A click at a point of the page (CSS pixels): the point is mapped through the zoomed container to the window, hit
    /// tested there, and the events go to the view that was hit. They are not sent through `NSWindow.sendEvent`, which
    /// drops them on a CI runner where the test window never becomes key.
    func click(cssX x: CGFloat, y: CGFloat) {
        let point = webView.convert(NSPoint(x: x, y: y), to: nil)
        guard let view = target(at: point) else { return }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            else { continue }
            if type == .leftMouseDown { view.mouseDown(with: event) } else { view.mouseUp(with: event) }
        }
    }

    func move(cssX x: CGFloat, y: CGFloat) {
        let point = webView.convert(NSPoint(x: x, y: y), to: nil)
        guard let view = target(at: point),
              let event = NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)
        else { return }
        view.mouseMoved(with: event)
    }

    /// The script's string answer, or "nil".
    func text(_ script: String) async -> String { (await js(script) as? String) ?? "nil" }

    /// The details of the events of `kind` reported since the event at `mark`.
    func details(_ kind: StudioBridge.Event.Kind, since mark: Int) -> [String] {
        events.dropFirst(mark).filter { $0.kind == kind }.map(\.detail)
    }

    func settle(_ seconds: Double = 0.4) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    /// Polls `condition` every 20 ms until it becomes true or `timeout` seconds elapse.
    func waitUntil(_ timeout: Double = 3.0, _ condition: () async -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition() { return }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}

let uiStudioHarnessPage = """
<!doctype html><html><head><meta charset="utf-8"><title>UIStudioWebHarness</title>
<style>body{margin:0;font:14px sans-serif} #buy{position:absolute;left:100px;top:100px;width:200px;height:50px}
#name{position:absolute;left:100px;top:200px;width:200px} .row{height:20px}
#far{position:absolute;left:100px;top:900px;width:200px;height:50px} #chart{position:absolute;left:400px;top:100px;width:100px;height:50px}
#spacer{position:absolute;left:0;top:0;width:1px;height:3000px}</style></head>
<body><button id="buy" data-testid="buy" onclick="window.bought=(window.bought||0)+1">Buy</button>
<input id="name" data-testid="name"><ul id="list"></ul>
<div id="spacer"></div><button id="far" onclick="window.farClicked=true">Far</button><canvas id="chart"></canvas>
<script>
window.loadedItems = fetch('/api/items').then(function (r) { return r.json(); });
</script></body></html>
"""
