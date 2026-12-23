import SwiftUI

// MARK: - Section 4: Pre-Export Verification

extension QARegressionExportView {
    var verificationSection: some View {
        sectionCard(title: "4. Pre-Export Verification (Buggy Revision)", subtitle: "Replay the completed scenario against the buggy revision. Export unlocks only after replay reaches and fails at the expected check.") {
            VStack(alignment: .leading, spacing: 10) {
                problemList(model.draft.replayBlockingReasons)

                if !model.requiredEnvVars.isEmpty {
                    replayCredentialsBox
                }

                if model.draft.requiresProductionApproval {
                    productionApprovalBox
                }

                replayControls

                if let verification = model.draft.verification {
                    verificationBanner(verification)
                }
            }
        }
    }

    private var replayCredentialsBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Credential environment variables for this replay")
                .uiFont(size: 11, weight: .semibold)
            Text("Used in memory only for this pre-export replay — never saved or written to exported Playwright files.")
                .uiFont(size: 10.5)
                .foregroundColor(palette.textDim)
            ForEach(model.requiredEnvVars, id: \.self) { envName in
                replayCredentialRow(envName)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 6).fill(palette.bgInput))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border))
    }

    private func replayCredentialRow(_ envName: String) -> some View {
        HStack(spacing: 8) {
            Text(envName)
                .uiFont(size: 11, weight: .medium, design: .monospaced)
                .frame(width: 180, alignment: .leading)
            SecureField("Enter \(envName) for local replay", text: replayValueBinding(envName))
                .textFieldStyle(.roundedBorder)
                .uiFont(size: 11.5)
                .accessibilityLabel("Value for environment variable \(envName)")
        }
    }

    private func replayValueBinding(_ envName: String) -> Binding<String> {
        Binding(
            get: { model.replayEnvValues[envName] ?? "" },
            set: { model.replayEnvValues[envName] = $0 }
        )
    }

    private var replayControls: some View {
        HStack(spacing: 10) {
            Button {
                model.startReplay()
            } label: {
                Label("Replay on buggy revision", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .disabled(!model.canStartReplay)
            .accessibilityLabel("Replay on buggy revision")

            replayStatus
        }
    }

    @ViewBuilder
    private var replayStatus: some View {
        if model.isReplaying {
            Button("Cancel") {
                model.stopReplay()
            }
            .accessibilityLabel("Cancel replay")
            ProgressView().controlSize(.small)
            Text(model.replayProgress)
                .uiFont(size: 11)
                .foregroundColor(palette.textDim)
                .lineLimit(2)
        } else if model.draft.canReplay && model.draft.requiresProductionApproval && !model.productionConfirmedForPendingRun {
            Text("Confirm production changes for this run above to enable replay.")
                .uiFont(size: 10.5)
                .foregroundColor(palette.orange)
        }
    }

    private var productionApprovalBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            productionApprovalTitle
            VStack(alignment: .leading, spacing: 3) {
                Text("Pending Run ID: \(model.pendingProductionRunID)")
                    .uiFont(size: 10.5, design: .monospaced)
                Text("Production Target: \(model.draft.targetURL)")
                    .uiFont(size: 10.5, design: .monospaced)
            }
            Text("Intended production changes:")
                .uiFont(size: 10.5, weight: .semibold)
            intendedProductionChangeList
            productionConfirmationToggle
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(palette.orange.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.orange.opacity(0.55)))
    }

    private var productionApprovalTitle: some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.shield.fill")
                .foregroundColor(palette.orange)
                .uiFont(size: 12)
            Text("Per-run production change approval required")
                .uiFont(size: 11.5, weight: .semibold)
                .foregroundColor(palette.orange)
        }
    }

    private var intendedProductionChangeList: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(model.draft.intendedProductionChanges) { change in
                HStack(alignment: .top, spacing: 6) {
                    Text(change.phase == .setup ? "[Setup]" : "[Browser]")
                        .uiFont(size: 10, weight: .semibold, design: .monospaced)
                        .foregroundColor(palette.orange)
                    Text(change.summary)
                        .uiFont(size: 10.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var productionConfirmationToggle: some View {
        Toggle(isOn: $model.productionConfirmedForPendingRun) {
            Text("I confirm this production target and intended changes for this single run (\(String(model.pendingProductionRunID.prefix(8))))")
                .uiFont(size: 11, weight: .medium)
                .fixedSize(horizontal: false, vertical: true)
        }
        .toggleStyle(.checkbox)
        .disabled(model.isReplaying)
        .accessibilityLabel("Confirm production target and intended changes for this run")
    }

    private func verificationBanner(_ verification: QARegressionVerification) -> some View {
        let verified = model.draft.isVerifiedForCurrentDraft
        let stale = verification.fingerprint != model.draft.fingerprint
        let tint: Color = verified ? palette.green : (stale ? palette.orange : palette.red)
        let icon: String = verified ? "checkmark.seal.fill" : (stale ? "exclamationmark.triangle.fill" : "xmark.octagon.fill")
        let title: String
        if verified {
            title = "Verified on buggy revision — export unlocked"
        } else if stale {
            title = "Edited after verification — replay again before exporting"
        } else {
            title = "Verification did not unlock export"
        }

        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .foregroundColor(tint)
                .uiFont(size: 13)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .uiFont(size: 11.5, weight: .semibold)
                    .foregroundColor(tint)
                Text(verification.outcome.summary)
                    .uiFont(size: 11)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Backend: \(verification.backendName) · \(verification.verifiedAt.formatted(date: .omitted, time: .standard))")
                    .uiFont(size: 10)
                    .foregroundColor(palette.textDim)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(tint.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(tint.opacity(0.45)))
    }
}
