import Darwin
import XCTest
@testable import MarkView

/// Real loopback clients against the gateway: guards, framing, held and delayed answers, limits and closing.
extension UIStudioLifetimeHostTests {
    @MainActor func testGatewayIntegration() async {
        await studioGatewayChecks()
        await studioStreamChecks()
    }
}

/// Answers by the request's target: held, delayed, answered twice, or echoed.
func studioEchoHandler(_ recorder: StudioGatewayRecorder) -> StudioGateway.Handler {
    return { request, reply in
        recorder.add(request)
        switch request.target {
        case "/hang":
            reply(StudioGatewayResponse(status: 200, headers: [:], hang: true))
        case "/slow":
            reply(StudioGatewayResponse(status: 200, headers: ["content-type": "text/plain"], body: Data("slow".utf8), delayMs: 600))
        case "/twice":
            DispatchQueue.global().async { reply(StudioGatewayResponse(status: 202, headers: [:], body: Data("first".utf8))) }
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
                reply(StudioGatewayResponse(status: 500, headers: [:], body: Data("second".utf8)))
            }
        default:
            let echo = "\(request.variable) \(request.method) \(request.target) \(request.body?.count ?? 0)"
            reply(StudioGatewayResponse(status: 201, headers: ["Content-Type": "text/plain", "Connection": "keep-alive",
                                                               "Content-Length": "999", "X-Variable": request.variable],
                                        body: Data(echo.utf8)))
        }
    }
}

final class StudioGatewayRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [StudioGatewayRequest] = []
    func add(_ request: StudioGatewayRequest) { lock.withLock { items.append(request) } }
    var count: Int { lock.withLock { items.count } }
    func last(_ target: String) -> StudioGatewayRequest? { lock.withLock { items.last { $0.target == target } } }
    func hits(_ target: String) -> Int { lock.withLock { items.filter { $0.target == target }.count } }
}

@MainActor
private func studioGatewayChecks() async {
    let checks = GatewayChecks()
    defer { checks.shutDown() }
    guard await checks.openPorts() else { return }
    await checks.bindingChecks()
    await checks.urlSessionPost()
    await checks.localhostRequest()
    checks.guards()
    checks.headAndContinue()
    await checks.heldRequest()
    await checks.delays()
    await checks.connectionLimit()
    checks.otherInterfaces()
    await checks.closing()
    await checks.reopening()
    await checks.requestTimeout()
}

@MainActor
private final class GatewayChecks: StudioFailureChecking {
    let recorder = StudioGatewayRecorder()
    lazy var handler: StudioGateway.Handler = studioEchoHandler(recorder)
    lazy var gateway: StudioGateway = StudioGateway(handler: handler)
    let session: URLSession = GatewayChecks.proxylessSession()
    var ports: [String: UInt16] = [:]
    var core: UInt16 = 0
    var payments: UInt16 = 0

