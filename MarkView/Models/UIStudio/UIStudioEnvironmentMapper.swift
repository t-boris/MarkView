import Foundation

// REQ-014: how the application's map is made. One inventory call lists the API surface, each group of endpoints is prepared
// with the preparation schema through the preparation queue (environment jobs: Reset does not cancel them, and a request to a
// group's service waits for it), a coherence check runs over the seed, and a bounded refill fixes the entities it found gaps
// in. Everything runs in the background: the page keeps working and its own requests are still prepared one by one.

// MARK: - Mapper

/// Makes the application's map in the background (REQ-014) and refills the seed. It changes the environment only through its
/// hooks, which the session gives it: the same commit path as every preparation, and the environment file.
@MainActor
final class StudioEnvironmentMapper: ObservableObject {
    enum Phase: String, Sendable { case idle, inventory, groups, checking, refilling }

    struct Hooks {
        /// The environment as the simulation has it now.
        var spec: @MainActor () -> StudioEnvironmentSpec
        /// The simulation's current records, to leave out records that exist.
        var state: @MainActor () -> [String: [StudioJSON]]
        /// Saves the map in the environment.
        var save: @MainActor (StudioEnvironmentMap?) -> Void
        /// Validates and registers a proposal; its problems, empty when it was registered.
        var commit: @MainActor (StudioProposal) -> [String]
        /// Replaces the seed of these entities; the rules stay.
        var replaceSeed: @MainActor ([String: [StudioJSON]]) -> Void
        /// The user roles the code checks and the ordinary one, after the inventory found them.
        var userRoles: @MainActor (_ roles: [String], _ ordinary: String) -> Void
        var log: @MainActor (_ problem: Bool, _ text: String) -> Void
        /// A map or a refill ended: what it did, whether seed records were replaced, and whether the person asked for it.
        var finished: @MainActor (_ summary: String, _ refilled: Bool, _ requested: Bool) -> Void
    }

    // Set only by the mapper and its extensions.
    @Published var map: StudioEnvironmentMap?
    @Published var phase: Phase = .idle
    /// Groups (or entities, while refilling) finished, of `total`.
    @Published var done = 0
    @Published var total = 0
    /// What the last coherence check found.
    @Published var gaps: [StudioCoherenceGap] = []

    var limits = StudioMapLimits()
    var hooks: Hooks?
    /// Reads the application's own route handlers from its folders (BUG-090): the list the assistant's inventory is completed with,
    /// and the whole inventory when the assistant does not finish in time.
    let routeScanner: (@MainActor () async -> [StudioRouteHandler])?
    weak var queue: StudioPreparationQueue?
    var assistant: StudioMapAssistant?

    private var task: Task<Void, Never>?
    private var context: StudioMapContext?
    var runningContracts: Set<String> = []
    var registered: [String: [String]] = [:]
    /// Requests waiting for the group that has their endpoint, by group id.
    private var waiters: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var stopRequested = false
    private(set) var closing = false

    init(routeScanner: (@MainActor () async -> [StudioRouteHandler])? = nil) {
        self.routeScanner = routeScanner
    }

    var isRunning: Bool { task != nil }

    /// What the banner says.
    var progressText: String {
        switch phase {
        case .idle: return ""
        case .inventory: return "Mapping the application's APIs: listing the services and endpoints its code calls"
        case .groups: return "Mapping the application's APIs: \(done) of \(total) group\(total == 1 ? "" : "s")"
        case .checking: return "Mapping the application's APIs: checking that the data is coherent"
        case .refilling: return "Refilling the simulated data: \(done) of \(total) entit\(total == 1 ? "y" : "ies")"
        }
    }

    /// Whether the map can be resumed: it stopped, failed, was interrupted, or left groups that failed.
    var canResume: Bool {
        guard !isRunning, let map else { return false }
        return map.status != .complete || map.groups.contains { $0.status == .failed && $0.attempts < limits.groupSessions }
    }

    func load(_ map: StudioEnvironmentMap?) {
        guard !isRunning else { return }
        self.map = map
    }

    /// Whether a session opening `appFolder` maps it: no map for it yet, or one a closed session left unfinished, or an
    /// inventory that failed fewer than `attempts` times, or a completed map of an older version that misses what this
    /// application's inventory lists now (REQ-016: an Electron renderer's preload bridge). Another completed map and one
    /// the person cancelled are left as they are.
    static func needsMapping(_ map: StudioEnvironmentMap?, appFolder: String, attempts: Int = StudioMapLimits().inventoryAttempts,
                             electron: Bool = false) -> Bool {
        guard let map, map.appFolder == appFolder else { return true }
        switch map.status {
        case .mapping: return true
        case .failed: return map.inventoryAttempts < attempts
        case .complete: return map.isOutdated(electron: electron)
        case .cancelled: return false
        }
    }

