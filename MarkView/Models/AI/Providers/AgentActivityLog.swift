import Foundation

/// Finds and reads the log of the session running in a folder.
enum AgentActivityLog {
    /// Claude Code names a project's log folder after its path with every other character as "-".
    static func claudeFolderName(for directory: URL) -> String {
        String(directory.path.map { $0.isLetter || $0.isNumber ? $0 : "-" })
    }

    /// The folder as typed and with symlinks resolved ("/tmp" is "/private/tmp"): the CLI names its
    /// log folder after the path it was started in. (`standardizedFileURL` would drop "/private".)
    private static func spellings(_ directory: URL) -> [URL] {
        let resolved = directory.resolvingSymlinksInPath()
        return resolved.path == directory.path ? [directory] : [directory, resolved]
    }

    static func newestClaudeLog(for directory: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL? {
        let folders = spellings(directory).map {
            home.appendingPathComponent(".claude/projects").appendingPathComponent(claudeFolderName(for: $0))
        }
        return newest(in: folders, matching: { _ in true })
    }

    /// The log of the Claude Code running under terminal shell `shellPID`: the CLI writes
    /// `~/.claude/sessions/<pid>.json` ({pid, sessionId, cwd}), so tabs of one folder do not mix up.
    static func claudeLog(shell shellPID: pid_t, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL? {
        guard shellPID > 0 else { return nil }
        let folder = home.appendingPathComponent(".claude/sessions")
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for url in files where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let pid = (object["pid"] as? NSNumber)?.int32Value, let id = object["sessionId"] as? String,
                  let cwd = object["cwd"] as? String, ProcessTree.isDescendant(pid, of: shellPID) else { continue }
            for spelling in spellings(URL(fileURLWithPath: cwd)) {
                let log = home.appendingPathComponent(".claude/projects").appendingPathComponent(claudeFolderName(for: spelling))
                    .appendingPathComponent(id + ".jsonl")
                if FileManager.default.fileExists(atPath: log.path) { return log }
            }
        }
        return nil
    }

    /// The live Cline CLI session of a terminal: its messages file and state. By process when the
    /// row's pid runs under the shell, else the newest live session of the folder.
    static func clineSession(directory: URL, shell shellPID: pid_t,
                             home: URL = FileManager.default.homeDirectoryForCurrentUser) -> (messages: URL, status: String)? {
        let db = home.appendingPathComponent(".cline/data/db/sessions.db").path
        let paths = Set(spellings(directory).map(\.path))
        let rows = SQLiteRead.rows(db, "SELECT pid, status, cwd, messages_path FROM sessions WHERE ended_at IS NULL AND is_subagent = 0 ORDER BY updated_at DESC LIMIT 20", columns: 4)
        func make(_ row: [String]) -> (URL, String)? { row[3].isEmpty ? nil : (URL(fileURLWithPath: row[3]), row[1]) }
        if let row = rows.first(where: { Int32($0[0]).map { ProcessTree.isDescendant($0, of: shellPID) } ?? false }) { return make(row) }
        return rows.first { paths.contains(URL(fileURLWithPath: $0[2]).path) && Int32($0[0]).map(ProcessTree.isAlive) ?? false }.flatMap(make)
    }

    /// The last finished Copilot turn in a folder.
    static func copilotTurn(directory: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> (user: String?, response: String?)? {
        let db = home.appendingPathComponent(".copilot/session-store.db").path
        for spelling in spellings(directory) {
            let rows = SQLiteRead.rows(db, "SELECT t.user_message, t.assistant_response FROM turns t JOIN sessions s ON s.id = t.session_id WHERE s.cwd = ?1 ORDER BY t.id DESC LIMIT 1",
                                       args: [spelling.path], columns: 2)
            if let row = rows.first { return (row[0].isEmpty ? nil : row[0], row[1].isEmpty ? nil : row[1]) }
        }
        return nil
    }

    /// One Antigravity conversation by its id.
    static func antigravityConversation(id: String, home: URL = FileManager.default.homeDirectoryForCurrentUser)
        -> (title: String?, preview: String?, status: String)? {
        let db = home.appendingPathComponent(".gemini/antigravity-cli/conversation_summaries.db").path
        let rows = SQLiteRead.rows(db, "SELECT title, preview, status FROM conversation_summaries WHERE conversation_id = ?1",
                                   args: [id], columns: 3)
        return rows.first.map { ($0[0].isEmpty ? nil : $0[0], $0[1].isEmpty ? nil : $0[1], $0[2]) }
    }

    /// The newest top-level Antigravity conversation whose workspace is this folder.
    static func antigravityConversation(directory: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser)
        -> (title: String?, preview: String?, status: String)? {
        let db = home.appendingPathComponent(".gemini/antigravity-cli/conversation_summaries.db").path
        for spelling in spellings(directory) {
            var uri = spelling.absoluteString
            if uri.hasSuffix("/") { uri.removeLast() }
            let rows = SQLiteRead.rows(db, "SELECT title, preview, status FROM conversation_summaries WHERE workspace_uris LIKE ?1 AND parent_conversation_id = '' ORDER BY last_modified_time DESC LIMIT 1",
                                       args: ["%\"" + uri + "\"%"], columns: 3)
            if let row = rows.first { return (row[0].isEmpty ? nil : row[0], row[1].isEmpty ? nil : row[1], row[2]) }
        }
        return nil
    }

    /// The newest Codex rollout from the last two days whose first line names this folder, leaving out the rollouts of one-shot
    /// runs (`codex exec` and its subagents), which are not the terminal's session.
    static func newestCodexLog(for directory: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser,
                               now: Date = Date()) -> URL? {
        let root = home.appendingPathComponent(".codex/sessions")
        let calendar = Calendar.current
        let folders = (0..<2).compactMap { offset -> URL? in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: now) else { return nil }
            let c = calendar.dateComponents([.year, .month, .day], from: day)
            return root.appendingPathComponent(String(format: "%04d/%02d/%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0))
        }
        let paths = Set(spellings(directory).map(\.path))
        return newest(in: folders, matching: { url in
            guard let first = firstLine(of: url), let object = try? JSONSerialization.jsonObject(with: first) as? [String: Any],
                  let payload = object["payload"] as? [String: Any], let cwd = payload["cwd"] as? String,
                  !CodexProvider.isOneShotRollout(object) else { return false }
            return paths.contains(URL(fileURLWithPath: cwd).path)
        })
    }

    /// The rollout of the Codex running under terminal shell `shellPID`: the CLI keeps its session's rollout open, so tabs of one
    /// folder do not mix up. Rollouts of its subagents and of one-shot runs it may hold too are not the terminal's session.
    static func codexLog(shell shellPID: pid_t, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL? {
        guard shellPID > 0 else { return nil }
        let sessions = home.appendingPathComponent(".codex/sessions")
        return ownCodexRollout(among: ProcessTree.openPaths(below: sessions, by: shellPID), in: sessions)
    }

    /// The rollout of the session that Codex process `pid` itself holds, in the `sessions` folder of a Codex data directory.
    static func codexLog(process pid: pid_t, sessions: URL) -> URL? {
        guard pid > 0 else { return nil }
        return ownCodexRollout(among: ProcessTree.openPaths(below: sessions, byProcess: pid), in: sessions)
    }

    /// Of the files a Codex has open below `sessions`, the rollout of its own session: the newest that is no subagent's and no
    /// one-shot run's.
    private static func ownCodexRollout(among open: Set<String>, in sessions: URL) -> URL? {
        let own = open.filter { $0.hasSuffix(".jsonl") }.map { sessions.appendingPathComponent($0) }.filter { url in
            guard let first = firstLine(of: url), let meta = try? JSONSerialization.jsonObject(with: first) as? [String: Any] else { return false }
            return !CodexProvider.isOneShotRollout(meta) && !CodexProvider.isSubagentRollout(meta)
        }
        func modified(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        return own.max { modified($0) < modified($1) }
    }

    /// The session a Codex rollout belongs to, as its first line names it.
    static func codexSession(of rollout: URL) -> String? {
        guard let first = firstLine(of: rollout), let meta = try? JSONSerialization.jsonObject(with: first) as? [String: Any] else { return nil }
        return CodexProvider.rolloutSession(meta)
    }

    /// The top-level conversation of the Antigravity running under terminal shell `shellPID`: the CLI keeps the folders of its
    /// conversation and of its subagents' conversations open, and only its own has no parent, so tabs of one folder do not mix up.
    static func antigravityConversationID(shell shellPID: pid_t, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String? {
        guard shellPID > 0 else { return nil }
        let brain = home.appendingPathComponent(".gemini/antigravity-cli/brain")
        let ids = Set(ProcessTree.openPaths(below: brain, by: shellPID).compactMap { path -> String? in
            let id = String(path.prefix { $0 != "/" })
            return UUID(uuidString: id) == nil ? nil : id
        }).sorted()
        guard !ids.isEmpty else { return nil }
        let db = home.appendingPathComponent(".gemini/antigravity-cli/conversation_summaries.db").path
        let list = ids.indices.map { "?\($0 + 1)" }.joined(separator: ", ")
        return SQLiteRead.rows(db, "SELECT conversation_id FROM conversation_summaries WHERE parent_conversation_id = '' AND conversation_id IN (\(list)) ORDER BY last_modified_time DESC LIMIT 1",
                               args: ids, columns: 1).first?.first
    }

    /// The transcript of an Antigravity conversation: one JSON line per step, the model's steps naming the model.
    static func antigravityTranscript(_ id: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent(".gemini/antigravity-cli/brain").appendingPathComponent(id)
            .appendingPathComponent(".system_generated/logs/transcript.jsonl")
    }

    private static func newest(in folders: [URL], matching accept: (URL) -> Bool) -> URL? {
        var files: [(URL, Date)] = []
        for folder in folders {
            guard let urls = try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) else { continue }
            for url in urls where url.pathExtension == "jsonl" {
                if let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
                    files.append((url, date))
                }
            }
        }
        return files.sorted { $0.1 > $1.1 }.prefix(6).first { accept($0.0) }?.0
    }

    /// The last complete lines of a log (at most `bytes` from its end).
    static func tail(of url: URL, bytes: Int = 256 * 1024) -> [Data] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let start = size > UInt64(bytes) ? size - UInt64(bytes) : 0
        guard (try? handle.seek(toOffset: start)) != nil, let data = try? handle.readToEnd() else { return [] }
        var lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true).map { Data($0) }
        if start > 0, !lines.isEmpty { lines.removeFirst() }
        return lines
    }

    private static func firstLine(of url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 64 * 1024) else { return nil }
        return data.split(separator: UInt8(ascii: "\n"), maxSplits: 1).first.map { Data($0) }
    }
}
