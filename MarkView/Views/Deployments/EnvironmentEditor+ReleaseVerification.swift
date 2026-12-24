import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Release verification: the GitHub environment and the probe that reads the running revision.
extension EnvironmentEditor {
    var releaseVerificationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("RELEASE VERIFICATION")
                .uiFont(size: 10, weight: .semibold)
                .foregroundColor(palette.textDim)
            field("GitHub environment (optional)") {
                TextField(env.name.isEmpty ? "e.g. staging" : env.name, text: githubEnvironmentBinding)
                    .textFieldStyle(.roundedBorder)
            }
            field("Version probe") {
                probeModePicker
            }
            if probeMode != .none {
                versionProbeFields
            }
        }
        .padding(10)
        .background(palette.bgSidebar)
        .cornerRadius(6)
    }

    private var probeModePicker: some View {
        Picker("", selection: probeModeBinding) {
            ForEach(VersionProbeMode.allCases, id: \.self) { mode in
                Text(mode.title).tag(mode)
            }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
    }

    @ViewBuilder private var versionProbeFields: some View {
        field(probeMode == .http ? "Target URL" : "Read-only command") {
            TextField(
                probeMode == .http ? "https://staging.example.com/version" : "cat /srv/app/REVISION",
                text: probeFieldBinding(\.target)
            )
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 11, design: .monospaced))
        }
        probeCommandPolicyView
        HStack(alignment: .top, spacing: 8) {
            probeTextField("JSON path (optional)", prompt: "e.g. revision or build.sha", text: probeFieldBinding(\.jsonPath))
            if probeMode == .http {
                probeTextField("Response header (optional)", prompt: "e.g. X-App-Revision", text: probeFieldBinding(\.header))
            }
        }
        probeTextField("Regex pattern (optional)", prompt: "e.g. commit=([0-9a-f]{7,40})", text: probeFieldBinding(\.pattern))
    }

    private func probeTextField(_ label: String, prompt: String, text: Binding<String>) -> some View {
        field(label) {
            TextField(prompt, text: text)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11, design: .monospaced))
        }
    }

    @ViewBuilder private var probeCommandPolicyView: some View {
        let cmd = probeDraft.target.trimmingCharacters(in: .whitespacesAndNewlines)
        if probeMode == .command, !cmd.isEmpty {
            switch CommandPolicy.classify(cmd) {
            case .readOnly:
                Label("Read-only: runs on refresh", systemImage: "eye")
                    .uiFont(size: 10)
                    .foregroundColor(palette.green)
            case .needsConfirmation(let why):
                Label("Not read-only (\(why)): will not run automatically on refresh", systemImage: "exclamationmark.triangle")
                    .uiFont(size: 10)
                    .foregroundColor(palette.orange)
                    .fixedSize(horizontal: false, vertical: true)
            case .blocked(let why):
                Label("Blocked (\(why)): will not run on refresh", systemImage: "nosign")
                    .uiFont(size: 10)
                    .foregroundColor(palette.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
