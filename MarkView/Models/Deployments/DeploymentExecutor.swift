import Foundation
import os
#if canImport(MarkViewCore)
import MarkViewCore
#endif

struct CommandResult: Equatable, Sendable {
    var status: Int32
    var stdout: String
    var stderr: String
    var timedOut = false
    /// The output was cut at the cap.
    var truncated = false

    var succeeded: Bool { status == 0 && !timedOut }
}

/// Why a connection failed, from what ssh printed.
enum ConnectionProblem: Equatable {
    case hostKeyUnknown
    case hostKeyChanged
    case authFailed
    case unreachable(String)
    case timedOut
    case other(String)

    static func from(_ result: CommandResult) -> ConnectionProblem? {
        guard !result.succeeded else { return nil }
        let text = result.stderr
        if result.timedOut { return .timedOut }
        if text.contains("REMOTE HOST IDENTIFICATION HAS CHANGED") || text.contains("Offending") && text.contains("key in") { return .hostKeyChanged }
        if unknownHostKeyMessages.contains(where: { text.contains($0) }) { return .hostKeyUnknown }
        if text.contains("Permission denied") { return .authFailed }
        if let line = unreachableLine(in: text) { return .unreachable(line) }
        // A remote command that failed is not a connection problem.
        if result.status == 255 { return .other(String(text.trimmingCharacters(in: .whitespacesAndNewlines).suffix(300))) }
        return nil
    }

    private static let unknownHostKeyMessages = ["Host key verification failed", "No ED25519 host key is known", "No RSA host key is known", "No ECDSA host key is known"]

    private static let unreachableMessages = ["Connection refused", "Connection timed out", "No route to host", "Could not resolve hostname", "Network is unreachable", "Operation timed out", "Connection closed by", "Connection reset"]

    /// The line in which ssh says it did not reach the server.
    private static func unreachableLine(in text: String) -> String? {
        guard let needle = unreachableMessages.first(where: { text.contains($0) }) else { return nil }
        return text.split(separator: "\n").first(where: { $0.contains(needle) }).map(String.init) ?? needle
    }

    var message: String {
        switch self {
        case .hostKeyUnknown: return "This server's host key is not known yet."
        case .hostKeyChanged: return "The server's host key changed since you last connected. This can mean the server was rebuilt, or someone is in the middle. MarkView will not continue; check it with whoever runs the server, then remove the old key from ~/.ssh/known_hosts."
        case .authFailed: return "The server refused your key. Check the user, and that your key is loaded (ssh-add -l) or set as the key file. MarkView does not use passwords."
        case .unreachable(let line): return "Cannot reach the server: \(line)"
        case .timedOut: return "The server did not answer in time."
        case .other(let text): return text.isEmpty ? "The connection failed." : text
        }
    }
}

extension CommandResult {
    /// What a command may print: more is cut and `truncated` is set.
    static let outputCap = 2 * 1024 * 1024

    init(_ result: SubprocessResult) {
        self.init(status: result.exitCode, stdout: result.stdout, stderr: result.stderr,
                  timedOut: result.timedOut, truncated: result.truncated)
    }
}

/// Where a command runs.
protocol DeploymentExecutor: Sendable {
    func run(_ command: String, stdin: String?, timeout: TimeInterval) async -> CommandResult
}

/// This Mac: for the "local" environment, and for the cloud CLIs.
struct LocalExecutor: DeploymentExecutor {
    var directory: URL?

