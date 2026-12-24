import Foundation

/// A time limit that stands still while something else is being waited for: the limit of an assistant's run does not count the time
/// its question waits for the person. Pauses nest (two questions at once), and the limit fires at most once.
// unchecked Sendable: every mutable property is read and written under `lock`.
public final class PausableDeadline: @unchecked Sendable {
    private let lock = NSLock()
    private let queue: DispatchQueue
    private let fire: @Sendable () -> Void
    private var remaining: TimeInterval
    private var runningSince: DispatchTime?
    private var pauses = 0
    private var ended = false
    private var timer: DispatchSourceTimer?

    /// Starts counting `seconds` at once; `fire` runs on `queue` when they have passed.
    public init(seconds: TimeInterval, queue: DispatchQueue, fire: @escaping @Sendable () -> Void) {
        self.remaining = max(0, seconds)
        self.queue = queue
        self.fire = fire
        lock.withLock { startLocked() }
    }

    deinit { timer?.cancel() }

    public func pause() {
        lock.withLock {
            guard !ended else { return }
            pauses += 1
            guard pauses == 1, let since = runningSince else { return }
            remaining = max(0, remaining - Self.seconds(from: since, to: .now()))
            runningSince = nil
            timer?.cancel()
            timer = nil
        }
    }

    public func resume() {
        lock.withLock {
            guard !ended, pauses > 0 else { return }
            pauses -= 1
            if pauses == 0 { startLocked() }
        }
    }

    /// Ends the limit without firing it.
    public func cancel() {
        lock.withLock {
            ended = true
            timer?.cancel()
            timer = nil
        }
    }

    private func startLocked() {
        runningSince = .now()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + remaining)
        timer.setEventHandler { [weak self] in self?.elapsed(timer) }
        self.timer = timer
        timer.resume()
    }

    /// A timer that was replaced or paused while its event was already queued says nothing.
    private func elapsed(_ source: DispatchSourceTimer) {
        let due = lock.withLock { () -> Bool in
            guard !ended, pauses == 0, timer === source else { return false }
            ended = true
            timer?.cancel()
            timer = nil
            return true
        }
        if due { fire() }
    }

    private static func seconds(from start: DispatchTime, to end: DispatchTime) -> TimeInterval {
        TimeInterval(end.uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000_000
    }
}
