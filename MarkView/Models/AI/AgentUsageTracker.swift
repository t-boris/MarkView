import AppKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// Keeps the usage of the AI agents current for the Terminal tab's indicators
// (docs/features/ai-agent-usage-quota-tracker-codex-claude-code): official limit data from the
// vendors with the agents' own stored credentials (DEC-005, DEC-011), local usage as the fallback
// (DEC-007): what the usage ledger holds of the agent, which the reader of the agents' session logs
// keeps current (`SessionUsageIntake`). Refreshed only while an indicator is on screen (DEC-010).
// Antigravity has no credentials MarkView reads and no local fallback: its own `agy` command answers
// (DEC-020).

/// What the indicator and the popover show for one agent.
struct AgentUsageSnapshot {
    var state: AgentUsageState
    /// Local usage since midnight; nil when the logs cannot be read.
    var today: UsageAmount?
    /// Local usage inside each official window, by window id — informational only (DEC-015).
    var localByWindow: [String: UsageAmount] = [:]
    var recordsCost = false
    var officialUpdatedAt: Date?
    var localUpdatedAt: Date?
    /// Why official data is missing or old, e.g. the sign-in hint (DEC-011).
    var officialNote: String?

    func isStale(now: Date) -> Bool {
        guard case .official = state, let officialUpdatedAt else { return false }
        return now.timeIntervalSince(officialUpdatedAt) > AgentUsageTracker.staleAfter
    }

    /// When the shown values were last refreshed.
    var updatedAt: Date? {
        if case .official = state { return officialUpdatedAt }
        return localUpdatedAt
    }
}

@MainActor
final class AgentUsageTracker: ObservableObject {
    static let shared = AgentUsageTracker()

    // DEC-010 constants, fixed in v1.
    nonisolated static let pollInterval: TimeInterval = 5 * 60
    nonisolated static let manualCooldown: TimeInterval = 60
    nonisolated static let backoffStart: TimeInterval = 5 * 60
    nonisolated static let backoffCap: TimeInterval = 30 * 60
    nonisolated static let localDebounce: TimeInterval = 30
    nonisolated static let staleAfter: TimeInterval = 15 * 60
    private static let tickInterval: TimeInterval = 15

    /// Agents found on this Mac (DEC-012), hidden ones included.
    @Published private(set) var detected: [CLITool] = []
    @Published private(set) var snapshots: [CLITool: AgentUsageSnapshot] = [:]
    /// Advances every tick so countdowns and "updated N min ago" stay current.
    @Published private(set) var now = Date()
    @Published private(set) var refreshing: Set<CLITool> = []

    private struct OfficialState {
        var windows: [QuotaWindow]?
        var fetchedAt: Date?
        var nextFetch = Date.distantPast
        var backoff: TimeInterval = 0
        var lastManual: Date?
        var note: String?
        /// Keychain access was denied: no automatic retry in this session (DEC-011).
        var blocked = false
        var inFlight = false
    }

    private struct LocalState {
        var figures: AgentUsageSnapshot.LocalFigures?
        var updatedAt: Date?
        /// What `figures` were read for: the spans of time, and the state of the ledger (`SessionUsageIntake.version`).
        var spans: AgentUsageSnapshot.LocalSpans?
        var version: Int?
        var reading = false
    }

    private var official: [CLITool: OfficialState] = [:]
    private var local: [CLITool: LocalState] = [:]
    private var visibleCount = 0
    private var appActive = true
    /// The 15 s refresh is a job of the app's scheduler (`AR-19`), which also pauses it while the app is in the background.
    private static let pollKey = "agent-usage"
    /// The official fetches and the readings of the ledger under way, one of each per agent (`AR-19`). They end with the
    /// polling: nothing is asked while no indicator shows (DEC-010).
    private let tasks = TaskBag()

