import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// The usage indicators (DEC-006 of ai-agent-usage-quota-tracker-codex-claude-code): one compact chip per
// agent in the workspace top bar (flexible-files-views-and-visible-agent-usage, AC-6, AC-7), the details in
// a popover, and the fallback-limit form (DEC-014). No notifications (DEC-004).

extension UsageLevel {
    func color(_ palette: AppPalette) -> Color {
        switch self {
        case .normal: return palette.green
        case .warning: return palette.orange
        case .critical: return palette.red
        }
    }
}

/// The chips of the detected agents the user has not hidden (Settings → DDE), in the workspace top bar.
/// Appearing and disappearing start and stop the usage polling (DEC-010), so the host keeps the bar in the
/// view tree at every width. It takes the richest form that fits the width it is given (DEC-017): chips
/// with the reset time, chips with the percentage, minimal chips, and last a single gauge button whose
/// popover lists every agent, so the indicators stay reachable without crowding the other controls.
struct AgentUsageBar: View {
    @Environment(\.palette) private var palette
    @ObservedObject private var tracker = AgentUsageTracker.shared
    /// The agents the user hid (Settings → DDE), read from the defaults so a toggle there redraws the bar.
    @State private var hidden = AgentUsageBar.hiddenAgents()
    @State private var showingAll = false
    /// The chip whose details are open; kept here so that switching to another form (a resize, a new countdown
    /// text) does not close it.
    @State private var detailsFor: CLITool?

    var body: some View {
        // With no agent to show the first form is empty and always fits, so the bar stays in the view tree (and
        // keeps the polling running) without drawing anything.
        ViewThatFits(in: .horizontal) {
            chips(.full)
            chips(.percent)
            chips(.minimal)
            gaugeButton
        }
        .onAppear { tracker.indicatorAppeared() }
        .onDisappear { tracker.indicatorDisappeared() }
        .onReceive(SettingsObserver.changes(of: Self.observedKeys)) { _ in
            let now = Self.hiddenAgents()
            if now != hidden { hidden = now }
        }
    }

    /// The settings that hide an agent's indicator.
    private static var observedKeys: [AnySettingsKey] { CLITool.usageTracked.map { Setting.usageHidden($0.rawValue).erased } }

    private static func hiddenAgents() -> Set<CLITool> { Set(CLITool.usageTracked.filter(AgentUsageTracker.isHidden)) }

    static let rowsPerColumn = 2

    /// Packs the visible agents into vertical columns of at most `rowsPerColumn` chips so the bar takes a
    /// compact two-row grid in the workspace header instead of one wide horizontal row.
    static func columns(for agents: [CLITool]) -> [[CLITool]] {
        stride(from: 0, to: agents.count, by: rowsPerColumn).map { start in
            Array(agents[start ..< min(start + rowsPerColumn, agents.count)])
        }
    }

    private var agents: [CLITool] { tracker.detected.filter { !hidden.contains($0) } }

    private func chips(_ detail: AgentUsageChip.Detail) -> some View {
        HStack(alignment: .top, spacing: 4) {
            ForEach(Self.columns(for: agents), id: \.first) { column in
                chipColumn(column, detail: detail)
            }
        }
        .fixedSize()
    }

    private func chipColumn(_ column: [CLITool], detail: AgentUsageChip.Detail) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(column) { agent in
                AgentUsageChip(agent: agent, tracker: tracker, detail: detail, showingDetails: detailsBinding(agent))
            }
        }
    }

    private func detailsBinding(_ agent: CLITool) -> Binding<Bool> {
        Binding(get: { detailsFor == agent },
                set: { detailsFor = $0 ? agent : (detailsFor == agent ? nil : detailsFor) })
    }

    /// The narrowest form: one button, coloured by the most urgent quota, that opens every agent's details.
    private var gaugeButton: some View {
        Button { showingAll.toggle() } label: {
            Image(systemName: "gauge.with.needle")
                .uiFont(size: 13)
                .foregroundColor(urgentColor)
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 4).fill(palette.border.opacity(0.45)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Agent usage: " + allSummaries)
        .accessibilityLabel("Agent usage")
        .accessibilityValue(allSummaries)
        .popover(isPresented: $showingAll, arrowEdge: .bottom) { allDetails }
    }

    private var allSummaries: String {
        agents.map { AgentUsageChip.summary(of: $0, snapshot: tracker.snapshots[$0], now: tracker.now) }.joined(separator: " ")
    }

    private var allDetails: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(agents) { agent in
                AgentUsagePopover(agent: agent, tracker: tracker)
                if agent != agents.last { Divider() }
            }
        }
    }

    private var urgentColor: Color {
        let levels = agents.compactMap { agent -> UsageLevel? in
            guard let snapshot = tracker.snapshots[agent] else { return nil }
            switch snapshot.state {
            case .official, .userLimit: return snapshot.state.headline?.level
            case .noLimit, .unavailable: return nil
            }
        }
        if levels.contains(.critical) { return UsageLevel.critical.color(palette) }
        if levels.contains(.warning) { return UsageLevel.warning.color(palette) }
        return palette.textDim
    }
}

