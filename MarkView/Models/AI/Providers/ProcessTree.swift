import Foundation

enum ProcessTree {
    static func parent(of pid: pid_t) -> pid_t? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }

    static func isAlive(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 || errno == EPERM }

    /// When process `pid` began; nil for one that is gone. A process number is given again later: this tells two apart.
    static func started(_ pid: pid_t) -> Date? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0, info.kp_proc.p_pid == pid else { return nil }
        let began = info.kp_proc.p_starttime
        return Date(timeIntervalSince1970: TimeInterval(began.tv_sec) + TimeInterval(began.tv_usec) / 1_000_000)
    }

    /// `pid` and the processes below it, a few levels deep (the shell, the CLI's wrapper, the CLI and its helpers).
    static func family(of pid: pid_t) -> [pid_t] {
        var found = [pid], level = [pid]
        for _ in 0..<6 where !level.isEmpty {
            level = level.flatMap(children(of:))
            found += level
        }
        return found
    }

    static func children(of pid: pid_t) -> [pid_t] {
        var pids = [pid_t](repeating: 0, count: 512)
        let count = proc_listchildpids(pid, &pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        return count > 0 ? pids.prefix(Int(count)).filter { $0 > 0 } : []
    }

    /// The files and folders below `folder` that `pid` or a process below it has open, as paths relative to `folder`.
    static func openPaths(below folder: URL, by pid: pid_t) -> Set<String> {
        openPaths(below: folder, byAnyOf: family(of: pid))
    }

    /// The files and folders below `folder` that process `pid` itself has open, as paths relative to `folder`.
    static func openPaths(below folder: URL, byProcess pid: pid_t) -> Set<String> {
        openPaths(below: folder, byAnyOf: [pid])
    }

    private static func openPaths(below folder: URL, byAnyOf pids: [pid_t]) -> Set<String> {
        // The kernel names files by their physical path (/private/var/..., not /var/...).
        guard let resolved = realpath(folder.path, nil) else { return [] }
        let prefix = String(cString: resolved) + "/"
        free(resolved)
        return Set(pids.flatMap(openPaths(of:)).filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) })
    }

    /// The paths of the files and folders `pid` has open (empty for a process of another user or one that ended).
    private static func openPaths(of pid: pid_t) -> [String] {
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride + 16)
        let filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * stride))
        guard filled > 0 else { return [] }
        var paths: [String] = []
        for fd in fds.prefix(Int(filled) / stride) where fd.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
            var info = vnode_fdinfowithpath()
            let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, size) == size else { continue }
            let path = withUnsafeBytes(of: &info.pvip.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if !path.isEmpty { paths.append(path) }
        }
        return paths
    }

    /// `pid` is `ancestor` or runs below it (a few levels: the shell, the CLI's wrapper, the CLI).
    static func isDescendant(_ pid: pid_t, of ancestor: pid_t) -> Bool {
        var current = pid
        for _ in 0..<10 {
            if current == ancestor { return true }
            guard let next = parent(of: current), next > 1, next != current else { return false }
            current = next
        }
        return false
    }
}
