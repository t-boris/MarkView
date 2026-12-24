import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The login shell on its pseudo-terminal: starting it, following it and letting it go.
extension TerminalSession {
    // MARK: - Process

    /// Start the user's login shell in `directory` on a new PTY.
    func start() {
        if let connection { start(connection); return }
        guard masterFD < 0, claimOperationStart() else { return }
        exitCode = nil
        startupSent = false
        startupSentAt = nil
        lastOutputAt = nil
        switch forkShell() {
        case .success(let child):
            attach(pid: child.pid, master: child.master)
        case .failure(let failure):
            deliver(Data("\r\nCould not start a process: \(failure.reason)\r\n".utf8))
            launchFailureSubject.send(failure.reason)
        }
    }

    private func start(_ connection: TerminalConnection) {
        guard !isRunning else { flush(); return }
        exitCode = nil; isRunning = true; startedAt = Date()
        connectionEventsActive = true
        connection.resize(cols: Int(size.ws_col), rows: Int(size.ws_row))
        connection.start()
    }

    /// A project operation runs once per session; false when it has already run.
    private func claimOperationStart() -> Bool {
        guard operationCommand != nil else { return true }
        guard !operationStartedOnce else { return false }
        operationStartedOnce = true
        return true
    }

    /// The environment of the shell: MarkView's own, without what would change how programs behave in this terminal.
    private func shellEnvironment(shell: String) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        // Markers of a Claude Code session MarkView may have been launched from: inherited,
        // they make claude in this terminal act as that session's child (no transcripts).
        // The login shell sets the user's own CLAUDE_CODE_* settings again from its rc files.
        for key in environment.keys where key == "CLAUDECODE" || key.hasPrefix("CLAUDE_CODE_") {
            environment[key] = nil
        }
        // Color switches of the tool shell MarkView may have been launched from (Claude Code sets
        // NO_COLOR=1): inherited, every CLI in this color terminal prints black and white.
        // A user's own setting comes back from their rc files.
        environment["NO_COLOR"] = nil
        environment["FORCE_COLOR"] = nil
        // Claude Code in these terminals always keeps its session transcripts (resume, history).
        environment["CLAUDE_CODE_FORCE_SESSION_PERSISTENCE"] = "1"
        environment["TERM"] = "xterm-256color"
        environment["COLORTERM"] = "truecolor"
        environment["TERM_PROGRAM"] = "MarkView"
        if environment["LANG"] == nil { environment["LANG"] = "en_US.UTF-8" }
        if links != nil {
            environment.merge(TerminalBrowserBridge.environment(for: self, shell: shell, inherited: environment)) { $1 }
        }
        return environment
    }

    private struct LaunchFailure: Error {
        let reason: String
    }

    /// Forks the login shell on a new PTY and returns in the parent.
    private func forkShell() -> Result<(pid: pid_t, master: Int32), LaunchFailure> {
        let shell = ProcessInfo.processInfo.environment["SHELL"].flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/zsh"
        let environment = shellEnvironment(shell: shell)
        // Everything the child needs is prepared before fork: after fork only
        // async-signal-safe calls (close, chdir, execve, _exit) are allowed.
        let argv: [UnsafeMutablePointer<CChar>?] = operationCommand.map {
            [strdup(shell), strdup("-l"), strdup("-c"), strdup($0), nil]
        } ?? [strdup(shell), strdup("-l"), nil]
        let envp: [UnsafeMutablePointer<CChar>?] = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        let directoryCopy = strdup(directory.path)
        let shellCopy = strdup(shell)
        defer {
            argv.forEach { free($0) }
            envp.forEach { free($0) }
            free(directoryCopy)
            free(shellCopy)
        }
        guard let directoryPath = directoryCopy, let shellPath = shellCopy else {
            return .failure(LaunchFailure(reason: String(cString: strerror(errno))))
        }
        var master: Int32 = -1
        var windowSize = size
        let descriptorLimit = getdtablesize()
        let pid = forkpty(&master, nil, nil, &windowSize)
        if pid == 0 {
            TerminalChildProcess.closeInheritedDescriptors(upTo: descriptorLimit)
            guard chdir(directoryPath) == 0 else { _exit(126) }
            _ = execve(shellPath, argv, envp)
            _exit(127)
        }
        guard pid > 0 else { return .failure(LaunchFailure(reason: String(cString: strerror(errno)))) }
        return .success((pid, master))
    }

    /// Takes over a started shell: writes to its PTY, reads its output and waits for its exit.
    private func attach(pid: pid_t, master: Int32) {
        masterFD = master
        childPID = pid
        isRunning = true
        startedAt = Date()
        _ = fcntl(master, F_SETFL, fcntl(master, F_GETFL) | O_NONBLOCK)
        input = PTYWriter(fd: master)

        let read = DispatchSource.makeReadSource(fileDescriptor: master, queue: .global(qos: .userInitiated))
        read.setEventHandler { [weak self] in
            var buffer = [UInt8](repeating: 0, count: 65536)
            let count = Darwin.read(master, &buffer, buffer.count)
            guard count > 0 else { return }
            let data = Data(buffer[0..<count])
            Task { @MainActor in self?.deliver(data) }
        }
        read.resume()
        readSource = read

        let exit = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        exit.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.childPID == pid else { return }
                var status: Int32 = 0
                guard waitpid(pid, &status, 0) == pid else { return }
                self.processExited(status: status)
            }
        }
        exit.resume()
        exitSource = exit
    }

    private func processExited(status: Int32) {
        // The exit event can precede the last PTY read event. Drain it before closing.
        if masterFD >= 0 {
            var buffer = [UInt8](repeating: 0, count: 65536)
            while true {
                let count = Darwin.read(masterFD, &buffer, buffer.count)
                if count <= 0 { break }
                deliver(Data(buffer[0..<count]))
            }
        }
        releasePTY()
        AssistantQuestions.shared.askerEnded(askerID, reason: "The terminal was closed")
        childPID = 0
        isRunning = false
        exitCode = (status & 0x7f) == 0 ? (status >> 8) & 0xff : 128 + (status & 0x7f)
        exitMarkerPending = exitCode ?? 127
        flush()
        finishOutputDisplayIfReady()
        exitSubject.send(exitCode ?? 127)
    }

    /// Signal the whole foreground operation group, including non-detached children.
    func signalProcessGroup(_ signal: Int32) {
        guard operationCommand != nil, childPID > 0 else { return }
        let foreground = masterFD >= 0 ? tcgetpgrp(masterFD) : 0
        if foreground > 0 && foreground != childPID { _ = kill(-foreground, signal) }
        _ = kill(-childPID, signal)
        _ = kill(childPID, signal)
    }

    /// Stops watching the PTY and closes its master once the read source and the write source have let go of it.
    /// Cancelling a dispatch source is asynchronous; closing a descriptor that a source still watches is an error in
    /// libdispatch that can end the app (BUG-147).
    func releasePTY() {
        exitSource?.cancel(); exitSource = nil
        let master = masterFD
        masterFD = -1
        let released = DispatchGroup()
        if let readSource {
            released.enter()
            readSource.setCancelHandler { released.leave() }
            readSource.cancel()
        }
        readSource = nil
        if let input {
            released.enter()
            input.cancel { released.leave() }
        }
        input = nil
        guard master >= 0 else { return }
        released.notify(queue: .global(qos: .utility)) { close(master) }
    }

    func duplicateCockpitPTY() -> (descriptor: Int32, shell: pid_t)? {
        guard masterFD >= 0, childPID > 0 else { return nil }
        let descriptor = dup(masterFD)
        return descriptor >= 0 ? (descriptor, childPID) : nil
    }
}
