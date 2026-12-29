import Foundation

extension WebAppPreview {
    // MARK: - Terminal output

    /// The first address of this machine in a development server's output
    /// ("Local:   http://localhost:5173/"); terminal colour codes are ignored and 0.0.0.0
    /// becomes localhost.
    static func firstLocalURL(in output: String) -> URL? {
        // Some servers report an ephemeral port as a complete JSON readiness line rather than a URL.
        for line in output.components(separatedBy: .newlines) where line.hasPrefix("{") && line.hasSuffix("}") {
            guard let data = line.data(using: .utf8), data.count <= 16_384,
                  let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  object["ready"] as? Bool == true, let port = object["port"] as? Int,
                  (1...65535).contains(port) else { continue }
            return URL(string: "http://127.0.0.1:\(port)/")
        }
        let plain = output.replacingOccurrences(of: #"\x{1B}\[[0-9;?]*[ -/]*[@-~]"#, with: "", options: .regularExpression)
        let pattern = #"https?://(?:localhost|127\.0\.0\.1|0\.0\.0\.0|\[::1?\])(?::\d{2,5})?(?:/[^\s'"<>)\]]*)?"#
        guard let range = plain.range(of: pattern, options: .regularExpression) else { return nil }
        var text = String(plain[range])
        while let last = text.last, ".,;:".contains(last) { text.removeLast() }
        text = text.replacingOccurrences(of: "://0.0.0.0", with: "://localhost")
            .replacingOccurrences(of: "://[::]", with: "://localhost")
        return URL(string: text)
    }

    // MARK: - Probing

    /// The first of `ports` that accepts a TCP connection on this Mac, in the given order (BUG-076). It tells that a server is
    /// listening without an HTTP request, so a server-rendered page is not rendered (and its data calls are not made) just to
    /// learn that the server is up; `firstAnswering` needs the page's whole body within its timeout.
    static func firstListening(_ ports: [Int], timeout: TimeInterval = 0.5) async -> URL? {
        for port in ports where await isListening(port, timeout: timeout) {
            return URL(string: "http://localhost:\(port)/")
        }
        return nil
    }

    /// Whether something accepts a TCP connection on `port` of the loopback interface, IPv4 or IPv6.
    static func isListening(_ port: Int, timeout: TimeInterval = 0.5) async -> Bool {
        guard (1...65_535).contains(port) else { return false }
        return await Task.detached {
            connects(port: port, family: AF_INET, timeout: timeout) || connects(port: port, family: AF_INET6, timeout: timeout)
        }.value
    }

    /// A non-blocking connect, bounded by `timeout`; the socket is closed again at once.
    private static func connects(port: Int, family: Int32, timeout: TimeInterval) -> Bool {
        let socketFD = socket(family, SOCK_STREAM, IPPROTO_TCP)
        guard socketFD >= 0 else { return false }
        defer { close(socketFD) }
        var on: Int32 = 1
        setsockopt(socketFD, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(socketFD, F_SETFL, fcntl(socketFD, F_GETFL, 0) | O_NONBLOCK)
        let result: Int32
        if family == AF_INET {
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = in_port_t(UInt16(port).bigEndian)
            address.sin_addr = in_addr(s_addr: in_addr_t(UInt32(0x7F00_0001).bigEndian))
            result = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(socketFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
            }
        } else {
            var address = sockaddr_in6()
            address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            address.sin6_family = sa_family_t(AF_INET6)
            address.sin6_port = in_port_t(UInt16(port).bigEndian)
            address.sin6_addr = in6addr_loopback
            result = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(socketFD, $0, socklen_t(MemoryLayout<sockaddr_in6>.size)) }
            }
        }
        if result == 0 { return true }
        guard errno == EINPROGRESS else { return false }
        var poller = pollfd(fd: socketFD, events: Int16(POLLOUT), revents: 0)
        guard poll(&poller, 1, Int32(max(1, timeout * 1_000))) == 1 else { return false }
        var failure: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(socketFD, SOL_SOCKET, SO_ERROR, &failure, &length) == 0 else { return false }
        return failure == 0
    }

