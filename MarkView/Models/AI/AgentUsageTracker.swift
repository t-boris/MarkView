import AppKit
import CoreServices
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// Keeps the usage of the AI agents current for the Terminal tab's indicators
// (docs/features/ai-agent-usage-quota-tracker-codex-claude-code): official limit data from the
// vendors with the agents' own stored credentials (DEC-005, DEC-011), local log usage as the
// fallback (DEC-007), refreshed only while an indicator is on screen (DEC-010). Antigravity has no
// credentials MarkView reads and no local fallback: its own `agy` command answers (DEC-020).

/// What the indicator and the popover show for one agent.
struct AgentUsageSnapshot {
    var state: AgentUsageState
    /// Local usage since midnight; nil when the logs could not be read.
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
    /// Incremented whenever any local usage log scan completes so live telemetry views refresh automatically.
    @Published private(set) var localVersion: Int = 0
    /// Earliest timestamp requested by a live Cockpit telemetry view (so overnight runs are covered in scans).
    private var telemetryHorizon: Date?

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
        var events: [UsageEvent]?
        var error: String?
        var updatedAt: Date?
        var scannedSince: Date?
        var lastScan = Date.distantPast
        var dirty = true
        var scanning = false
    }

    private var official: [CLITool: OfficialState] = [:]
    private var local: [CLITool: LocalState] = [:]
    /// Touched only on `logQueue`.
    private let readers: [CLITool: UsageLogReader]
    private let logQueue = DispatchQueue(label: "markview.agent-usage.logs", qos: .utility)
    private var visibleCount = 0
    private var appActive = true
    /// The 15 s refresh is a job of the app's scheduler (`AR-19`), which also pauses it while the app is in the background.
    private static let pollKey = "agent-usage"
    /// The official fetches under way, one per agent (`AR-19`). They end with the polling: nothing is asked while no indicator shows (DEC-010).
    private let tasks = TaskBag()
    private var eventStream: FSEventStreamRef?

    private init() {
        readers = Dictionary(uniqueKeysWithValues: CLITool.usageTracked.compactMap { agent in UsageLogReader(agent: agent).map { (agent, $0) } })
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
            startWatching()
            PollingScheduler.app.every(Self.tickInterval, key: Self.pollKey) { AgentUsageTracker.shared.tick() }
            tick()
        } else if !shouldRun && isRunning {
            PollingScheduler.app.stop(key: Self.pollKey)
            stopWatching()
            // A fetch that has not answered yet is dropped, so it must not stay marked as under way.
            tasks.cancelAll()
            for agent in official.keys { official[agent]?.inFlight = false }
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
        }
        scanDueLocal()
        for agent in shownAgents { rebuild(agent) }
    }

    // MARK: - Manual refresh (DEC-010: 60 s cooldown per agent)

    func cooldownRemaining(_ agent: CLITool) -> TimeInterval {
        guard let last = official[agent]?.lastManual else { return 0 }
        return max(0, Self.manualCooldown - now.timeIntervalSince(last))
    }

    /// Fetches official data and rescans the logs now. Also the retry after a denied Keychain
    /// access, which is never repeated automatically (DEC-011).
    func refresh(_ agent: CLITool) {
        now = Date()
        guard cooldownRemaining(agent) == 0 else { return }
        var state = official[agent] ?? OfficialState()
        state.lastManual = now
        state.blocked = false
        official[agent] = state
        if !state.inFlight { fetchOfficial(agent) }
        if agent.hasLocalLogs {
            local[agent, default: LocalState()].dirty = true
            scanLocal(agent)
        }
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
        // Official windows may reach further back than the last log scan (local figures).
        if let since = local[agent]?.scannedSince, requiredSince(agent) < since { scanLocal(agent) }
    }

    /// Cached official windows still worth showing: a window whose reset has passed is outdated.
    private func currentOfficialWindows(_ agent: CLITool) -> [QuotaWindow]? {
        guard let windows = official[agent]?.windows else { return nil }
        let current = windows.filter { ($0.resetsAt ?? .distantFuture) > now }
        return current.isEmpty ? nil : current
    }

    // MARK: - Local logs (DEC-007; debounced to one scan per 30 s)

    private func startWatching() {
        guard eventStream == nil else { return }
        let fm = FileManager.default
        let paths = readers.values.flatMap(\.watchedDirectories).map(\.path).filter { fm.fileExists(atPath: $0) }
        guard !paths.isEmpty else { return }
        let callback: FSEventStreamCallback = { _, _, _, _, _, _ in
            Task { @MainActor in AgentUsageTracker.shared.logsChanged() }
        }
        guard let stream = FSEventStreamCreate(nil, callback, nil, paths as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 5,
                                               FSEventStreamCreateFlags(kFSEventStreamCreateFlagNone)) else { return }
        FSEventStreamSetDispatchQueue(stream, DispatchQueue.main)
        FSEventStreamStart(stream)
        eventStream = stream
    }

    private func stopWatching() {
        guard let stream = eventStream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        eventStream = nil
    }

    /// Any change under the watched log folders. Both agents are marked: a scan without new
    /// lines costs a directory listing.
    private func logsChanged() {
        for agent in CLITool.usageTracked where agent.hasLocalLogs { local[agent, default: LocalState()].dirty = true }
        scanDueLocal()
    }

    /// Returns cached local model-call usage events for `agent` within `[start, end]`.
    func localEvents(for agent: CLITool, from start: Date, to end: Date) -> [UsageEvent] {
        guard let events = local[agent]?.events else { return [] }
        return events.filter { $0.date >= start && $0.date <= end }
    }

    /// The calls of `agent` since `since`, read from its logs now; only what was appended since the last scan is read. For a
    /// figure that is saved once (what a Cockpit attempt used), where `localEvents` answers from the last scan. Nil when the
    /// assistant keeps no logs or they cannot be read.
    func readLocalEvents(for agent: CLITool, since: Date) async -> [UsageEvent]? {
        guard let reader = readers[agent] else { return nil }
        telemetryHorizon = min(telemetryHorizon ?? since, since)
        let from = requiredSince(agent)
        let result = await withCheckedContinuation { (continuation: CheckedContinuation<Result<[UsageEvent], Error>, Never>) in
            logQueue.async { continuation.resume(returning: Result { try reader.events(since: from) }) }
        }
        applyLocal(result, since: from, for: agent)
        return try? result.get()
    }

    /// Ensures local CLI logs for all log-capable agents are scanned back to `since` (used by Cockpit live telemetry).
    func ensureLocalLogsScanned(since: Date) {
        if let existing = telemetryHorizon {
            if since < existing { telemetryHorizon = since }
        } else {
            telemetryHorizon = since
        }
        let refreshCutoff: TimeInterval = 5
        for agent in CLITool.usageTracked where agent.hasLocalLogs {
            let state = local[agent] ?? LocalState()
            let needsEarlier = state.scannedSince.map { since < $0 } ?? true
            let needsFresh = state.events == nil || (state.dirty && Date().timeIntervalSince(state.lastScan) >= refreshCutoff)
            if needsEarlier || needsFresh {
                scanLocal(agent)
            }
        }
    }

    private func scanDueLocal() {
        let agentsToScan = Set(shownAgents).union(telemetryHorizon != nil ? CLITool.usageTracked : [])
        for agent in agentsToScan where agent.hasLocalLogs {
            let state = local[agent] ?? LocalState()
            if state.dirty && now.timeIntervalSince(state.lastScan) >= Self.localDebounce { scanLocal(agent) }
        }
    }

    /// The earliest date any shown figure needs: midnight, the user's window, the official windows, and any active Cockpit run.
    private func requiredSince(_ agent: CLITool) -> Date {
        var since = Calendar.current.startOfDay(for: now)
        if let horizon = telemetryHorizon { since = min(since, horizon) }
        if let limit = Self.limit(for: agent), limit.isValid {
            since = min(since, limit.window(containing: now).start)
        }
        for window in currentOfficialWindows(agent) ?? [] {
            if let start = window.start { since = min(since, start) }
        }
        return since
    }

    private func scanLocal(_ agent: CLITool) {
        var state = local[agent] ?? LocalState()
        guard !state.scanning, let reader = readers[agent] else { return }
        state.scanning = true
        state.dirty = false
        state.lastScan = now
        local[agent] = state
        let since = requiredSince(agent)
        logQueue.async {
            let result = Result { try reader.events(since: since) }
            Task { @MainActor in AgentUsageTracker.shared.applyLocal(result, since: since, for: agent) }
        }
    }

    private func applyLocal(_ result: Result<[UsageEvent], Error>, since: Date, for agent: CLITool) {
        var state = local[agent] ?? LocalState()
        state.scanning = false
        state.updatedAt = Date()
        state.scannedSince = since
        switch result {
        case .success(let events):
            state.events = events
            state.error = nil
        case .failure(let error):
            state.events = nil
            state.error = (error as? UsageLogError)?.message ?? "Local logs could not be read"
            AppLog.workspace.debug("agent usage: \(agent.rawValue) local logs: \(state.error ?? "")")
        }
        local[agent] = state
        localVersion &+= 1
        rebuild(agent)
        // A limit or window set meanwhile may need older lines.
        if requiredSince(agent) < since { scanLocal(agent) }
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
        let logs = AgentUsageSnapshot.LogReading(
            events: localState.events, error: localState.error, updatedAt: localState.updatedAt, limit: Self.limit(for: agent))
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

    /// What is known from the local logs, and the limit the person set for them.
    struct LogReading {
        let events: [UsageEvent]?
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

    /// An agent with local logs: nil while they are scanned for the first time and there is nothing official either.
    static func withLogs(_ official: OfficialReading, logs: LogReading, now: Date) -> AgentUsageSnapshot? {
        let events = logs.events
        let today = events?.usage(from: Calendar.current.startOfDay(for: now))
        var limitUsage: UsageAmount?
        if let events, let limit = logs.limit, limit.isValid {
            let interval = limit.window(containing: now)
            limitUsage = events.usage(from: interval.start, to: interval.end)
        }
        let state = AgentUsageState.resolve(
            official: official.windows, limit: logs.limit,
            local: AgentUsageState.LocalUsage(limitUsage: limitUsage, today: today, error: logs.error), now: now)
        // Still scanning for the first time: no state yet rather than "unavailable".
        if case .unavailable = state, events == nil, logs.error == nil, !official.hasAnswered { return nil }
        return AgentUsageSnapshot(
            state: state, today: today, localByWindow: usage(of: events, in: official.windows),
            recordsCost: events?.recordsCost ?? false,
            officialUpdatedAt: official.windows == nil ? nil : official.fetchedAt, localUpdatedAt: logs.updatedAt,
            officialNote: official.note)
    }

    /// The local usage inside each official window that is not limited to one model, by window id.
    private static func usage(of events: [UsageEvent]?, in windows: [QuotaWindow]?) -> [String: UsageAmount] {
        var localByWindow: [String: UsageAmount] = [:]
        guard let events else { return localByWindow }
        for window in windows ?? [] where window.modelScope == nil {
            if let start = window.start { localByWindow[window.id] = events.usage(from: start) }
        }
        return localByWindow
    }
}
