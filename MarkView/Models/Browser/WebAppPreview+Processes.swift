import Foundation

/// Where a server is, read from the processes themselves (BUG-185): the TCP ports they listen on. A server need not print
/// its address (a start script may hide the output of what it runs), and its port need not be one the project's files
/// name, so neither text is what says that a server is up or where.
extension WebAppPreview {
    /// A process of this user that listens on TCP ports.
    struct ServerProcess: Equatable {
        /// Its working folder, resolved as the kernel keeps it.
        let folder: String
        let ports: Set<Int>
        /// The ports of `ports` that are its runtime's debugger, by the flags it was started with.
        let debugger: Set<Int>
    }

    /// The ports a project's server may be on.
    struct ServerPorts: Equatable {
        /// Listened on by a process the session started: its process group and what descends from it.
        var started: Set<Int> = []
        /// Listened on by a process whose working folder is inside the project.
        var project: Set<Int> = []
        /// The ones of them that are a runtime's debugger, never a page.
        var debugger: Set<Int> = []

        /// What the pages may be on: a port the session's own processes listen on that no debugger holds.
        var pages: [Int] { started.subtracting(debugger).sorted() }
    }

    /// The ports the processes started as `group` (a process group, with everything that descends from its leader) and the
    /// processes working inside `root` listen on. A port another project's process listens on too is in neither set: the
    /// page could reach either server (BUG-156).
    static func serverPorts(root: URL, group: pid_t?) async -> ServerPorts {
        let folder = folderPath(root)
        return await Task.detached { serverPorts(of: listeningProcesses(group: group), folder: folder) }.value
    }

    private static func serverPorts(of found: (started: [ServerProcess], others: [ServerProcess]), folder: String) -> ServerPorts {
        var ports = ServerPorts()
        var foreign = Set<Int>()
        for process in found.started {
            ports.started.formUnion(process.ports)
            ports.debugger.formUnion(process.debugger)
        }
        for process in found.others {
            if inside(process.folder, folder) {
                ports.project.formUnion(process.ports)
                ports.debugger.formUnion(process.debugger)
            } else {
                foreign.formUnion(process.ports)
            }
        }
        ports.started.subtract(foreign)
        ports.project.subtract(foreign)
        return ports
    }

    /// The port of the pages among what listens. In order: a port the project expects, listened on by the session's or the
    /// project's processes; else the only port of the session's own processes that is no debugger, once the same ports
    /// listened at the last look too (`settled`): a runtime opens its other ports before the one of the pages. Nil while
    /// nothing listens or several ports are left: nothing read from the processes chooses between them.
    static func pagePort(of ports: ServerPorts, expected: [Int], settled: Bool) -> Int? {
        let known = ports.started.union(ports.project)
        if let port = expected.first(where: known.contains) { return port }
        let pages = ports.pages
        return settled && pages.count == 1 ? pages[0] : nil
    }

    /// What a server being started listened on at the last look, and when the ports nothing chooses between were asked for a page.
    struct PortWatch {
        var ports = ServerPorts()
        var asked: [Int] = []
        var askedAt = Date.distantPast
    }

    /// How long the ports nothing chooses between are left alone after they were asked for a page.
    static let pageQuestionSeconds: TimeInterval = 10

    /// One look at a server being started as the process group `group`: the port of its pages, or nil while it is not up.
    /// Several ports that nothing of the processes chooses between are asked for a page, the same ports once in
    /// `pageQuestionSeconds`.
    static func pagePort(root: URL, group: pid_t, expected: [Int], watch: inout PortWatch) async -> Int? {
        let ports = await serverPorts(root: root, group: group)
        let settled = ports == watch.ports
        watch.ports = ports
        if let port = pagePort(of: ports, expected: expected, settled: settled) { return port }
        let pages = ports.pages
        guard settled, pages.count > 1, pages != watch.asked || Date().timeIntervalSince(watch.askedAt) >= pageQuestionSeconds else { return nil }
        watch.asked = pages
        let port = await pagePort(answering: pages)
        watch.askedAt = Date()
        return port
    }

    /// The only one of `ports` that answers a request for `/` with a page: HTML or a redirect, not a refusal. Nil when none or several do.
    /// It asks the server for the page, so it is for ports nothing else chooses between.
    static func pagePort(answering ports: [Int], timeout: TimeInterval = 20) async -> Int? {
        let answers = await withTaskGroup(of: (Int, Bool).self) { group in
            for port in ports { group.addTask { await (port, answersWithPage(port, timeout: timeout)) } }
            var found: [Int] = []
            for await (port, page) in group where page { found.append(port) }
            return found
        }
        return answers.count == 1 ? answers[0] : nil
    }

