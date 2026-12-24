import Foundation
import Combine

extension ResearchMapRun.Mode {
    var isResearch: Bool { self == .research }
}

/// Applies a run's node lines to the map file on the main actor, at most every 0.4 s, in the order
/// the agent wrote them. The CLI's callbacks arrive on background threads: `ResearchMapStream` parses
/// them under a lock and this driver applies what is ready. A batch the file could not take (the tab
/// holds text that is not a map while the person edits the Markdown) waits for the next flush.
@MainActor
final class MapRunDriver {
    let file: URL
    let stream: ResearchMapStream
    private let root: URL
    private let webAllowed: Bool
    private var applier: ResearchMapRun
    private weak var maps: ResearchMapController?
    private var scheduled = false
    private var flushTask: Task<Void, Never>?
    private var readySubscription: AnyCancellable?
    private var sentQueries: [String] = []
    private var pendingEvents: [ResearchMapRun.Event] = []
    private var pendingQueries: [String] = []
    private(set) var added = 0
    private(set) var updated = 0

    init(file: URL, root: URL, mode: ResearchMapRun.Mode, maps: ResearchMapController, webAllowed: Bool = true) {
        self.file = file
        self.root = root
        self.webAllowed = webAllowed
        self.maps = maps
        self.applier = ResearchMapRun(mode: mode)
        self.stream = ResearchMapStream(mode: mode)
        readySubscription = stream.ready.sink { [weak self] in
            Task { @MainActor in self?.poke() }
        }
    }

    private func poke() {
        guard !scheduled else { return }
        scheduled = true
        flushTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            // `finish` cancels this wait and applies the rest itself.
            guard !Task.isCancelled, let self else { return }
            self.scheduled = false
            self.flush(final: false)
        }
    }

    private func flush(final: Bool) {
        let batch = final ? stream.finish() : stream.take()
        pendingEvents += batch.events
        for query in batch.queries where !pendingQueries.contains(query) { pendingQueries.append(query) }
        guard !pendingEvents.isEmpty || !pendingQueries.isEmpty, let maps else { return }
        let exists = ResearchJobs.existsIn(root)
        let events = pendingEvents
        let queries = pendingQueries
        // The applier's references and counters advance only when the file took the batch.
        var attempt = applier
        var createdCount = 0
        let result = maps.update(file) { map in
            createdCount = attempt.apply(events, to: &map, pathExists: exists, root: root, webAllowed: webAllowed).count
            map.addWebQueries(queries)
        }
        guard case .done = result else { return }
        applier = attempt
        updated = applier.updated
        added += createdCount
        pendingEvents = []
        pendingQueries = []
        for query in queries where !sentQueries.contains(query) { sentQueries.append(query) }
    }

    /// Applies the rest of the stream. Web queries the CLI refused leave the map's history. `lost` is the
    /// number of node lines the file never took.
    func finish(outcome: JobOutcome) -> (added: Int, updated: Int, lost: Int) {
        flushTask?.cancel()
        flush(final: true)
        let kept = Set(outcome.queries)
        let dropped = sentQueries.filter { !kept.contains($0) }
        if !dropped.isEmpty, let maps {
            maps.update(file) { map in map.webQueries.removeAll { dropped.contains($0) } }
        }
        return (added, updated, pendingEvents.count)
    }
}

/// The thread-safe half of a map run: parses the agent's text into node events and collects them
/// until the driver takes them.
// unchecked Sendable: `lock` guards the parser and pending batches; Combine serializes delivery to subscribers.
final class ResearchMapStream: @unchecked Sendable {
    private let lock = NSLock()
    private var parser: ResearchMapRun
    private var events: [ResearchMapRun.Event] = []
    private var queries: [String] = []
    private var notified = false
    let ready = PassthroughSubject<Void, Never>()

    init(mode: ResearchMapRun.Mode) {
        parser = ResearchMapRun(mode: mode)
    }

    func feed(_ text: String) {
        lock.lock()
        let ready = parser.feed(text)
        events += ready
        let notify = !ready.isEmpty && !notified
        if notify { notified = true }
        lock.unlock()
        if notify { self.ready.send(()) }
    }

    func query(_ query: String) {
        lock.lock()
        if !queries.contains(query) { queries.append(query) }
        let notify = !notified
        if notify { notified = true }
        lock.unlock()
        if notify { self.ready.send(()) }
    }

    func take() -> (events: [ResearchMapRun.Event], queries: [String]) {
        lock.lock(); defer { lock.unlock() }
        notified = false
        let batch = (events, queries)
        events = []
        queries = []
        return batch
    }

    /// Everything left, including a last line the stream did not end with a newline.
    func finish() -> (events: [ResearchMapRun.Event], queries: [String]) {
        lock.lock(); defer { lock.unlock() }
        events += parser.finish()
        notified = false
        let batch = (events, queries)
        events = []
        queries = []
        return batch
    }

    var malformedLines: Int {
        lock.lock(); defer { lock.unlock() }
        return parser.malformedLines
    }
}
