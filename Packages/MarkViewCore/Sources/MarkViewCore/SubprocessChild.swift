import Foundation
import os

/// Where one of a child's output streams goes (`AR-25`).
public enum SubprocessRouting: Sendable, Equatable {
    /// A pipe the parent reads: collected by `Subprocess.run`, delivered in chunks by `Subprocess.start`.
    case capture
    /// `/dev/null`.
    case discard
    /// The child writes straight into this descriptor. The caller keeps ownership and closes its copy after the start.
    case descriptor(Int32)
    /// Standard error only: the same stream as standard output, interleaved as the child writes.
    case mergedWithStdout
}

/// How a child ended (`AR-25`).
public struct SubprocessExit: Sendable, Equatable {
    /// The exit code, or the signal number when a signal ended the child (what `Process.terminationStatus` reports).
    public let status: Int32
    /// A signal ended the child (`Process.terminationReason == .uncaughtSignal`).
    public let signaled: Bool
    /// `spec.timeout` ran out and the child was terminated for it.
    public let timedOut: Bool
    public let durationMs: Int

    /// The result `Subprocess` reports once the leader has been reaped.
    public init(status: Int32, signaled: Bool, timedOut: Bool = false, durationMs: Int = 0) {
        self.status = status
        self.signaled = signaled
        self.timedOut = timedOut
        self.durationMs = durationMs
    }
}

/// The child could not be started.
public struct SubprocessLaunchError: Error, LocalizedError, Equatable, Sendable {
    public let message: String
    /// `message` is shown to the person as the error's description.
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }

    static func system(_ code: Int32, while action: String) -> SubprocessLaunchError {
        SubprocessLaunchError("\(action): \(String(cString: strerror(code)))")
    }
}

/// A running child process that leads its own process group (`AR-25`, `FU-22`).
///
/// `Subprocess.start` creates it with `posix_spawn`, so the child is the leader of a group of its own and a timeout,
/// cancellation or `terminate()` reaches its descendants too. The group is never the app's: a group is signalled only
/// when its id is the child's pid, and never the group of this process. Output is read on `queue` (one serial queue per
/// child unless the caller passes one), so the callbacks arrive in order: all output first, then the exit. An exit is
/// reported when the leader has ended and what it wrote is read; a descendant that still holds a pipe open does not
/// delay it. A child is retained until it has ended: dropping the handle neither stops nor loses it.
/// unchecked Sendable: `lock` guards the exit state and the waiters; the rest is a `let` or touched only on `queue`, a serial queue.
public final class SubprocessChild: @unchecked Sendable {
    public let pid: pid_t

    private let queue: DispatchQueue
    private let grace: TimeInterval
    private let timeout: TimeInterval
    private let startedAt = DispatchTime.now()

    private let lock = NSLock()
    private var inputFD: Int32?
    private var reaped = false
    private var groupGone = false
    private var terminationRequested = false
    private var timedOut = false
    private var exitResult: SubprocessExit?
    private var exitWaiters: [CheckedContinuation<Void, Never>] = []

    // Touched only on `queue`.
    private var readers: [PipeReader] = []
    private var processSource: DispatchSourceProcess?
    private var deadline: PausableDeadline?
    private var onExit: (@Sendable (SubprocessChild, SubprocessExit) -> Void)?

    fileprivate init(pid: pid_t, input: Int32?, queue: DispatchQueue, grace: TimeInterval, timeout: TimeInterval) {
        self.pid = pid
        self.inputFD = input
        self.queue = queue
        self.grace = grace
        self.timeout = timeout
    }

    deinit {
        if let inputFD { close(inputFD) }
    }

