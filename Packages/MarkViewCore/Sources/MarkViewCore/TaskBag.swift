import Foundation

/// Keyed cancellable task bag owned per window, tool tab or long-lived object (`AR-19`).
///
/// Storing a task under an existing key cancels the previous task for that key, so a new run replaces the old one. A task that
/// ends on its own leaves the bag, so `activeCount` counts work that is still running and a unique key per run never piles up.
/// `cancelAll()` on folder switch, close of the tool or close of the window cancels everything that is tracked, and so does the
/// bag's own release.
@MainActor
public final class TaskBag {
    /// `Task` is `Sendable`, so cancelling it from the release of the bag (a non-isolated `deinit`) is safe.
    private struct Entry: Sendable {
        let serial: UInt64
        let cancel: @Sendable () -> Void
    }

    private var entries: [String: Entry] = [:]
    private var serial: UInt64 = 0

    /// An empty bag; its owner keeps it for as long as the work may run.
    public init() {}

    /// The owner is gone: whatever it still tracks stops with it.
    deinit { for entry in entries.values { entry.cancel() } }

    /// Store `task` under `key`, cancelling any prior task with the same key.
    public func store<Success, Failure: Error>(_ task: Task<Success, Failure>, for key: String) {
        entries[key]?.cancel()
        serial += 1
        let mine = serial
        entries[key] = Entry(serial: mine, cancel: { task.cancel() })
        // task: waits for `task` to end so that it leaves the bag; it holds the bag weakly and touches nothing else
        Task { [weak self] in
            _ = await task.result
            self?.forget(key, serial: mine)
        }
    }

    /// Cancel and remove the task stored under `key`, if any.
    public func cancel(key: String) {
        entries.removeValue(forKey: key)?.cancel()
    }

    /// Cancel and remove all tracked tasks.
    public func cancelAll() {
        let all = entries.values
        entries.removeAll()
        for entry in all { entry.cancel() }
    }

    /// The tasks that are tracked and have not ended.
    public var activeCount: Int { entries.count }

    /// Whether work is still running under `key`, so a caller can avoid starting it twice.
    public func contains(key: String) -> Bool { entries[key] != nil }

    /// A task that ended leaves the bag, unless a newer task already took its key.
    private func forget(_ key: String, serial: UInt64) {
        if entries[key]?.serial == serial { entries[key] = nil }
    }
}
