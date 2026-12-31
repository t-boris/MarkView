import Foundation
import os
import SQLite3

/// The one account of what assistants used: every model call MarkView made, started or found in an assistant's own log is one
/// entry, written once. Every figure the app shows is a sum over entries, so a restart, a second reading of a log or an
/// assistant deleting its logs cannot lower one (Boris, 2026-12-30: "restarts must only accumulate").
///
/// An entry's figures are never rewritten; the same call read again can only raise them (a log line that was still being
/// written). What can change is where a session's entries are shown: the task and the type of work the person or MarkView
/// assigns to the session.
// unchecked Sendable: the connection and what was learnt about it are touched only on `queue`, a serial queue.
public final class UsageLedger: @unchecked Sendable {
    private let url: URL
    private let queue = DispatchQueue(label: "markview.usage-ledger", qos: .utility)
    /// Set on `queue` alone: a read made from inside `together` is on the queue already.
    private let onQueue = DispatchSpecificKey<Bool>()
    private var handle: OpaquePointer?
    private var failure: String?

    /// A ledger kept in the file at `url`; the file and its folder are made when the first entry is written or read.
    public init(url: URL) {
        self.url = url
        queue.setSpecific(key: onQueue, value: true)
    }

    deinit {
        if let handle { sqlite3_close(handle) }
    }

    /// Why the ledger cannot be used (a file of a newer MarkView, a folder that cannot be written); nil while it works.
    public var problem: String? {
        queue.sync {
            _ = database()
            return failure
        }
    }

    /// Posted after a write that changed an entry or what is known about a session, with the ledger as its object, on the
    /// ledger's own queue: a figure made from the ledger before it may be out of date. A write that only notes how far a log
    /// was read changes no figure and is not announced.
    public static let didChange = Notification.Name("MarkViewCore.UsageLedger.didChange")