    /// The leader has not ended yet.
    public var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return !reaped
    }

    /// How the child ended; nil while it runs.
    public var exit: SubprocessExit? {
        lock.lock(); defer { lock.unlock() }
        return exitResult
    }

    // MARK: Input

    /// The write end of the child's standard input, nil unless the spec asked for an input pipe or it is closed. The
    /// descriptor stays owned by the child: use it for non-blocking writers, never close it (use `closeInput()`).
    public var inputFileDescriptor: Int32? {
        lock.lock(); defer { lock.unlock() }
        return inputFD
    }

    /// Writes all of `data` to the child's input (blocking; a child that ended gives an error, never a signal).
    public func writeInput(_ data: Data) throws {
        guard let fd = inputFileDescriptor else { throw SubprocessLaunchError("The input of the process is closed.") }
        try Subprocess.writeAll(data, to: fd)
    }

    /// Closes the child's input (EOF for the child). Safe to call again.
    public func closeInput() {
        lock.lock()
        let fd = inputFD
        inputFD = nil
        lock.unlock()
        if let fd { close(fd) }
    }

    // MARK: Ending the child

    /// Asks the child's whole group to stop (SIGTERM), then kills what is still alive after `grace` seconds
    /// (the spec's `terminationGrace` unless given). Safe to call again and after the child ended.
    public func terminate(grace overrideGrace: TimeInterval? = nil) {
        lock.lock()
        let first = !terminationRequested
        terminationRequested = true
        lock.unlock()
        signalGroup(SIGTERM)
        guard first else { return }
        // task: SIGKILL after the grace period for a group that ignored SIGTERM; it signals a process group, not app state
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + (overrideGrace ?? grace)) { [self] in
            signalGroup(SIGKILL)
        }
    }

    private func timeOut() {
        lock.lock()
        timedOut = true
        lock.unlock()
        terminate()
    }

    /// The time limit stands still until `resumeTimeout`; the child itself goes on.
    public func pauseTimeout() {
        queue.async { [self] in deadline?.pause() }
    }

    public func resumeTimeout() {
        queue.async { [self] in deadline?.resume() }
    }

    /// SIGKILL to the child's whole group, at once.
    public func kill() {
        signalGroup(SIGKILL)
    }

    /// Returns when the leader has ended and its output was delivered (the exit callback has run).
    public func waitForExit() async {
        await withCheckedContinuation { continuation in
            lock.lock()
            if exitResult != nil {
                lock.unlock()
                continuation.resume()
            } else {
                exitWaiters.append(continuation)
                lock.unlock()
            }
        }
    }

    /// The group id to signal for a child with `pid`, nil when it must not be signalled: `pid` is not a real child
    /// process id, or it is the group of this process.
    static func signalTarget(forGroupOf pid: pid_t, ownGroup: pid_t = getpgrp()) -> pid_t? {
        guard pid > 1, pid != ownGroup else { return nil }
        return -pid
    }

    private func signalGroup(_ signal: Int32) {
        lock.lock()
        defer { lock.unlock() }
        // The leader, directly: it may have left its group (`setsid`, `setpgid`). Its pid cannot be reused before it is reaped.
        if !reaped { _ = Darwin.kill(pid, signal) }
        // The group: the leader's descendants. A group id is never reused while a member lives; once the group
        // is empty it is not signalled again.
        guard !groupGone, let target = Self.signalTarget(forGroupOf: pid) else { return }
        if Darwin.kill(target, signal) != 0, errno == ESRCH { groupGone = true }
    }

    // MARK: Wiring (called once, by `Subprocess.start`)

    fileprivate func attach(output: Int32?, error: Int32?,
                            onStdout: (@Sendable (Data) -> Void)?, onStderr: (@Sendable (Data) -> Void)?,
                            onExit: @escaping @Sendable (SubprocessChild, SubprocessExit) -> Void) {
        queue.async { [self] in
            self.onExit = onExit
            if let output { readers.append(PipeReader(fd: output, queue: queue) { data in onStdout?(data) }) }
            if let error { readers.append(PipeReader(fd: error, queue: queue) { data in onStderr?(data) }) }
            let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: queue)
            source.setEventHandler { [self] in handleExit() }
            processSource = source
            source.resume()
            if timeout > 0 {
                deadline = PausableDeadline(seconds: timeout, queue: queue) { [weak self] in self?.timeOut() }
            }
        }
    }

    /// Runs on `queue` when the leader has ended.
    private func handleExit() {
        var raw: Int32 = 0
        var result: pid_t
        repeat { result = waitpid(pid, &raw, 0) } while result == -1 && errno == EINTR
        let signal = raw & 0x7f
        let signaled = result == pid && signal != 0
        let status: Int32 = result != pid ? -1 : (signaled ? signal : (raw >> 8) & 0xff)
        lock.lock()
        reaped = true
        // From here the pid is only a group id: with no member left, nothing is signalled any more.
        if Darwin.kill(-pid, 0) != 0 { groupGone = true }
        let didTimeOut = timedOut
        lock.unlock()

        // What the leader wrote is in the pipes already; a descendant that holds them open is not waited for.
        for reader in readers {
            reader.pump(maxReads: 256)
            reader.finish()
        }
        readers = []
        deadline?.cancel()
        deadline = nil
        processSource?.cancel()
        processSource = nil

        let elapsed = DispatchTime.now().uptimeNanoseconds - startedAt.uptimeNanoseconds
        let exit = SubprocessExit(status: status, signaled: signaled, timedOut: didTimeOut, durationMs: Int(elapsed / 1_000_000))
        lock.lock()
        exitResult = exit
        lock.unlock()
        let callback = onExit
        onExit = nil
        callback?(self, exit)
        lock.lock()
        let waiters = exitWaiters
        exitWaiters = []
        lock.unlock()
        waiters.forEach { $0.resume() }
    }
}

