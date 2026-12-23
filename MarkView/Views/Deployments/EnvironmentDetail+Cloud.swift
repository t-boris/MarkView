import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// A cloud service: its parts, the raw output of its commands and what to do when the provider's CLI is missing or signed out.
extension EnvironmentDetail {
    @ViewBuilder var cloud: some View {
        if !CloudServices.queries(provider: env.provider, scope: CloudServices.scope(of: env.cloudCommands)).isEmpty {
            CloudServicesCard(env: env, store: store) { question, log, title in ask(question, log: log, logTitle: title) }
            DisclosureGroup("Raw output of the commands") { rawCloud }.uiFont(size: 11)
        } else {
            rawCloud
        }
    }

    private var rawCloud: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("CLOUD STATE (\(env.provider.uppercased()))").uiFont(size: 9, weight: .semibold).foregroundColor(palette.textDim)
            if env.cloudCommands.isEmpty { Text("No commands yet. Add read-only commands of the provider's CLI in Edit.").uiFont(size: 11).foregroundColor(palette.textDim) }
            ForEach(env.cloudCommands) { c in cloudCommandResult(c) }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(palette.bgSidebar).cornerRadius(6)
    }

    private func cloudCommandResult(_ c: CloudCommand) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(c.title).uiFont(size: 11, weight: .medium).foregroundColor(palette.text)
                Text(c.command).uiFont(size: 10, design: .monospaced).foregroundColor(palette.textDim).lineLimit(1)
                Spacer()
                if !CommandPolicy.classify(c.command).isReadOnly { Text("asks first").uiFont(size: 10).foregroundColor(palette.orange) }
            }
            if let out = state.cloud[c.id] {
                cloudOutput(out, of: c)
            } else if state.phase == .loading {
                Text("Looking…").uiFont(size: 10).foregroundColor(palette.textDim)
            }
        }
    }

    @ViewBuilder private func cloudOutput(_ out: DeploymentStore.CloudOutput, of c: CloudCommand) -> some View {
        if !out.result.succeeded, let found = ProviderHints.problem(command: c.command, stderr: out.result.stderr + out.result.stdout, status: out.result.status),
           let advice = ProviderHints.advice(command: c.command, stderr: out.result.stderr + out.result.stdout, status: out.result.status) {
            providerRemedy(advice: advice, hint: found.hint, missing: found.problem == .missing)
        }
        Text(out.result.succeeded ? out.result.stdout : (out.result.stderr.isEmpty ? out.result.stdout : out.result.stderr))
            .uiFont(size: 10, design: .monospaced).foregroundColor(out.result.succeeded ? palette.text : palette.red)
            .textSelection(.enabled).lineLimit(30).frame(maxWidth: .infinity, alignment: .leading)
            .padding(6).background(palette.bgInput).cornerRadius(4)
    }

    private func providerRemedy(advice: String, hint: ProviderHints.Hint, missing: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(advice, systemImage: "wrench.and.screwdriver").uiFont(size: 10).foregroundColor(palette.orange)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            HStack(spacing: 8) {
                remedyButton(hint, missing: missing)
                if running { ProgressView().controlSize(.small) }
            }
        }
    }

    @ViewBuilder private func remedyButton(_ hint: ProviderHints.Hint, missing: Bool) -> some View {
        if missing {
            Button("Install \(hint.tool)") { install(hint) }.controlSize(.small).disabled(running)
                .help("Runs \(hint.installCommand) on this Mac after you approve it")
        } else {
            Button("Sign in…") { signIn(hint) }.controlSize(.small)
                .help("Opens a terminal here and copies \(hint.login)")
        }
    }

    func installPsql() {
        guard let psql = ProviderHints.hints["psql"] else { preconditionFailure("ProviderHints.hints has no entry for psql") }
        install(psql)
    }

    /// Install a provider's CLI: the person sees the exact command and approves it, then it runs here and the state is read again.
    private func install(_ hint: ProviderHints.Hint) {
        store.startInstall(hint.installCommand, purpose: "Install \(hint.tool), the command-line tool of \(env.provider.isEmpty ? "this service" : env.provider)", on: env.id)
    }

    /// Signing in opens a browser and waits for it: do it in a terminal. The command is copied.
    private func signIn(_ hint: ProviderHints.Hint) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(hint.login.components(separatedBy: "   (").first ?? hint.login, forType: .string)
        if let root = store.root { openTerminal(root) }
        store.showOutput("Copied: \(hint.login). Paste it in the terminal that opened, finish signing in, then press Refresh.", on: env.id)
    }
}
