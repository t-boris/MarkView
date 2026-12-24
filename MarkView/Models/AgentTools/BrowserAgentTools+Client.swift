import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The MCP server's side of the control socket: finding the running MarkView (and the processes above this one that
/// say which), asking it, and the diagnosis of why it cannot be found.
extension BrowserAgentTools {
    /// Where the app is: its control socket (empty when it is not running), the processes above this one and the window.
    struct AppLocation {
        var socket: String
        var fallbacks: [String]
        var ancestors: [Int32]
        var viaAncestors: Bool
        var window: String
    }

    static func locateApp(arguments: [String]) -> AppLocation {
        func value(_ flag: String) -> String? {
            arguments.firstIndex(of: flag).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        }
        let ancestors = ancestorPIDs()
        let alive = { (path: String) in appIsAlive(socket: path) }
        let fromAncestors = ancestors.lazy.map(socketPath(forApp:)).first { FileManager.default.fileExists(atPath: $0) && alive($0) }
        // External agents find running instances by socket; the app selects a window using the verified peer.
        let given = value("--socket").flatMap { alive($0) ? $0 : nil }
        let fallbacks = given == nil && fromAncestors == nil ? runningAppSockets() : []
        let socket = given ?? fromAncestors ?? fallbacks.first ?? ""
        return AppLocation(socket: socket, fallbacks: fallbacks, ancestors: ancestors,
                           viaAncestors: fromAncestors != nil || given != nil, window: value("--window") ?? "")
    }

    /// The MarkView process a control socket belongs to (`mv-browser-<pid>.sock`) still runs.
    static func appIsAlive(socket path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        guard name.hasPrefix("mv-browser-"), name.hasSuffix(".sock"),
              let pid = Int32(name.dropFirst("mv-browser-".count).dropLast(".sock".count)) else { return true }
        return kill(pid, 0) == 0 || errno == EPERM
    }

    /// One tool call to the app that `location` names; with several running MarkViews, each is asked until one has the agent's folder open.
    /// `onOpen` gets each connection while it is open, and nil before it closes.
    static func forward(_ tool: String, _ args: [String: Any], to location: AppLocation, onOpen: (Int32?) -> Void = { _ in }) -> Reply {
        let timeout = waitingTools.contains(tool) ? 0 : 120
        // A legacy project_folder is forwarded only as a restriction; the app never uses it to select a window.
        let payload: [String: Any] = ["window": location.window, "tool": tool, "arguments": args]
        // Each running MarkView knows only its own windows: a list is the sum of what every one of them says.
        if fanOutTools.contains(tool), location.fallbacks.count > 1 {
            let replies = location.fallbacks.map { request(socket: $0, payload: payload) }
            let shown = replies.filter { !$0.isError }
            return shown.isEmpty ? replies[0] : Reply(text: shown.map(\.text).joined(separator: "\n\n"))
        }
        for candidate in location.fallbacks.dropLast() {
            let reply = request(socket: candidate, payload: payload, timeout: timeout, onOpen: onOpen)
            if !(reply.isError && isNoWindow(reply.text)) { return reply }
        }
        return request(socket: location.fallbacks.last ?? location.socket, payload: payload, timeout: timeout, onOpen: onOpen)
    }

    /// One call from the command line (`--project-call`): the same path as an MCP call, with the same "no app, no tools".
    static func callApp(profile: MCPProfile, arguments: [String], tool: String, args: [String: Any]) -> Reply {
        let location = locateApp(arguments: arguments)
        guard !location.socket.isEmpty else { return .error(profile.unavailableNote) }
        return forward(tool, args, to: location)
    }

    /// `MarkView --mcp-browser --diagnose`, typed in a terminal where an agent lacks the browser tools
    /// (BUG-026): which processes are above it, whether a MarkView is among them, and whether that
    /// MarkView knows the window. Prints and exits.
    static func diagnose(_ location: AppLocation, cwd: String, probe: String = "browser_tabs") -> Never {
        let socket = location.socket
        func name(_ pid: Int32) -> String {
            var info = kinfo_proc()
            var size = MemoryLayout<kinfo_proc>.stride
            var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
            guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return "?" }
            return withUnsafeBytes(of: info.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        }
        print("MarkView browser tools — diagnosis")
        print("Parent processes: " + location.ancestors.map { "\($0) \(name($0))" }.joined(separator: " ← "))
        print("Working folder: \(cwd)")
        guard !socket.isEmpty else {
            print("✗ MarkView is not running (no control socket found).")
            exit(1)
        }
        print(location.viaAncestors ? "✓ MarkView found among the parent processes: \(socket)"
                           : "✓ MarkView found by its socket (the agent runs its tools in a background process): \(socket)")
        let reply = request(socket: socket, payload: ["window": location.window, "tool": probe, "arguments": [String: Any]()], timeout: 10)
        print(reply.isError ? "✗ " + reply.text : "✓ The window answered:\n" + reply.text)
        exit(reply.isError ? 1 : 0)
    }

