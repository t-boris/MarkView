import Foundation

/// The home assistant a work terminal asks for.
struct RemoteAssistantChoice {
    var provider: CLITool
    var model: String?
    var resume: Bool
    var savedConnectionID: UUID? = nil
}

@MainActor
final class RemoteTerminalConnection: TerminalConnection {
    #if MARKVIEW_HOSTED_TEST_HOST
    /// Lets an isolated host test change the project at the asynchronous connection boundary.
    static var testOnInitialized: ((RemoteTerminalConnection) -> Void)?
    var testIsStopped: Bool { stopped }
    #endif
    weak var observer: (any TerminalConnectionObserver)?
    private let onState: ((RemoteTerminalConnection, RemoteConnectionState.Phase, String) -> Void)?
    private var channel: RemoteChannel?
    private var workspace: RemoteWorkspace?
    private let invitation: RemoteInvitation
    private let root: URL
    private let browserWindowID: UUID
    private let assistant: RemoteAssistantChoice
    /// A reconnect resumes the home session this connection already started.
    private var hasSentWorkspace = false
    private var task: Task<Void, Never>?
    private var stopped = false
    private var readyToSend = false
    private var outgoing: [RemoteMessage] = []
    private var sending: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var lastHomeMessage = Date()
    private var size = (cols: 120, rows: 30)

    init(invitation: RemoteInvitation, root: URL, browserWindowID: UUID, assistant: RemoteAssistantChoice,
         onState: ((RemoteTerminalConnection, RemoteConnectionState.Phase, String) -> Void)? = nil) async throws {
        self.invitation = invitation; self.root = root; self.browserWindowID = browserWindowID
        self.assistant = assistant
        self.onState = onState
        #if MARKVIEW_HOSTED_TEST_HOST
        Self.testOnInitialized?(self)
        #endif
    }

    private func setState(_ phase: RemoteConnectionState.Phase, _ detail: String) {
        observer?.connectionDidChangeState(phase, detail: detail)
        onState?(self, phase, detail)
    }

    func start() {
        guard task == nil, !stopped else { return }
        task = Task { [weak self] in await self?.serve() }
    }

    /// Keeps a session with the home Mac, reconnecting until the connection stops or access is revoked.
    private func serve() async {
        var reset = true
        while !stopped, !Task.isCancelled {
            let channel = RemoteChannel(invitation: invitation, role: .work)
            self.channel = channel
            do {
                try await runSession(over: channel, reset: reset)
                reset = true
            } catch RemoteFailure.sessionChanged { reset = false }
            catch RemoteFailure.expired {
                setState(.revoked, "Access was revoked. A new connection code is required.")
                finish(1); return
            } catch {
                reset = true
                if !stopped { setState(.reconnecting, "Reconnecting · " + error.localizedDescription) }
            }
            await clearTransport()
            guard !stopped, !Task.isCancelled else { return }
            try? await Task.sleep(nanoseconds: reset ? 3_000_000_000 : 100_000_000)
        }
    }

    /// Announces the work folder to the home Mac and serves it until the channel ends.
    private func runSession(over channel: RemoteChannel, reset: Bool) async throws {
        setState(.connecting, "Connecting to home Mac…")
        let root = root, windowID = browserWindowID, provider = assistant.provider
        let workspace = try await RemoteWorkspace(root: root, browserCall: { name, arguments in
            await RemoteBrowserRelay.perform(name, arguments: arguments, window: windowID, root: root, agent: provider)
        })
        self.workspace = workspace
        try await channel.prepareSession(reset: reset)
        try await sendWorkspace(workspace, over: channel)
        hasSentWorkspace = true; readyToSend = true; drain(); lastHomeMessage = Date()
        setState(.waiting, "Waiting for home assistant…")
        startWatchdog(channel)
        try await channel.receive { [weak self] message in try await self?.receive(message) }
    }