    private init() {
        let center = NotificationCenter.default
        center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in AgentUsageTracker.shared.setAppActive(true) }
        }
        center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in AgentUsageTracker.shared.setAppActive(false) }
        }
    }

    // MARK: - Visibility (DEC-010: no polling while hidden or in the background)

    func indicatorAppeared() {
        visibleCount += 1
        if visibleCount == 1 { updateRunning() }
    }

    func indicatorDisappeared() {
        visibleCount = max(0, visibleCount - 1)
        if visibleCount == 0 { updateRunning() }
    }

    private func setAppActive(_ active: Bool) {
        guard appActive != active else { return }
        appActive = active
        updateRunning()
    }

    private var isRunning: Bool { PollingScheduler.app.keys.contains(Self.pollKey) }

    private func updateRunning() {
        let shouldRun = visibleCount > 0 && appActive
        if shouldRun && !isRunning {
            detect()
            PollingScheduler.app.every(Self.tickInterval, key: Self.pollKey) { AgentUsageTracker.shared.tick() }
            tick()
        } else if !shouldRun && isRunning {
            PollingScheduler.app.stop(key: Self.pollKey)
            // A fetch or a reading that has not answered yet is dropped, so it must not stay marked as under way.
            tasks.cancelAll()
            for agent in official.keys { official[agent]?.inFlight = false }
            for agent in local.keys { local[agent]?.reading = false }
            refreshing = []
        }
    }

    private func detect() {
        detected = CLITool.usageTracked.filter(Self.isDetected)
    }

    /// DEC-012: the CLI is found, or its data directory exists.
    static func isDetected(_ agent: CLITool) -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return CLIToolLocator.resolve(agent) != nil
            || FileManager.default.fileExists(atPath: home.appendingPathComponent(agent.dataDirectoryName).path)
    }

    static func isHidden(_ agent: CLITool) -> Bool {
        Settings.standard.value(Setting.usageHidden(agent.rawValue))
    }

    /// Detected agents the user has not hidden.
    var shownAgents: [CLITool] { detected.filter { !Self.isHidden($0) } }

    private func tick() {
        now = Date()
        for agent in shownAgents {
            let state = official[agent] ?? OfficialState()
            if !state.inFlight && !state.blocked && now >= state.nextFetch { fetchOfficial(agent) }
            readLocalIfDue(agent)
        }
        for agent in shownAgents { rebuild(agent) }
    }

    // MARK: - Manual refresh (DEC-010: 60 s cooldown per agent)

    func cooldownRemaining(_ agent: CLITool) -> TimeInterval {
        guard let last = official[agent]?.lastManual else { return 0 }
        return max(0, Self.manualCooldown - now.timeIntervalSince(last))
    }

    /// Fetches official data and reads the logs of today now. Also the retry after a denied Keychain
    /// access, which is never repeated automatically (DEC-011).
    func refresh(_ agent: CLITool) {
        now = Date()
        guard cooldownRemaining(agent) == 0 else { return }
        var state = official[agent] ?? OfficialState()
        state.lastManual = now
        state.blocked = false
        official[agent] = state
        if !state.inFlight { fetchOfficial(agent) }
        guard agent.hasLocalLogs else { return }
        let today = Calendar.current.startOfDay(for: now)
        tasks.store(Task { [weak self] in
            await SessionUsageIntake.shared.readNow(since: today)
            guard !Task.isCancelled else { return }
            self?.readLocalIfDue(agent)
        }, for: "logs:" + agent.rawValue)
    }

    // MARK: - Fallback limit (DEC-014)

    static func limit(for agent: CLITool) -> FallbackLimit? {
        guard let data = Settings.standard.stored(Setting.usageLimit(agent.rawValue)) else { return nil }
        return PreferenceRecord.decode(FallbackLimit.self, from: data, name: "usage-limit-\(agent.rawValue)")
    }

    /// Saves the user's limit, or clears it with nil (back to the no-limit state).
    func setLimit(_ limit: FallbackLimit?, for agent: CLITool) {
        if let limit, let data = try? JSONEncoder().encode(limit) {
            Settings.standard.set(data, for: Setting.usageLimit(agent.rawValue))
        } else {
            Settings.standard.remove(Setting.usageLimit(agent.rawValue))
        }
        objectWillChange.send()
        rebuild(agent)
    }

    // MARK: - Official data

    private func fetchOfficial(_ agent: CLITool) {
        official[agent, default: OfficialState()].inFlight = true
        refreshing.insert(agent)
        tasks.store(Task { [weak self] in
            let result = await OfficialUsageClient.fetch(agent)
            guard !Task.isCancelled else { return }
            self?.applyOfficial(result, for: agent)
        }, for: "official:" + agent.rawValue)
    }

    private func applyOfficial(_ result: UsageFetchResult, for agent: CLITool) {
        let time = Date()
        var state = official[agent] ?? OfficialState()
        state.inFlight = false
        refreshing.remove(agent)
        let name = agent.displayName
        switch result {
        case .success(let windows):
            state.windows = windows
            state.fetchedAt = time
            state.backoff = 0
            state.nextFetch = time.addingTimeInterval(Self.pollInterval)
            state.note = nil
            AppLog.workspace.debug("agent usage: \(agent.rawValue) official data, \(windows.count) window(s)")
        case .signedOut:
            // Never refreshed by the app; the CLI refreshes its own sign-in on use (DEC-011).
            state.windows = nil
            state.fetchedAt = nil
            state.backoff = 0
            state.nextFetch = time.addingTimeInterval(agent.signedOutInterval ?? Self.pollInterval)
            state.note = "Official limit data unavailable — open \(name) to refresh sign-in"
            AppLog.workspace.debug("agent usage: \(agent.rawValue) official data unavailable (signed out or expired)")
        case .keychainDenied:
            state.windows = nil
            state.fetchedAt = nil
            state.blocked = true
            state.note = "Official limit data unavailable — Keychain access to \(name)'s sign-in was denied. Click ↻ to try again."
            AppLog.workspace.debug("agent usage: \(agent.rawValue) Keychain access denied")
        case .failed(let reason, let retryAfter):
            state.backoff = state.backoff == 0 ? Self.backoffStart : min(state.backoff * 2, Self.backoffCap)
            let wait = max(state.backoff, retryAfter ?? 0)
            state.nextFetch = time.addingTimeInterval(wait)
            state.note = "Couldn't refresh official data (\(reason)); next try in \(UsageFormat.countdown(wait))"
            AppLog.workspace.debug("agent usage: \(agent.rawValue) official fetch failed: \(reason)")
        }
        official[agent] = state
        rebuild(agent)
        // The official windows are spans the local figures are counted over.
        readLocalIfDue(agent)
    }

    /// Cached official windows still worth showing: a window whose reset has passed is outdated.
    private func currentOfficialWindows(_ agent: CLITool) -> [QuotaWindow]? {
        guard let windows = official[agent]?.windows else { return nil }
        let current = windows.filter { ($0.resetsAt ?? .distantFuture) > now }
        return current.isEmpty ? nil : current
    }

    // MARK: - Local figures (DEC-007): what the usage ledger holds of the agent

    /// The spans of time the shown figures are counted over: today, the person's window and the official windows.
    private func localSpans(_ agent: CLITool) -> AgentUsageSnapshot.LocalSpans {
        var spans = AgentUsageSnapshot.LocalSpans(today: Calendar.current.startOfDay(for: now))
        if let limit = Self.limit(for: agent), limit.isValid { spans.limit = limit.window(containing: now) }
        // A window that counts one model only has no local figure: the ledger's sum covers every model.
        for window in currentOfficialWindows(agent) ?? [] where window.modelScope == nil {
            if let start = window.start { spans.windows[window.id] = start }
        }
        return spans
    }

    /// Reads the agent's figures from the ledger, off the main thread, when the spans or the ledger changed since they were read.
    private func readLocalIfDue(_ agent: CLITool) {
        guard agent.hasLocalLogs, isRunning else { return }
        let (spans, version) = (localSpans(agent), SessionUsageIntake.shared.version)
        var state = local[agent] ?? LocalState()
        guard !state.reading, state.spans != spans || state.version != version else { return }
        state.reading = true
        local[agent] = state
        tasks.store(Task { [weak self] in
            let figures = await Task.detached { AgentUsageSnapshot.LocalFigures(of: agent, over: spans, in: AssistantUsage.ledger) }.value
            guard !Task.isCancelled else { return }
            self?.applyLocal(figures, spans: spans, version: version, for: agent)
        }, for: "local:" + agent.rawValue)
    }

    private func applyLocal(_ figures: AgentUsageSnapshot.LocalFigures, spans: AgentUsageSnapshot.LocalSpans, version: Int, for agent: CLITool) {
        local[agent] = LocalState(figures: figures, updatedAt: Date(), spans: spans, version: version)
        rebuild(agent)
        // A limit, a window or a reading of the logs since then needs the figures again.
        readLocalIfDue(agent)
    }

    // MARK: - Snapshot

    private func rebuild(_ agent: CLITool) {
        let state = official[agent] ?? OfficialState()
        let reading = AgentUsageSnapshot.OfficialReading(
            windows: currentOfficialWindows(agent), hasAnswered: state.windows != nil, fetchedAt: state.fetchedAt, note: state.note)
        guard agent.hasLocalLogs else {
            snapshots[agent] = .officialOnly(reading)
            return
        }
        let localState = local[agent] ?? LocalState()
        // Logs that cannot be read give no figure: what the ledger holds of them is then not what was used.
        let problem = SessionUsageIntake.shared.problems[agent]
        let logs = AgentUsageSnapshot.LogReading(
            figures: problem == nil ? localState.figures : nil, error: problem, updatedAt: localState.updatedAt, limit: Self.limit(for: agent))
        snapshots[agent] = .withLogs(reading, logs: logs, now: now)
    }
}

