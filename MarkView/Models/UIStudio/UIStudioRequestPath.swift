import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Every request of the page and of the development server, and every simulated connection (REQ-007, REQ-015, BUG-074, BUG-089): the
/// decision for a request (pass it, answer it from the simulation, prepare rules for it), the WebSocket, EventSource and Socket.IO
/// channels, the answers the simulation gave (for Fix data), and the rules that arrive after their page rendered.
@MainActor
final class StudioRequestPath: ObservableObject {
    /// Unowned: the session owns this part. A task of this part starts through `session.startPartTask`, which holds the session until it ends.
    unowned let session: StudioSession

    @Published private(set) var requests: [StudioSession.RequestRecord] = []

    /// The simulated WebSocket, EventSource and Socket.IO connections of the page and of the server (REQ-015).
    private(set) lazy var channels = makeChannelHub()

    /// Frames pushed to the page, one after the other.
    var channelDeliveries: Task<Void, Never>?

    /// The generation that already reloaded for rules that arrived late (at most once per generation).
    var reloadedForRules: Int?

    /// Rules arrived for a server request after its page had rendered, and the page was not reloaded by itself because the
    /// person had typed into it: the banner offers Reload (BUG-074).
    @Published var rulesArrivedLate = false

    /// A request of the page. One that goes to a gateway port (a public variable inlined in the page's code) is the
    /// service's request and keeps the service's address (REQ-007).
    func handle(_ request: StudioBridge.Request, reply: @escaping (Any?, String?) -> Void) {
        let http = StudioHTTPRequest(method: request.method, url: logicalURL(for: request.url) ?? request.url, headers: request.headers,
                                     body: request.body, requestId: request.requestId)
        route(http, source: .page) { answer in
            switch answer {
            case .respond(let response): reply(StudioBridge.reply(response), nil)
            case .pass(let headers): reply(headers.isEmpty ? StudioBridge.passThrough : StudioBridge.passThrough(adding: headers), nil)
            case .dropped(let reason): reply(nil, reason)
            }
        }
    }

    /// A request the development server made through a simulated connection (REQ-007): answered by the same simulation as
    /// the page's requests, under the service's own address.
    func handleServerRequest(_ request: StudioGatewayRequest, reply: @escaping @Sendable (StudioGatewayResponse) -> Void) {
        func plain(_ status: Int, _ text: String) -> StudioGatewayResponse {
            StudioGatewayResponse(status: status, headers: ["content-type": "text/plain; charset=utf-8"], body: Data(text.utf8))
        }
        guard !session.closed, let connection = session.serverConnections.first(where: { $0.variable == request.variable && $0.mode == .simulated }),
              let url = URL(string: connection.origin + request.target) else {
            return reply(plain(503, "MarkView UI Studio has no simulated connection for this address."))
        }
        let http = StudioHTTPRequest(method: request.method, url: url, headers: request.headers,
                                     body: request.body.map { String(decoding: $0, as: UTF8.self) }, requestId: UUID().uuidString)
        route(http, source: .server(variable: request.variable)) { answer in
            switch answer {
            case .respond(let response):
                reply(StudioGatewayResponse(status: response.status, headers: response.headers, body: response.body.map { Data($0.utf8) },
                                            delayMs: response.delayMs, hang: response.hang))
            case .pass:
                reply(plain(502, "MarkView UI Studio answers simulated connections only; switch \(request.variable) to Real to reach the service."))
            case .dropped(let reason):
                reply(plain(503, "The simulated answer was dropped (\(reason))."))
            }
        }
    }

    /// The service address behind a gateway port.
    func logicalURL(for url: URL) -> URL? {
        guard let host = url.host, ["127.0.0.1", "localhost"].contains(host), let port = url.port,
              let variable = session.gatewayPorts.first(where: { Int($0.value) == port })?.key,
              let connection = session.serverConnections.first(where: { $0.variable == variable }),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let target = (components.percentEncodedPath.isEmpty ? "/" : components.percentEncodedPath)
            + (components.percentEncodedQuery.map { "?" + $0 } ?? "")
        return URL(string: connection.origin + target)
    }

    /// The simulation's answer to `http`; a write that changed the state is pushed to the channels and GraphQL
    /// subscriptions (REQ-015).
    func simulate(_ http: StudioHTTPRequest) -> StudioSimOutcome {
        let before = http.isWrite ? session.simulator.state : nil
        let outcome = session.simulator.handle(http)
        if let before { channels.entitiesChanged(StudioEntityChange.diff(before: before, after: session.simulator.state, spec: session.simulator.spec)) }
        if case .respond(let response, let rule) = outcome {
            noteServed(rule)
            noteAnswer(response, rule: rule)
        }
        return outcome
    }

    /// The latest answers the simulation gave the page since it was loaded, the most recent first, for Fix data (REQ-017):
    /// the rule, the entities it reads and the body as sent, redacted and cut.
    private(set) var servedAnswers: [StudioDataFix.Served] = []

    /// A Reset starts a new page: the answers the old one was given are not for Fix data any more.
    func forgetServedAnswers() { servedAnswers = [] }

    private func noteAnswer(_ response: StudioSimResponse, rule id: String) {
        guard let rule = session.simulator.spec.rules.first(where: { $0.id == id }) else { return }
        // Cut first, so a large list costs nothing; redact a longer piece than is kept, so a secret cut at the edge is gone.
        let piece = String((response.body ?? "").prefix(StudioDataFix.answerChars * 3))
        let body = String(StudioLogFormat.redact(piece, redactor: session.redactor, hashes: session.secretHashes).prefix(StudioDataFix.answerChars))
        let entities = [rule.entity].compactMap { $0 } + (rule.include ?? []).map(\.entity)
        servedAnswers.insert(StudioDataFix.Served(ruleId: rule.id, method: rule.method.uppercased(), path: rule.path,
                                                  operation: rule.operation.rawValue, entities: entities, status: response.status,
                                                  body: body), at: 0)
        if servedAnswers.count > StudioDataFix.servedKept { servedAnswers.removeLast() }
    }

    /// The rules that answered the page, the most recent first (BUG-084): a context change sees them, and the shape of
    /// their fixed answers, before the environment's other rules.
    private(set) var servedRules: [String] = []

    private func noteServed(_ rule: String) {
        guard servedRules.first != rule else { return }
        servedRules.removeAll { $0 == rule }
        servedRules.insert(rule, at: 0)
        if servedRules.count > Self.servedRulesKept { servedRules.removeLast() }
    }

    static let servedRulesKept = 100

    /// The route handlers of the application's own server, read from its folders once per session (BUG-089, BUG-090).
    var routeIndex: [StudioRouteHandler]?

    /// Contracts a page's request was answered "preparing" for, by generation, and whether one of them has a rule by now.
    var provisional: [Int: Set<String>] = [:]

    var provisionalReady: Set<Int> = []

    func log(_ record: StudioSession.RequestRecord) {
        requests.append(record)
        if requests.count > 400 { requests.removeFirst(requests.count - 400) }
        let answer = record.outcome + (record.status.map { " \($0)" } ?? "")
        session.sessionLog.add(.request, problem: record.outcome == "unsupported" || (record.status ?? 0) >= 500,
                       "\(record.method) \(record.url) · \(record.transport) · \(answer)")
    }

    init(session: StudioSession) {
        self.session = session
    }
}
