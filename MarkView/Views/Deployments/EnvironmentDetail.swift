import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Detail

/// One environment: how it is doing, what can be asked about it and what can be run on it.
struct EnvironmentDetail: View {
    @Environment(\.palette) var palette
    let host: DeploymentsHost
    @ObservedObject var store: DeploymentStore
    let env: DeploymentEnvironment
    let edit: () -> Void
    /// The window's command that opens a terminal in a folder; the sign-in of a provider's CLI happens there.
    let openTerminal: (URL) -> Void
    @State var command = ""
    @State var logSource: String = ""
    @State var logFilter = ""
    @State private var trusting: (lines: [String], fingerprints: [String])?
    /// Asks for a look at the server's host key; the `.task` that follows it ends with the view.
    @State private var hostKeyRequest: UUID?
    @State var question = ""
    @FocusState var questionFocused: Bool

    var state: DeploymentStore.State { store.states[env.id] ?? DeploymentStore.State() }
    var console: DeploymentStore.ConsoleState { store.consoles[env.id] ?? DeploymentStore.ConsoleState() }
    var running: Bool { console.running }
    var output: String? { console.output }
    var logText: String { console.log }

    /// The last look at a machine; a cloud service has no system state of its own.
    private var machine: SystemSnapshot? {
        guard let snap = state.snapshot, snap.os != "cloud" else { return nil }
        return snap
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                overview
                stateSections
                toolSections
            }
            .padding(18)
        }
        .onAppear { if state.phase == .idle { store.startRefresh(env.id) } }
        .task(id: hostKeyRequest) {
            guard hostKeyRequest != nil else { return }
            let scan = await HostKeys.scan(host: env.host, port: env.port)
            guard !Task.isCancelled else { return }
            trusting = scan ?? ([], ["The server did not give a key. Is it reachable?"])
        }
        .sheet(isPresented: Binding(get: { trusting != nil }, set: { if !$0 { trusting = nil } })) { trustSheet }
    }

    // MARK: Sections

    @ViewBuilder private var overview: some View {
        header
        if let problem = state.problem { problemBanner(problem) }
        EnvironmentVerificationCard(
            env: env,
            observation: state.verification,
            isLoading: state.phase == .loading,
            onEdit: edit
        )
        assistantCard
    }

    @ViewBuilder private var stateSections: some View {
        if let snap = machine { EnvironmentSystemSection(snap: snap, history: state.history) }
        if !env.checks.isEmpty { EnvironmentChecksSection(store: store, env: env, snapshot: state.snapshot, held: state.held) }
        if let snap = machine, !snap.containers.isEmpty || !snap.failedUnits.isEmpty { EnvironmentServicesSection(snap: snap) }
    }

    @ViewBuilder private var toolSections: some View {
        if env.kind == .cloud { cloud }
        DatabaseCard(store: store, env: env, installPsql: { installPsql() })
        if env.kind != .cloud { logs }
        commandBox
        if let snap = machine, !snap.processes.isEmpty { EnvironmentProcessesSection(snap: snap) }
        activity
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(env.name).uiFont(size: 18, weight: .semibold).foregroundColor(palette.text).lineLimit(1)
                if let snap = machine { healthBadge(snap) }
                Spacer(minLength: 0)
            }
            Text(env.kind == .ssh ? "\(env.destination):\(env.port)" : env.kind == .local ? "This Mac" : env.provider)
                .uiFont(size: 11, design: .monospaced).foregroundColor(palette.textDim).lineLimit(1)
            HStack(spacing: 8) {
                Button { store.startRefresh(env.id) } label: { Label("Refresh", systemImage: "arrow.clockwise") }.disabled(state.phase == .loading)
                Button("Edit", action: edit)
                if state.phase == .loading { ProgressView().controlSize(.small) }
                if let updated = state.updated { Text("looked at \(updated.formatted(date: .omitted, time: .standard))").uiFont(size: 10).foregroundColor(palette.textDim).lineLimit(1) }
                Spacer(minLength: 0)
            }.controlSize(.small)
        }
    }

    private func healthBadge(_ snap: SystemSnapshot) -> some View {
        let (text, color): (String, Color) = snap.health == .ok ? ("Healthy", palette.green) : snap.health == .warning ? ("Needs a look", palette.orange) : ("Problem", palette.red)
        return Text(text).uiFont(size: 10, weight: .semibold).foregroundColor(color)
            .padding(.horizontal, 8).padding(.vertical, 2).background(color.opacity(0.15)).cornerRadius(8)
            .help(snap.reasons.isEmpty ? "Nothing stands out" : snap.reasons.joined(separator: "\n"))
    }

    private func problemBanner(_ problem: ConnectionProblem) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundColor(palette.red)
            problemDetail(problem)
            Spacer(minLength: 0)
        }
        .padding(10).background(palette.red.opacity(0.12)).cornerRadius(6)
    }

    private func problemDetail(_ problem: ConnectionProblem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(problem.message).uiFont(size: 11).foregroundColor(palette.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if problem == .hostKeyUnknown {
                Button("Check the host key…") { hostKeyRequest = UUID() }
                    .controlSize(.small)
            }
        }
    }

    private var trustSheet: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Trust this server?").uiFont(size: 14, weight: .semibold)
            Text("Compare these fingerprints with what the server's owner gives you (or `ssh-keygen -lf /etc/ssh/ssh_host_*_key.pub` on the server). If they match, trust the host: its key is added to ~/.ssh/known_hosts.")
                .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            fingerprintList
            HStack {
                Spacer()
                Button("Cancel") { trusting = nil }
                Button("Trust and connect", action: trustAndConnect)
                    .buttonStyle(.borderedProminent).disabled((trusting?.lines ?? []).isEmpty)
            }
        }.padding(18).frame(width: 520)
    }

    private var fingerprintList: some View {
        ScrollView { Text((trusting?.fingerprints ?? []).joined(separator: "\n")).uiFont(size: 11, design: .monospaced).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
            .frame(height: 90).padding(6).background(palette.bgInput).cornerRadius(5)
    }

    private func trustAndConnect() {
        if let lines = trusting?.lines, !lines.isEmpty, HostKeys.trust(lines: lines) { store.startRefresh(env.id) }
        trusting = nil
    }
}
