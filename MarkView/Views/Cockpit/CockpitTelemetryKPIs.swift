import SwiftUI

/// The headline tiles of the telemetry panel and the captions under their numbers.
extension CockpitTelemetryPanel {
    // MARK: KPI Tiles

    func kpiGrid(_ data: CockpitRunTelemetry) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 155), spacing: 10, alignment: .top)], spacing: 10) {
            kpiTile(
                label: "REQUESTS",
                value: data.totalRequests > 0 ? "\(data.totalRequests)" : "0",
                caption: requestCaption(data),
                tint: palette.cyan
            )
            kpiTile(
                label: "TOKENS",
                value: data.totalTokens > 0 ? CockpitRunTelemetry.formatTokens(data.totalTokens) : "—",
                caption: tokenCaption(data),
                tint: palette.purple
            )
            kpiTile(
                label: "COST & TIME",
                value: data.totalCostUSD != nil ? CockpitRunTelemetry.formatCost(data.totalCostUSD) : CockpitFormat.duration(data.totalDurationSeconds),
                caption: costCaption(data),
                tint: palette.green
            )
            kpiTile(
                label: "STEP RUNS",
                value: "\(data.totalAttempts)",
                caption: workloadCaption(data),
                tint: palette.blue
            )
            kpiTile(
                label: "BUGS & FIXES",
                value: "\(data.totalBugsFiled) / \(data.totalFixesConfirmed)",
                caption: outcomeCaption(data),
                tint: data.totalRefusals > 0 ? palette.orange : palette.yellow
            )
        }
    }

    private func tokenCaption(_ data: CockpitRunTelemetry) -> String {
        if data.totalTokens == 0 {
            return data.hasAnyTokenData ? "0 tokens" : "awaiting local CLI logs"
        }
        var parts: [String] = []
        if data.inputTokens > 0 { parts.append("in \(CockpitRunTelemetry.formatTokens(data.inputTokens))") }
        if data.outputTokens > 0 { parts.append("out \(CockpitRunTelemetry.formatTokens(data.outputTokens))") }
        if data.cachedTokens > 0 { parts.append("cache \(CockpitRunTelemetry.formatTokens(data.cachedTokens))") }
        return parts.isEmpty ? "total tokens" : parts.joined(separator: " · ")
    }

    private func requestCaption(_ data: CockpitRunTelemetry) -> String {
        if data.supervisorQuestions > 0 {
            return "\(data.modelRequests) model · \(data.supervisorQuestions) supervisor"
        }
        return data.modelRequests > 0 ? "model API calls" : "no model calls logged yet"
    }

    private func costCaption(_ data: CockpitRunTelemetry) -> String {
        let wall = run.began.map { (live ? now : (run.lastKnownActivity ?? $0)).timeIntervalSince($0) } ?? data.totalDurationSeconds
        return "active \(CockpitFormat.duration(data.totalDurationSeconds)) · wall \(CockpitFormat.duration(max(0, wall)))"
    }

    private func workloadCaption(_ data: CockpitRunTelemetry) -> String {
        var parts: [String] = ["\(data.totalProgressReports) reports"]
        if data.totalRecoveryAttempts > 0 { parts.append("\(data.totalRecoveryAttempts) recoveries") }
        if data.delegatedSubstitutions > 0 { parts.append("\(data.delegatedSubstitutions) substitutions") }
        return parts.joined(separator: " · ")
    }

    private func outcomeCaption(_ data: CockpitRunTelemetry) -> String {
        var parts: [String] = ["\(data.totalFixesConfirmed) fixes"]
        if data.totalRefusals > 0 { parts.append("\(data.totalRefusals) gate refusals") }
        return parts.joined(separator: " · ")
    }

    private func kpiTile(label: String, value: String, caption: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .uiFont(size: 9.5, weight: .semibold, design: .monospaced)
                .tracking(1.1)
                .foregroundColor(CockpitGlass.dim)
            Text(value)
                .uiFont(size: 18, weight: .bold, design: .monospaced)
                .foregroundColor(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            Text(caption)
                .uiFont(size: 10)
                .foregroundColor(CockpitGlass.dim)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(CockpitGlass.face))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(CockpitGlass.line, lineWidth: 1))
    }
}