/// Reads one pipe on `queue` until end of file.
private final class PipeReader {
    private let fd: Int32
    private var source: DispatchSourceRead?
    private let deliver: (Data) -> Void
    private var buffer = [UInt8](repeating: 0, count: 65_536)
    private(set) var finished = false

    init(fd: Int32, queue: DispatchQueue, deliver: @escaping (Data) -> Void) {
        self.fd = fd
        self.deliver = deliver
        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 { _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK) }
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [unowned self] in pump(maxReads: 16) }
        source.setCancelHandler { close(fd) }
        self.source = source
        source.resume()
    }

    /// Delivers what is buffered in the pipe. Stops when the pipe would block, at end of file, or after `maxReads` reads.
    func pump(maxReads: Int) {
        guard !finished else { return }
        for _ in 0..<maxReads {
            let count = buffer.withUnsafeMutableBytes { raw in
                raw.baseAddress.map { Darwin.read(fd, $0, raw.count) } ?? -1
            }
            if count > 0 {
                deliver(Data(buffer[0..<count]))
            } else if count == 0 {
                finish()
                return
            } else if errno == EINTR {
                continue
            } else {
                if errno != EAGAIN { finish() }
                return
            }
        }
    }

    func finish() {
        guard !finished else { return }
        finished = true
        source?.cancel()
        source = nil
    }
}

extension Subprocess {
    /// Starts `spec` and returns at once (`AR-25`). Output arrives in the callbacks on `queue`; `onExit` follows the last
    /// output. The child leads a process group of its own (see `SubprocessChild`), gets `/dev/null` for any stream not
    /// routed elsewhere, restored signal dispositions, and no descriptor of this process besides its three standard
    /// streams. `spec.timeout` (seconds, `<= 0` for none) ends it with `SubprocessChild.terminate()`; `spec.maxOutputBytes`
    /// does not apply, the callbacks see everything.
    public static func start(
        _ spec: SubprocessSpec,
        queue: DispatchQueue? = nil,
        onStdout: (@Sendable (Data) -> Void)? = nil,
        onStderr: (@Sendable (Data) -> Void)? = nil,
        onExit: @escaping @Sendable (SubprocessChild, SubprocessExit) -> Void
    ) throws -> SubprocessChild {
        guard let path = resolveExecutable(spec.executable) else {
            throw SubprocessLaunchError("Executable not found: \(spec.executable)")
        }
        let spawned = try spawn(path: path, spec: spec)
        let child = SubprocessChild(
            pid: spawned.pid,
            input: spawned.input,
            queue: queue ?? DispatchQueue(label: "markview.subprocess.\(spawned.pid)", qos: .userInitiated),
            grace: spec.terminationGrace,
            timeout: spec.timeout
        )
        child.attach(output: spawned.output, error: spawned.error, onStdout: onStdout, onStderr: onStderr, onExit: onExit)
        if let data = spec.stdin {
            DispatchQueue.global(qos: .utility).async {
                do {
                    try child.writeInput(data)
                } catch {
                    // The child decides the outcome through its exit; a child may end without reading all of its input.
                    AppLog.app.debug("Subprocess: the input of process \(child.pid) was not fully written: \(error.localizedDescription)")
                }
                child.closeInput()
            }
        }
        return child
    }

    /// Writes all of `data` to `fd`, retrying interrupted and would-block writes.
    static func writeAll(_ data: Data, to fd: Int32) throws {
        try data.withUnsafeBytes { try writeBytes($0, to: fd) }
    }

    private static func writeBytes(_ raw: UnsafeRawBufferPointer, to fd: Int32) throws {
        guard let base = raw.baseAddress else { return }
        var offset = 0
        while offset < raw.count {
            let written = Darwin.write(fd, base + offset, raw.count - offset)
            if written > 0 {
                offset += written
                continue
            }
            guard written < 0, errno == EINTR || errno == EAGAIN else {
                throw SubprocessLaunchError.system(errno, while: "Could not write to the process")
            }
            if errno == EAGAIN { usleep(1_000) }
        }
    }
}