    private func sendWorkspace(_ workspace: RemoteWorkspace, over channel: RemoteChannel) async throws {
        var environment = await workspace.describe().object ?? [:]
        environment["connectionID"] = .string(invitation.room.uuidString)
        let context = RemoteJSON.object(environment)
        try await channel.send(RemoteMessage("workspace", .object([
            "context": context, "provider": .string(assistant.provider.rawValue), "model": assistant.model.map(RemoteJSON.string) ?? .null,
            "resume": .bool(hasSentWorkspace ? true : assistant.resume), "cols": .int(size.cols), "rows": .int(size.rows)])))
    }

    private func startWatchdog(_ channel: RemoteChannel) {
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard let self, !Task.isCancelled else { return }
                if Date().timeIntervalSince(lastHomeMessage) > 75 {
                    setState(.reconnecting, "Home Mac is offline · reconnecting")
                    await channel.close(); return
                }
            }
        }
    }

    private func receive(_ message: RemoteMessage) async throws {
        guard !stopped else { return }
        lastHomeMessage = Date()
        setState(.online, "Connected · " + assistant.provider.displayName)
        switch message.kind {
        case "output":
            if let value = message.payload.string, let data = Data(base64Encoded: value), data.count <= 65536 { observer?.connectionDidReceive(data) }
        case "exited":
            setState(.offline, "The home assistant exited. Use Reconnect to continue.")
            finish(Int32(clamping: message.payload.integer ?? 1))
        case "error":
            setState(.offline, message.payload.string ?? "Remote session failed.")
            finish(1)
        case "toolCall":
            guard let name = message.payload["name"].string, let workspace, let channel else { return }
            let result = await workspace.call(id: message.id, name: name, arguments: message.payload["arguments"])
            try await channel.send(RemoteMessage("toolResult", result, id: message.id))
        case "heartbeat": enqueue(RemoteMessage("heartbeat"))
        default: break
        }
    }

    func write(_ text: String) {
        guard !stopped, readyToSend else { return }
        let data = Data(text.utf8)
        for start in stride(from: 0, to: data.count, by: 32768) {
            enqueue(RemoteMessage("input", .string(data.subdata(in: start..<min(start + 32768, data.count)).base64EncodedString())))
        }
    }
    func resize(cols: Int, rows: Int) {
        size = (max(2, min(cols, 1000)), max(2, min(rows, 1000)))
        if readyToSend { enqueue(RemoteMessage("resize", .object(["cols": .int(size.cols), "rows": .int(size.rows)]))) }
    }
    private func enqueue(_ message: RemoteMessage) {
        guard !stopped else { return }
        guard outgoing.count < 256 else {
            setState(.reconnecting, "Remote input paused · reconnecting")
            // task: closes the channel of a connection that fell behind; teardown must run to the end
            if let channel { Task { await channel.close() } }; return
        }
        outgoing.append(message); drain()
    }
    private func drain() {
        guard readyToSend, sending == nil, !stopped, let channel else { return }
        sending = Task { [weak self] in
            guard let self else { return }
            while !outgoing.isEmpty, !stopped {
                let message = outgoing.removeFirst()
                do { try await channel.send(message) }
                catch { await channel.close(); break }
            }
            sending = nil
        }
    }
    private func clearTransport() async {
        readyToSend = false
        watchdog?.cancel(); watchdog = nil
        sending?.cancel(); sending = nil; outgoing.removeAll()
        let workspace = workspace, channel = channel
        self.workspace = nil; self.channel = nil
        await workspace?.close(); await channel?.close()
    }
    /// Closing a terminal suspends its session; it does not revoke the saved pairing.
    func stop() {
        guard !stopped else { return }
        setState(.offline, "Session paused. Use Reconnect to continue.")
        suspend()
        observer?.connectionDidExit(130)
    }
    private func suspend() {
        guard !stopped else { return }
        stopped = true; readyToSend = false; task?.cancel(); task = nil
        if let savedConnectionID = assistant.savedConnectionID { RemoteConnectionsStore.shared.connectionStopped(savedConnectionID) }
        // task: closes the transport after the connection stopped; teardown must run to the end
        Task { await clearTransport() }
    }
    private func finish(_ code: Int32) { suspend(); observer?.connectionDidExit(code) }
}
