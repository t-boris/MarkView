import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The environment's own checks, their last results and which of them the release smoke check requires.
struct EnvironmentChecksSection: View {
    @Environment(\.palette) private var palette
    let store: DeploymentStore
    let env: DeploymentEnvironment
    let snapshot: SystemSnapshot?
    /// Checks that are not read-only, so they wait for the person.
    let held: [DeploymentCheck]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("CHECKS").uiFont(size: 9, weight: .semibold).foregroundColor(palette.textDim)
                Spacer()
                Text("Required checks determine the release smoke-check result")
                    .uiFont(size: 9).foregroundColor(palette.textDim)
            }
            ForEach(env.checks) { check in
                row(check, result: snapshot?.checks.first { $0.id == check.id })
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(palette.bgSidebar).cornerRadius(6)
    }

    private func row(_ check: DeploymentCheck, result: SystemSnapshot.CheckResult?) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: result?.status == .ok ? "checkmark.circle.fill" : result?.status == .fail ? "xmark.octagon.fill" : "questionmark.circle")
                .foregroundColor(result?.status == .ok ? palette.green : result?.status == .fail ? palette.red : palette.textDim)
            description(check)
            Spacer(minLength: 4)
            if let detail = result?.detail, !detail.isEmpty { Text(detail).uiFont(size: 10).foregroundColor(palette.textDim).lineLimit(2).multilineTextAlignment(.trailing).frame(maxWidth: 140, alignment: .trailing) }
            if held.contains(where: { $0.id == check.id }) { Text("needs your OK").uiFont(size: 10).foregroundColor(palette.orange).help("This command is not on the read-only list, so it does not run by itself. Run it from the command box.") }
            requiredToggle(check)
        }
    }

    private func description(_ check: DeploymentCheck) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                Text(check.title.isEmpty ? check.id : check.title).uiFont(size: 11).foregroundColor(palette.text)
                if check.isRequiredSmokeCheck {
                    requiredBadge
                }
            }
            Text("\(check.kind.rawValue) \(check.target)").uiFont(size: 10, design: .monospaced).foregroundColor(palette.textDim).lineLimit(1).truncationMode(.middle)
        }
    }

    private var requiredBadge: some View {
        Text("Required")
            .uiFont(size: 9, weight: .semibold)
            .foregroundColor(palette.blue)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(palette.blue.opacity(0.14))
            .cornerRadius(3)
    }

    private func requiredToggle(_ check: DeploymentCheck) -> some View {
        Toggle("Required", isOn: Binding(
            get: { check.isRequiredSmokeCheck },
            set: { store.setSmokeCheckRequired(environmentID: env.id, checkID: check.id, required: $0) }
        ))
        .toggleStyle(.checkbox)
        .controlSize(.small)
        .uiFont(size: 10)
        .help("Require this check to pass in the current observation for the smoke-check result to Pass")
    }
}