    private func changed() {
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    // MARK: - Writing

    /// Writes entries in the order of the calls, off the caller's thread. An entry whose key is already there only raises
    /// that entry's figures.
    public func add(_ entries: [UsageEntry]) {
        guard !entries.isEmpty else { return }
        queue.async {
            do { try self.write(entries) } catch { self.report("write", error) }
        }
    }

    /// The same, before it returns.
    public func addNow(_ entries: [UsageEntry]) throws {
        try queue.sync { try write(entries) }
    }

    /// What the feature made of the answer of the call with `key`: the call's own entry and those of its further models.
    public func judge(key: String, _ acceptance: UsageAcceptance) {
        queue.async {
            do {
                try self.run("UPDATE entries SET acceptance = ?1 WHERE key = ?2 OR run = ?2", [.text(acceptance.rawValue), .text(key)])
                if let db = self.database(), sqlite3_changes(db) > 0 { self.changed() }
            } catch { self.report("judge", error) }
        }
    }

    /// Files the call with `key` under `task`: a call made before its task existed (the call that makes a feature is made
    /// before the feature has a name). Where the call is shown changes, never its figures.
    public func assign(key: String, to task: UsageTask) {
        queue.async {
            do {
                try self.run("UPDATE entries SET task_kind = ?1, task_id = ?2, task_part = ?3 WHERE key = ?4 OR run = ?4",
                             [.text(task.kind), .text(task.id), .text(task.part), .text(key)])
                if let db = self.database(), sqlite3_changes(db) > 0 { self.changed() }
            } catch { self.report("assign", error) }
        }
    }

    /// What is filed under `task` in `project` is `whole`'s too: a Cockpit run made for a feature is that feature's work. A
    /// breakdown by task counts it for `whole`, and so does a filter that names `whole`; a filter that names `task` still
    /// finds it. The entries keep the task they were filed under, so nothing is lost when the two are told apart again.
    public func file(_ task: UsageTask, of project: String, under whole: UsageTask) {
        queue.async {
            do {
                try self.run("""
                    INSERT INTO made_for(project, kind, id, for_kind, for_id) VALUES(?1, ?2, ?3, ?4, ?5)
                    ON CONFLICT(project, kind, id) DO UPDATE SET for_kind = excluded.for_kind, for_id = excluded.for_id
                    WHERE for_kind <> excluded.for_kind OR for_id <> excluded.for_id
                    """, [.text(project), .text(task.kind), .text(task.id), .text(whole.kind), .text(whole.id)])
                if let db = self.database(), sqlite3_changes(db) > 0 { self.changed() }
            } catch {
                AppLog.app.error("[UsageLedger] a task could not be filed under another: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Files the calls of `session` in `project` that have no task under `task`, a task of that project, and what MarkView
    /// knows about the session there where it names none, so the calls the session makes later are the task's too. A session
    /// nobody told MarkView about is known from its first call in the project on. What the session did in another project
    /// stays as it is. Where the calls are shown changes, never their figures.
    public func assign(assistant: String, session: String, in project: String, to task: UsageTask) throws {
        try queue.sync {
            guard let db = database() else { throw LedgerError.unavailable(failure ?? "the ledger is not open") }
            let values: [Value] = [.text(task.kind), .text(task.id), .text(task.part), .text(assistant), .text(session), .text(project)]
            try transaction(db) {
                try run("""
                    UPDATE entries SET task_kind = ?1, task_id = ?2, task_part = ?3
                    WHERE assistant = ?4 AND session = ?5 AND project = ?6 AND task_id = ''
                    """, values)
                try run("""
                    UPDATE sessions SET task_kind = ?1, task_id = ?2, task_part = ?3
                    WHERE assistant = ?4 AND session = ?5 AND project = ?6 AND task_id = '' AND call_key = ''
                    """, values)
                try run("""
                    INSERT INTO sessions(assistant, session, since, project, source, task_kind, task_id, task_part, work,
                                         call_key, call_operation, call_detail)
                    SELECT assistant, session, started, project, source, ?1, ?2, ?3, NULL, '', '', '' FROM entries
                    WHERE assistant = ?4 AND session = ?5 AND project = ?6
                      AND NOT EXISTS (SELECT 1 FROM sessions WHERE assistant = ?4 AND session = ?5)
                    ORDER BY started LIMIT 1
                    """, values)
            }
        }
    }

    /// Writes `entries` once under `name`: a second call with the same name writes nothing. False when it had been done.
    public func addOnce(named name: String, _ entries: () throws -> [UsageEntry]) throws -> Bool {
        try queue.sync {
            guard let db = database() else { throw LedgerError.unavailable(failure ?? "the ledger is not open") }
            if try note(name, in: db) != nil { return false }
            let found = try entries()
            try transaction(db, announced: !found.isEmpty) {
                try insert(found, into: db)
                try run("INSERT INTO notes(name, value) VALUES(?, ?)", [.text(name), .text(String(found.count))])
            }
            return true
        }
    }

    /// Files the calls of a session from `attribution.since` on under what MarkView knows about it, those already written
    /// included. No figure of an entry changes.
    public func attribute(_ attribution: UsageAttribution) throws {
        try queue.sync {
            guard let db = database() else { throw LedgerError.unavailable(failure ?? "the ledger is not open") }
            let task = attribution.task
            try transaction(db) {
                try run("""
                    INSERT INTO sessions(assistant, session, since, project, source, task_kind, task_id, task_part, work,
                                         call_key, call_operation, call_detail)
                    VALUES(?,?,?,?,?,?,?,?,?,?,?,?)
                    ON CONFLICT(assistant, session, since) DO UPDATE SET project = excluded.project, source = excluded.source,
                        task_kind = excluded.task_kind, task_id = excluded.task_id, task_part = excluded.task_part, work = excluded.work,
                        call_key = excluded.call_key, call_operation = excluded.call_operation, call_detail = excluded.call_detail
                    """, [.text(attribution.assistant), .text(attribution.session), .real(attribution.since.timeIntervalSince1970),
                          .text(attribution.project), .text(attribution.source.rawValue), .text(task?.kind ?? ""), .text(task?.id ?? ""),
                          .text(task?.part ?? ""), attribution.work.map { .text($0.rawValue) } ?? .null,
                          .text(attribution.call?.key ?? ""), .text(attribution.call?.operation ?? ""), .text(attribution.call?.detail ?? "")])
                // Up to the next thing MarkView knows about the session, which keeps its own calls.
                try run("""
                    UPDATE entries SET project = ?1, source = ?2, task_kind = ?3, task_id = ?4, task_part = ?5, work = COALESCE(?6, work)
                    WHERE assistant = ?7 AND session = ?8 AND started >= ?9
                      AND started < COALESCE((SELECT MIN(since) FROM sessions WHERE assistant = ?7 AND session = ?8 AND since > ?9), 1e18)
                    """, [.text(attribution.project), .text(attribution.source.rawValue), .text(task?.kind ?? ""), .text(task?.id ?? ""),
                          .text(task?.part ?? ""), attribution.work.map { .text($0.rawValue) } ?? .null, .text(attribution.assistant),
                          .text(attribution.session), .real(attribution.since.timeIntervalSince1970)])
            }
        }
    }

    /// What MarkView knows about a session at `moment`: the latest thing it was told that began by then.
    public func attribution(assistant: String, session: String, at moment: Date) -> UsageAttribution? {
        rows("""
            SELECT \(Self.attributionColumns) FROM sessions
            WHERE assistant = ? AND session = ? AND since <= ? ORDER BY since DESC LIMIT 1
            """, [.text(assistant), .text(session), .real(moment.timeIntervalSince1970)]) {
            Self.attribution($0, assistant: assistant, session: session)
        }.first
    }

    private static let attributionColumns = "since, project, source, task_kind, task_id, task_part, work, call_key, call_operation, call_detail"

    private static func attribution(_ row: OpaquePointer, assistant: String, session: String) -> UsageAttribution {
        let (taskID, callKey) = (text(row, 4), text(row, 7))
        return UsageAttribution(
            assistant: assistant, session: session, since: Date(timeIntervalSince1970: sqlite3_column_double(row, 0)),
            project: text(row, 1), source: UsageSource(rawValue: text(row, 2)) ?? .outside,
            task: taskID.isEmpty ? nil : UsageTask(kind: text(row, 3), id: taskID, part: text(row, 5)),
            work: UsageWork(rawValue: text(row, 6)),
            call: callKey.isEmpty ? nil : UsageSessionCall(key: callKey, operation: text(row, 8), detail: text(row, 9)))
    }

    // MARK: - The assistants' own logs

    /// Writes what was read from a part of a log file in one step: its calls, the turns whose type of work they showed, and
    /// how far the file is read now. All of it is kept or none of it, so no part is counted without being marked as read.
    public func record(_ entries: [UsageEntry], turns: [UsageTurnWork] = [], mark: UsageLogMark? = nil) throws {
        try queue.sync {
            guard let db = database() else { throw LedgerError.unavailable(failure ?? "the ledger is not open") }
            try transaction(db, announced: !entries.isEmpty || !turns.isEmpty) {
                try insert(entries, into: db)
                for turn in turns {
                    // Only upwards: a log read again, or a copy of a turn in a subagent's log, shows the turn's start once
                    // more, and what it did later is already written. A type somebody declared is none of these.
                    let below = turn.work.shownLess.map { "'\($0.rawValue)'" }.joined(separator: ",")
                    guard !below.isEmpty else { continue }
                    try run("UPDATE entries SET work = ?1 WHERE assistant = ?2 AND session = ?3 AND turn = ?4 AND work IN (\(below))",
                            [.text(turn.work.rawValue), .text(turn.assistant), .text(turn.session), .text(turn.turn)])
                }
                guard let mark else { return }
                try run("""
                    INSERT INTO logs(path, offset, state) VALUES(?, ?, ?)
                    ON CONFLICT(path) DO UPDATE SET offset = excluded.offset, state = excluded.state
                    """, [.text(mark.path), .integer(Int(mark.offset)), .text(mark.state)])
            }
        }
    }

    /// How far each log file was read: its path and the bytes read.
    public func logOffsets() -> [String: UInt64] {
        let marks = rows("SELECT path, offset FROM logs", []) { (Self.text($0, 0), UInt64(max(0, Self.integer($0, 1)))) }
        return Dictionary(marks) { first, _ in first }
    }

    /// What the reader of `path` wrote at its mark; nil for a file that was never read.
    public func logState(of path: String) -> String? {
        rows("SELECT state FROM logs WHERE path = ?", [.text(path)]) { Self.text($0, 0) }.first
    }

    /// Forgets how far log files that are gone were read. Their calls stay.
    public func forgetLogs(_ paths: [String]) throws {
        guard !paths.isEmpty else { return }
        try queue.sync {
            guard let db = database() else { throw LedgerError.unavailable(failure ?? "the ledger is not open") }
            try transaction(db, announced: false) {
                for path in paths { try run("DELETE FROM logs WHERE path = ?", [.text(path)]) }
            }
        }
    }

    /// Everything MarkView was told about `session`, oldest first.
    public func attributions(assistant: String, session: String) -> [UsageAttribution] {
        rows("""
            SELECT \(Self.attributionColumns) FROM sessions
            WHERE assistant = ? AND session = ? ORDER BY since
            """, [.text(assistant), .text(session)]) { Self.attribution($0, assistant: assistant, session: session) }
    }

    /// The folders MarkView itself made a call or started a session for.
    public func projects() -> [String] {
        rows("SELECT DISTINCT project FROM entries WHERE source <> 'outside' AND project <> ''", []) { Self.text($0, 0) }
    }

    /// Files the sessions nobody started from MarkView under the projects known now: each under the innermost of `projects`
    /// its folder is or lies in, else under its own folder. Returns how many folders moved.
    @discardableResult
    public func fileOutsideSessions(among projects: [String]) throws -> Int {
        try queue.sync {
            guard let db = database() else { throw LedgerError.unavailable(failure ?? "the ledger is not open") }
            let filed = read(db, "SELECT DISTINCT folder, project FROM entries WHERE source = 'outside'", []) {
                (folder: Self.text($0, 0), project: Self.text($0, 1))
            }
            let moves = filed.compactMap { now -> (folder: String, from: String, to: String)? in
                let project = UsageFolders.project(of: now.folder, among: projects)
                return project == now.project ? nil : (now.folder, now.project, project)
            }
            guard !moves.isEmpty else { return 0 }
            try transaction(db) {
                for move in moves {
                    try run("UPDATE entries SET project = ?1 WHERE source = 'outside' AND folder = ?2 AND project = ?3",
                            [.text(move.to), .text(move.folder), .text(move.from)])
                }
            }
            return moves.count
        }
    }

    /// Returns when everything queued before it is written.
    public func waitForWrites() { queue.sync {} }

    // MARK: - Reading

    /// Makes several reads as one: no write comes between them, so their figures agree with each other. `reads` runs on the
    /// ledger's queue and may call any read of the ledger; a write that waits for its result would wait for itself.
    public func together<Result>(_ reads: () -> Result) -> Result {
        queue.sync(execute: reads)
    }

    /// What the entries `filter` chooses add up to.
    public func total(_ filter: UsageFilter = UsageFilter()) -> UsageSum {
        let (clause, values) = Self.clause(filter)
        return rows("SELECT \(Self.sums) FROM entries\(clause)", values) { Self.sum($0, from: 0) }.first ?? UsageSum()
    }

    /// The entries `filter` chooses, grouped by `dimension`, largest first by tokens. With `within`, the groups of each value
    /// of that dimension are groups of their own (the tasks of each project), and each names the value it lies in.
    public func groups(_ filter: UsageFilter = UsageFilter(), by dimension: UsageDimension, within outer: UsageDimension? = nil) -> [UsageGroup] {
        let (clause, values) = Self.clause(filter)
        let sql = """
            SELECT \(Self.expression(dimension)) AS k, \(outer.map(Self.expression) ?? "NULL") AS o, \(Self.sums)
            FROM entries\(clause) GROUP BY o, k ORDER BY SUM(input) + SUM(output) DESC
            """
        return rows(sql, values) { UsageGroup(key: Self.text($0, 0), within: Self.optionalText($0, 1), sum: Self.sum($0, from: 2)) }
    }

    /// The same groups for each local day that has entries, oldest day first.
    public func days(_ filter: UsageFilter = UsageFilter(), by dimension: UsageDimension, within outer: UsageDimension? = nil) -> [UsageDayGroup] {
        let (clause, values) = Self.clause(filter)
        let sql = """
            SELECT strftime('%Y-%m-%d', started, 'unixepoch', 'localtime') AS d, \(Self.expression(dimension)) AS k, \
            \(outer.map(Self.expression) ?? "NULL") AS o, \(Self.sums)
            FROM entries\(clause) GROUP BY d, o, k ORDER BY d
            """
        return rows(sql, values) {
            UsageDayGroup(day: Self.text($0, 0), key: Self.text($0, 1), within: Self.optionalText($0, 2), sum: Self.sum($0, from: 3))
        }
    }

    /// The newest entries `filter` chooses, newest first.
    public func calls(_ filter: UsageFilter = UsageFilter(), limit: Int = 200) -> [UsageEntry] {
        let (clause, values) = Self.clause(filter)
        let sql = "SELECT \(Self.columns) FROM entries\(clause) ORDER BY started DESC, id DESC LIMIT ?"
        return rows(sql, values + [.integer(limit)]) { Self.entry($0) }
    }

    /// The sessions among the entries `filter` chooses, each with what it used there in each project, largest first by tokens.
    public func chats(_ filter: UsageFilter = UsageFilter()) -> [UsageChat] {
        let (clause, values) = Self.clause(filter)
        let sql = """
            SELECT assistant, session, project, source, work, MIN(started), MAX(started), \(Self.sums)
            FROM entries\(clause.isEmpty ? " WHERE " : clause + " AND ")session <> ''
            GROUP BY assistant, session, project, source, work
            """
        let parts = rows(sql, values) { row in
            UsageChat(assistant: Self.text(row, 0), session: Self.text(row, 1), project: Self.text(row, 2),
                      source: UsageSource(rawValue: Self.text(row, 3)) ?? .outside,
                      first: Date(timeIntervalSince1970: sqlite3_column_double(row, 5)),
                      last: Date(timeIntervalSince1970: sqlite3_column_double(row, 6)),
                      work: UsageWork(rawValue: Self.text(row, 4)) ?? .notStated, sum: Self.sum(row, from: 7))
        }
        // A session is one chat of a project whatever number of types of work and sources its calls there were filed under:
        // it is named by where its latest calls were started from and by the type most of its tokens went to.
        var chats: [String: UsageChat] = [:]
        var most: [String: Int] = [:]
        for part in parts {
            guard var chat = chats[part.id] else {
                chats[part.id] = part
                most[part.id] = part.sum.tokens
                continue
            }
            if part.last > chat.last { chat.source = part.source }
            if part.sum.tokens > most[part.id] ?? 0 {
                chat.work = part.work
                most[part.id] = part.sum.tokens
            }
            chat.first = min(chat.first, part.first)
            chat.last = max(chat.last, part.last)
            chat.sum.add(part.sum)
            chats[part.id] = chat
        }
        return chats.values.sorted { ($0.sum.tokens, $1.id) > ($1.sum.tokens, $0.id) }
    }

    /// How long a call of `operation` usually takes: the median of its recent calls that ended well, in seconds. The calls of
    /// `project` are taken when it has `enough` of them, else those of every project; nil when even those are too few. Only the
    /// last `recent` calls are read, so the answer follows the models in use now.
    public func usualSeconds(of operation: String, detail: String? = nil, project: String, recent: Int = 200, enough: Int = 3) -> Double? {
        var sql = "SELECT project, seconds FROM entries WHERE source = 'call' AND run = '' AND outcome = 'ok' AND operation = ?"
        var values: [Value] = [.text(operation)]
        if let detail {
            sql += " AND detail = ?"
            values.append(.text(detail))
        }
        let calls = rows(sql + " ORDER BY started DESC, id DESC LIMIT ?", values + [.integer(recent)]) {
            (project: Self.text($0, 0), seconds: sqlite3_column_double($0, 1))
        }
        let here = calls.filter { $0.project == project }
        let seconds = (here.count >= enough ? here : calls).map(\.seconds).sorted()
        guard seconds.count >= enough else { return nil }
        let middle = seconds.count / 2
        return seconds.count.isMultiple(of: 2) ? (seconds[middle - 1] + seconds[middle]) / 2 : seconds[middle]
    }

    /// When the first entry started; nil for an empty ledger.
    public func firstStart() -> Date? {
        rows("SELECT MIN(started) FROM entries", []) { row -> Date? in
            sqlite3_column_type(row, 0) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(row, 0))
        }.first ?? nil
    }

    // MARK: - The file

    private enum LedgerError: LocalizedError {
        case unavailable(String)
        case statement(String)

        var errorDescription: String? {
            switch self {
            case .unavailable(let why): return "The usage ledger cannot be used: \(why)"
            case .statement(let why): return "The usage ledger refused a statement: \(why)"
            }
        }
    }

    private enum Value {
        case text(String)
        case integer(Int)
        case real(Double)
        case null
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private static let migrations = [
        SQLiteMigration(version: 1, name: "Entries") { db in
            try SQLiteSchema.execute(db, """
                CREATE TABLE entries(
                    id INTEGER PRIMARY KEY, key TEXT NOT NULL UNIQUE, started REAL NOT NULL, seconds REAL NOT NULL, waited REAL NOT NULL,
                    project TEXT NOT NULL, operation TEXT NOT NULL, detail TEXT NOT NULL, work TEXT NOT NULL,
                    task_kind TEXT NOT NULL, task_id TEXT NOT NULL, task_part TEXT NOT NULL,
                    assistant TEXT NOT NULL, model TEXT NOT NULL, effort TEXT NOT NULL,
                    input INTEGER NOT NULL, cache_read INTEGER, cache_write INTEGER, output INTEGER NOT NULL, requests INTEGER NOT NULL,
                    outcome TEXT NOT NULL, acceptance TEXT, source TEXT NOT NULL, session TEXT NOT NULL, run TEXT NOT NULL,
                    turn TEXT NOT NULL, folder TEXT NOT NULL
                );
                CREATE INDEX entries_started ON entries(started);
                CREATE INDEX entries_project ON entries(project, started);
                CREATE INDEX entries_session ON entries(assistant, session, started);
                CREATE TABLE notes(name TEXT PRIMARY KEY, value TEXT NOT NULL);
                CREATE TABLE logs(path TEXT PRIMARY KEY, offset INTEGER NOT NULL, state TEXT NOT NULL);
                CREATE TABLE sessions(
                    assistant TEXT NOT NULL, session TEXT NOT NULL, since REAL NOT NULL, project TEXT NOT NULL, source TEXT NOT NULL,
                    task_kind TEXT NOT NULL, task_id TEXT NOT NULL, task_part TEXT NOT NULL, work TEXT,
                    call_key TEXT NOT NULL, call_operation TEXT NOT NULL, call_detail TEXT NOT NULL,
                    PRIMARY KEY(assistant, session, since)
                );
                """)
        },
        SQLiteMigration(version: 2, name: "A task made for another task") { db in
            try SQLiteSchema.execute(db, """
                CREATE TABLE made_for(
                    project TEXT NOT NULL, kind TEXT NOT NULL, id TEXT NOT NULL, for_kind TEXT NOT NULL, for_id TEXT NOT NULL,
                    PRIMARY KEY(project, kind, id)
                ) WITHOUT ROWID;
                """)
        }
    ]

    /// The open connection; nil when the file cannot be used, with the reason kept in `failure`. Runs on `queue`.
    private func database() -> OpaquePointer? {
        if let handle { return handle }
        guard failure == nil else { return nil }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let opened = try SQLiteSchema.open(path: url.path, migrations: Self.migrations, pragmas: ["PRAGMA journal_mode=WAL"])
            if let backup = opened.backup {
                AppLog.app.error("[UsageLedger] the file could not be read; it is kept as \(backup.lastPathComponent, privacy: .public)")
            }
            handle = opened.handle
        } catch {
            failure = error.localizedDescription
            report("open", error)
        }
        return handle
    }

    private func report(_ what: String, _ error: Error) {
        AppLog.app.error("[UsageLedger] \(what, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
    }

    private func write(_ entries: [UsageEntry]) throws {
        guard let db = database() else { throw LedgerError.unavailable(failure ?? "the ledger is not open") }
        try transaction(db) { try insert(entries, into: db) }
    }

    /// All of `body` or none of it. `announced` is false for a write that changes no entry and nothing known of a session.
    private func transaction(_ db: OpaquePointer, announced: Bool = true, _ body: () throws -> Void) throws {
        try SQLiteSchema.execute(db, "BEGIN IMMEDIATE")
        do {
            try body()
            try SQLiteSchema.execute(db, "COMMIT")
            if announced { changed() }
        } catch {
            try? SQLiteSchema.execute(db, "ROLLBACK")
            throw error
        }
    }

    private static let columns = """
        key, started, seconds, waited, project, operation, detail, work, task_kind, task_id, task_part, assistant, model, effort, \
        input, cache_read, cache_write, output, requests, outcome, acceptance, source, session, run, turn, folder
        """

    /// The same call seen again never lowers a figure: each one keeps the larger value.
    private static let insertion = """
        INSERT INTO entries(\(columns)) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
        ON CONFLICT(key) DO UPDATE SET
            input = MAX(input, excluded.input), output = MAX(output, excluded.output), seconds = MAX(seconds, excluded.seconds),
            requests = MAX(requests, excluded.requests),
            cache_read = CASE WHEN excluded.cache_read IS NULL THEN cache_read ELSE MAX(COALESCE(cache_read, 0), excluded.cache_read) END,
            cache_write = CASE WHEN excluded.cache_write IS NULL THEN cache_write ELSE MAX(COALESCE(cache_write, 0), excluded.cache_write) END
        """

    private func insert(_ entries: [UsageEntry], into db: OpaquePointer) throws {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, Self.insertion, -1, &statement, nil) == SQLITE_OK, let statement else { throw refusal(db) }
        for entry in entries {
            sqlite3_reset(statement)
            Self.bind(Self.values(of: entry), to: statement)
            guard sqlite3_step(statement) == SQLITE_DONE else { throw refusal(db) }
        }
    }

    private static func values(of entry: UsageEntry) -> [Value] {
        [.text(entry.key), .real(entry.started.timeIntervalSince1970), .real(entry.seconds), .real(entry.waited), .text(entry.project),
         .text(entry.operation), .text(entry.detail), .text(entry.work.rawValue), .text(entry.task?.kind ?? ""), .text(entry.task?.id ?? ""),
         .text(entry.task?.part ?? ""), .text(entry.assistant), .text(entry.model), .text(entry.effort), .integer(entry.tokens.input),
         entry.tokens.cacheRead.map(Value.integer) ?? .null, entry.tokens.cacheWrite.map(Value.integer) ?? .null,
         .integer(entry.tokens.output), .integer(entry.requests), .text(entry.outcome.rawValue),
         entry.acceptance.map { .text($0.rawValue) } ?? .null, .text(entry.source.rawValue), .text(entry.session), .text(entry.run),
         .text(entry.turn), .text(entry.folder)]
    }

    private static func entry(_ row: OpaquePointer) -> UsageEntry {
        let taskID = text(row, 9)
        return UsageEntry(
            key: text(row, 0), started: Date(timeIntervalSince1970: sqlite3_column_double(row, 1)), seconds: sqlite3_column_double(row, 2),
            waited: sqlite3_column_double(row, 3), project: text(row, 4), operation: text(row, 5), detail: text(row, 6),
            work: UsageWork(rawValue: text(row, 7)) ?? .notStated,
            task: taskID.isEmpty ? nil : UsageTask(kind: text(row, 8), id: taskID, part: text(row, 10)),
            assistant: text(row, 11), model: text(row, 12), effort: text(row, 13),
            tokens: UsageTokens(input: integer(row, 14), cacheRead: optionalInteger(row, 15), cacheWrite: optionalInteger(row, 16),
                                output: integer(row, 17)),
            requests: integer(row, 18), outcome: UsageOutcome(rawValue: text(row, 19)) ?? .failed,
            acceptance: UsageAcceptance(rawValue: text(row, 20)), source: UsageSource(rawValue: text(row, 21)) ?? .call,
            session: text(row, 22), run: text(row, 23), turn: text(row, 24), folder: text(row, 25))
    }

    // MARK: - Statements

    private static let notAccepted = "acceptance IN ('repair_needed', 'rejected')"

    /// Tokens are summed over every entry; calls are counted over the entries that stand for themselves (`run = ''`).
    private static let sums = """
        COALESCE(SUM(input), 0), COALESCE(SUM(cache_read), 0), COALESCE(SUM(cache_write), 0), COALESCE(SUM(output), 0), \
        COALESCE(SUM(requests), 0), COALESCE(SUM(run = ''), 0), COALESCE(SUM(seconds), 0), COALESCE(SUM(waited), 0), \
        COALESCE(SUM(\(notAccepted) AND run = ''), 0), COALESCE(SUM(CASE WHEN \(notAccepted) THEN input + output ELSE 0 END), 0), \
        COALESCE(SUM(outcome <> 'ok' AND run = ''), 0), COALESCE(SUM(CASE WHEN outcome <> 'ok' THEN input + output ELSE 0 END), 0)
        """

    private static func sum(_ row: OpaquePointer, from first: Int32) -> UsageSum {
        var sum = UsageSum()
        sum.input = integer(row, first); sum.cacheRead = integer(row, first + 1); sum.cacheWrite = integer(row, first + 2)
        sum.output = integer(row, first + 3); sum.requests = integer(row, first + 4); sum.entries = integer(row, first + 5)
        sum.seconds = sqlite3_column_double(row, first + 6); sum.waited = sqlite3_column_double(row, first + 7)
        sum.notAccepted = integer(row, first + 8); sum.notAcceptedTokens = integer(row, first + 9)
        sum.failed = integer(row, first + 10); sum.failedTokens = integer(row, first + 11)
        return sum
    }

    /// The column, or the value made of columns, a dimension is. Constants only: the text goes into the statement.
    private static func expression(_ dimension: UsageDimension) -> String {
        switch dimension {
        case .work: return "work"
        case .project: return "project"
        case .task: return """
            (CASE WHEN task_id = '' THEN '' ELSE COALESCE((SELECT for_kind || ':' || for_id FROM made_for WHERE \
            made_for.project = entries.project AND made_for.kind = entries.task_kind AND made_for.id = entries.task_id), \
            \(filedUnder)) END)
            """
        case .model: return "model"
        case .assistant: return "assistant"
        case .operation: return "operation"
        case .source: return "source"
        case .session: return "session"
        }
    }

    /// The task an entry itself was filed under, whatever that task was made for.
    private static let filedUnder = "task_kind || ':' || task_id"

    private static func clause(_ filter: UsageFilter) -> (String, [Value]) {
        var parts: [String] = []
        var values: [Value] = []
        if let from = filter.from {
            parts.append("started >= ?")
            values.append(.real(from.timeIntervalSince1970))
        }
        if let to = filter.to {
            parts.append("started < ?")
            values.append(.real(to.timeIntervalSince1970))
        }
        for dimension in UsageDimension.allCases {
            guard let value = filter.matching[dimension] else { continue }
            if dimension == .task, !value.isEmpty {
                // A task's own entries, and those of the tasks made for it.
                parts.append("(\(expression(.task)) = ? OR \(filedUnder) = ?)")
                values.append(.text(value))
            } else {
                parts.append(dimension == .task ? "task_id = ?" : "\(expression(dimension)) = ?")
            }
            values.append(.text(value))
        }
        switch filter.only {
        case .notAccepted: parts.append(notAccepted)
        case .failed: parts.append("outcome <> 'ok'")
        case .sessions: parts.append("source <> 'call'")
        case nil: break
        }
        return (parts.isEmpty ? "" : " WHERE " + parts.joined(separator: " AND "), values)
    }

    private func note(_ name: String, in db: OpaquePointer) throws -> String? {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, "SELECT value FROM notes WHERE name = ?", -1, &statement, nil) == SQLITE_OK, let statement else {
            throw refusal(db)
        }
        Self.bind([.text(name)], to: statement)
        switch sqlite3_step(statement) {
        case SQLITE_ROW: return Self.text(statement, 0)
        case SQLITE_DONE: return nil
        default: throw refusal(db)
        }
    }

    /// Runs a statement that returns nothing. Runs on `queue`.
    private func run(_ sql: String, _ values: [Value]) throws {
        guard let db = database() else { throw LedgerError.unavailable(failure ?? "the ledger is not open") }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw refusal(db) }
        Self.bind(values, to: statement)
        guard sqlite3_step(statement) == SQLITE_DONE else { throw refusal(db) }
    }

    /// The rows of a query; an unusable ledger or a refused statement reads as no rows, and is logged.
    private func rows<Row>(_ sql: String, _ values: [Value], _ row: (OpaquePointer) -> Row) -> [Row] {
        func found() -> [Row] {
            guard let db = database() else { return [] }
            return read(db, sql, values, row)
        }
        // Inside `together` the caller is on the queue already.
        return DispatchQueue.getSpecific(key: onQueue) == true ? found() : queue.sync(execute: found)
    }

    /// The same on an open connection. Runs on `queue`.
    private func read<Row>(_ db: OpaquePointer, _ sql: String, _ values: [Value], _ row: (OpaquePointer) -> Row) -> [Row] {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            report("read", refusal(db))
            return []
        }
        Self.bind(values, to: statement)
        var result: [Row] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_ROW { result.append(row(statement)); continue }
            if step != SQLITE_DONE { report("read", refusal(db)) }
            return result
        }
    }

