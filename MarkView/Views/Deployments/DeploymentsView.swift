import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Deployments: the places the project runs, and how each one is doing.
struct DeploymentsView: View {
    @Environment(\.palette) private var palette
    /// "Open a terminal" for the provider sign-in is a command of the window.
    @Environment(\.windowCommands) private var window
    /// The deployment nodes the code analysis found, offered to the scan of the project's commands.
    @EnvironmentObject private var codeXRay: CodeAndXRayCoordinator
    let host: DeploymentsHost
    @ObservedObject var store: DeploymentStore
    /// The project's operations (build, test, deploy commands) the bar above the tab runs; nil while no folder is open. The window gives
    /// them when it makes the tab's view.
    let operations: ProjectOperationsStore?
    @State private var editing: DeploymentEnvironment?
    @State private var adding = false

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 214)
            Divider().background(palette.border)
            mainColumn
        }
        .background(palette.bg)
        .sheet(item: $editing) { env in EnvironmentEditor(store: store, original: env, isNew: false) { editing = nil } }
        .sheet(isPresented: $adding) {
            EnvironmentEditor(store: store, original: DeploymentEnvironment(id: "", name: "", kind: .ssh), isNew: true) { adding = false }
        }
        .sheet(item: $store.approval) { request in ApprovalSheet(store: store, request: request) }
        .onAppear { if !store.hasScanned { scan() } }
    }

    private var mainColumn: some View {
        VStack(spacing: 0) {
            if let operations {
                BuildDeploymentOperationBar(operations: operations, scan: scan)
                Divider().background(palette.border)
            }
            Group {
                selectedEnvironment
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder private var selectedEnvironment: some View {
        if let id = store.selected, let env = store.environment(id) {
            EnvironmentDetail(host: host, store: store, env: env, edit: { editing = env },
                              openTerminal: { window?.openTerminal(in: $0) })
                .id(id)
        } else {
            emptyState
        }
    }

    private func scan() {
        store.scan()
        let nodes = codeXRay.architecture.snapshot?.view("deployment")?.nodes
            .filter { $0.kind != "root" && $0.kind != "moduleRef" }
            .map { ProjectOperation.Node(id: $0.id, name: $0.name) } ?? []
        operations?.discover(nodes: nodes)
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            sidebarHeader
            Divider().background(palette.border)
            ScrollView {
                environmentList
            }
            Divider().background(palette.border)
            HStack(spacing: 6) {
                Toggle("Refresh every 30 s", isOn: $store.autoRefresh).toggleStyle(.checkbox).uiFont(size: 10)
                Spacer()
            }.padding(.horizontal, 10).padding(.vertical, 6)
            Button { host.analyzeWithAI() } label: {
                Label("Ask AI to find where it runs", systemImage: "sparkles").uiFont(size: 10, weight: .medium)
            }
            .buttonStyle(.bordered).controlSize(.small).padding(.horizontal, 10).padding(.bottom, 10)
            .help("The assistant reads the code, docs and GitHub setup, asks what it cannot find out, and proposes environments")
        }
        .background(palette.bgSidebar)
    }

    private var environmentList: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(store.environments) { env in row(env) }
            suggestionsSection
        }
    }

    private var sidebarHeader: some View {
        HStack(spacing: 6) {
            Text("ENVIRONMENTS").uiFont(size: 10, weight: .semibold).foregroundColor(palette.textDim)
            Spacer()
            Button { adding = true } label: { Image(systemName: "plus") }.help("Add an environment by hand")
            Button { store.refreshAll() } label: { Image(systemName: "arrow.clockwise") }.help("Look at every environment again")
                .disabled(store.environments.isEmpty)
        }
        .buttonStyle(.plain).foregroundColor(palette.textDim).padding(.horizontal, 10).padding(.vertical, 8)
    }

    private func row(_ env: DeploymentEnvironment) -> some View {
        let state = store.states[env.id]
        return Button { store.selected = env.id } label: {
            HStack(spacing: 8) {
                Circle().fill(color(state)).frame(width: 9, height: 9)
                VStack(alignment: .leading, spacing: 1) {
                    Text(env.name).uiFont(size: 12, weight: .medium).foregroundColor(palette.text).lineLimit(1)
                    Text(subtitle(env)).uiFont(size: 10).foregroundColor(palette.textDim).lineLimit(1)
                }
                Spacer(minLength: 0)
                if state?.phase == .loading { ProgressView().controlSize(.small).scaleEffect(0.6) }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(store.selected == env.id ? palette.bgActive : Color.clear)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func subtitle(_ env: DeploymentEnvironment) -> String {
        switch env.kind {
        case .ssh: return env.destination
        case .local: return "This Mac"
        case .cloud: return env.provider
        }
    }

    private func color(_ state: DeploymentStore.State?) -> Color {
        guard let state else { return palette.textDim.opacity(0.5) }
        if state.phase == .failed { return palette.red }
        guard let snap = state.snapshot else { return state.phase == .loaded ? palette.green : palette.textDim.opacity(0.5) }
        switch snap.health { case .ok: return palette.green; case .warning: return palette.orange; case .critical: return palette.red }
    }

    @ViewBuilder private var suggestionsSection: some View {
        suggestionsHeader
        if store.suggestions.isEmpty && !store.scanning {
            Text("Nothing found in the workflows, platform files, docs and ~/.ssh/config. Add one by hand, or ask the assistant.")
                .uiFont(size: 10).foregroundColor(palette.textDim).padding(.horizontal, 10)
        }
        ForEach(store.suggestions) { s in suggestionCard(s) }
    }

    private var suggestionsHeader: some View {
        HStack {
            Text("FOUND IN THE PROJECT").uiFont(size: 9, weight: .semibold).foregroundColor(palette.textDim)
            Spacer()
            if store.scanning { ProgressView().controlSize(.small).scaleEffect(0.6) }
            else { scanAgainButton }
        }.padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 4)
    }

    private var scanAgainButton: some View {
        Button("Scan again") { scan() }.buttonStyle(.plain).uiFont(size: 9).foregroundColor(palette.blue)
    }

    private func suggestionCard(_ s: DeploymentSuggestion) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(s.name).uiFont(size: 11, weight: .medium).foregroundColor(palette.text).lineLimit(1)
                Text(s.kind == .cloud ? s.provider : s.host).uiFont(size: 10).foregroundColor(palette.textDim).lineLimit(1)
                Spacer()
                Button("Add") { store.accept(s) }.buttonStyle(.bordered).controlSize(.mini)
            }
            ForEach(s.evidence.prefix(2), id: \.self) { Text($0).uiFont(size: 9).foregroundColor(palette.textDim).lineLimit(1).truncationMode(.middle) }
            ForEach(s.missing, id: \.self) { Text($0).uiFont(size: 9).foregroundColor(palette.orange).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "server.rack").uiFont(size: 30).foregroundColor(palette.textDim)
            Text("Where does this project run?").uiFont(size: 14, weight: .semibold).foregroundColor(palette.text)
            Text("Add a server (over SSH), this Mac, or a cloud service. MarkView looks at CPU, memory, disks, services, containers and logs, read-only. Anything that changes something asks you first.")
                .uiFont(size: 11).foregroundColor(palette.textDim).multilineTextAlignment(.center).frame(maxWidth: 420)
            HStack {
                Button("Add an environment") { adding = true }.buttonStyle(.borderedProminent)
                Button("Ask AI to find where it runs") { host.analyzeWithAI() }
            }
        }.padding(30)
    }
}