// MARK: - Snapshot building

extension AgentUsageSnapshot {
    /// What is known from the vendor when a snapshot is built.
    struct OfficialReading {
        /// The windows still worth showing.
        let windows: [QuotaWindow]?
        /// Whether any windows are cached, outdated ones included.
        let hasAnswered: Bool
        let fetchedAt: Date?
        let note: String?
    }

    /// The spans of time an agent's local figures are counted over.
    struct LocalSpans: Equatable, Sendable {
        var today: Date
        /// The current window of the person's limit; nil without a valid limit.
        var limit: DateInterval?
        /// The start of each official window that counts every model, by window id.
        var windows: [String: Date] = [:]
    }

    /// What the usage ledger holds of an agent inside each span: its sessions, whoever started them, and MarkView's own calls.
    struct LocalFigures: Equatable, Sendable {
        var today: UsageAmount
        var limit: UsageAmount?
        var byWindow: [String: UsageAmount]

        /// Asks the ledger, so not on the main thread.
        init(of agent: CLITool, over spans: LocalSpans, in ledger: UsageLedger) {
            func used(from: Date, to: Date? = nil) -> UsageAmount {
                let sum = ledger.total(UsageFilter(from: from, to: to, matching: [.assistant: agent.rawValue]))
                return UsageAmount(tokens: sum.tokens, costUSD: nil)
            }
            today = used(from: spans.today)
            limit = spans.limit.map { used(from: $0.start, to: $0.end) }
            byWindow = spans.windows.mapValues { used(from: $0) }
        }

