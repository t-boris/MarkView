import SwiftUI
import AppKit

struct RemoteConnectionsView: View {
    @Environment(\.palette) private var palette
    private enum ConnectionMode: Hashable { case work, home }
    @ObservedObject var terminals: AITerminalsController
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var connections = RemoteConnectionsStore.shared
    @ObservedObject private var relaySettings = RemoteRelaySettings.shared
    @State private var connectionName = ""
    @State private var connectionCode = ""
    @State private var provider = RemoteProviderConfiguration.defaultTool
    @State private var model = ""
    @State private var resume = true
    @State private var error: String?
    @State private var connecting = false
    @State private var connectionMode = ConnectionMode.work

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            titleRow
            Picker("Connection direction", selection: $connectionMode) {
                Text("Connect to Home").tag(ConnectionMode.work)
                Text("Allow This Mac").tag(ConnectionMode.home)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: .infinity)
            .fixedSize(horizontal: false, vertical: true)
            connectionScroll
            if let error { Text(error).foregroundColor(.red).textSelection(.enabled) }
        }
        .padding(20).frame(width: 680, height: 600)
        .onAppear {
            let backend = AIAssistantPreferences.backend(project: terminals.project)
            if backend.provider.remote != nil { provider = backend }
        }
    }

    private var titleRow: some View {
        HStack {
            Text("Remote Assistants").uiFont(.title2, weight: .semibold)
            Spacer()
            Button("Done") { saveAndClose() }.keyboardShortcut(.cancelAction)
        }
    }

    private func saveAndClose() {
        connections.startSaving(relaySettings: relaySettings) { dismiss() }
    }

    private var connectionScroll: some View {
        ScrollView {
            Group {
                connectionContent
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.25)))
    }

    private var connectionContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            savedConnections
            if connectionMode == .work { work } else { home }
        }
    }

    private var savedConnections: some View {
        VStack(alignment: .leading, spacing: 12) {
            if connections.isLoading { ProgressView("Loading saved connections…") }
            if let storageError = connections.storageError { Text(storageError).foregroundColor(.red) }
            ForEach(entriesForMode) { entry in savedConnection(entry) }
            if !connections.entries.isEmpty { Divider() }
        }
    }

    private var entriesForMode: [SavedRemoteConnection] {
        connections.entries.filter { $0.role == (connectionMode == .work ? .work : .home) }
    }

    private func savedConnection(_ entry: SavedRemoteConnection) -> some View {
        let state = connections.state(entry.id)
        return VStack(alignment: .leading, spacing: 6) {
            connectionHeader(entry, phase: state.phase)
            Text(state.detail).uiFont(.caption).foregroundColor(palette.textDim).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if let root = entry.rootPath { Text(root).uiFont(.caption).lineLimit(1).truncationMode(.middle) }
            if let seen = state.lastSeen {
                HStack(spacing: 4) { Text("Last response:"); Text(seen, style: .relative) }.uiFont(.caption).foregroundColor(palette.textDim)
            }
        }
        .padding(10).background(Color.secondary.opacity(0.08)).cornerRadius(8)
    }

    private func connectionHeader(_ entry: SavedRemoteConnection, phase: RemoteConnectionState.Phase) -> some View {
        HStack {
            Circle().fill(statusColor(phase))
                .frame(width: 8, height: 8)
            Text(entry.name).uiFont(.headline)
            Spacer()
            if canCopyCode(entry, phase: phase) {
                Button("Copy Code") { copyCode(entry) }
            }
            if phase == .offline, !entry.revoking {
                Button("Reconnect") { reconnect(entry) }
            }
            Button(entry.revoking ? "Revoking…" : "Disconnect Access") { disconnect(entry) }
                .disabled(entry.revoking)
        }
    }

    private func statusColor(_ phase: RemoteConnectionState.Phase) -> Color {
        phase == .online ? Color.green : phase == .waiting ? Color.blue : Color.orange
    }

    private func canCopyCode(_ entry: SavedRemoteConnection, phase: RemoteConnectionState.Phase) -> Bool {
        entry.role == .home && !entry.revoking && (phase == .waiting || phase == .online)
    }

    private func copyCode(_ entry: SavedRemoteConnection) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(entry.code, forType: .string)
    }

    private func reconnect(_ entry: SavedRemoteConnection) {
        connections.startReconnect(entry, host: terminals) { show($0) }
    }

    private func disconnect(_ entry: SavedRemoteConnection) {
        connections.startDisconnect(entry) { show($0) }
    }

    /// A failed request of the store is shown; one that was replaced or cancelled is not a failure.
    private func show(_ failure: Error?) {
        guard let failure, !(failure is CancellationError) else { return }
        error = failure.localizedDescription
    }

    private var work: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Use your home assistant in the folder open on this Mac.").uiFont(.headline)
            Text("On the home computer, open Allow This Mac and copy its connection code. The connection is saved on this Mac and reconnects automatically when this project opens.")
                .uiFont(.caption).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            TextField("Connection name (for example, Home Mac)", text: $connectionName).textFieldStyle(.roundedBorder)
            SecureField("Connection code", text: $connectionCode).textFieldStyle(.roundedBorder)
            assistantRow
            Toggle("Continue the last home conversation for this folder", isOn: $resume)
            Text("Files, Git, builds and commands run on this Mac as your user. The assistant receives file contents through your home computer and uses its existing login.")
                .uiFont(.caption).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(terminals.root?.path ?? "Open a folder first")
                    .uiFont(.caption).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                Spacer()
                Button(connecting ? "Connecting…" : "Connect") { connect() }
                .disabled(connections.isLoading || connecting || connectionCode.isEmpty || terminals.root == nil)
                .keyboardShortcut(.defaultAction)
            }
            Spacer(minLength: 0)
        }
    }

    private var assistantRow: some View {
        HStack {
            Picker("Assistant", selection: $provider) {
                ForEach(RemoteProviderConfiguration.tools) { Text($0.displayName).tag($0) }
            }.frame(width: 230)
            TextField("Model (home default if empty)", text: $model).textFieldStyle(.roundedBorder)
        }
    }

    private func connect() {
        connecting = true; error = nil
        let request = RemoteConnectionRequest(name: connectionName, code: connectionCode, provider: provider,
                                              model: model.isEmpty ? nil : model, resume: resume)
        connections.startConnect(request, host: terminals) { failure in
            connecting = false
            if failure == nil { connectionCode = ""; connectionName = "" } else { show(failure) }
        }
    }

    private var home: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Let your work computer use this Mac’s assistant.").uiFont(.headline)
            Text("Claude Code or Codex must already be installed and signed in on this Mac. Enter the HTTPS address of your MarkView relay.")
                .uiFont(.caption).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            TextField("https://relay.example.com", text: $relaySettings.relayURL).textFieldStyle(.roundedBorder)
            SecureField("Relay access key", text: Binding(get: { relaySettings.accessKey }, set: { relaySettings.setAccessKey($0) }))
                .textFieldStyle(.roundedBorder)
                .disabled(relaySettings.isLoading || (try? RemoteRelayKeychain.account(for: relaySettings.relayURL)) == nil)
            if let message = relaySettings.storageError {
                Text(message).uiFont(.caption).foregroundColor(.red).fixedSize(horizontal: false, vertical: true)
            } else if let status = relaySettings.storageStatus {
                Text(status).uiFont(.caption).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            }
            TextField("Connection name (for example, Work Mac)", text: $connectionName).textFieldStyle(.roundedBorder)
            Button(connecting ? "Saving…" : "Add Connection") { allow() }
            .disabled(connections.isLoading || connecting || relaySettings.isLoading)
            Text("Each named connection has its own code. Copy it once to your other Mac. Saved access stays available until Disconnect Access is confirmed by the relay; sleep, network interruptions and app restarts do not require another code. Both Macs need MarkView running to use an assistant.")
                .uiFont(.caption).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private func allow() {
        connecting = true; error = nil
        connections.startAllow(name: connectionName, relay: relaySettings.relayURL) { failure in
            connecting = false
            if failure == nil { connectionName = "" } else { show(failure) }
        }
    }
}

struct RemoteSettingsSection: View {
    let terminals: AITerminalsController
    @State private var showConnections = false
    var body: some View {
        GroupBox("Remote Assistants") {
            HStack {
                Text("Use a home Claude Code or Codex session with this Mac’s files and commands.")
                    .uiFont(.caption).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Connections…") { showConnections = true }
            }.padding(8)
        }
        .sheet(isPresented: $showConnections) { RemoteConnectionsView(terminals: terminals) }
    }
}