    /// The PATH the commands run with. The person's own Node comes first (nvm default, Volta): CLIs written in
    /// Node (firebase, vercel…) must run on the version their terminal uses, not on whatever Homebrew has newest
    /// (firebase-tools crashes on Node 26).
    static func searchPath(home: String) -> String {
        (nodeBinDirectories(home: home) + ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin", home + "/.local/bin", home + "/.fly/bin"]).joined(separator: ":")
    }

    /// `~/.nvm` default alias (`22`, `v22.22.3`, `lts/*` or `node` are looked up among the installed versions), then Volta.
    static func nodeBinDirectories(home: String) -> [String] {
        let fm = FileManager.default
        var found: [String] = []
        let nvm = home + "/.nvm"
        if let alias = (try? String(contentsOfFile: nvm + "/alias/default", encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines), !alias.isEmpty,
           let installed = try? fm.contentsOfDirectory(atPath: nvm + "/versions/node") {
            func key(_ name: String) -> [Int] { name.drop(while: { $0 == "v" }).split(separator: ".").map { Int($0) ?? 0 } }
            let sorted = installed.filter { $0.hasPrefix("v") }.sorted { key($0).lexicographicallyPrecedes(key($1)) }
            let wanted = alias.hasPrefix("v") ? alias : "v" + alias
            // `22` and `v22` mean the newest 22.x; `v22.22.3` means that one; names such as `node` or `lts/*` mean the newest installed.
            let match = alias.first.map({ $0.isNumber || $0 == "v" }) == true
                ? sorted.last { $0 == wanted || $0.hasPrefix(wanted + ".") }
                : sorted.last
            if let match { found.append(nvm + "/versions/node/" + match + "/bin") }
        }
        let volta = home + "/.volta/bin"
        if fm.fileExists(atPath: volta) { found.append(volta) }
        return found.filter { fm.fileExists(atPath: $0) }
    }

    func run(_ command: String, stdin: String?, timeout: TimeInterval) async -> CommandResult {
        // A login-like PATH: a GUI app does not inherit the shell's, so the CLIs (vercel, fly, aws) would not be found.
        let path = Self.searchPath(home: NSHomeDirectory())
        return CommandResult(await Subprocess.run(SubprocessSpec(
            executable: "/bin/sh", arguments: ["-c", command], cwd: directory, timeout: timeout,
            maxOutputBytes: CommandResult.outputCap
        ).with {
            $0.environment = ["PATH": path]
            $0.stdin = stdin.map { Data($0.utf8) }
        }))
    }
}

/// A server over SSH: key or agent only (BatchMode), the person's own ~/.ssh/config, one connection reused.
struct SSHExecutor: DeploymentExecutor {
    let environment: DeploymentEnvironment
    /// Extra ssh options. Empty in the app; a test points ssh at its own known_hosts and a private server.
    private static let extraOptionsStorage = OSAllocatedUnfairLock(initialState: [String]())
    static var extraOptions: [String] {
        get { extraOptionsStorage.withLock { $0 } }
        set { extraOptionsStorage.withLock { $0 = newValue } }
    }

    /// Per-user mode-0700 directory for SSH ControlMaster sockets (AR-12).
    /// Placed under `/tmp` rather than `temporaryDirectory` (`/var/folders/...`) so
    /// `ControlPath` stays well under macOS's 104-byte `sockaddr_un.sun_path` limit.
    private static func controlSocketDirectory() -> URL {
        let uid = getuid()
        let preferred = "/tmp/mvssh-\(uid)"
        if ensureSecureSocketDirectory(atPath: preferred) {
            return URL(fileURLWithPath: preferred, isDirectory: true)
        }
        var template = Array("/tmp/mvssh-\(uid)-XXXXXX".utf8CString)
        if let created = template.withUnsafeMutableBufferPointer({ buf -> String? in
            guard let ptr = buf.baseAddress, mkdtemp(ptr) != nil else { return nil }
            chmod(ptr, 0o700)
            return String(cString: ptr)
        }) {
            return URL(fileURLWithPath: created, isDirectory: true)
        }
        return FileManager.default.temporaryDirectory.appendingPathComponent("mvssh", isDirectory: true)
    }

    private static func ensureSecureSocketDirectory(atPath path: String) -> Bool {
        var st = stat()
        if lstat(path, &st) != 0 {
            guard errno == ENOENT, mkdir(path, 0o700) == 0 else { return false }
            guard lstat(path, &st) == 0 else { return false }
        }
        guard (st.st_mode & S_IFMT) == S_IFDIR, st.st_uid == getuid() else { return false }
        chmod(path, 0o700)
        return true
    }

    /// nil when the definition is not safe to use.
    static func arguments(for env: DeploymentEnvironment) -> [String]? {
        guard env.kind == .ssh, env.problems.isEmpty else { return nil }
        let controlDir = controlSocketDirectory()
        var args = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "-o", "ServerAliveInterval=10", "-o", "ServerAliveCountMax=2",
                    "-o", "ControlMaster=auto", "-o", "ControlPath=\(controlDir.path)/\(controlTag(env))-%C", "-o", "ControlPersist=60", "-o", "LogLevel=ERROR", "-p", String(env.port)]
        if !env.identityFile.isEmpty {
            let path = (env.identityFile as NSString).expandingTildeInPath
            args += ["-i", path, "-o", "IdentitiesOnly=yes"]
        }
        args += extraOptions
        args.append(env.destination)
        return args
    }

    /// One shared connection per host, port, user and key file: a changed key file must not ride on the old connection.
    private static func controlTag(_ env: DeploymentEnvironment) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in (env.identityFile + "|" + env.destination).utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return String(hash, radix: 16).prefix(8).description
    }

