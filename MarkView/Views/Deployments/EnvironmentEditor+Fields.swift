import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The form of the editor: what the environment is, how it is reached and what is looked at there.
extension EnvironmentEditor {
    @ViewBuilder var identityFields: some View {
        field("Name") { TextField("Production", text: $env.name).textFieldStyle(.roundedBorder) }
        field("Kind") {
            Picker("", selection: $env.kind) {
                Text("Server over SSH").tag(DeploymentEnvironment.Kind.ssh)
                Text("This Mac").tag(DeploymentEnvironment.Kind.local)
                Text("Cloud service (its CLI)").tag(DeploymentEnvironment.Kind.cloud)
            }.labelsHidden().pickerStyle(.segmented)
        }
    }

    @ViewBuilder var sshFields: some View {
        field("Host") { TextField("web-1.example.com or a Host from ~/.ssh/config", text: $env.host).textFieldStyle(.roundedBorder) }
        HStack {
            field("User") { TextField("deploy", text: $env.user).textFieldStyle(.roundedBorder) }
            field("Port") { TextField("22", text: $portText).textFieldStyle(.roundedBorder).frame(width: 70).onChange(of: portText) { env.port = Int($0) ?? 22 } }
        }
        field("Key file (optional)") { TextField("~/.ssh/id_ed25519: leave empty to use your agent and ~/.ssh/config", text: $env.identityFile).textFieldStyle(.roundedBorder) }
        Text("MarkView never stores passwords or keys. It connects with your SSH agent or key file, without prompts.").uiFont(size: 10).foregroundColor(palette.textDim)
    }

    @ViewBuilder var cloudFields: some View {
        field("Provider") { TextField("vercel, fly, heroku, aws, gcloud, kubernetes…", text: $env.provider).textFieldStyle(.roundedBorder) }
        listEditor("Commands that show the state", add: addCloudCommand) {
            ForEach($env.cloudCommands) { $c in cloudCommandRow($c) }
        }
    }

    private func cloudCommandRow(_ c: Binding<CloudCommand>) -> some View {
        HStack {
            TextField("Title", text: c.title).textFieldStyle(.roundedBorder).frame(width: 140)
            TextField("vercel ls", text: c.command).textFieldStyle(.roundedBorder).font(.system(size: 11, design: .monospaced))
            removeButton { env.cloudCommands.removeAll { $0.id == c.wrappedValue.id } }
        }
    }

    private func addCloudCommand() {
        env.cloudCommands.append(CloudCommand(id: newItemID(), title: "", command: ""))
    }

    var serverChecksEditor: some View {
        listEditor("Checks", add: { addCheck(.systemd) }) {
            ForEach($env.checks) { $c in checkRow($c, kinds: DeploymentCheck.Kind.allCases, kindWidth: 96) }
        }
    }

    var cloudChecksEditor: some View {
        listEditor("Checks from this Mac (http, port)", add: { addCheck(.http) }) {
            ForEach($env.checks) { $c in checkRow($c, kinds: [.http, .port], kindWidth: 86) }
        }
    }

    private func checkRow(_ c: Binding<DeploymentCheck>, kinds: [DeploymentCheck.Kind], kindWidth: CGFloat) -> some View {
        HStack(spacing: 6) {
            TextField("Title", text: c.title).textFieldStyle(.roundedBorder).frame(width: 120)
            Picker("", selection: c.kind) { ForEach(kinds, id: \.self) { Text($0.rawValue).tag($0) } }.labelsHidden().frame(width: kindWidth)
            TextField(targetHint(c.wrappedValue.kind), text: c.target).textFieldStyle(.roundedBorder)
            Toggle("Required", isOn: c.isRequiredSmokeCheck).toggleStyle(.checkbox).controlSize(.small).uiFont(size: 10)
                .help("Require this check to pass in the current observation for the smoke-check result")
            removeButton { env.checks.removeAll { $0.id == c.wrappedValue.id } }
        }
    }

    private func addCheck(_ kind: DeploymentCheck.Kind) {
        env.checks.append(DeploymentCheck(id: newItemID(), title: "", kind: kind))
    }

    var logsEditor: some View {
        listEditor("Logs", add: addLogSource) {
            ForEach($env.logSources) { $l in logSourceRow($l) }
        }
    }

    private func logSourceRow(_ l: Binding<LogSource>) -> some View {
        HStack {
            TextField("Title", text: l.title).textFieldStyle(.roundedBorder).frame(width: 130)
            TextField("journalctl -u app -n 200 --no-pager", text: l.command).textFieldStyle(.roundedBorder).font(.system(size: 11, design: .monospaced))
            removeButton { env.logSources.removeAll { $0.id == l.wrappedValue.id } }
        }
    }

    private func addLogSource() {
        env.logSources.append(LogSource(id: newItemID(), title: "", command: ""))
    }

    @ViewBuilder var notesAndProblems: some View {
        field("Notes") { TextEditor(text: $env.notes).font(.system(size: 11)).frame(height: 60).border(Color.secondary.opacity(0.3)) }
        if !env.evidence.isEmpty {
            field("Where this came from") { Text(env.evidence.joined(separator: "\n")).uiFont(size: 10).foregroundColor(palette.textDim).textSelection(.enabled) }
        }
        ForEach(env.problems, id: \.self) { Text($0).uiFont(size: 11).foregroundColor(.red) }
    }

    private func newItemID() -> String { UUID().uuidString.prefix(6).lowercased() }

    private func removeButton(_ remove: @escaping () -> Void) -> some View {
        Button(action: remove) { Image(systemName: "minus.circle") }.buttonStyle(.plain)
    }

    private func targetHint(_ kind: DeploymentCheck.Kind) -> String {
        switch kind {
        case .systemd: return "nginx"
        case .docker: return "container name"
        case .port: return "host:port"
        case .http: return "https://example.com/health"
        case .postgres, .redis, .mysql: return "optional: -h host"
        case .command: return "a read-only command"
        }
    }

    func field<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).uiFont(size: 10, weight: .semibold).foregroundColor(palette.textDim)
            content()
        }
    }

    private func listEditor<Content: View>(_ title: String, add: @escaping () -> Void, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).uiFont(size: 10, weight: .semibold).foregroundColor(palette.textDim)
                Spacer()
                Button { add() } label: { Image(systemName: "plus.circle") }.buttonStyle(.plain)
            }
            content()
        }
    }
}
