import Foundation
@testable import MarkView

/// What the manual wrapper passes in the environment.
struct ManualRemoteParameters {
    let provider: CLITool
    let relay: URL
    let executable: String
    let app: String
    let keyFile: String
    /// Ask for a file edit in everyday words instead of naming the remote tools.
    let naturalEdit: Bool

    static func fromEnvironment() throws -> ManualRemoteParameters {
        let environment = ProcessInfo.processInfo.environment
        guard let providerName = environment["MARKVIEW_MANUAL_REMOTE_PROVIDER_NAME"],
        let provider = RemoteProviderConfiguration.tool(named: providerName),
        let relayText = environment["MARKVIEW_MANUAL_REMOTE_RELAY"],
        let relay = URL(string: relayText),
        let executable = environment["MARKVIEW_MANUAL_REMOTE_EXECUTABLE"],
        let app = environment["MARKVIEW_MANUAL_REMOTE_APP"],
        let keyFile = environment["MARKVIEW_MANUAL_REMOTE_KEY_FILE"] else {
            throw RemoteFailure.invalid("Missing manual remote-provider parameters.")
        }
        let naturalEdit = environment["MARKVIEW_MANUAL_REMOTE_NATURAL_EDIT"] == "1"
        return ManualRemoteParameters(provider: provider, relay: relay, executable: executable, app: app, keyFile: keyFile, naturalEdit: naturalEdit)
    }
}

/// The temporary work and home folders, and the values the provider has to carry between them.
struct ManualRemoteFixture {
    let root: URL
    let workRoot: URL
    let homeRoot: URL
    /// An earlier run's folders are used again instead of new ones.
    let resumed: Bool
    let marker: String
    let memory: String

    static func prepare(naturalEdit: Bool) throws -> ManualRemoteFixture {
        let resumeFixture = ProcessInfo.processInfo.environment["MARKVIEW_LIVE_RESUME_FIXTURE"].map { URL(fileURLWithPath: $0) }
        let fixture = resumeFixture ?? FileManager.default.temporaryDirectory.appendingPathComponent("mv-provider-live-" + UUID().uuidString)
        let workRoot = fixture.appendingPathComponent("work"), homeRoot = fixture.appendingPathComponent("home")
        if resumeFixture != nil {
            guard naturalEdit, fixture.lastPathComponent.hasPrefix("mv-provider-live-"),
            fixture.deletingLastPathComponent().resolvingSymlinksInPath() == FileManager.default.temporaryDirectory.resolvingSymlinksInPath(),
            try String(contentsOf: homeRoot.appendingPathComponent("identity.txt"), encoding: .utf8) == "HOME-UNTOUCHED\n",
            try String(contentsOf: workRoot.appendingPathComponent("identity.txt"), encoding: .utf8).hasPrefix("WORK-") else {
                throw RemoteFailure.invalid("Resume only an existing temporary live-check fixture.")
            }
        }
        for root in [workRoot, homeRoot] { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
        let marker = "WORK-" + UUID().uuidString
        let memory = "remember-" + UUID().uuidString
        try Data((marker + "\n").utf8).write(to: workRoot.appendingPathComponent("identity.txt"))
        try Data("HOME-UNTOUCHED\n".utf8).write(to: homeRoot.appendingPathComponent("identity.txt"))
        return ManualRemoteFixture(root: fixture, workRoot: workRoot, homeRoot: homeRoot, resumed: resumeFixture != nil, marker: marker, memory: memory)
    }
}

actor RemoteToolAudit {
    private var calls: [String] = []
    func record(_ name: String) { calls.append(name) }
    func names() -> Set<String> { Set(calls) }
}

/// Both ends of one relay pairing, the workspace behind the work end and the bridge the provider talks to.
struct ManualRemoteSession {
    let home: RemoteChannel
    let work: RemoteChannel
    let workspace: RemoteWorkspace
    let requests: RemoteToolRequests
    let audit: RemoteToolAudit
    let bridge: RemoteToolBridge
    let homeReceiver: Task<Void, Error>
    let workReceiver: Task<Void, Error>

    static func start(parameters: ManualRemoteParameters, workRoot: URL) async throws -> ManualRemoteSession {
        let relay = parameters.relay, keyFile = parameters.keyFile
        let invitation = try RemoteInvitation(relay: relay)
        let home = RemoteChannel(invitation: invitation, role: .home)
        let work = RemoteChannel(invitation: invitation, role: .work)
        let workspace = try await RemoteWorkspace(root: workRoot, deviceID: UUID().uuidString)
        let requests = RemoteToolRequests(channel: home)
        let audit = RemoteToolAudit()
        let key = try String(contentsOfFile: keyFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        try await home.register(accessKey: key)
        let bridge = try RemoteToolBridge { id, name, arguments in await requests.call(id: id, name: name, arguments: arguments) }
        let homeReceiver = Task {
            try await home.receive { message in
                if message.kind == "toolResult" { await requests.finish(message.id, result: message.payload) }
            }
        }
        let workReceiver = Task {
            try await work.receive { message in
                guard message.kind == "toolCall", let name = message.payload["name"].string else { throw RemoteFailure.invalid("Unexpected live-test request.") }
                await audit.record(name)
                let result = await workspace.call(id: message.id, name: name, arguments: message.payload["arguments"])
                try await work.send(RemoteMessage("toolResult", result, id: message.id))
            }
        }
        return ManualRemoteSession(home: home, work: work, workspace: workspace, requests: requests, audit: audit, bridge: bridge,
            homeReceiver: homeReceiver, workReceiver: workReceiver)
    }

    func shutDown() async {
        await requests.close(); await workspace.close(); await home.revoke(); await work.close()
        homeReceiver.cancel(); workReceiver.cancel()
    }
}