    /// The first of `ports` where an HTTP server answers on localhost, in the given order.
    static func firstAnswering(_ ports: [Int], timeout: TimeInterval = 0.8) async -> URL? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let answers = await withTaskGroup(of: (Int, Bool).self) { group in
            for port in ports {
                group.addTask { await (port, isAnswering(port, in: session)) }
            }
            var answering = Set<Int>()
            for await (port, ok) in group where ok { answering.insert(port) }
            return answering
        }
        return ports.first(where: answers.contains).flatMap { URL(string: "http://localhost:\($0)/") }
    }

    /// Whether a GET of the root page of `port` on localhost gets an HTTP answer.
    private static func isAnswering(_ port: Int, in session: URLSession) async -> Bool {
        guard let url = URL(string: "http://localhost:\(port)/") else { return false }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("MarkView preview probe", forHTTPHeaderField: "User-Agent")
        let response = try? await session.data(for: request).1
        return response is HTTPURLResponse
    }

    // MARK: - Whose server

    /// A process that listens on a TCP port of this Mac: its name and its working folder.
    struct Listener: Equatable {
        let name: String
        let folder: String

        /// "node in ~/github.com/apartment-tracker", the way a message names another project's server.
        var description: String {
            let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
            let shown = folder.hasPrefix(home + "/") ? "~" + folder.dropFirst(home.count) : folder
            return "\(name) in \(shown)"
        }
    }

    /// When another project's server holds the port `target` expects, a free port for this project's own server and who holds
    /// the expected one (BUG-156). The server gets it in PORT, which Next, Remix, Create React App and Express servers read, and
    /// in place of the port the project declares (`WebAppTarget.expecting`), so two projects never answer on the same localhost
    /// port: `next dev` would otherwise take the same port on IPv6 beside a server on 127.0.0.1, and "localhost" would reach the
    /// newer one from both windows. Nil when the port is free or its own.
    static func portBesideOtherServer(for target: WebAppTarget, root: URL) async -> (port: Int, other: String)? {
        guard target.reuseRunningServer, let expected = target.ports.first,
              let other = await otherServer(on: expected, root: root), let free = await freePort(after: expected) else { return nil }
        return (free, other)
    }

    /// Who else listens on `port`: a process that was not started from `root` or a folder inside it, or nil when only the
    /// project's own server or nothing listens there (BUG-156). "another process" stands for one that cannot be read.
    static func otherServer(on port: Int, root: URL) async -> String? {
        guard await isListening(port) else { return nil }
        let folder = folderPath(root)
        return await Task.detached {
            let here = listeners(ports: [port])[port, default: []]
            if let other = here.first(where: { !inside($0.folder, folder) }) { return other.description }
            return here.isEmpty ? "another process" : nil
        }.value
    }

    /// The first port after `port` that a server can take: where the project's own server is started when another project's
    /// server holds the port it expects (BUG-156).
    static func freePort(after port: Int) async -> Int? {
        guard port < 65_535 else { return nil }
        return await Task.detached { ((port + 1)...min(port + 100, 65_535)).first(where: canBind) }.value
    }

    /// Whether a server could take `port` on any address now. The system answers it: the port is bound on every address, for
    /// IPv6 and IPv4, and let go at once. That nobody answers on a port does not tell it (BUG-189): a socket that is bound and
    /// does not listen yet, as a server that is still starting, holds the port and refuses the connection. The address is not
    /// marked for reuse, so a port that only a server which marks its own could take is passed over too.
    static func canBind(_ port: Int) -> Bool {
        guard (1...65_535).contains(port) else { return false }
        return binds(port, family: AF_INET6) && binds(port, family: AF_INET)
    }

    /// Binds `port` on the wildcard address of `family` and closes the socket; the IPv6 socket takes IPv4 with it, the way a
    /// development server's does. A family this Mac has no sockets for refuses nothing.
    private static func binds(_ port: Int, family: Int32) -> Bool {
        let socketFD = socket(family, SOCK_STREAM, IPPROTO_TCP)
        guard socketFD >= 0 else { return errno == EAFNOSUPPORT }
        defer { close(socketFD) }
        if family == AF_INET6 {
            var off: Int32 = 0
            setsockopt(socketFD, IPPROTO_IPV6, IPV6_V6ONLY, &off, socklen_t(MemoryLayout<Int32>.size))
            var address = sockaddr_in6()
            address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            address.sin6_family = sa_family_t(AF_INET6)
            address.sin6_port = in_port_t(UInt16(port).bigEndian)
            address.sin6_addr = in6addr_any
            return withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(socketFD, $0, socklen_t(MemoryLayout<sockaddr_in6>.size)) }
            } == 0
        }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(UInt16(port).bigEndian)
        address.sin_addr = in_addr(s_addr: INADDR_ANY)
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(socketFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        } == 0
    }

    static func folderPath(_ url: URL) -> String { url.resolvingSymlinksInPath().standardizedFileURL.path }

    static func inside(_ path: String, _ folder: String) -> Bool {
        path == folder || path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/")
    }

    /// This user's processes that listen on a TCP port of `ports`, by port. It reads the processes' sockets the way `lsof`
    /// does, without starting it.
    private static func listeners(ports: Set<Int>) -> [Int: [Listener]] {
        let capacity = Int(proc_listallpids(nil, 0)) + 64
        guard capacity > 64 else { return [:] }
        var pids = [pid_t](repeating: 0, count: capacity)
        let count = Int(proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.stride)))
        var found: [Int: [Listener]] = [:]
        for pid in pids.prefix(max(0, min(count, capacity))) where pid > 0 {
            let open = listeningPorts(of: pid).intersection(ports)
            guard !open.isEmpty, let listener = listener(pid) else { continue }
            for port in open { found[port, default: []].append(listener) }
        }
        return found
    }

    /// The TCP ports `pid` listens on; empty for a process this user may not read.
    static func listeningPorts(of pid: pid_t) -> Set<Int> {
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bytes > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(bytes) / stride + 8)
        let filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &descriptors, Int32(descriptors.count * stride))
        guard filled > 0 else { return [] }
        var ports = Set<Int>()
        for descriptor in descriptors.prefix(Int(filled) / stride) where descriptor.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var info = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(pid, descriptor.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size,
                  info.psi.soi_kind == SOCKINFO_TCP, info.psi.soi_proto.pri_tcp.tcpsi_state == TSI_S_LISTEN else { continue }
            let port = UInt16(truncatingIfNeeded: info.psi.soi_proto.pri_tcp.tcpsi_ini.insi_lport)
            ports.insert(Int(UInt16(bigEndian: port)))
        }
        return ports
    }

    /// The name and current directory of `pid`, the directory resolved as the kernel keeps it.
    static func listener(_ pid: pid_t) -> Listener? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        guard !path.isEmpty else { return nil }
        var name = [CChar](repeating: 0, count: 256)
        let length = proc_name(pid, &name, UInt32(name.count))
        let process = length > 0 ? String(decoding: name.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self) : "pid \(pid)"
        return Listener(name: process, folder: URL(fileURLWithPath: path).standardizedFileURL.path)
    }
}
