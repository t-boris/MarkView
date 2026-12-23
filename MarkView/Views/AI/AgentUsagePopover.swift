import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// A thin progress bar; over 100% it stays full.
struct UsageMeter: View {
    @Environment(\.palette) private var palette
    let percent: Double
    let color: Color

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(palette.border)
                Capsule().fill(color).frame(width: geometry.size.width * min(1, max(0, percent / 100)))
            }
        }
    }
}

// MARK: - Popover

struct AgentUsagePopover: View {
    @Environment(\.palette) private var palette
    let agent: CLITool
    @ObservedObject var tracker: AgentUsageTracker
    @State private var editingLimit = false

    var body: some View {
        let snapshot = tracker.snapshots[agent]
        VStack(alignment: .leading, spacing: 10) {
            header(snapshot)
            if editingLimit {
                FallbackLimitForm(agent: agent, tracker: tracker, recordsCost: snapshot?.recordsCost ?? false) {
                    editingLimit = false
                }
            } else if let snapshot {
                details(snapshot)
            } else {
                HStack(spacing: 6) {
                    ProgressView().scaleEffect(0.6)
                    Text("Reading usage…").uiFont(size: 11).foregroundColor(palette.textDim)
                }
            }
        }
        .padding(14)
        .frame(width: 340)
    }

    private func header(_ snapshot: AgentUsageSnapshot?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(agent.displayName).uiFont(size: 13, weight: .semibold)
                if let snapshot {
                    statusLine(snapshot)
                }
            }
            Spacer()
            refreshButton
        }
    }

    /// Where the numbers come from and how old they are.
    private func statusLine(_ snapshot: AgentUsageSnapshot) -> some View {
        HStack(spacing: 4) {
            Text(sourceTitle(snapshot.state))
            if let updated = snapshot.updatedAt {
                Text("· updated \(UsageFormat.ago(tracker.now.timeIntervalSince(updated)))")
            }
            if snapshot.isStale(now: tracker.now) {
                Label("stale", systemImage: "clock").foregroundColor(.orange)
            }
        }
        .uiFont(size: 10).foregroundColor(palette.textDim)
    }

    private var refreshButton: some View {
        let cooldown = tracker.cooldownRemaining(agent)
        return Button { tracker.refresh(agent) } label: {
            if tracker.refreshing.contains(agent) {
                ProgressView().scaleEffect(0.5).frame(width: 14, height: 14)
            } else {
                Image(systemName: "arrow.clockwise")
            }
        }
        .buttonStyle(.borderless)
        .disabled(cooldown > 0 || tracker.refreshing.contains(agent))
        .help(cooldown > 0 ? "Refresh again in \(Int(cooldown.rounded(.up))) s" : "Refresh now")
    }

    private func sourceTitle(_ state: AgentUsageState) -> String {
        switch state {
        case .official: return "Official limit data"
        case .userLimit: return "Estimate from local logs"
        case .noLimit: return "Local logs, no limit set"
        case .unavailable: return "Usage unavailable"
        }
    }

    @ViewBuilder
    private func details(_ snapshot: AgentUsageSnapshot) -> some View {
        if let note = snapshot.officialNote {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "info.circle").foregroundColor(.orange)
                Text(note).uiFont(size: 10).fixedSize(horizontal: false, vertical: true)
            }
        }
        switch snapshot.state {
        case .official(let windows):
            ForEach(windows) { window in windowRow(window, local: snapshot.localByWindow[window.id]) }
        case .userLimit(let window):
            windowRow(window, local: nil)
        case .noLimit:
            Text("No limit is set, so there is no percentage or reset time. Set the limit and window of your plan to see an estimate.")
                .uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
        case .unavailable(let reason):
            Text("Usage unavailable: \(reason).").uiFont(size: 11).fixedSize(horizontal: false, vertical: true)
        }
        if let today = snapshot.today {
            Divider()
            HStack {
                Text("Today (local logs)").foregroundColor(palette.textDim)
                Spacer()
                Text(amountText(today))
            }
            .uiFont(size: 10)
        }
        if agent.hasLocalLogs {
            Divider()
            limitRow
        }
    }

    private func windowRow(_ window: QuotaWindow, local: UsageAmount?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(window.title).uiFont(size: 11, weight: .medium)
                Spacer()
                Text(window.source == .official ? "Official" : "Estimated")
                    .uiFont(size: 9, weight: .semibold)
                    .foregroundColor(window.source == .official ? palette.green : .orange)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().stroke(window.source == .official ? palette.green : .orange, lineWidth: 0.5))
            }
            UsageMeter(percent: window.percentUsed, color: window.level.color(palette)).frame(height: 5)
            Text(usedText(window)).uiFont(size: 10)
            if let resetsAt = window.resetsAt {
                Text(resetText(window, resetsAt: resetsAt)).uiFont(size: 10).foregroundColor(palette.textDim)
            } else if window.source == .official && window.percentUsed == 0 {
                Text("Not used yet in this window").uiFont(size: 10).foregroundColor(palette.textDim)
            }
            if let local {
                Text("From local logs: \(amountText(local)) in this window")
                    .uiFont(size: 9).foregroundColor(palette.textDim)
            }
        }
    }

    /// Remaining in the limit's unit (DEC-015): percent on the official path, absolute on the fallback.
    private func usedText(_ window: QuotaWindow) -> String {
        let percent = UsageFormat.percent(window.percentUsed)
        if let unit = window.unit, let consumed = window.consumed, let limit = window.limit, let remaining = window.remainingAmount {
            return "\(percent) used · \(UsageFormat.amount(consumed, unit: unit)) of \(UsageFormat.amount(limit, unit: unit)) · "
                + "\(UsageFormat.amount(remaining, unit: unit)) left"
        }
        return "\(percent) used · \(UsageFormat.percent(window.remainingPercent)) left"
    }

    private func resetText(_ window: QuotaWindow, resetsAt: Date) -> String {
        var text = "Resets in \(UsageFormat.countdown(resetsAt.timeIntervalSince(tracker.now))) (\(Self.resetFormatter.string(from: resetsAt)))"
        if window.source == .estimated { text += ", estimated" }
        if let elapsed = window.elapsedFraction(now: tracker.now), let pace = window.pace(now: tracker.now) {
            text += " · \(UsageFormat.percent(elapsed * 100)) of window elapsed, \(pace.title)"
        }
        return text
    }

    private static let resetFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE HH:mm"
        return formatter
    }()

    private func amountText(_ amount: UsageAmount) -> String {
        var text = "\(UsageFormat.tokens(amount.tokens)) tokens"
        if let cost = amount.costUSD { text += " · \(UsageFormat.usd(cost))" }
        return text
    }

    @ViewBuilder
    private var limitRow: some View {
        let limit = AgentUsageTracker.limit(for: agent)
        HStack(alignment: .firstTextBaseline) {
            if let limit {
                Text("Your limit: \(UsageFormat.amount(limit.value, unit: limit.unit)) per \(limit.period.title)")
                    .uiFont(size: 10).foregroundColor(palette.textDim)
            } else {
                Text("No limit set").uiFont(size: 10).foregroundColor(palette.textDim)
            }
            Spacer()
            Button(limit == nil ? "Set a limit…" : "Edit limit…") { editingLimit = true }
                .uiFont(size: 10)
        }
        if limit != nil, case .official = tracker.snapshots[agent]?.state {
            Text("Used only when official limit data is unavailable.")
                .uiFont(size: 9).foregroundColor(palette.textDim)
        }
    }
}
