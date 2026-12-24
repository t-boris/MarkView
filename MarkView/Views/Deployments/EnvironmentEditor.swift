import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The sheet that adds or changes one environment of the project.
struct EnvironmentEditor: View {
    enum VersionProbeMode: String, CaseIterable {
        case none
        case http
        case command

        var title: String {
            switch self {
            case .none: return "None"
            case .http: return "HTTP GET"
            case .command: return "Read-only command"
            }
        }
    }

    @Environment(\.palette) var palette
    @ObservedObject var store: DeploymentStore
    @State var env: DeploymentEnvironment
    let isNew: Bool
    let close: () -> Void
    @State var portText: String
    @State var probeMode: VersionProbeMode
    @State var probeDraft: DeploymentVersionProbe
    @State private var confirmDelete = false

    init(store: DeploymentStore, original: DeploymentEnvironment, isNew: Bool, close: @escaping () -> Void) {
        self.store = store
        _env = State(initialValue: original)
        _portText = State(initialValue: String(original.port))
        if let probe = original.versionProbe, probe.isConfigured {
            _probeMode = State(initialValue: probe.kind == .http ? .http : .command)
            _probeDraft = State(initialValue: probe)
        } else {
            _probeMode = State(initialValue: .none)
            _probeDraft = State(initialValue: original.versionProbe ?? DeploymentVersionProbe(kind: .http))
        }
        self.isNew = isNew
        self.close = close
    }

    var githubEnvironmentBinding: Binding<String> {
        Binding(
            get: { env.githubEnvironment ?? "" },
            set: { newValue in
                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                env.githubEnvironment = trimmed.isEmpty ? nil : newValue
            }
        )
    }

    var probeModeBinding: Binding<VersionProbeMode> {
        Binding(
            get: { probeMode },
            set: { mode in
                probeMode = mode
                switch mode {
                case .none:
                    env.versionProbe = nil
                case .http:
                    probeDraft.kind = .http
                    env.versionProbe = probeDraft
                case .command:
                    probeDraft.kind = .command
                    env.versionProbe = probeDraft
                }
            }
        )
    }

    func probeFieldBinding(_ keyPath: WritableKeyPath<DeploymentVersionProbe, String>) -> Binding<String> {
        Binding(
            get: { probeDraft[keyPath: keyPath] },
            set: { value in
                probeDraft[keyPath: keyPath] = value
                if probeMode != .none {
                    probeDraft.kind = probeMode == .http ? .http : .command
                    env.versionProbe = probeDraft
                }
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(isNew ? "Add an environment" : "Edit \(env.name)").uiFont(size: 14, weight: .semibold).padding(16)
            Divider()
            ScrollView {
                form
            }
            Divider()
            footer
        }
        .frame(width: 680, height: 680)
        .confirmationDialog("Delete \(env.name)?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { store.remove(env.id); close() }
        } message: { Text("Only the entry in this project's deployments.json goes. Nothing on the server changes.") }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            identityFields
            if env.kind == .ssh {
                sshFields
            }
            if env.kind == .cloud {
                cloudFields
            }
            releaseVerificationSection
            if env.kind != .cloud {
                serverChecksEditor
                logsEditor
            } else {
                cloudChecksEditor
            }
            notesAndProblems
        }
        .padding(16)
    }

    private var footer: some View {
        HStack {
            if !isNew { Button("Delete…", role: .destructive) { confirmDelete = true } }
            Spacer()
            Button("Cancel") { close() }.keyboardShortcut(.cancelAction)
            Button(isNew ? "Add" : "Save", action: save)
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(!env.problems.isEmpty)
        }.padding(12)
    }

    private func save() {
        let normalized = normalizedEnvironmentForSave()
        if isNew {
            store.add(normalized)
            if let id = store.selected { store.startRefresh(id) }
        } else {
            store.update(normalized)
            store.startRefresh(normalized.id)
        }
        close()
    }

    private func normalizedEnvironmentForSave() -> DeploymentEnvironment {
        var copy = env
        if let gh = copy.githubEnvironment?.trimmingCharacters(in: .whitespacesAndNewlines) {
            copy.githubEnvironment = gh.isEmpty ? nil : gh
        }
        if probeMode == .none {
            copy.versionProbe = nil
        } else if var probe = copy.versionProbe, probe.isConfigured {
            probe.kind = probeMode == .http ? .http : .command
            probe.target = probe.target.trimmingCharacters(in: .whitespacesAndNewlines)
            probe.jsonPath = probe.jsonPath.trimmingCharacters(in: .whitespacesAndNewlines)
            probe.header = probe.kind == .http ? probe.header.trimmingCharacters(in: .whitespacesAndNewlines) : ""
            probe.pattern = probe.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
            copy.versionProbe = probe
        } else {
            copy.versionProbe = nil
        }
        return copy
    }
}
