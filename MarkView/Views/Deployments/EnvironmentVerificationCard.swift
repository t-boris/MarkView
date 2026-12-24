import SwiftUI

/// Displays release verification for one configured environment on a single card:
/// expected revision from GitHub Deployments, selected deployment status, observed running revision
/// from the read-only version probe, revision comparison, smoke-check result, and observation timestamp.
struct EnvironmentVerificationCard: View {
    @Environment(\.palette) private var palette
    let env: DeploymentEnvironment
    let observation: EnvironmentVerificationObservation?
    let isLoading: Bool
    let onEdit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerBar
            statusCallout
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 220), spacing: 10, alignment: .top)],
                alignment: .leading,
                spacing: 10
            ) {
                expectedRevisionTile
                githubStatusTile
                observedRevisionTile
                smokeCheckTile
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.bgSidebar)
        .cornerRadius(6)
    }

    // MARK: Header & Callout

    private var headerBar: some View {
        HStack(spacing: 8) {
            Text("RELEASE VERIFICATION")
                .uiFont(size: 9, weight: .semibold)
                .foregroundColor(palette.textDim)
            if let observation {
                comparisonBadge(observation.comparison)
            } else {
                pillBadge("Unknown", color: palette.textDim)
            }
            Spacer(minLength: 4)
            if isLoading {
                ProgressView().controlSize(.small)
            }
            if let observation {
                Text("Observed \(observation.observedAt.formatted(date: .abbreviated, time: .standard))")
                    .uiFont(size: 10)
                    .foregroundColor(palette.textDim)
                    .lineLimit(1)
            } else {
                Text("Not observed yet")
                    .uiFont(size: 10)
                    .foregroundColor(palette.textDim)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder private var statusCallout: some View {
        if let observation {
            if observation.comparison == .mismatch {
                let observedShort = observation.observedRevision.map(DeploymentRevision.short) ?? "Unknown"
                let expectedShort = observation.expectedRevision.map(DeploymentRevision.short) ?? "Unknown"
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(palette.red)
                    Text("Mismatch — serving \(observedShort), expected \(expectedShort)")
                        .uiFont(size: 11, weight: .semibold)
                        .foregroundColor(palette.text)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(8)
                .background(palette.red.opacity(0.14))
                .cornerRadius(5)
            } else if observation.comparison == .matched && observation.smokeCheckResult == .pass {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundColor(palette.green)
                    Text("Verified — eligible as Cockpit release evidence for matching runs.")
                        .uiFont(size: 11, weight: .medium)
                        .foregroundColor(palette.green)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(8)
                .background(palette.green.opacity(0.12))
                .cornerRadius(5)
            }
        }
    }

    // MARK: Tiles

    private var expectedRevisionTile: some View {
        tile("EXPECTED REVISION") {
            if let target = observation?.expectedDeployment {
                Text(DeploymentRevision.short(target.sha))
                    .uiFont(size: 13, weight: .semibold, design: .monospaced)
                    .foregroundColor(palette.text)
                    .textSelection(.enabled)
                    .help(target.sha)
                Text(expectedMetadata(for: target))
                    .uiFont(size: 10)
                    .foregroundColor(palette.textDim)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Unknown")
                    .uiFont(size: 13, weight: .semibold)
                    .foregroundColor(palette.orange)
                Text(expectedUnavailableDetail)
                    .uiFont(size: 10)
                    .foregroundColor(palette.textDim)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var githubStatusTile: some View {
        tile("GITHUB DEPLOYMENT STATUS") {
            if let target = observation?.expectedDeployment {
                selectedDeploymentStatus(target)
            } else {
                missingDeploymentStatus
            }
        }
    }

    @ViewBuilder private func selectedDeploymentStatus(_ target: GitHubDeploymentTarget) -> some View {
        pillBadge(target.status.displayTitle, color: deploymentStatusColor(target.status))
        if !target.statusDescription.isEmpty {
            Text(target.statusDescription)
                .uiFont(size: 10)
                .foregroundColor(palette.textDim)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        deploymentLinks(logURL: validWebURL(target.logURL), environmentURL: validWebURL(target.environmentURL))
    }

    @ViewBuilder private func deploymentLinks(logURL: URL?, environmentURL: URL?) -> some View {
        if logURL != nil || environmentURL != nil {
            HStack(spacing: 10) {
                if let logURL {
                    Link("Deployment log", destination: logURL)
                        .uiFont(size: 10, weight: .medium)
                }
                if let environmentURL {
                    Link("Open environment", destination: environmentURL)
                        .uiFont(size: 10, weight: .medium)
                }
            }
        }
    }

    @ViewBuilder private var missingDeploymentStatus: some View {
        pillBadge(GitHubDeploymentStatusState.unknown.displayTitle, color: palette.textDim)
        Text(observation == nil
             ? "Refresh to check GitHub deployments for \(env.effectiveGitHubEnvironment)."
             : "No selected GitHub deployment.")
            .uiFont(size: 10)
            .foregroundColor(palette.textDim)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var observedRevisionTile: some View {
        tile("OBSERVED RUNNING REVISION") {
            if let observed = observation?.observedRevision {
                Text(DeploymentRevision.short(observed))
                    .uiFont(size: 13, weight: .semibold, design: .monospaced)
                    .foregroundColor(observation?.comparison == .mismatch ? palette.red : palette.text)
                    .textSelection(.enabled)
                    .help(observed)
                if let probe = env.versionProbe, probe.isConfigured {
                    Text("\(probe.kind.displayTitle): \(probe.target)")
                        .uiFont(size: 10, design: .monospaced)
                        .foregroundColor(palette.textDim)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            } else {
                Text("Unknown")
                    .uiFont(size: 13, weight: .semibold)
                    .foregroundColor(palette.orange)
                Text(observedUnavailableDetail)
                    .uiFont(size: 10)
                    .foregroundColor(palette.textDim)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                if env.versionProbe?.isConfigured != true {
                    Button("Configure version probe…", action: onEdit)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
        }
    }

    private var smokeCheckTile: some View {
        tile("SMOKE CHECK") {
            if let observation {
                pillBadge(observation.smokeCheckResult.rawValue, color: smokeOutcomeColor(observation.smokeCheckResult))
                Text(observation.smokeCheck.summary)
                    .uiFont(size: 10)
                    .foregroundColor(palette.textDim)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                Text(observation.observedAt.formatted(date: .abbreviated, time: .standard))
                    .uiFont(size: 9)
                    .foregroundColor(palette.textDim)
                    .lineLimit(1)
            } else {
                pillBadge(SmokeCheckOutcome.unknown.rawValue, color: palette.textDim)
                Text(env.requiredSmokeCheckIDs.isEmpty
                     ? "No required smoke checks selected."
                     : "\(env.requiredSmokeCheckIDs.count) required smoke check\(env.requiredSmokeCheckIDs.count == 1 ? "" : "s") configured.")
                    .uiFont(size: 10)
                    .foregroundColor(palette.textDim)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Not observed yet")
                    .uiFont(size: 9)
                    .foregroundColor(palette.textDim)
                    .lineLimit(1)
            }
        }
    }

    // MARK: Helpers

    private func tile<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .uiFont(size: 9, weight: .semibold)
                .foregroundColor(palette.textDim)
            content()
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.bgInput.opacity(0.5))
        .cornerRadius(5)
    }

    private func pillBadge(_ text: String, color: Color) -> some View {
        Text(text)
            .uiFont(size: 10, weight: .semibold)
            .foregroundColor(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.15))
            .cornerRadius(6)
    }

}

// MARK: - Wording and colors

private extension EnvironmentVerificationCard {
    func comparisonBadge(_ comparison: RevisionComparison) -> some View {
        let color: Color
        switch comparison {
        case .matched: color = palette.green
        case .mismatch: color = palette.red
        case .unknownExpected, .unknownObserved, .unknownBoth: color = palette.orange
        }
        return pillBadge(comparison.displayTitle, color: color)
    }

    func deploymentStatusColor(_ status: GitHubDeploymentStatusState) -> Color {
        switch status {
        case .success: return palette.green
        case .inProgress: return palette.blue
        case .queued, .pending: return palette.orange
        case .failure, .error: return palette.red
        case .inactive, .unknown: return palette.textDim
        }
    }

    func smokeOutcomeColor(_ outcome: SmokeCheckOutcome) -> Color {
        switch outcome {
        case .pass: return palette.green
        case .failed: return palette.red
        case .unknown: return palette.orange
        }
    }

    func expectedMetadata(for target: GitHubDeploymentTarget) -> String {
        var parts: [String] = []
        if !target.environment.isEmpty {
            parts.append(target.environment)
        }
        if !target.ref.isEmpty {
            parts.append("ref \(target.ref)")
        }
        parts.append("#\(target.deploymentID)")
        return parts.joined(separator: " · ")
    }

    var expectedUnavailableDetail: String {
        if let reason = observation?.expectedError, !reason.isEmpty {
            return reason
        }
        if observation == nil {
            return "GitHub environment: \(env.effectiveGitHubEnvironment)."
        }
        return "No GitHub deployment revision could be established."
    }

    var observedUnavailableDetail: String {
        if let outcome = observation?.versionProbeOutcome {
            return outcome.detail
        }
        if env.versionProbe?.isConfigured != true {
            return "Version probe is not configured."
        }
        return "Refresh to probe the running revision."
    }

    func validWebURL(_ raw: String?) -> URL? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else {
            return nil
        }
        return url
    }
}
