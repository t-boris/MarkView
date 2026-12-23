import AppKit
import WebKit
import Network
@testable import MarkView

// Real WebKit page-evidence checks, with a private loopback fixture and off-screen window.
@MainActor func qaEvidenceSpin(_ seconds: TimeInterval, until done: () -> Bool = { false }) {
    let end = Date().addingTimeInterval(seconds)
    while !done() && Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
}

final class QAEvidencePage: NSObject, WKNavigationDelegate {
    let web: WKWebView
    let window: NSWindow
    var loaded = false
    var navigationError: String?

    init(width: CGFloat = 1000, height: CGFloat = 700) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: width, height: height), configuration: config)
        window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.contentView = web
        super.init()
        web.navigationDelegate = self
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded = true }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { navigationError = error.localizedDescription; loaded = true }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { navigationError = error.localizedDescription; loaded = true }

    func load(_ html: String) -> Bool {
        loaded = false
        navigationError = nil
        web.loadHTMLString(html, baseURL: URL(string: "http://localhost/"))
        qaEvidenceSpin(20) { loaded }
        return loaded && navigationError == nil
    }

    func load(url: URL) -> Bool {
        loaded = false
        navigationError = nil
        web.load(URLRequest(url: url))
        qaEvidenceSpin(20) { loaded }
        return loaded && navigationError == nil
    }

    /// Waits until a JavaScript expression is true in the page.
    func waitFor(_ expression: String, timeout: TimeInterval = 20) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if (eval(expression).value as? Bool) == true { return true }
            qaEvidenceSpin(0.05)
        }
        return false
    }

    func eval(_ script: String, timeout: TimeInterval = 20) -> (value: Any?, error: String?) {
        var done = false
        var value: Any?
        var message: String?
        web.evaluateJavaScript(script) { result, error in
            value = result
            message = error.map { ($0 as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? $0.localizedDescription }
            done = true
        }
        qaEvidenceSpin(timeout) { done }
        return done ? (value, message) : (nil, "TIMEOUT")
    }
}

/// An HTTP server on 127.0.0.1 with a free port. `/page/<name>` answers with the HTML registered under that name; any other address answers
/// `{"ok":true}`, after `delay` milliseconds when the query string has `delay=<n>`.
final class QAEvidenceServer {
    private let queue = DispatchQueue(label: "qa-fixture-server")
    private let lock = NSLock()
    private var pages: [String: String] = [:]
    private var listener: NWListener?
    private var listening = false
    private(set) var port: UInt16 = 0

    /// True when the server is accepting connections; false when it could not start.
    @MainActor func start() -> Bool {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        guard let listener = try? NWListener(using: parameters) else { return false }
        self.listener = listener
        var failed = false
        listener.stateUpdateHandler = { [self] state in
            lock.lock(); defer { lock.unlock() }
            switch state {
            case .ready: port = listener.port?.rawValue ?? 0; listening = port != 0
            case .failed, .cancelled: failed = true
            default: break
            }
        }
        listener.newConnectionHandler = { [self] connection in
            connection.start(queue: queue)
            receive(connection, Data())
        }
        listener.start(queue: queue)
        qaEvidenceSpin(10) { lock.lock(); defer { lock.unlock() }; return listening || failed }
        lock.lock(); defer { lock.unlock() }
        return listening
    }

    func stop() { listener?.cancel(); listener = nil }

    func register(_ name: String, html: String) {
        lock.lock(); pages[name] = html; lock.unlock()
    }

    func address(_ path: String) -> URL { URL(string: "http://127.0.0.1:\(port)\(path)")! }

    private func receive(_ connection: NWConnection, _ received: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [self] data, _, isComplete, error in
            var request = received
            if let data { request.append(data) }
            if request.range(of: Data("\r\n\r\n".utf8)) != nil {
                respond(connection, to: String(decoding: request, as: UTF8.self))
            } else if error != nil || isComplete {
                connection.cancel()
            } else {
                receive(connection, request)
            }
        }
    }

    private func respond(_ connection: NWConnection, to request: String) {
        let target = request.split(separator: " ", maxSplits: 2).dropFirst().first.map(String.init) ?? "/"
        let parts = target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let route = String(parts[0].split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)[0])
        let query = parts.count > 1 ? String(parts[1]).split(separator: "#")[0] : ""
        let delay = query.split(separator: "&").compactMap { pair -> Int? in
            let kv = pair.split(separator: "=", maxSplits: 1)
            return kv.count == 2 && kv[0] == "delay" ? Int(kv[1]) : nil
        }.first ?? 0
        var body = "{\"ok\":true}", type = "application/json"
        if route.hasPrefix("/page/") {
            lock.lock(); body = pages[String(route.dropFirst(6))] ?? ""; lock.unlock()
            type = "text/html; charset=utf-8"
        }
        let payload = Data(body.utf8)
        let head = "HTTP/1.1 200 OK\r\nContent-Type: \(type)\r\nContent-Length: \(payload.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        queue.asyncAfter(deadline: .now() + .milliseconds(delay)) {
            connection.send(content: Data(head.utf8) + payload, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}
