import Foundation
import Combine
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The work computer and folder a session is for, as its context names them.
private struct RemoteWorkPlace: Sendable {
    let cwd: String
    let hostname: String
    let deviceID: String

    init(context: RemoteJSON) throws {
        cwd = try context.requiredString("cwd", limit: 8192)
        hostname = try context.requiredString("hostname", limit: 1024)
        deviceID = try context.requiredString("deviceID", limit: 128)
        guard UUID(uuidString: deviceID) != nil else { throw RemoteFailure.invalid("Invalid work-computer identity.") }
    }
}

/// What a home session needs before its terminal starts.
private struct PreparedRemoteSession: Sendable {
    let directory: URL
    let bridge: RemoteToolBridge
    let command: String
}

/// App-lifetime home endpoint. Hosting is explicitly enabled by the person and lasts only until
/// explicit revocation. Transport sessions can restart without replacing the saved pairing.
@MainActor
final class RemoteHostController: ObservableObject {
    private let onState: ((RemoteConnectionState.Phase, String) -> Void)?
    private let relaySettings: RemoteRelaySettings?
    @Published private(set) var status = "Remote access is off."
    @Published private(set) var connectionCode = ""
    @Published private(set) var isHosting = false
    private var channel: RemoteChannel?
    private var requests: RemoteToolRequests?
    private var bridge: RemoteToolBridge?
    private var terminal: TerminalSession?
    private var terminalObservations: Set<AnyCancellable> = []
    private var task: Task<Void, Never>?
    private var lastPeerMessage = Date()
    private var heartbeat: Task<Void, Never>?
    private var outputBuffer = Data()
    private var outputTask: Task<Void, Never>?
    /// The short jobs of one transport (telling the work Mac the terminal exited, closing a channel that failed, the teardown): `suspend()`
    /// ends them, and a new one of a kind replaces the one before it (`AR-19`).
    private let transportTasks = TaskBag()

    init(relaySettings: RemoteRelaySettings? = nil, onState: ((RemoteConnectionState.Phase, String) -> Void)? = nil) {
        self.relaySettings = relaySettings
        self.onState = onState
    }

    func start(code: String) {
        guard !isHosting else { return }
        do {
            let invitation = try RemoteInvitation(code: code)
            connectionCode = code; isHosting = true
            task = Task { [weak self] in await self?.serve(invitation) }
        } catch { setState(.offline, error.localizedDescription) }
    }

    /// Keeps a transport session open, restarting it until hosting stops or access is revoked.
    private func serve(_ invitation: RemoteInvitation) async {
        var reset = true
        while isHosting, !Task.isCancelled {
            let channel = RemoteChannel(invitation: invitation, role: .home)
            self.channel = channel; requests = RemoteToolRequests(channel: channel)
            do {
                try await runSession(over: channel, invitation: invitation, reset: reset)
                reset = true
            } catch RemoteFailure.sessionChanged { reset = false }
            catch RemoteFailure.expired {
                setState(.revoked, "Access was revoked. Create a new connection code.")
                await clearTransport(); isHosting = false; return
            } catch {
                reset = true
                if !Task.isCancelled { setState(.reconnecting, "Reconnecting · " + error.localizedDescription) }
            }
            await clearTransport()
            guard isHosting, !Task.isCancelled else { return }
            try? await Task.sleep(nanoseconds: reset ? 3_000_000_000 : 100_000_000)
        }
    }

    private func runSession(over channel: RemoteChannel, invitation: RemoteInvitation, reset: Bool) async throws {
        setState(.connecting, "Connecting to relay…")
        let settings = relaySettings ?? RemoteRelaySettings.shared
        await settings.finishPendingChanges()
        let sameRelay = (try? RemoteRelayKeychain.account(for: settings.relayURL)) == (try? RemoteRelayKeychain.account(for: invitation.relay.absoluteString))
        do { try await channel.prepareSession(reset: reset) }
        catch RemoteFailure.expired {
            try await channel.register(accessKey: sameRelay ? settings.accessKey : "")
            try await channel.prepareSession(reset: reset)
        }
        setState(.waiting, "Available · waiting for your work Mac")
        lastPeerMessage = Date()
        startHeartbeat(channel)
        try await channel.receive { [weak self] message in try await self?.receive(message) }
    }

