import MarkViewCore
import SwiftUI

/// Live and historical resource telemetry dashboard on the Cockpit run screen:
/// shows model requests, tokens (in/out/cache), supervisor Q&A, activity/outcome counts,
/// and a visual breakdown of where time, tokens, and requests go, by type of work (`UsageWork`) and by agent.
struct CockpitTelemetryPanel: View {
    @Environment(\.palette) var palette
    let run: CockpitRun
    let live: Bool
    let now: Date
    /// What the usage ledger holds of the run beyond the figures saved in it, as the screen read it.
    let ledger: CockpitLedgerFigures
    @State private var selectedMetric: CockpitRunTelemetry.Metric = .time
    @State private var userPickedMetric = false

    private var telemetry: CockpitRunTelemetry {
        CockpitRunTelemetry.build(run: run, live: live, now: now, ledger: ledger)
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
            if !data.byAgent.isEmpty || data.supervisorQuestions > 0 || data.calls.usage.requests > 0 {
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
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Run telemetry")
    }

    // MARK: Header

    private func header(data: CockpitRunTelemetry, metric: CockpitRunTelemetry.Metric) -> some View {
        HStack(spacing: 10) {
            headerTitle
            Spacer(minLength: 8)
            HStack(spacing: 4) {
                ForEach(CockpitRunTelemetry.Metric.allCases) { option in
                    metricButton(option, isSelected: metric == option)
                }
            }
        }
    }

    private var headerTitle: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text("RUN TELEMETRY")
                    .uiFont(size: 10.5, weight: .bold, design: .monospaced)
                    .tracking(1.3)
                    .foregroundColor(CockpitGlass.text)
                if live { liveBadge }
            }
            Text("Real requests, tokens, and resource spend across types of work and agents")
                .uiFont(size: 11)
                .foregroundColor(CockpitGlass.dim)
        }
    }

    private var liveBadge: some View {
        HStack(spacing: 4) {
            Circle().fill(palette.green).frame(width: 6, height: 6)
            Text("LIVE").uiFont(size: 9, weight: .bold, design: .monospaced).foregroundColor(palette.green)
        }
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(Capsule().fill(palette.green.opacity(0.15)))
    }

    private func metricButton(_ option: CockpitRunTelemetry.Metric, isSelected: Bool) -> some View {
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

    // MARK: By Agent

    private func agentSection(_ data: CockpitRunTelemetry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("BY AGENT")
                .uiFont(size: 9.5, weight: .semibold, design: .monospaced)
                .tracking(1.1)
                .foregroundColor(CockpitGlass.dim)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 8) {
                ForEach(data.byAgent) { agent in
                    agentTile(agent)
                }
                if data.supervisorQuestions > 0 || data.calls.supervisor.calls > 0 {
                    supervisorTile(data.supervisorQuestions, used: data.calls.supervisor)
                }
                if data.calls.planner.calls > 0 {
                    ownCallsTile("Planner", icon: "list.bullet.clipboard", count: data.calls.planner.calls,
                                 one: "proposal", many: "proposals", used: data.calls.planner)
                }
                if data.calls.other.calls > 0 {
                    ownCallsTile("Other MarkView calls", icon: "sparkles", count: data.calls.other.calls,
                                 one: "call", many: "calls", used: data.calls.other)
                }
            }
        }
    }

    private func agentTile(_ agent: CockpitRunTelemetry.AgentBreakdown) -> some View {
        let tokenPart = agent.tokens > 0 ? CockpitRunTelemetry.formatTokens(agent.tokens) + " tok" : (agent.hasTokenLogs ? "0 tok" : "no token log")
        return tile(icon: "cpu", tint: palette.cyan, title: agent.agent,
                    did: "\(agent.stepCount) \(agent.stepCount == 1 ? "step" : "steps")",
                    used: "\(CockpitFormat.duration(agent.durationSeconds)) · \(agent.requests) req · \(tokenPart)")
    }

    /// The questions come from the run's own record; what answering them and deciding for the run used comes from the usage
    /// ledger.
    private func supervisorTile(_ questions: Int, used: CockpitRunCalls.Figure) -> some View {
        ownCallsTile("Supervisor", icon: "antenna.radiowaves.left.and.right", count: questions, one: "question answered",
                     many: "questions answered", used: used)
    }

    /// What calls MarkView itself made for the run used: they are no step's, so they have a tile of their own.
    private func ownCallsTile(_ title: String, icon: String, count: Int, one: String, many: String,
                              used: CockpitRunCalls.Figure) -> some View {
        let figures = "\(CockpitFormat.duration(used.seconds)) · \(used.usage.requests) req · "
            + CockpitRunTelemetry.formatTokens(used.usage.tokens) + " tok"
        // A run older than the usage ledger has the questions of its record and no call to count.
        return tile(icon: icon, tint: palette.purple, title: title, did: "\(count) \(count == 1 ? one : many)",
                    used: used.calls > 0 ? figures : "usage not recorded")
    }

    /// One tile: who, what they did, and what it took. The two figures have a line each, so a narrow tile cuts neither.
    private func tile(icon: String, tint: Color, title: String, did: String, used: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).foregroundColor(tint).font(.system(size: 11)).padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).uiFont(size: 11.5, weight: .semibold).foregroundColor(CockpitGlass.text).lineLimit(1)
                ForEach([did, used], id: \.self) { line in
                    Text(line).uiFont(size: 10, design: .monospaced).foregroundColor(CockpitGlass.dim).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8).fill(CockpitGlass.face))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(CockpitGlass.line, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    /// The colour of a type of work. A row also names its type and shows its symbol, so the colour is never the only sign;
    /// the types the planner names more rarely take the lighter shade of the type they are nearest to.
    func color(for category: UsageWork?) -> Color {
        switch category {
        case nil, .conversation, .notStated: return CockpitGlass.dim
        case .design: return palette.purple
        case .planning: return palette.purple.opacity(0.55)
        case .coding: return palette.cyan
        case .analysis: return palette.cyan.opacity(0.55)
        case .testing: return palette.green
        case .review: return palette.yellow
        case .documents: return palette.yellow.opacity(0.55)
        case .fixing: return palette.orange
        case .delivery: return palette.blue
        case .research: return palette.blue.opacity(0.55)
        }
    }
}