    private static func proxylessSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [kCFNetworkProxiesHTTPEnable as String: false, kCFNetworkProxiesHTTPSEnable as String: false]
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 10
        let session = URLSession(configuration: configuration)
        return URLSession(configuration: configuration)
    }

    func shutDown() {
        session.invalidateAndCancel()
        gateway.close()
    }

    func openPorts() async -> Bool {
        do {
            ports = try await gateway.open(["MARKETPLACE_CORE_URL", "PAYMENTS_URL", "MARKETPLACE_CORE_URL"])
        } catch {
            check("the gateway opens", false, "\(error)")
            return false
        }
        core = ports["MARKETPLACE_CORE_URL"] ?? 0
        payments = ports["PAYMENTS_URL"] ?? 0
        check("the gateway opens one port per variable", ports.count == 2 && core > 0 && payments > 0 && core != payments, "\(ports)")
        check("ports lists the open ports", gateway.ports == ports, "\(gateway.ports)")
        return true
    }

    func bindingChecks() async {
        do {
            _ = try await gateway.open(["OTHER_URL"])
            check("opening an open gateway is refused", false)
        } catch {
            check("opening an open gateway is refused", error as? StudioGatewayError == .alreadyOpen, "\(error)")
        }
        let sockets = studioListeningSockets()
        let gatewaySockets = sockets.split(separator: "\n").filter { $0.contains(":\(core) (LISTEN)") || $0.contains(":\(payments) (LISTEN)") }.joined(separator: "\n")
        check("the listeners are bound to 127.0.0.1 only", gatewaySockets.contains("127.0.0.1:\(core) (LISTEN)")
              && gatewaySockets.contains("127.0.0.1:\(payments) (LISTEN)") && !gatewaySockets.contains("*:") && !gatewaySockets.contains("[::"), gatewaySockets)
    }

    func urlSessionPost() async {
        var post = URLRequest(url: URL(string: "http://127.0.0.1:\(core)/api/v1/core/fx/rates?base=EUR")!)
        post.httpMethod = "POST"
        post.setValue("Bearer test-token-not-real", forHTTPHeaderField: "Authorization")
        post.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload = Data(#"{"pairs":["EURUSD"]}"#.utf8)
        post.httpBody = payload
        do {
            let (data, response) = try await session.data(for: post)
            let http = response as? HTTPURLResponse
            check("URLSession gets the handler's answer", http?.statusCode == 201
                  && String(decoding: data, as: UTF8.self) == "MARKETPLACE_CORE_URL POST /api/v1/core/fx/rates?base=EUR \(payload.count)",
                  "\(http?.statusCode ?? -1) \(String(decoding: data, as: UTF8.self))")
            check("the answer is marked as simulated and closes the connection",
                  http?.value(forHTTPHeaderField: "x-markview-simulation") == "1" && http?.value(forHTTPHeaderField: "connection") == "close"
                  && http?.value(forHTTPHeaderField: "x-variable") == "MARKETPLACE_CORE_URL"
                  && http?.value(forHTTPHeaderField: "content-length") == "\(data.count)", "\(http?.allHeaderFields ?? [:])")
        } catch {
            check("URLSession gets the handler's answer", false, "\(error)")
        }
        let seen = recorder.last("/api/v1/core/fx/rates?base=EUR")
        check("the handler gets the variable, method and target", seen?.variable == "MARKETPLACE_CORE_URL" && seen?.method == "POST",
              "\(String(describing: seen?.variable)) \(String(describing: seen?.method))")
        check("the handler gets the headers with lowercased names", seen?.headers["authorization"] == "Bearer test-token-not-real"
              && seen?.headers["content-type"] == "application/json" && seen?.headers["host"] == "127.0.0.1:\(core)",
              seen?.headers.keys.sorted().joined(separator: ",") ?? "nil")
        check("the handler gets the body", seen?.body == payload)
    }

    func localhostRequest() async {
        do {
            let (data, response) = try await session.data(from: URL(string: "http://localhost:\(payments)/v2/charges/7")!)
            check("a request to localhost:<port> reaches the other variable", (response as? HTTPURLResponse)?.statusCode == 201
                  && String(decoding: data, as: UTF8.self) == "PAYMENTS_URL GET /v2/charges/7 0", String(decoding: data, as: UTF8.self))
            check("the localhost request keeps its Host", recorder.last("/v2/charges/7")?.headers["host"] == "localhost:\(payments)")
        } catch {
            check("a request to localhost:<port> reaches the other variable", false, "\(error)")
        }
    }

    func guards() {
        // Guards, answered without the handler.
        let before = recorder.count
        let wrongHost = studioExchange(core, "GET /api HTTP/1.1\r\nHost: evil.example\r\n\r\n")
        check("a wrong Host is 421", studioStatus(wrongHost) == 421 && wrongHost.contains("content-type: text/plain"), wrongHost)
        check("another listener's port in Host is 421", studioStatus(studioExchange(core, "GET /api HTTP/1.1\r\nHost: 127.0.0.1:\(payments)\r\n\r\n")) == 421)
        check("a request without Host is 421", studioStatus(studioExchange(core, "GET /api HTTP/1.0\r\n\r\n")) == 421)
        check("sec-fetch-site from a browser is 403",
              studioStatus(studioExchange(core, "GET /api HTTP/1.1\r\nHost: 127.0.0.1:\(core)\r\nSec-Fetch-Site: cross-site\r\n\r\n")) == 403)
        check("an Origin header is 403",
              studioStatus(studioExchange(core, "POST /api HTTP/1.1\r\nHost: 127.0.0.1:\(core)\r\nOrigin: https://evil.example\r\nContent-Length: 0\r\n\r\n")) == 403)
        let started = Date()
        let early = studioExchange(core, "POST /api HTTP/1.1\r\nHost: evil.example\r\nContent-Length: 1000000\r\n\r\n", timeout: 3)
        check("a refused request is answered before its body", studioStatus(early) == 421 && Date().timeIntervalSince(started) < 2, early)
        let absolute = studioExchange(core, "GET http://127.0.0.1:\(core)/api HTTP/1.1\r\nHost: 127.0.0.1:\(core)\r\n\r\n")
        check("a parser failure is answered with its status and a short text", studioStatus(absolute) == 400 && studioBody(absolute).contains("origin-form"), absolute)
        check("refused requests never reach the handler", recorder.count == before, "\(recorder.count - before) reached it")
    }

    func headAndContinue() {
        // HEAD, 100-continue and chunked bodies over a real connection.
        let head = studioExchange(core, "HEAD /items HTTP/1.1\r\nHost: 127.0.0.1:\(core)\r\n\r\n")
        check("HEAD gets the head with its length and no body", studioStatus(head) == 201 && head.contains("content-length: \("MARKETPLACE_CORE_URL HEAD /items 0".utf8.count)\r\n") && studioBody(head).isEmpty, head)
        if let fd = studioConnect(core) {
            studioSend(fd, "PUT /upload HTTP/1.1\r\nHost: 127.0.0.1:\(core)\r\nExpect: 100-continue\r\nContent-Length: 5\r\n\r\n")
            let interim = studioRead(fd, until: "\r\n\r\n", timeout: 3).text
            check("Expect: 100-continue gets 100 Continue once", interim == "HTTP/1.1 100 Continue\r\n\r\n", interim)
            studioSend(fd, "hello")
            let final = studioRead(fd, timeout: 3).text
            check("the body sent after 100 Continue is answered", studioStatus(final) == 201 && studioBody(final) == "MARKETPLACE_CORE_URL PUT /upload 5", final)
            close(fd)
        }
        let chunked = studioExchange(core, "POST /chunks HTTP/1.1\r\nHost: 127.0.0.1:\(core)\r\nTransfer-Encoding: chunked\r\n\r\n4;x=1\r\nWiki\r\n5\r\npedia\r\n0\r\nX-T: 1\r\n\r\n")
        check("a chunked body reaches the handler decoded", studioStatus(chunked) == 201 && recorder.last("/chunks")?.body == Data("Wikipedia".utf8), chunked)
    }

    func heldRequest() async {
        // A held answer stays open until Reset answers it with 503.
        if let fd = studioConnect(core) {
            studioSend(fd, "GET /hang HTTP/1.1\r\nHost: 127.0.0.1:\(core)\r\n\r\n")
            let reached = await studioWaitFor { recorder.last("/hang") != nil }
            check("a held request reaches the handler", reached)
            check("a held request is not answered", !studioReadable(fd, within: 400))
            gateway.releaseHeld()
            let released = studioRead(fd, timeout: 3)
            check("releaseHeld answers a held request with 503 and closes it", studioStatus(released.text) == 503 && released.closed, released.text)
            close(fd)
        }
    }

    func delays() async {
        // delayMs is honoured, and a delayed answer does not hold up other requests.
        let slowStart = Date()
        async let slow = session.data(from: URL(string: "http://127.0.0.1:\(core)/slow")!)
        try? await Task.sleep(nanoseconds: 100_000_000)
        let quickStart = Date()
        let quick = studioExchange(payments, "GET /quick HTTP/1.1\r\nHost: 127.0.0.1:\(payments)\r\n\r\n")
        check("another request is answered during a delay", studioStatus(quick) == 201 && Date().timeIntervalSince(quickStart) < 0.4)
        do {
            let (data, response) = try await slow
            let elapsed = Date().timeIntervalSince(slowStart)
            check("delayMs delays the answer", (response as? HTTPURLResponse)?.statusCode == 200 && String(decoding: data, as: UTF8.self) == "slow"
                  && elapsed >= 0.55 && elapsed < 5, "\(elapsed)")
        } catch {
            check("delayMs delays the answer", false, "\(error)")
        }

        // The reply closure takes effect once.
        let twice = studioExchange(core, "GET /twice HTTP/1.1\r\nHost: 127.0.0.1:\(core)\r\n\r\n")
        check("only the first reply is sent", studioStatus(twice) == 202 && studioBody(twice) == "first", twice)
        try? await Task.sleep(nanoseconds: 100_000_000)
    }

    func connectionLimit() async {
        // At most 64 connections: the next one is closed at once; closed clients free their slots.
        var idle: [Int32] = []
        for _ in 0..<StudioGateway.maxConnections { if let fd = studioConnect(core) { idle.append(fd) } }
        try? await Task.sleep(nanoseconds: 400_000_000)
        if let extra = studioConnect(core) {
            let outcome = studioRead(extra, timeout: 2)
            check("a connection over the limit is closed at once", idle.count == StudioGateway.maxConnections && outcome.closed && outcome.text.isEmpty,
                  "\(idle.count) open, closed \(outcome.closed) \(outcome.text)")
            close(extra)
        } else {
            check("a connection over the limit is closed at once", true)
        }
        idle.forEach { close($0) }
        try? await Task.sleep(nanoseconds: 400_000_000)
        check("slots are free again once clients close", studioStatus(studioExchange(core, "GET /again HTTP/1.1\r\nHost: 127.0.0.1:\(core)\r\n\r\n")) == 201)
    }

    func otherInterfaces() {
        // No listener on other interfaces.
        if let address = studioNonLoopbackIPv4() {
            let fd = studioConnect(core, address: address)
            check("the gateway port is not reachable on \(address)", fd == nil)
            if let fd { close(fd) }
        } else {
            print("skip the gateway port on another interface: this Mac has no non-loopback IPv4 address")
        }
    }

    func closing() async {
        // close() closes held connections and the ports; the gateway can be opened again.
        let hangs = recorder.hits("/hang")
        let held = studioConnect(core)
        if let held { studioSend(held, "GET /hang HTTP/1.1\r\nHost: 127.0.0.1:\(core)\r\n\r\n") }
        check("a second held request reaches the handler", await studioWaitFor { recorder.hits("/hang") > hangs })
        gateway.close()
        if let held {
            let outcome = studioRead(held, timeout: 2)
            check("close() closes a held connection without an answer", outcome.closed && outcome.text.isEmpty, outcome.text)
            close(held)
        }
        let refused = await studioWaitFor({
            guard let fd = studioConnect(core) else { return true }
            close(fd)
            return false
        }, timeout: 2)
        let unexpectedPaymentConnection = studioConnect(payments)
        if let unexpectedPaymentConnection { close(unexpectedPaymentConnection) }
        check("after close() the port refuses connections", refused && unexpectedPaymentConnection == nil)
        gateway.close()
        check("close() is idempotent and clears the ports", gateway.ports.isEmpty)
    }

    func reopening() async {
        do {
            let again = try await gateway.open(["NEW_URL"])
            let port = again["NEW_URL"] ?? 0
            check("the gateway opens again after close()", again.count == 1 && port > 0
                  && studioStatus(studioExchange(port, "GET /new HTTP/1.1\r\nHost: localhost:\(port)\r\n\r\n")) == 201)
        } catch {
            check("the gateway opens again after close()", false, "\(error)")
        }
        gateway.close()
        check("an empty set opens nothing", ((try? await gateway.open([])) ?? ["x": 1]).isEmpty && gateway.ports.isEmpty)
    }

    func requestTimeout() async {
        // The request must arrive in time.
        let impatient = StudioGateway(handler: handler, requestTimeout: 0.5)
        defer { impatient.close() }
        if let port = (try? await impatient.open(["SLOW_CLIENT_URL"]))?["SLOW_CLIENT_URL"], let fd = studioConnect(port) {
            let begin = Date()
            studioSend(fd, "GET /late HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\n")
            let outcome = studioRead(fd, timeout: 3)
            let elapsed = Date().timeIntervalSince(begin)
            check("a head that does not arrive in time is 408", studioStatus(outcome.text) == 408 && outcome.closed && elapsed >= 0.4 && elapsed < 2.5,
                  "\(elapsed) \(outcome.text)")
            close(fd)
        } else {
            check("a head that does not arrive in time is 408", false, "the gateway did not open")
        }
        impatient.close()
    }
}