    private func setState(_ phase: RemoteConnectionState.Phase, _ text: String) {
        status = text; onState?(phase, text)
    }

    private func startHeartbeat(_ channel: RemoteChannel) {
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard let self, !Task.isCancelled else { return }
                if terminal != nil, Date().timeIntervalSince(lastPeerMessage) > 75 {
                    setState(.reconnecting, "Work Mac is offline · reconnecting")
                    await channel.close(); return
                }
                guard terminal != nil else { continue }
                do { try await channel.send(RemoteMessage("heartbeat")) }
                catch { await channel.close(); return }
            }
        }
    }

    private func receive(_ message: RemoteMessage) async throws {
        lastPeerMessage = Date()
        switch message.kind {
        case "workspace": try await openRequestedWorkspace(message.payload)
        case "input": writeInput(message.payload)
        case "resize":
            terminal?.resizeForConnection(cols: message.payload["cols"].integer ?? 120, rows: message.payload["rows"].integer ?? 30)
        case "toolResult": await requests?.finish(message.id, result: message.payload)
        case "heartbeat":
            if terminal != nil { setState(.online, status) }
        case "disconnect": await channel?.close()
        default: break
        }
    }

    /// Opens the terminal for the first work folder a session names; a failure is reported to the work Mac.
    private func openRequestedWorkspace(_ payload: RemoteJSON) async throws {
        guard terminal == nil else { return }
        do { try await openTerminal(payload) }
        catch {
            status = error.localizedDescription
            try await channel?.send(RemoteMessage("error", .string(error.localizedDescription)))
        }
    }

    private func writeInput(_ payload: RemoteJSON) {
        if let text = payload.string, let data = Data(base64Encoded: text), data.count <= 65536 { terminal?.writeBytesForConnection(data) }
    }

    private func openTerminal(_ payload: RemoteJSON) async throws {
        guard let providerName = payload["provider"].string,
              let tool = RemoteProviderConfiguration.tool(named: providerName), let requests, let channel,
              let app = Bundle.main.executablePath else { throw RemoteFailure.invalid("Unsupported remote assistant.") }
        let place = try RemoteWorkPlace(context: payload["context"])
        let prepared = try await Task.detached { () async throws -> PreparedRemoteSession in
            try await Self.prepareSession(tool: tool, app: app, place: place, payload: payload, requests: requests)
        }.value
        guard isHosting, self.channel === channel else { prepared.bridge.stop(); throw RemoteFailure.disconnected }
        self.bridge = prepared.bridge
        let terminal = TerminalSession(directory: prepared.directory, profile: TerminalProfile(tool), title: "Remote · " + tool.displayName,
                                       launch: TerminalLaunch(operationCommand: prepared.command))
        self.terminal = terminal
        observe(terminal, tool: tool, channel: channel)
        terminal.resizeForConnection(cols: payload["cols"].integer ?? 120, rows: payload["rows"].integer ?? 30)
        terminal.start()
        setState(.online, "\(tool.displayName) connected to \(place.hostname) · \(place.cwd)")
        lastPeerMessage = Date()
    }

    /// Finds the assistant, makes its transport folder, opens the tool bridge and builds the launch command.
    private nonisolated static func prepareSession(tool: CLITool, app: String, place: RemoteWorkPlace, payload: RemoteJSON,
                                                   requests: RemoteToolRequests) async throws -> PreparedRemoteSession {
        guard let executable = await CLIToolLocator.resolveThorough(tool) else {
            throw RemoteFailure.invalid("Install and sign in to \(tool.displayName) on the home computer, then reconnect.")
        }
        let context = payload["context"]
        let root = try transportDirectory(for: tool, place: place, connectionID: context["connectionID"].string ?? "")
        let bridge = try RemoteToolBridge { id, name, arguments in await requests.call(id: id, name: name, arguments: arguments) }
        do {
            var resume = payload["resume"].bool == true && tool.provider.hasSession(in: root)
            let threadID: String?
            if resume, tool.provider.remote?.refreshesThreadInstructions == true {
                threadID = try await RemoteCodexContext.prepare(executable: executable, directory: root, context: context)
                resume = threadID != nil
            } else { threadID = nil }
            let command = try RemoteProviderConfiguration.command(RemoteLaunch(
                tool: tool, executable: executable, app: app, socket: bridge.path, context: context, directory: root,
                model: payload["model"].string, resume: resume, resumeThreadID: threadID))
            return PreparedRemoteSession(directory: root, bridge: bridge, command: command)
        } catch { bridge.stop(); throw error }
    }

    /// The private folder the home CLI runs in for this work computer, folder and connection.
    private nonisolated static func transportDirectory(for tool: CLITool, place: RemoteWorkPlace, connectionID: String) throws -> URL {
        let identity = place.deviceID + "\n" + place.cwd + "\n" + tool.rawValue + "\n" + connectionID
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MarkView/RemoteWorkspaces", isDirectory: true)
            .appendingPathComponent(String(ContentHash.of(identity).prefix(24)), isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return root
    }

    private func observe(_ terminal: TerminalSession, tool: CLITool, channel: RemoteChannel) {
        terminal.outputEvents.sink { [weak self] data in
            self?.sendOutput(data, channel: channel)
        }.store(in: &terminalObservations)
        terminal.exitEvents.sink { [weak self] code in
            let drain = self?.outputTask
            self?.transportTasks.store(Task { await drain?.value; try? await channel.send(RemoteMessage("exited", .int(Int(code)))) }, for: "send-exited")
            self?.setState(.offline, "\(tool.displayName) exited (\(code)). Reconnect to continue the saved connection.")
        }.store(in: &terminalObservations)
        terminal.launchFailureEvents.sink { [weak self] _ in
            self?.setState(.reconnecting, "Could not start the home assistant.")
            self?.transportTasks.store(Task { await channel.close() }, for: "close-channel")
        }.store(in: &terminalObservations)
    }

    private func sendOutput(_ data: Data, channel: RemoteChannel) {
        outputBuffer.append(data)
        guard outputBuffer.count <= 8 * 1024 * 1024 else { setState(.reconnecting, "Remote terminal paused · reconnecting"); transportTasks.store(Task { await channel.close() }, for: "close-channel"); return }
        guard outputTask == nil else { return }
        outputTask = Task { [weak self] in
            guard let self else { return }
            while !outputBuffer.isEmpty, !Task.isCancelled {
                let chunk = Data(outputBuffer.prefix(32768)); outputBuffer.removeFirst(chunk.count)
                do { try await channel.send(RemoteMessage("output", .string(chunk.base64EncodedString()))) }
                catch { setState(.reconnecting, "Could not deliver terminal output · reconnecting"); await channel.close(); return }
            }
            outputTask = nil
        }
    }

    private func clearTransport() async {
        heartbeat?.cancel(); heartbeat = nil
        outputTask?.cancel(); outputTask = nil; outputBuffer.removeAll()
        terminalObservations.removeAll()
        terminal?.terminate(); terminal = nil
        bridge?.stop(); bridge = nil
        if let requests { await requests.close() }; requests = nil
        if let channel { await channel.close() }; channel = nil
    }

    /// App exit and temporary failures preserve the saved pairing. Only the store revokes access.
    func suspend() {
        isHosting = false; task?.cancel(); task = nil
        transportTasks.cancelAll()
        transportTasks.store(Task { await clearTransport() }, for: "teardown")
    }
}