    /// Whether `GET /` on `port` is answered with an HTML page or a redirect. Only the head of the answer is waited for.
    private static func answersWithPage(_ port: Int, timeout: TimeInterval) async -> Bool {
        guard let url = URL(string: "http://localhost:\(port)/") else { return false }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        request.setValue("MarkView preview probe", forHTTPHeaderField: "User-Agent")
        guard let (_, response) = try? await session.bytes(for: request), let answer = response as? HTTPURLResponse else { return false }
        if (300..<400).contains(answer.statusCode) { return true }
        // A page that fails on the server (a build error) is still the page; "not found" is what an API answers for `/`.
        let type = (answer.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        return type.hasPrefix("text/html") && !(400..<500).contains(answer.statusCode)
    }

    /// A redirect is an answer of its own: where it leads is not asked for.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    /// A server of the project that already runs: on a port the project expects (`expected`), else on the only other port a
    /// process working in the project answers with a page on. Such a server was not started by MarkView, so asking it for
    /// its page costs what a visit from a browser costs.
    static func runningServer(expecting expected: [Int], root: URL) async -> URL? {
        let ports = await serverPorts(root: root, group: nil)
        guard !ports.project.isEmpty else { return nil }
        if let port = expected.first(where: ports.project.contains) { return URL(string: "http://localhost:\(port)/") }
        guard let port = await pagePort(answering: ports.project.subtracting(ports.debugger).sorted()) else { return nil }
        return URL(string: "http://localhost:\(port)/")
    }

    // MARK: - Reading the processes

    /// This user's processes that listen on TCP: those of `group` (in the group, or descended from its leader) apart from
    /// the rest. It reads the processes' sockets the way `lsof` does, without starting it.
    private static func listeningProcesses(group: pid_t?) -> (started: [ServerProcess], others: [ServerProcess]) {
        let capacity = Int(proc_listallpids(nil, 0)) + 64
        guard capacity > 64 else { return ([], []) }
        var pids = [pid_t](repeating: 0, count: capacity)
        let count = Int(proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.stride)))
        var parents: [pid_t: pid_t] = [:], groups: [pid_t: pid_t] = [:]
        for pid in pids.prefix(max(0, min(count, capacity))) where pid > 0 {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { continue }
            parents[pid] = pid_t(info.pbi_ppid)
            groups[pid] = pid_t(info.pbi_pgid)
        }
        func isStarted(_ pid: pid_t) -> Bool {
            guard let group, group > 0 else { return false }
            if groups[pid] == group { return true }
            var current = pid
            // A chain of parents is short; the bound keeps a changing table from looping.
            for _ in 0..<64 {
                guard let parent = parents[current], parent > 1 else { return false }
                if parent == group { return true }
                current = parent
            }
            return false
        }
        var started: [ServerProcess] = [], others: [ServerProcess] = []
        for pid in parents.keys.sorted() {
            let ports = listeningPorts(of: pid)
            guard !ports.isEmpty, let listener = listener(pid) else { continue }
            let process = ServerProcess(folder: listener.folder, ports: ports, debugger: debuggerPorts(of: pid).intersection(ports))
            if isStarted(pid) { started.append(process) } else { others.append(process) }
        }
        return (started, others)
    }

    /// The ports `pid` was told to open its debugger on: `--inspect`, `--inspect-brk`, `--inspect-wait` and
    /// `--inspect-port`, as arguments or in `NODE_OPTIONS`, with Node's port 9229 when none is given. Node, Deno and Bun
    /// read the same flags. Empty for a process whose start cannot be read.
    static func debuggerPorts(of pid: pid_t) -> Set<Int> {
        guard let start = startOf(pid) else { return [] }
        let options = start.environment["NODE_OPTIONS"].map { $0.split(whereSeparator: \.isWhitespace).map(String.init) } ?? []
        return debuggerPorts(flags: start.arguments.dropFirst() + options)
    }

    /// The debugger ports a list of command-line flags asks for.
    static func debuggerPorts(flags: some Sequence<String>) -> Set<Int> {
        var ports = Set<Int>()
        for flag in flags {
            let parts = flag.split(separator: "=", maxSplits: 1).map(String.init)
            guard let name = parts.first, ["--inspect", "--inspect-brk", "--inspect-wait", "--inspect-port", "--debug-port"].contains(name) else { continue }
            // `--inspect=9230`, `--inspect=127.0.0.1:9230`, `--inspect=[::1]:9230`: the port alone or after the host. A host
            // alone, or no value, leaves Node's port; port 0 is one the system chooses, so it is not known here.
            let last = parts.count > 1 ? parts[1].split(separator: ":").last.map(String.init) ?? "" : ""
            if let port = Int(last) {
                if (1...65_535).contains(port) { ports.insert(port) }
            } else if name.hasPrefix("--inspect") && name != "--inspect-port" {
                ports.insert(9229)
            }
        }
        return ports
    }

    /// The arguments and the environment `pid` was started with (`KERN_PROCARGS2`); nil for a process this user may not read.
    private static func startOf(_ pid: pid_t) -> (arguments: [String], environment: [String: String])? {
        var name: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &bytes, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        let count = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        // The count of arguments, the path of the program and its padding, then the arguments and the environment, each ended by a zero.
        var index = MemoryLayout<Int32>.size
        while index < size, bytes[index] != 0 { index += 1 }
        while index < size, bytes[index] == 0 { index += 1 }
        var strings: [String] = []
        var start = index
        while index < size {
            if bytes[index] == 0 {
                if index > start { strings.append(String(decoding: bytes[start..<index], as: UTF8.self)) }
                start = index + 1
            }
            index += 1
        }
        guard count >= 0, strings.count >= count else { return nil }
        // A program that renames itself (`next-server`) writes over its arguments, so the environment does not start
        // exactly after them: every string is read as a variable, and an argument has no name before an "=".
        var environment: [String: String] = [:]
        for entry in strings where !entry.hasPrefix("-") {
            guard let equals = entry.firstIndex(of: "=") else { continue }
            environment[String(entry[..<equals])] = String(entry[entry.index(after: equals)...])
        }
        return (Array(strings.prefix(count)), environment)
    }
}