struct AgentUsageChip: View {
    @Environment(\.palette) private var palette
    let agent: CLITool
    @ObservedObject var tracker: AgentUsageTracker
    let detail: Detail
    @Binding var showingDetails: Bool

    /// How much the chip says: with the reset time, with the percentage and its label, or only the short form.
    enum Detail { case full, percent, minimal }

    var body: some View {
        let snapshot = tracker.snapshots[agent]
        Button { showingDetails.toggle() } label: {
            content(snapshot, detail: detail)
                .padding(.horizontal, 6).padding(.vertical, 1.5)
                .background(RoundedRectangle(cornerRadius: 4).fill(palette.border.opacity(0.45)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help(snapshot))
        .accessibilityLabel("\(agent.displayName) usage")
        .accessibilityValue(Self.summary(of: agent, snapshot: snapshot, now: tracker.now))
        .popover(isPresented: $showingDetails, arrowEdge: .bottom) {
            AgentUsagePopover(agent: agent, tracker: tracker)
        }
    }

    /// One sentence for VoiceOver and the gauge's tooltip: the agent, the quota used or why there is none, and how
    /// trustworthy it is. Unavailable usage is said to be unavailable, never zero.
    static func summary(of agent: CLITool, snapshot: AgentUsageSnapshot?, now: Date) -> String {
        guard let snapshot else { return "\(agent.displayName): reading usage." }
        switch snapshot.state {
        case .official, .userLimit:
            guard let window = snapshot.state.headline else { return "\(agent.displayName): no quota window." }
            var text = "\(agent.displayName): \(UsageFormat.percent(window.percentUsed)) of the \(window.label) quota used"
            if let resetsAt = window.resetsAt { text += ", resets in \(UsageFormat.countdown(resetsAt.timeIntervalSince(now)))" }
            if window.source == .estimated { text += ", estimated from local logs" }
            if snapshot.isStale(now: now) { text += ", stale" }
            return text + "."
        case .noLimit(let today):
            return "\(agent.displayName): \(UsageFormat.tokens(today.tokens)) tokens used today, no limit set."
        case .unavailable(let reason):
            return "\(agent.displayName): usage unavailable, \(reason)."
        }
    }

    private func content(_ snapshot: AgentUsageSnapshot?, detail: Detail) -> some View {
        let name = detail == .minimal ? String(agent.shortName.prefix(2)) : agent.shortName
        return HStack(spacing: 4) {
            if let snapshot {
                stateContent(snapshot, name: name, detail: detail)
            } else {
                Text(name).foregroundColor(palette.textDim)
                ProgressView().scaleEffect(0.35).frame(width: 10, height: 10)
            }
        }
        .uiFont(size: 9)
        .lineLimit(1)
        .fixedSize()
        .opacity(snapshot?.isStale(now: tracker.now) == true ? 0.6 : 1)
    }

    @ViewBuilder
    private func stateContent(_ snapshot: AgentUsageSnapshot, name: String, detail: Detail) -> some View {
        switch snapshot.state {
        case .official, .userLimit:
            if let window = snapshot.state.headline {
                quotaContent(window, stale: snapshot.isStale(now: tracker.now), name: name, detail: detail)
            }
        case .noLimit(let today):
            Text(name).foregroundColor(palette.textDim)
            Text(UsageFormat.tokens(today.tokens)).foregroundColor(palette.text)
            if detail != .minimal { Text(detail == .full ? "today · set a limit" : "today").foregroundColor(palette.textDim) }
        case .unavailable:
            Image(systemName: "exclamationmark.triangle").foregroundColor(palette.textDim)
            Text(name).foregroundColor(palette.textDim)
            if detail != .minimal { Text("usage unavailable").foregroundColor(palette.textDim) }
        }
    }

    @ViewBuilder
    private func quotaContent(_ window: QuotaWindow, stale: Bool, name: String, detail: Detail) -> some View {
        UsageMeter(percent: window.percentUsed, color: window.level.color(palette)).frame(width: 22, height: 4)
        Text(name).foregroundColor(palette.textDim)
        Text((window.source == .estimated ? "~" : "") + UsageFormat.percent(window.percentUsed)
             + (detail == .minimal ? "" : " used"))
            .fontWeight(.semibold).foregroundColor(window.level.color(palette))
        if detail == .full {
            Text(resetText(window)).foregroundColor(palette.textDim)
        }
        if stale { Image(systemName: "clock").foregroundColor(palette.textDim) }
    }

    private func resetText(_ window: QuotaWindow) -> String {
        guard let resetsAt = window.resetsAt else { return window.label }
        return "\(window.label) · \(UsageFormat.countdown(resetsAt.timeIntervalSince(tracker.now)))"
    }

    private func help(_ snapshot: AgentUsageSnapshot?) -> String {
        guard let snapshot else { return "\(agent.displayName): reading usage…" }
        switch snapshot.state {
        case .official: return "\(agent.displayName): official limit data. Click for details."
        case .userLimit: return "\(agent.displayName): estimate from local logs against your limit. Click for details."
        case .noLimit: return "\(agent.displayName): tokens used today (local logs). Click to set a limit."
        case .unavailable(let reason): return "\(agent.displayName): usage unavailable — \(reason)"
        }
    }
}
