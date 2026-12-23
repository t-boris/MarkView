import Foundation
import Network

// The loopback gateway of UI Studio (REQ-007, DEC-006). A development server started by UI Studio gets each backend URL
// variable (for example `MARKETPLACE_CORE_URL`) pointed at a listener of this gateway on 127.0.0.1, one port per
// variable. Requests the server makes there are handed to the session's simulator through `StudioGateway.Handler`, the
// same way the page's own requests are. The gateway speaks a minimal HTTP/1.1: one request per connection, answered with
// `connection: close`.
//
// Security: the listeners bind the IPv4 loopback address only; a request must name the listener in its `Host` header
// (DNS rebinding) and must not come from a browser (`sec-fetch-site` or `origin` present). Nothing here logs request
// bodies or header values: they carry the project's (test) secrets.

/// A request the development server sent to a simulated service through the gateway.
struct StudioGatewayRequest: Sendable, Equatable {
    let variable: String          // which variable's listener received it
    let method: String            // uppercased
    let target: String            // origin-form request target: path + optional query, starts with "/"
    let headers: [String: String] // lowercased names; repeated headers joined with ", "
    let body: Data?               // nil when there is no body
}

struct StudioGatewayResponse: Sendable, Equatable {
    var status: Int
    var headers: [String: String]
    var body: Data?
    var delayMs: Int = 0          // wait before answering, capped at 120_000
    var hang: Bool = false        // never answer; hold the connection until releaseHeld() or close()
}

// MARK: - Gateway

enum StudioGatewayError: LocalizedError, Equatable {
    case alreadyOpen
    case closed
    case timeout
    case listener(String)

    var errorDescription: String? {
        switch self {
        case .alreadyOpen: return "The UI Studio gateway is already open; close it before opening it again."
        case .closed: return "The UI Studio gateway was closed while it was opening."
        case .timeout: return "The UI Studio gateway could not listen on 127.0.0.1 in time."
        case .listener(let detail): return "The UI Studio gateway could not listen on 127.0.0.1 (\(detail))."
        }
    }
}

/// Loopback HTTP listeners, one per backend URL variable, whose requests are answered by `Handler`.
///
/// Threading: all mutable state lives on one private serial queue. Listener and connection events, the handler call and
/// the delivery of replies run there. The handler is called on that queue, so it must return quickly and must not wait
/// synchronously for the main thread; it may answer later, from any thread. Its reply closure takes effect once — later
/// calls are ignored. `ports`, `releaseHeld()` and `close()` run synchronously on the queue (inline when called from it).
///
/// Lifecycle: `open` once, `close()` when done; after `close()` the gateway may be opened again with a new set of
/// variables (new ports). Opening while open throws `StudioGatewayError.alreadyOpen`.
///
/// Each connection carries one request: read until the parser completes (answering `Expect: 100-continue` once), refuse
/// what the guards refuse, call the handler, wait `delayMs`, write the response and close. A client that closes its side
/// before the answer is dropped and its late reply ignored. The whole request must arrive within `requestTimeout`
/// (408 otherwise); at most `maxConnections` connections are open at once (extra ones are closed at once).
// unchecked Sendable: the mutable state is touched only on the serial `queue`; every other stored property is a `let`.
final class StudioGateway: @unchecked Sendable {
    typealias Handler = @Sendable (StudioGatewayRequest, @escaping @Sendable (StudioGatewayResponse) -> Void) -> Void

    static let maxConnections = 64
    static let maxDelayMs = 120_000

    let handler: Handler
    let requestTimeout: TimeInterval
    let limits = StudioHTTPParser.Limits.standard
    var maxBuffered: Int { limits.headBytes + 2 * limits.body }
    let queue = DispatchQueue(label: "com.markview.ui-studio.gateway")
    private let queueKey = DispatchSpecificKey<UInt8>()

    // State, on `queue` only.
    var listeners: [String: NWListener] = [:]
    var openPorts: [String: UInt16] = [:]
    private var opening: Opening?
    var links: [UInt64: Link] = [:]
    var lastLinkID: UInt64 = 0
    var generation = 0
    /// Receives WebSocket and event-stream connections (REQ-015); without it they are answered like any request.
    private var streamHandler: (@Sendable (StudioGatewayStreamEvent) -> Void)?

    /// `requestTimeout`: how long a client has to send its whole request (head and body).
    init(handler: @escaping Handler, requestTimeout: TimeInterval = 30) {
        self.handler = handler
        self.requestTimeout = requestTimeout
        queue.setSpecific(key: queueKey, value: 1)
    }

    deinit {
        listeners.values.forEach { $0.cancel() }
        links.values.forEach { $0.timer?.cancel(); $0.connection.cancel() }
    }

    /// One listener per variable on 127.0.0.1 only (IPv4 loopback), on a free port; returns variable → port once all are ready.
    func open(_ variables: [String]) async throws -> [String: UInt16] {
        var seen = Set<String>()
        let names = variables.filter { seen.insert($0).inserted }
        return try await withCheckedThrowingContinuation { continuation in
            queue.async { self.begin(names, continuation) }
        }
    }

    /// Ports currently open, by variable.
    var ports: [String: UInt16] { onQueue { openPorts } }

    /// Reset: answers every held (hang) connection with 503 and closes it.
    func releaseHeld() {
        onQueue {
            for link in links.values where link.phase == .held {
                answer(link, with: Self.plain(503, "The simulated service was reset."))
            }
        }
    }

