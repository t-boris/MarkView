import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension DeploymentStore {
    // MARK: What an assistant is told

    /// The environments and what is known of each, as text.
    func report() -> String { report(environments: environments) }

    func report(for id: String) -> String { report(environments: environments.filter { $0.id == id }) }

    private func report(environments: [DeploymentEnvironment]) -> String {
        guard !environments.isEmpty else { return "No environments are set up for this project yet." }
        return environments.map { reportBlock(for: $0) }.joined(separator: "\n\n")
    }

    private func reportBlock(for env: DeploymentEnvironment) -> String {
        var lines = [Self.reportHeading(env)]
        if let state = states[env.id] { lines += Self.reportLines(state) } else { lines.append("  not looked at yet") }
        lines += databaseReport(for: env)
        for source in logSources(env.id) { lines.append("  log source \(source.id): \(source.title)") }
        return lines.joined(separator: "\n")
    }

    private static func reportHeading(_ env: DeploymentEnvironment) -> String {
        "\(env.name) (\(env.id)) — \(env.kind.rawValue)" + (env.kind == .ssh ? " \(env.destination):\(env.port)" : env.provider.isEmpty ? "" : " \(env.provider)")
    }

    /// What the last look found.
    private static func reportLines(_ state: State) -> [String] {
        var lines: [String] = []
        if let problem = state.problem { lines.append("  cannot connect: \(problem.message)") }
        if let snap = state.snapshot, snap.os != "cloud" { lines += reportLines(snap) }
        for check in state.snapshot?.checks ?? [] { lines.append("  check \(check.id): \(check.status.rawValue)\(check.detail.isEmpty ? "" : " (\(check.detail))")") }
        if let verification = state.verification { lines += reportLines(verification) }
        if let updated = state.updated { lines.append("  looked at \(updated.formatted(date: .omitted, time: .standard))") }
        return lines
    }

    private static func reportLines(_ snap: SystemSnapshot) -> [String] {
        var lines = ["  health: \(snap.health == .ok ? "ok" : snap.health == .warning ? "warning" : "critical"); up \(SystemProbe.uptimeText(snap.uptimeSeconds)); load \(snap.load.map { String(format: "%.2f", $0) }.joined(separator: " ")) on \(snap.cpus) CPUs; memory \(Int(snap.memUsedFraction * 100)) % used"]
        for disk in snap.disks { lines.append("  disk \(disk.mount): \(disk.percent) %") }
        for reason in snap.reasons { lines.append("  ! \(reason)") }
        for container in snap.containers { lines.append("  container \(container.name): \(container.status)") }
        return lines
    }

    private static func reportLines(_ verification: EnvironmentVerificationObservation) -> [String] {
        [
            "  expected revision: \(verification.expectedRevision.map(DeploymentRevision.short) ?? "unknown") (GitHub status: \(verification.deploymentStatus.displayTitle))",
            "  observed running revision: \(verification.observedRevision.map(DeploymentRevision.short) ?? "unknown") (\(verification.comparison.displayTitle))",
            "  smoke check: \(verification.smokeCheckResult.rawValue) at \(verification.observedAt.formatted(date: .omitted, time: .standard))"
        ]
    }
}