    /// The control socket of the MarkView process `pid`: in the user's temporary folder (resolved
    /// by the system, not from `$TMPDIR`, which MCP clients may not pass on).
    static func socketPath(forApp pid: Int32) -> String {
        URL(fileURLWithPath: socketFolder, isDirectory: true).appendingPathComponent("mv-browser-\(pid).sock").path
    }

    /// Where the control sockets live. `MARKVIEW_SOCKET_DIR` exists for the checks in tools/tests, which must not meet
    /// a MarkView that runs on the same Mac.
    static var socketFolder: String {
        ProcessInfo.processInfo.environment["MARKVIEW_SOCKET_DIR"] ?? FileManager.default.temporaryDirectory.path
    }

    /// Tools the MCP server asks every running MarkView, then merges (`markview_windows`).
    static let fanOutTools: Set<String> = ["markview_windows"]

    /// How the app's reply starts when no window has the agent's folder (another MarkView may have it).
    static let noWindowPrefix = "No MarkView window has the folder"
    /// How a control tool's reply starts when no window matches the `window` it was given.
    static let noWindowMatchPrefix = "No MarkView window matches"

    /// Whether a reply says this MarkView has no such window, so that another running MarkView may.
    static func isNoWindow(_ text: String) -> Bool {
        text.hasPrefix(noWindowPrefix) || text.hasPrefix(noWindowMatchPrefix)
    }

    /// Control sockets of MarkView processes that are running, newest process first.
    static func runningAppSockets() -> [String] {
        let folder = socketFolder
        let pids = ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).compactMap { name -> Int32? in
            guard name.hasPrefix("mv-browser-"), name.hasSuffix(".sock") else { return nil }
            return Int32(name.dropFirst("mv-browser-".count).dropLast(".sock".count))
        }.filter { kill($0, 0) == 0 || errno == EPERM }
        return pids.sorted(by: >).map(socketPath(forApp:))
    }

    /// This process's parent, grandparent… up to launchd.
    static func ancestorPIDs() -> [Int32] {
        ancestorPIDs(startingAt: getppid())
    }

    /// Walks parent process IDs starting from `startPID` up to launchd (`AR-40`).
    static func ancestorPIDs(startingAt startPID: Int32) -> [Int32] {
        var out: [Int32] = []
        var pid = startPID
        while pid > 1, out.count < 32 {
            out.append(pid)
            var info = kinfo_proc()
            var size = MemoryLayout<kinfo_proc>.stride
            var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
            guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { break }
            pid = info.kp_eproc.e_ppid
        }
        return out
    }

    // MARK: - Socket client

    /// Send one request line to the app and read its reply line; `timeout` in seconds, 0 waits without a limit.
    static func request(socket path: String, payload: [String: Any], timeout: Int = 120, onOpen: (Int32?) -> Void = { _ in }) -> Reply {
        var outbound = payload
        if outbound["token"] == nil, let token = PrivateSocket.readToken(forSocket: path) {
            outbound["token"] = token
        }
        guard let body = try? JSONSerialization.data(withJSONObject: outbound) else { return .error("Bad request") }
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return .error("Cannot create a socket") }
        defer { close(fd) }
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        var wait = timeval(tv_sec: timeout, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        guard var address = PrivateSocket.address(path) else { return .error("Socket path too long") }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else {
            return .error("MarkView is not reachable (is the window that started this terminal still open?)")
        }
        onOpen(fd)
        defer { onOpen(nil) }
        guard writeAll(fd, body + Data("\n".utf8)) else { return .error("Could not send the request to MarkView") }
        guard let line = readLine(fd), let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              let reply = Reply(json: object) else { return .error("MarkView did not answer in time") }
        return reply
    }

    static func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { raw -> Bool in
            // An empty buffer has no address, and there is nothing to write.
            guard let base = raw.baseAddress else { return true }
            var offset = 0
            while offset < raw.count {
                let written = write(fd, base + offset, raw.count - offset)
                if written <= 0 { return false }
                offset += written
            }
            return true
        }
    }

    /// Bytes up to the first newline (at most 32 MB: screenshots are large); nil on error or timeout.
    static func readLine(_ fd: Int32) -> Data? {
        var out = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while out.count < 32_000_000 {
            let count = read(fd, &buffer, buffer.count)
            if count <= 0 { return out.isEmpty ? nil : out }
            if let newline = buffer[0..<count].firstIndex(of: 10) {
                out.append(contentsOf: buffer[0..<newline])
                return out
            }
            out.append(contentsOf: buffer[0..<count])
        }
        return nil
    }
}