    /// Stops all listeners and connections. Idempotent. Held and waiting requests are closed without an answer.
    func close() {
        onQueue {
            generation += 1
            if let pending = opening {
                opening = nil
                pending.timeout?.cancel()
                pending.continuation.resume(throwing: StudioGatewayError.closed)
            }
            shutDown()
        }
    }

    // MARK: Stream receiver

    /// Sets the receiver of WebSocket and event-stream connections. Its events arrive in order on the gateway's queue.
    func setStreamHandler(_ handler: (@Sendable (StudioGatewayStreamEvent) -> Void)?) {
        onQueue { streamHandler = handler }
    }

    /// Whether someone receives streams; on `queue` only.
    var takesStreams: Bool { streamHandler != nil }

    /// Hands a stream event to the receiver, when there is one; on `queue` only.
    func emit(_ event: StudioGatewayStreamEvent) { streamHandler?(event) }

    // MARK: Listeners

    private final class Opening {
        let generation: Int
        var pending: Set<String>
        let continuation: CheckedContinuation<[String: UInt16], Error>
        var timeout: DispatchWorkItem?

        init(generation: Int, pending: Set<String>, continuation: CheckedContinuation<[String: UInt16], Error>) {
            self.generation = generation
            self.pending = pending
            self.continuation = continuation
        }
    }

    private func onQueue<T>(_ work: () -> T) -> T {
        DispatchQueue.getSpecific(key: queueKey) != nil ? work() : queue.sync(execute: work)
    }

    private func begin(_ names: [String], _ continuation: CheckedContinuation<[String: UInt16], Error>) {
        guard opening == nil, listeners.isEmpty else {
            continuation.resume(throwing: StudioGatewayError.alreadyOpen)
            return
        }
        guard !names.isEmpty else {
            continuation.resume(returning: [:])
            return
        }
        generation += 1
        let current = generation
        let pending = Opening(generation: current, pending: Set(names), continuation: continuation)
        opening = pending
        for name in names {
            let listener: NWListener
            do {
                listener = try NWListener(using: Self.loopbackParameters())
            } catch {
                fail(pending, StudioGatewayError.listener(error.localizedDescription))
                return
            }
            listeners[name] = listener
            listener.stateUpdateHandler = { [weak self] state in self?.listener(name, current, changed: state) }
            listener.newConnectionHandler = { [weak self] connection in self?.accept(connection, variable: name, generation: current) }
            listener.start(queue: queue)
        }
        let timeout = DispatchWorkItem { [weak self] in
            guard let self, let pending = self.opening, pending.generation == current else { return }
            self.fail(pending, StudioGatewayError.timeout)
        }
        pending.timeout = timeout
        // task: the request's time limit, kept as pending.timeout and cancelled when the request ends
        queue.asyncAfter(deadline: .now() + 10, execute: timeout)
    }

    /// TCP over IPv4, bound to 127.0.0.1 on a port the system picks, accepting local connections only.
    private static func loopbackParameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let parameters = NWParameters(tls: nil, tcp: tcp)
        if let ip = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options { ip.version = .v4 }
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        parameters.requiredInterfaceType = .loopback
        parameters.acceptLocalOnly = true
        parameters.allowLocalEndpointReuse = false
        parameters.includePeerToPeer = false
        return parameters
    }

    private func listener(_ name: String, _ listenerGeneration: Int, changed state: NWListener.State) {
        guard listenerGeneration == generation else { return }
        switch state {
        case .ready:
            becameReady(name)
        case .failed(let error), .waiting(let error):
            if let pending = opening {
                fail(pending, StudioGatewayError.listener(error.localizedDescription))
            } else if case .failed = state {
                listeners.removeValue(forKey: name)?.cancel()
                openPorts.removeValue(forKey: name)
            }
        case .setup, .cancelled:
            break
        @unknown default:
            break
        }
    }

    /// Records the port of a listener; the opening completes when the last one has its port.
    private func becameReady(_ name: String) {
        guard let port = listeners[name]?.port?.rawValue, port != 0 else {
            if let pending = opening { fail(pending, StudioGatewayError.listener("no port was assigned")) }
            return
        }
        openPorts[name] = port
        guard let pending = opening else { return }
        pending.pending.remove(name)
        guard pending.pending.isEmpty else { return }
        opening = nil
        pending.timeout?.cancel()
        pending.continuation.resume(returning: openPorts)
    }

    private func fail(_ pending: Opening, _ error: StudioGatewayError) {
        guard opening === pending else { return }
        opening = nil
        pending.timeout?.cancel()
        generation += 1
        shutDown()
        pending.continuation.resume(throwing: error)
    }

    private func shutDown() {
        listeners.values.forEach { $0.cancel() }
        listeners = [:]
        openPorts = [:]
        let open = links.values
        links = [:]
        open.forEach { $0.timer?.cancel(); $0.connection.cancel() }
    }


    // MARK: Connections (UIStudioGatewayConnections.swift)

    enum Phase { case reading, waiting, delaying, held, writing, upgrading, streaming }

    final class Link {
        let id: UInt64
        let connection: NWConnection
        let variable: String
        let port: UInt16
        var buffer = Data()
        var phase = Phase.reading
        var guardsChecked = false
        var continued = false
        var isHead = false
        var timer: DispatchWorkItem?
        var stream: StudioGatewayStream?

        init(id: UInt64, connection: NWConnection, variable: String, port: UInt16) {
            self.id = id
            self.connection = connection
            self.variable = variable
            self.port = port
        }
    }
}