    func run(_ command: String, stdin: String?, timeout: TimeInterval) async -> CommandResult {
        guard let args = Self.arguments(for: environment) else {
            return CommandResult(status: 255, stdout: "", stderr: "The environment definition is not valid: " + environment.problems.joined(separator: " "))
        }
        return CommandResult(await Subprocess.run(SubprocessSpec(
            executable: "/usr/bin/ssh", arguments: args + [command], timeout: timeout,
            maxOutputBytes: CommandResult.outputCap
        ).with { $0.stdin = stdin.map { Data($0.utf8) } }))
    }
}

enum DeploymentExecutors {
    static func make(for env: DeploymentEnvironment, projectRoot: URL?) -> DeploymentExecutor {
        switch env.kind {
        case .ssh: return SSHExecutor(environment: env)
        case .local, .cloud: return LocalExecutor(directory: projectRoot)
        }
    }
}

/// Host keys: look at a server's key before trusting it.
enum HostKeys {
    /// `ssh-keyscan` lines and their fingerprints, for the person to compare with what the server's owner says.
    static func scan(host: String, port: Int) async -> (lines: [String], fingerprints: [String])? {
        guard DeploymentEnvironment.isSafeToken(host), (1...65535).contains(port) else { return nil }
        let scan = CommandResult(await Subprocess.run(SubprocessSpec(
            executable: "/usr/bin/ssh-keyscan", arguments: ["-T", "8", "-p", String(port), host], timeout: 20,
            maxOutputBytes: CommandResult.outputCap)))
        let lines = scan.stdout.split(separator: "\n").map(String.init).filter { !$0.hasPrefix("#") && !$0.isEmpty }
        guard !lines.isEmpty else { return nil }
        let printed = CommandResult(await Subprocess.run(SubprocessSpec(
            executable: "/usr/bin/ssh-keygen", arguments: ["-lf", "-"], timeout: 10,
            maxOutputBytes: CommandResult.outputCap
        ).with { $0.stdin = Data((lines.joined(separator: "\n") + "\n").utf8) }))
        let fingerprints = printed.stdout.split(separator: "\n").map(String.init)
        return (lines, fingerprints)
    }

    /// Append the keys to the person's known_hosts (after they compared the fingerprints).
    static func trust(lines: [String]) -> Bool {
        let dir = (NSHomeDirectory() as NSString).appendingPathComponent(".ssh")
        do {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            // The write below fails too when there is no folder, and that answers false.
            let reason = error as NSError
            AppLog.store.error("Could not create the SSH folder: \(reason.domain) \(reason.code)")
        }
        let path = (dir as NSString).appendingPathComponent("known_hosts")
        var existing = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
        if !existing.isEmpty && !existing.hasSuffix("\n") { existing += "\n" }
        let new = lines.filter { !existing.contains($0) }
        guard !new.isEmpty else { return true }
        do { try AtomicFile.write(existing + new.joined(separator: "\n") + "\n", to: URL(fileURLWithPath: path), permissions: 0o600) } catch { return false }
        return true
    }
}
