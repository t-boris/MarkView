import SwiftUI

/// Live and historical resource telemetry dashboard on the Cockpit run screen:
/// shows model requests, tokens (in/out/cache), cost, supervisor Q&A, activity/outcome counts,
/// and a visual breakdown of where time, tokens, and requests go (Design, Coding, Testing, Review, Fixes, Delivery) + by agent.
struct CockpitTelemetryPanel: View {
    @Environment(\.palette) private var palette
    @ObservedObject private var usage = AgentUsageTracker.shared
    let run: CockpitRun
    let live: Bool
    let now: Date
    @State private var selectedMetric: CockpitRunTelemetry.Metric = .time
    @State private var userPickedMetric = false

    private var telemetry: CockpitRunTelemetry {
        _ = usage.localVersion
        let events = CockpitRunTelemetry.liveEventsByAgent(for: run, now: now)
        return CockpitRunTelemetry.build(run: run, live: live, now: now, eventsByAgent: events)
    }

    private var activeMetric: CockpitRunTelemetry.Metric {
        if userPickedMetric { return selectedMetric }
        return telemetry.hasAnyTokenData ? .tokens : .time
    }

    var body: some View {
        let data = telemetry
        let metric = activeMetric
        VStack(alignment: .leading, spacing: 14) {
            header(data: data, metric: metric)
            kpiGrid(data)
            if !data.byCategory.isEmpty {
                categorySection(data, metric: metric)
            }
            if !data.byAgent.isEmpty || data.supervisorQuestions > 0 {
                agentSection(data)
            }
            if !data.untrackedAgents.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle").foregroundColor(CockpitGlass.dim)
                    Text("Token and request logs are not emitted by \(data.untrackedAgents.joined(separator: ", ")); time and activity are still tracked.")
                        .uiFont(size: 10)
                        .foregroundColor(CockpitGlass.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16).fill(LinearGradient(colors: [CockpitGlass.bezelEdge, CockpitGlass.bezel], startPoint: .top, endPoint: .bottom)))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.1), lineWidth: 1))
        .onAppear {
            usage.indicatorAppeared()
            usage.ensureLocalLogsScanned(since: run.began ?? now.addingTimeInterval(-3_600))
        }
        .onDisappear {
            usage.indicatorDisappeared()
        }
        .onChange(of: run.id) { _ in
            usage.ensureLocalLogsScanned(since: run.began ?? now.addingTimeInterval(-3_600))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Run telemetry")
    }

    // MARK: Header

    private func header(data: CockpitRunTelemetry, metric: CockpitRunTelemetry.Metric) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("RUN TELEMETRY")
                        .uiFont(size: 10.5, weight: .bold, design: .monospaced)
                        .tracking(1.3)
                        .foregroundColor(CockpitGlass.text)
                    if live {
                        HStack(spacing: 4) {
                            Circle().fill(palette.green).frame(width: 6, height: 6)
                            Text("LIVE").uiFont(size: 9, weight: .bold, design: .monospaced).foregroundColor(palette.green)
                        }
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(palette.green.opacity(0.15)))
                    }
                }
                Text("Real requests, tokens, and resource spend across work categories and agents")
                    .uiFont(size: 11)
                    .foregroundColor(CockpitGlass.dim)
            }
            Spacer(minLength: 8)
            HStack(spacing: 4) {
                ForEach(CockpitRunTelemetry.Metric.allCases) { option in
                    let isSelected = metric == option
                    Button {
                        selectedMetric = option
                        userPickedMetric = true
                    } label: {
                        Text(option.rawValue)
                            .uiFont(size: 10.5, weight: isSelected ? .semibold : .regular)
                            .foregroundColor(isSelected ? Color.black.opacity(0.88) : CockpitGlass.dim)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 5).fill(isSelected ? palette.cyan : CockpitGlass.face))
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(isSelected ? palette.cyan : CockpitGlass.line, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: KPI Tiles

    private func kpiGrid(_ data: CockpitRunTelemetry) -> some View {
        let tokenCaption: String = {
            if data.totalTokens == 0 {
                return data.hasAnyTokenData ? "0 tokens" : "awaiting local CLI logs"
            }
            var parts: [String] = []
            if data.inputTokens > 0 { parts.append("in \(CockpitRunTelemetry.formatTokens(data.inputTokens))") }
            if data.outputTokens > 0 { parts.append("out \(CockpitRunTelemetry.formatTokens(data.outputTokens))") }
            if data.cachedTokens > 0 { parts.append("cache \(CockpitRunTelemetry.formatTokens(data.cachedTokens))") }
            return parts.isEmpty ? "total tokens" : parts.joined(separator: " · ")
        }()

        let reqCaption: String = {
            if data.supervisorQuestions > 0 {
                return "\(data.modelRequests) model · \(data.supervisorQuestions) supervisor"
            }
            return data.modelRequests > 0 ? "model API calls" : "no model calls logged yet"
        }()

        let costCaption: String = {
            let wall = run.began.map { (live ? now : (run.lastKnownActivity ?? $0)).timeIntervalSince($0) } ?? data.totalDurationSeconds
            return "active \(CockpitFormat.duration(data.totalDurationSeconds)) · wall \(CockpitFormat.duration(max(0, wall)))"
        }()

        let workloadCaption: String = {
            var parts: [String] = ["\(data.totalProgressReports) reports"]
            if data.totalRecoveryAttempts > 0 { parts.append("\(data.totalRecoveryAttempts) recoveries") }
            if data.delegatedSubstitutions > 0 { parts.append("\(data.delegatedSubstitutions) substitutions") }
            return parts.joined(separator: " · ")
        }()

        let outcomeCaption: String = {
            var parts: [String] = ["\(data.totalFixesConfirmed) fixes"]
            if data.totalRefusals > 0 { parts.append("\(data.totalRefusals) gate refusals") }
            return parts.joined(separator: " · ")
        }()

        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 155), spacing: 10, alignment: .top)], spacing: 10) {
            kpiTile(
                label: "REQUESTS",
                value: data.totalRequests > 0 ? "\(data.totalRequests)" : "0",
                caption: reqCaption,
                tint: palette.cyan
            )
            kpiTile(
                label: "TOKENS",
                value: data.totalTokens > 0 ? CockpitRunTelemetry.formatTokens(data.totalTokens) : "—",
                caption: tokenCaption,
                tint: palette.purple
            )
            kpiTile(
                label: "COST & TIME",
                value: data.totalCostUSD != nil ? CockpitRunTelemetry.formatCost(data.totalCostUSD) : CockpitFormat.duration(data.totalDurationSeconds),
                caption: costCaption,
                tint: palette.green
            )
            kpiTile(
                label: "STEP RUNS",
                value: "\(data.totalAttempts)",
                caption: workloadCaption,
                tint: palette.blue
            )
            kpiTile(
                label: "BUGS & FIXES",
                value: "\(data.totalBugsFiled) / \(data.totalFixesConfirmed)",
                caption: outcomeCaption,
                tint: data.totalRefusals > 0 ? palette.orange : palette.yellow
            )
        }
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

    // MARK: Category Breakdown (Design vs Coding vs Testing vs Review vs Fixes vs Delivery)

    private func categorySection(_ data: CockpitRunTelemetry, metric: CockpitRunTelemetry.Metric) -> some View {
        let rows = data.byCategory.sorted { lhs, rhs in
            let lShare = lhs.share(for: metric)
            let rShare = rhs.share(for: metric)
            if lShare != rShare { return lShare > rShare }
            if lhs.durationSeconds != rhs.durationSeconds { return lhs.durationSeconds > rhs.durationSeconds }
            return lhs.stepCount > rhs.stepCount
        }
        let hasMetricSum = rows.contains { $0.share(for: metric) > 0 }
        let totalSteps = max(1, rows.reduce(0) { $0 + $1.stepCount })

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("WHERE RESOURCES GO")
                    .uiFont(size: 9.5, weight: .semibold, design: .monospaced)
                    .tracking(1.1)
                    .foregroundColor(CockpitGlass.dim)
                Spacer()
                Text(hasMetricSum ? "Share by \(metric.rawValue.lowercased())" : "Share by planned steps")
                    .uiFont(size: 10)
                    .foregroundColor(CockpitGlass.dim)
            }

            // Stacked proportional bar
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(rows) { row in
                        let weight = hasMetricSum ? row.share(for: metric) : (Double(row.stepCount) / Double(totalSteps))
                        if weight > 0.005 {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(color(for: row.category))
                                .frame(width: max(4, (geo.size.width - CGFloat(max(0, rows.count - 1)) * 2) * CGFloat(weight)))
                                .help("\(row.category.label): \(Int((weight * 100).rounded()))%")
                        }
                    }
                }
            }
            .frame(height: 10)
            .background(RoundedRectangle(cornerRadius: 4).fill(CockpitGlass.face))

            // Category detail rows
            VStack(spacing: 5) {
                ForEach(rows) { row in
                    let weight = hasMetricSum ? row.share(for: metric) : (Double(row.stepCount) / Double(totalSteps))
                    HStack(spacing: 8) {
                        Circle().fill(color(for: row.category)).frame(width: 8, height: 8)
                        Image(systemName: row.category.icon)
                            .font(.system(size: 10))
                            .foregroundColor(color(for: row.category))
                            .frame(width: 14)
                        Text(row.category.label)
                            .uiFont(size: 11.5, weight: .medium)
                            .foregroundColor(CockpitGlass.text)
                        Text("\(row.stepCount) \(row.stepCount == 1 ? "step" : "steps")")
                            .uiFont(size: 10.5)
                            .foregroundColor(CockpitGlass.dim)
                        Spacer(minLength: 8)
                        Text(CockpitFormat.duration(row.durationSeconds))
                            .uiFont(size: 11, design: .monospaced)
                            .foregroundColor(CockpitGlass.dim)
                            .frame(width: 62, alignment: .trailing)
                        Text(row.requests > 0 ? "\(row.requests) req" : "—")
                            .uiFont(size: 11, design: .monospaced)
                            .foregroundColor(CockpitGlass.dim)
                            .frame(width: 58, alignment: .trailing)
                        Text(row.tokens > 0 ? CockpitRunTelemetry.formatTokens(row.tokens) : "—")
                            .uiFont(size: 11, design: .monospaced)
                            .foregroundColor(CockpitGlass.text)
                            .frame(width: 64, alignment: .trailing)
                        Text("\(Int((weight * 100).rounded()))%")
                            .uiFont(size: 11, weight: .semibold, design: .monospaced)
                            .foregroundColor(color(for: row.category))
                            .frame(width: 38, alignment: .trailing)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(CockpitGlass.face))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(CockpitGlass.line, lineWidth: 1))
    }

    // MARK: By Agent

    private func agentSection(_ data: CockpitRunTelemetry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("BY AGENT")
                .uiFont(size: 9.5, weight: .semibold, design: .monospaced)
                .tracking(1.1)
                .foregroundColor(CockpitGlass.dim)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 8) {
                ForEach(data.byAgent) { agent in
                    HStack(spacing: 8) {
                        Image(systemName: "cpu").foregroundColor(palette.cyan).font(.system(size: 11))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(agent.agent).uiFont(size: 11.5, weight: .semibold).foregroundColor(CockpitGlass.text)
                            let tokenPart = agent.tokens > 0 ? CockpitRunTelemetry.formatTokens(agent.tokens) + " tok" : (agent.hasTokenLogs ? "0 tok" : "no token log")
                            let reqPart = agent.requests > 0 ? "\(agent.requests) req" : "0 req"
                            Text("\(agent.stepCount) steps · \(CockpitFormat.duration(agent.durationSeconds)) · \(reqPart) · \(tokenPart)")
                                .uiFont(size: 10, design: .monospaced)
                                .foregroundColor(CockpitGlass.dim)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 8).fill(CockpitGlass.face))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(CockpitGlass.line, lineWidth: 1))
                }
                if data.supervisorQuestions > 0 {
                    HStack(spacing: 8) {
                        Image(systemName: "antenna.radiowaves.left.and.right").foregroundColor(palette.purple).font(.system(size: 11))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Supervisor").uiFont(size: 11.5, weight: .semibold).foregroundColor(CockpitGlass.text)
                            Text("\(data.supervisorQuestions) \(data.supervisorQuestions == 1 ? "question" : "questions") answered")
                                .uiFont(size: 10, design: .monospaced)
                                .foregroundColor(CockpitGlass.dim)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 8).fill(CockpitGlass.face))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(CockpitGlass.line, lineWidth: 1))
                }
            }
        }
    }

    private func color(for category: CockpitWorkCategory) -> Color {
        switch category {
        case .design: return palette.purple
        case .coding: return palette.cyan
        case .testing: return palette.green
        case .review: return palette.yellow
        case .fixing: return palette.orange
        case .delivery: return palette.blue
        }
    }
}