        init(today: UsageAmount, limit: UsageAmount? = nil, byWindow: [String: UsageAmount] = [:]) {
            self.today = today
            self.limit = limit
            self.byWindow = byWindow
        }
    }

    /// What is known from the agent's own logs, and the limit the person set for them.
    struct LogReading {
        /// Nil until the ledger was read, and when the logs cannot be read.
        let figures: LocalFigures?
        let error: String?
        let updatedAt: Date?
        let limit: FallbackLimit?
    }

    /// Antigravity: the official windows, or nothing to show (never a made-up number). Before the first
    /// answer there is no state yet (nil) rather than "unavailable".
    static func officialOnly(_ official: OfficialReading) -> AgentUsageSnapshot? {
        if let windows = official.windows {
            return AgentUsageSnapshot(state: .official(windows), today: nil, officialUpdatedAt: official.fetchedAt,
                                      localUpdatedAt: nil, officialNote: official.note)
        }
        guard official.note != nil || official.fetchedAt != nil else { return nil }
        return AgentUsageSnapshot(
            state: .unavailable(reason: official.note == nil ? "waiting for the next refresh" : "no official limit data"),
            today: nil, officialUpdatedAt: nil, localUpdatedAt: nil, officialNote: official.note)
    }

    /// An agent with local logs: nil while the ledger is read for the first time and there is nothing official either.
    static func withLogs(_ official: OfficialReading, logs: LogReading, now: Date) -> AgentUsageSnapshot? {
        let figures = logs.figures
        let limitUsage = logs.limit?.isValid == true ? figures?.limit : nil
        let state = AgentUsageState.resolve(
            official: official.windows, limit: logs.limit,
            local: AgentUsageState.LocalUsage(limitUsage: limitUsage, today: figures?.today, error: logs.error), now: now)
        // Not read yet: no state rather than "unavailable".
        if case .unavailable = state, figures == nil, logs.error == nil, !official.hasAnswered { return nil }
        let windows = Set((official.windows ?? []).map(\.id))
        return AgentUsageSnapshot(
            state: state, today: figures?.today, localByWindow: (figures?.byWindow ?? [:]).filter { windows.contains($0.key) },
            officialUpdatedAt: official.windows == nil ? nil : official.fetchedAt, localUpdatedAt: logs.updatedAt,
            officialNote: official.note)
    }
}
