import Foundation

/// The stdio side of an MCP server of this binary while a tool waits for the person (`BrowserAgentTools.waitingTools`): such a call runs
/// on a thread of its own, so that notes, pings and other calls of the assistant are answered meanwhile, and a call the assistant
/// cancels hangs up on the app, which then takes the question back.
// unchecked Sendable: the open sockets are read and written, and stdout is written, under `lock`.
final class AgentToolRelay: @unchecked Sendable {
    /// One message and what it is answered with.
    // unchecked Sendable: JSON values read from one line, never changed after.
    struct Job: @unchecked Sendable {
        let message: [String: Any]
        let profile: BrowserAgentTools.MCPProfile
        let location: BrowserAgentTools.AppLocation
    }

    private let lock = NSLock()
    private var sockets: [String: Int32] = [:]

    func serve(_ job: Job) {
        guard Self.waits(job.message) else { return answer(job) }
        let thread = Thread { self.answer(job) }
        thread.name = "MarkView waiting tool"
        thread.start()
    }

    /// Hangs up the call that `message` cancels; false when it is no cancellation.
    func cancelled(by message: [String: Any]) -> Bool {
        guard message["method"] as? String == "notifications/cancelled" else { return false }
        if let id = (message["params"] as? [String: Any])?["requestId"] {
            // Under the lock, so the descriptor cannot be closed and given to another file in between.
            lock.withLock { if let socket = sockets["\(id)"] { shutdown(socket, SHUT_RDWR) } }
        }
        return true
    }

    private static func waits(_ message: [String: Any]) -> Bool {
        guard message["method"] as? String == "tools/call",
              let tool = (message["params"] as? [String: Any])?["name"] as? String else { return false }
        return BrowserAgentTools.waitingTools.contains(tool)
    }

    private func answer(_ job: Job) {
        let key = job.message["id"].map { "\($0)" } ?? ""
        let answer = BrowserAgentTools.handle(job.message, available: !job.location.socket.isEmpty, profile: job.profile) { tool, args in
            BrowserAgentTools.forward(tool, args, to: job.location) { socket in
                self.lock.withLock { self.sockets[key] = socket }
            }
        }
        guard let answer, let line = try? JSONSerialization.data(withJSONObject: answer) else { return }
        lock.withLock { FileHandle.standardOutput.write(line + Data("\n".utf8)) }
    }
}
