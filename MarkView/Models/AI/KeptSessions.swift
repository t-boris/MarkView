import Foundation
import os
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Sessions kept by a run

/// The sessions one-shot runs keep on disk while they run (Codex keeps one so its subagents can load it). Each is written down as a
/// file `<Application Support>/MarkView/assistant-sessions/<tool>/<id>` holding the pid of the MarkView that runs it, and deleted with
/// the CLI's own command when the run ends. A MarkView that quit without ending its runs (a crash) leaves files whose process is
/// gone; the next launch deletes those sessions (`deleteLeftovers`).
enum KeptSessions {
    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MarkView/assistant-sessions", isDirectory: true)
    }

    /// An id as CLIs write them (a UUID): never a path.
    static func valid(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 64 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }

    static func open(_ id: String, tool: CLITool) {
        do {
            try AtomicFile.write(String(getpid()), to: file(id, tool: tool))
        } catch {
            AppLog.app.error("[KeptSessions] cannot note session of \(tool.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Deletes session `id` with the CLI's own command; the note goes once the session is no longer stored.
    static func delete(_ id: String, tool: CLITool, executable: String) async {
        guard let completion = tool.provider.completion, let arguments = completion.deleteSessionArguments(id) else { return }
        let result = await Subprocess.run(SubprocessSpec(
            executable: executable, arguments: arguments, cwd: URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true),
            timeout: 30
        ).with { $0.environment = ["PATH": CLIToolLocator.subprocessPath(toolPath: executable)] })
        if result.succeeded || !completion.storesSession(id) {
            removeNote(id, tool: tool)
        } else {
            AppLog.app.error("[KeptSessions] \(tool.rawValue, privacy: .public) kept its session after the delete (exit \(result.exitCode, privacy: .public))")
        }
    }

    /// Deletes the sessions noted by a MarkView whose process is gone.
    static func deleteLeftovers() async {
        let fm = FileManager.default
        for toolFolder in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            guard let tool = CLITool(rawValue: toolFolder.lastPathComponent) else { continue }
            for note in (try? fm.contentsOfDirectory(at: toolFolder, includingPropertiesForKeys: nil)) ?? [] {
                let id = note.lastPathComponent
                guard valid(id), let pid = (try? String(contentsOf: note, encoding: .utf8)).flatMap({ Int32($0) }),
                      !running(pid) else { continue }
                guard let executable = CLIToolLocator.resolve(tool) else { continue }
                // The session's logs go with it: what its subagents used is read into the usage ledger first.
                let noted = (try? note.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                await SessionUsageIntake.shared.readNow(since: noted)
                await delete(id, tool: tool, executable: executable)
            }
        }
    }

    /// A note that stays makes the next launch ask for the delete again.
    private static func removeNote(_ id: String, tool: CLITool) {
        do {
            try FileManager.default.removeItem(at: file(id, tool: tool))
        } catch {
            AppLog.app.error("[KeptSessions] cannot remove the note of \(tool.rawValue, privacy: .public): \(error.localizedDescription, privacy: .private)")
        }
    }

    private static func file(_ id: String, tool: CLITool) -> URL {
        folder.appendingPathComponent(tool.rawValue, isDirectory: true).appendingPathComponent(id)
    }

    /// The process exists (`EPERM`: it does, under another user).
    private static func running(_ pid: Int32) -> Bool {
        pid > 0 && (kill(pid, 0) == 0 || errno == EPERM)
    }
}

/// The session one run keeps: noted when the CLI names it, deleted when the run ends.
struct RunSession: Sendable {
    let tool: CLITool
    let executable: String
    /// The call the run is of: it is told which session holds what its subagents use.
    let record: AssistantCallRecord
    private let began = Date()
    private let id = OSAllocatedUnfairLock<String?>(initialState: nil)

    init(tool: CLITool, executable: String, record: AssistantCallRecord) {
        self.tool = tool
        self.executable = executable
        self.record = record
    }

    func opened(_ reported: String) {
        guard KeptSessions.valid(reported) else { return }
        id.withLock { $0 = reported }
        KeptSessions.open(reported, tool: tool)
        record.keeps(session: reported)
    }

    /// The session's logs go with it, so what they hold is read into the usage ledger first. The delete runs to its end also
    /// when the run was cancelled: a detached task does not inherit the cancellation, and the run waits for it in place.
    func delete() async {
        guard let noted = id.withLock({ $0 }) else { return }
        await SessionUsageIntake.shared.readNow(since: began)
        await Task.detached { [tool, executable] in await KeptSessions.delete(noted, tool: tool, executable: executable) }.value
    }
}