    /// Maps the application, or resumes its map; `fresh` starts over (Map again), `retryFailed` prepares the groups that
    /// failed again however often they did (the person's Resume).
    func start(_ context: StudioMapContext, fresh: Bool = false, retryFailed: Bool = false) {
        guard task == nil, !closing, hooks != nil, queue != nil, assistant != nil else { return }
        stopRequested = false
        self.context = context
        task = Task { [weak self] in
            await self?.runMap(context, fresh: fresh, retryFailed: retryFailed)
            self?.ended()
        }
    }

    /// Regenerates the seed of every entity (Refill data); the rules stay.
    func refillAll(_ context: StudioMapContext) {
        guard task == nil, !closing, let hooks, assistant != nil else { return }
        stopRequested = false
        self.context = context
        let spec = hooks.spec()
        let names = spec.entities.map(\.name).filter { name in
            spec.rules.contains { $0.entity == name } || !(spec.seed[name] ?? []).isEmpty
        }
        task = Task { [weak self] in
            await self?.runRefill(names)
            self?.ended()
        }
    }

    /// The person's Cancel: running group preparations end, no other one starts, and the map waits for Resume.
    func cancel() {
        guard task != nil else { return }
        stopRequested = true
        queue?.cancelMapGroups(runningContracts)
        task?.cancel()
    }

    /// The session closes: the work ends without changing the saved map, so the next session resumes it.
    func close() {
        closing = true
        stopRequested = true
        queue?.cancelMapGroups(runningContracts)
        task?.cancel()
        let waiting = waiters.values.flatMap { $0 }
        waiters = [:]
        waiting.forEach { $0.resume() }
    }

    /// Waits while a group being prepared has the endpoint of this request (REQ-014): its rule is about to be registered, so
    /// the request does not start a second model call for it. A request whose group is not being prepared does not wait.
    func waitForEndpoint(_ method: String, url: URL) async {
        guard let map, let id = map.groups.first(where: { group in
            group.status == .preparing && runningContracts.contains("Map \(group.id)")
                && group.endpoints.contains { StudioMapPlanner.matches($0, service: map.service(group.service), method: method, url: url,
                                                                      appOrigin: context?.appOrigin) }
        })?.id else { return }
        await withCheckedContinuation { waiters[id, default: []].append($0) }
    }

    func groupEnded(_ id: String) {
        waiters.removeValue(forKey: id)?.forEach { $0.resume() }
    }

    private func ended() {
        task = nil
        phase = .idle
        runningContracts = []
        let waiting = waiters.values.flatMap { $0 }
        waiters = [:]
        waiting.forEach { $0.resume() }
    }

    var stopped: Bool { stopRequested || closing || Task.isCancelled }

    func update(_ change: (inout StudioEnvironmentMap) -> Void) {
        var next = map ?? StudioEnvironmentMap()
        change(&next)
        map = next
        if phase == .groups { done = next.finishedGroups }
        if !closing { hooks?.save(next) }
    }

    func updateGroup(_ id: String, _ change: (inout StudioMapGroup) -> Void) {
        update { map in
            guard let index = map.groups.firstIndex(where: { $0.id == id }) else { return }
            change(&map.groups[index])
        }
    }

    func log(_ text: String, problem: Bool = false) {
        guard !closing else { return }
        hooks?.log(problem, text)
    }

    static func seconds(since start: Date) -> String { String(format: "%.1f s", Date().timeIntervalSince(start)) }

    /// The run ended early: the person's Cancel leaves the map cancelled (groups that were preparing wait again); a closing
    /// session leaves the saved map as it was, so the next session resumes it.
    func stoppedEarly() {
        guard !closing else { return }
        update { map in
            map.status = .cancelled
            map.message = "Cancelled by the person."
            for index in map.groups.indices where map.groups[index].status == .preparing { map.groups[index].status = .pending }
        }
        let left = (map?.groups.count ?? 0) - (map?.finishedGroups ?? 0)
        log("Mapping cancelled: \(map?.finishedGroups ?? 0) of \(map?.groups.count ?? 0) groups are prepared"
            + (left > 0 ? "; the other \(left) wait for Resume in the Environment panel" : ""))
    }
}