    private func refusal(_ db: OpaquePointer) -> LedgerError {
        .statement(String(cString: sqlite3_errmsg(db)))
    }

    private static func bind(_ values: [Value], to statement: OpaquePointer) {
        for (index, value) in values.enumerated() {
            let place = Int32(index + 1)
            switch value {
            case .text(let text): sqlite3_bind_text(statement, place, text, -1, transient)
            case .integer(let number): sqlite3_bind_int64(statement, place, Int64(number))
            case .real(let number): sqlite3_bind_double(statement, place, number)
            case .null: sqlite3_bind_null(statement, place)
            }
        }
    }

    private static func text(_ row: OpaquePointer, _ column: Int32) -> String {
        sqlite3_column_text(row, column).map { String(cString: $0) } ?? ""
    }

    private static func optionalText(_ row: OpaquePointer, _ column: Int32) -> String? {
        sqlite3_column_type(row, column) == SQLITE_NULL ? nil : text(row, column)
    }

    private static func integer(_ row: OpaquePointer, _ column: Int32) -> Int {
        Int(sqlite3_column_int64(row, column))
    }

    private static func optionalInteger(_ row: OpaquePointer, _ column: Int32) -> Int? {
        sqlite3_column_type(row, column) == SQLITE_NULL ? nil : integer(row, column)
    }
}
