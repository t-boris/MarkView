import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// End-to-End QA: the gate the run stops at while it is paused, and the live player sessions the window keeps between runs.

/// One execution owns this gate. All state is protected because UI requests can race an assistant response. Every branch in progress
/// stops at the gate while the run is paused: Resume and Stop reach each of them.
// unchecked Sendable: `lock` guards every mutable field: the UI and the assistant's response race on them.
final class QARunControl: @unchecked Sendable {
    enum Command { case proceed, jump(String), stop }
    private let lock = NSLock()
    private var requested = false
    private var stopped = false
    private var waiting: [CheckedContinuation<Command, Never>] = []
    private var next: Command = .proceed
    var isStopped: Bool { lock.withLock { stopped } }
    func pause() { lock.lock(); if !stopped { requested = true }; lock.unlock() }
    func resume(at node: String? = nil) {
        lock.lock()
        guard !stopped else { lock.unlock(); return }
        requested = false
        let command: Command = node.map(Command.jump) ?? .proceed
        let continuations = waiting
        waiting = []
        next = continuations.isEmpty ? command : .proceed
        lock.unlock()
        // A jump is taken only by the branch that has its step (QARunner.checkpoint); the others go on where they were.
        for continuation in continuations { continuation.resume(returning: command) }
    }
    func stop() {
        lock.lock(); stopped = true; requested = false
        let continuations = waiting; waiting = []
        lock.unlock()
        for continuation in continuations { continuation.resume(returning: .stop) }
    }
    func checkpoint(isolation: isolated (any Actor)? = #isolation, onPause: () -> Void) async -> Command {
        await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { continuation in
                lock.lock()
                if stopped || Task.isCancelled { lock.unlock(); continuation.resume(returning: .stop) }
                else if requested {
                    waiting.append(continuation); onPause(); lock.unlock()
                } else { let command = next; next = .proceed; lock.unlock(); continuation.resume(returning: command) }
            }
        }, onCancel: { self.stop() })
    }
}

/// Live sessions are retained by the window for explicit retries. A branch never borrows another branch's cookies or native process.
/// Closing invalidates in-flight opens, including when a window disappears during driver creation.
actor QARunSessions {
    private var drivers: [String: QAActorDriver] = [:]
    private var generation: UInt64 = 0
    private var attachedGeneration: UInt64 = 0
    func session(key: String, request: QADriverRequest, factory: QADriverFactory) async throws -> QAActorDriver {
        if let driver = drivers[key] { return driver }
        let expected = generation, expectedAttached = attachedGeneration
        let attached = key.hasPrefix("attach|")
        let driver = try await factory.makeDriver(request)
        guard generation == expected, !attached || attachedGeneration == expectedAttached, !Task.isCancelled else {
            await driver.close()
            throw CancellationError()
        }
        do { try await driver.open(request.address) } catch { await driver.close(); throw error }
        guard generation == expected, !attached || attachedGeneration == expectedAttached, !Task.isCancelled else {
            await driver.close()
            throw CancellationError()
        }
        if let existing = drivers[key] {
            await driver.close()
            guard generation == expected, !attached || attachedGeneration == expectedAttached,
                  let retained = drivers[key], retained === existing, !Task.isCancelled else { throw CancellationError() }
            return existing
        }
        drivers[key] = driver
        return driver
    }
    func close() async {
        generation &+= 1
        let open = Array(drivers.values); drivers = [:]
        for driver in open { await driver.close() }
    }
    /// Closes the sessions of one branch that has ended. The branches still in progress keep theirs, and no open of theirs is undone.
    func close(branch: String) async {
        let keys = drivers.keys.filter { $0.hasPrefix(branch + "|") }
        let open = keys.compactMap { drivers.removeValue(forKey: $0) }
        for driver in open { await driver.close() }
    }
    func closeAttached() async {
        attachedGeneration &+= 1
        let keys = drivers.keys.filter { $0.hasPrefix("attach|") }
        let open = keys.compactMap { drivers.removeValue(forKey: $0) }
        for driver in open { await driver.close() }
    }
}
