import Darwin
import Foundation

extension Subprocess {
    /// What a started child leaves in this process: its id and the parent ends of its pipes.
    struct Spawned {
        var pid: pid_t
        var input: Int32?
        var output: Int32?
        var error: Int32?
    }

    /// `posix_spawn`s the executable at `path` as the leader of a new process group, with `spec`'s streams routed.
    static func spawn(path: String, spec: SubprocessSpec) throws -> Spawned {
        let setup = SpawnDescriptors()
        do {
            if let cwd = spec.cwd { try setup.changeDirectory(to: cwd) }
            let input = try setup.routeInput(piped: spec.stdin != nil || spec.keepsInputOpen)
            let output = try setup.routeOutput(spec.stdoutRouting)
            let error = try setup.routeError(spec.stderrRouting)
            let pid = try setup.start(path: path, spec: spec)
            return Spawned(pid: pid, input: input, output: output, error: error)
        } catch {
            setup.abandon()
            throw error
        }
    }
}

/// The file actions of one spawn and the pipe ends made for them.
private final class SpawnDescriptors {
    private var actions: posix_spawn_file_actions_t?
    private var parentEnds: [Int32] = []   // closed again if the start fails
    private var childEnds: [Int32] = []    // closed in this process once the child has its copies
    private var stdoutSource: Int32?       // the descriptor that becomes the child's standard output, for `.mergedWithStdout`

    init() {
        posix_spawn_file_actions_init(&actions)
    }

    deinit {
        posix_spawn_file_actions_destroy(&actions)
    }

    /// Closes every pipe end made so far: the child was not started.
    func abandon() {
        (parentEnds + childEnds).forEach { close($0) }
    }

    func changeDirectory(to cwd: URL) throws {
        let code = posix_spawn_file_actions_addchdir_np(&actions, cwd.path)
        guard code == 0 else { throw SubprocessLaunchError.system(code, while: "Could not use the working folder") }
    }

    /// The parent's write end of the child's standard input, nil when the child reads `/dev/null`.
    func routeInput(piped: Bool) throws -> Int32? {
        guard piped else {
            openNull(as: 0, flags: O_RDONLY)
            return nil
        }
        let ends = try Self.makePipe()
        childEnds.append(ends.read)
        parentEnds.append(ends.write)
        _ = fcntl(ends.write, F_SETNOSIGPIPE, 1)
        posix_spawn_file_actions_adddup2(&actions, ends.read, 0)
        return ends.write
    }

    /// The parent's read end of the child's standard output, nil unless it is captured.
    func routeOutput(_ routing: SubprocessRouting) throws -> Int32? {
        switch routing {
        case .capture:
            let ends = try capturePipe(as: 1)
            stdoutSource = ends.write
            return ends.read
        case .discard:
            openNull(as: 1, flags: O_WRONLY)
        case .descriptor(let fd):
            posix_spawn_file_actions_adddup2(&actions, fd, 1)
            stdoutSource = fd
        case .mergedWithStdout:
            throw SubprocessLaunchError("Standard output cannot be merged into itself.")
        }
        return nil
    }

    /// The parent's read end of the child's standard error, nil unless it is captured. Call after `routeOutput`.
    func routeError(_ routing: SubprocessRouting) throws -> Int32? {
        switch routing {
        case .capture:
            return try capturePipe(as: 2).read
        case .discard:
            openNull(as: 2, flags: O_WRONLY)
        case .descriptor(let fd):
            posix_spawn_file_actions_adddup2(&actions, fd, 2)
        case .mergedWithStdout:
            if let stdoutSource {
                posix_spawn_file_actions_adddup2(&actions, stdoutSource, 2)
            } else {
                openNull(as: 2, flags: O_WRONLY)
            }
        }
        return nil
    }

    func start(path: String, spec: SubprocessSpec) throws -> pid_t {
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        Self.isolate(&attributes)

        var argv = Self.cStrings([path] + spec.arguments)
        var environment = Subprocess.mergedEnvironment(overrides: spec.environment)
        for key in spec.removedEnvironment { environment[key] = nil }
        var envp = Self.cStrings(environment.map { "\($0.key)=\($0.value)" })
        defer {
            argv.forEach { free($0) }
            envp.forEach { free($0) }
        }
        var pid: pid_t = 0
        let code = posix_spawn(&pid, path, &actions, &attributes, &argv, &envp)
        guard code == 0 else { throw SubprocessLaunchError.system(code, while: "Could not start \(spec.executable)") }
        childEnds.forEach { close($0) }
        return pid
    }

    /// A group of its own (`FU-22`), no inherited descriptors, and the default signal handling of a fresh process:
    /// an ignored SIGPIPE of the app must not reach a shell pipeline.
    private static func isolate(_ attributes: inout posix_spawnattr_t?) {
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT
                                                    | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
        posix_spawnattr_setpgroup(&attributes, 0)
        var defaults = sigset_t()
        sigfillset(&defaults)
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        var mask = sigset_t()
        sigemptyset(&mask)
        posix_spawnattr_setsigmask(&attributes, &mask)
    }

    /// A nil-terminated C array; the caller frees every element.
    private static func cStrings(_ strings: [String]) -> [UnsafeMutablePointer<CChar>?] {
        strings.map { strdup($0) } + [nil]
    }

    private func openNull(as descriptor: Int32, flags: Int32) {
        posix_spawn_file_actions_addopen(&actions, descriptor, "/dev/null", flags, 0)
    }

    /// A pipe whose write end becomes the child's `descriptor`.
    private func capturePipe(as descriptor: Int32) throws -> (read: Int32, write: Int32) {
        let ends = try Self.makePipe()
        childEnds.append(ends.write)
        parentEnds.append(ends.read)
        posix_spawn_file_actions_adddup2(&actions, ends.write, descriptor)
        return ends
    }

    /// Both ends of a pipe, above the standard descriptors and close-on-exec, so that no other child inherits them.
    private static func makePipe() throws -> (read: Int32, write: Int32) {
        var fds: [Int32] = [0, 0]
        guard pipe(&fds) == 0 else { throw SubprocessLaunchError.system(errno, while: "Could not create a pipe") }
        let read = fcntl(fds[0], F_DUPFD_CLOEXEC, 3)
        let write = read < 0 ? -1 : fcntl(fds[1], F_DUPFD_CLOEXEC, 3)
        let code = errno
        close(fds[0])
        close(fds[1])
        guard read >= 0, write >= 0 else {
            if read >= 0 { close(read) }
            throw SubprocessLaunchError.system(code, while: "Could not create a pipe")
        }
        return (read, write)
    }
}
