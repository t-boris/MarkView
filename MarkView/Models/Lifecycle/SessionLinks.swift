import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Sessions linked to issues (REQ-003 criterion 4, Q-005)

/// An AI session declared to be working on an issue. A session counts only after an explicit `attached` record (the session
/// called markview_attach_issue) or a `handoff` record (MarkView handed the issue to it). Registering with the MCP server
/// alone creates nothing; `lastSeen` is the only sign that the session takes part in the workflow.
struct SessionAttachment: Codable, Equatable, Sendable {
    enum Via: String, Codable, Sendable {
        /// MarkView handed the issue to the agent ("Implement with AI", "Fix with AI").
        case handoff
        /// The session attached itself through project MCP.
        case attached
    }

    /// Feature slug or bug key ("BUG-012").
    var issue: String
    var kind: IssueKind
    /// The session label the caller gave.
    var session: String
    /// The assistant ("Claude Code", "codex").
    var tool: String
    var since: Date
    var via: Via
    /// The last time MarkView saw the session call a lifecycle tool for this issue; nil: registered but not seen.
    var lastSeen: Date?

    /// The start evidence the attachments give (DEC-011): the earliest one counts.
    static func startEvidence(_ attachments: [SessionAttachment]) -> StartEvidence? {
        let ordered = attachments.sorted { ($0.since, $0.session) < ($1.since, $1.session) }
        guard let first = ordered.first else { return nil }
        switch first.via {
        case .handoff: return .handoff(tool: first.tool, at: first.since)
        case .attached: return .attached(session: first.session, at: first.since)
        }
    }
}

enum SessionLinkError: Error, LocalizedError, Equatable {
    case missing(String)

    var errorDescription: String? {
        switch self {
        case .missing(let what): return "\(what) must not be empty."
        }
    }
}

/// One line of `.dde/lifecycle/sessions.jsonl`.
struct SessionLinkRecord: Codable, Equatable, Sendable {
    enum Op: String, Codable, Sendable {
        case attach
        /// A lifecycle tool call of an attached session was seen. With an issue: for that issue. Without: for the session as a whole.
        case seen
    }

    var op: Op
    var at: Date
    var session: String
    var issue: String?
    var kind: IssueKind?
    var tool: String?
    var via: SessionAttachment.Via?
}

/// The session links of a project: append-only JSON lines under `.dde/lifecycle/sessions.jsonl`, folded when read. A damaged
/// line is skipped. A call by a session that never attached is not recorded: registration alone proves nothing (REQ-003).
// unchecked Sendable: `url` and `now` are `let` (`now` is not declared @Sendable); `lock` serializes every read and append of the link file.
final class SessionLinkStore: @unchecked Sendable {
    let url: URL
    private let now: () -> Date
    private let lock = NSLock()

    /// A sighting of the same session and issue closer than this to the last one is not written again, so that a busy
    /// session does not grow the file with every call.
    static let seenThrottle: TimeInterval = 60

    init(url: URL, now: @escaping () -> Date = Date.init) {
        self.url = url
        self.now = now
    }

    convenience init(projectRoot: URL, now: @escaping () -> Date = Date.init) {
        self.init(url: ProjectPaths.sessionsLog(projectRoot), now: now)
    }

    // MARK: Writing

    /// Links a session to an issue. Repeating it for the same issue and session returns the first attachment and writes
    /// nothing. Throws when the link could not be recorded: the caller must not report the session as attached then.
    @discardableResult
    func attach(issue: String, kind: IssueKind, session: String, tool: String, via: SessionAttachment.Via) throws -> SessionAttachment {
        let issue = Self.trim(issue), session = Self.trim(session)
        guard !issue.isEmpty else { throw SessionLinkError.missing("The issue") }
        guard !session.isEmpty else { throw SessionLinkError.missing("The session") }
        lock.lock(); defer { lock.unlock() }
        let state = Self.fold(try load())
        if let existing = state.attachment(issue, session) { return existing }
        let tool = Self.trim(tool).isEmpty ? "unknown" : Self.trim(tool)
        let at = Self.whole(now())
        try append(SessionLinkRecord(op: .attach, at: at, session: session, issue: issue, kind: kind, tool: tool, via: via))
        return SessionAttachment(issue: issue, kind: kind, session: session, tool: tool, since: at, via: via, lastSeen: nil)
    }

    /// Notes that MarkView saw `session` call a lifecycle tool (about `issue`, or in general when nil). Returns true when the call
    /// belongs to an attached session (and was written or was already noted a moment ago); a call of a session that never
    /// attached to that issue is not written.
    @discardableResult
    func noteCall(issue: String?, session: String, at date: Date? = nil) -> Bool {
        let session = Self.trim(session)
        guard !session.isEmpty else { return false }
        let issue = issue.map(Self.trim).flatMap { $0.isEmpty ? nil : $0 }
        lock.lock(); defer { lock.unlock() }
        let state = Self.fold((try? load()) ?? [])
        let when = Self.whole(date ?? now())
        let associated = issue.map { state.attachment($0, session) != nil } ?? state.isAttached(session)
        guard associated else { return false }
        if let previous = state.lastStamp[Self.seenKey(issue, session)], when >= previous, when.timeIntervalSince(previous) < Self.seenThrottle {
            return true
        }
        guard (try? append(SessionLinkRecord(op: .seen, at: when, session: session, issue: issue))) != nil else { return false }
        return true
    }

    // MARK: Reading

    /// The sessions linked to an issue now, earliest first.
    func attachments(for issue: String) -> [SessionAttachment] {
        let wanted = Self.trim(issue).lowercased()
        return all().filter { $0.issue.lowercased() == wanted }
    }

    /// The links of every issue, keyed by the issue in lower case, earliest first. For a list of many issues: the log is read once.
    func attachmentsByIssue() -> [String: [SessionAttachment]] {
        Dictionary(grouping: all()) { $0.issue.lowercased() }
    }

    /// Every link that is active now, earliest first.
    func all() -> [SessionAttachment] {
        lock.lock(); defer { lock.unlock() }
        let state = Self.fold((try? load()) ?? [])
        return state.attachments.sorted { ($0.since, $0.issue, $0.session) < ($1.since, $1.issue, $1.session) }
    }

    // MARK: Folding

    /// The links a log folds into. Links are indexed, so a log of thousands of records folds in one pass: the log is read on
    /// the main thread, and a search through the links for every record froze the app at about a thousand of them.
    private struct State {
        var attachments: [SessionAttachment] = []
        /// session and issue → last sighting written.
        var lastStamp: [String: Date] = [:]
        /// session and issue → the link's place in `attachments`; session → the places of all its links.
        private var places: [String: Int] = [:]
        private var placesOfSession: [String: [Int]] = [:]

        func attachment(_ issue: String, _ session: String) -> SessionAttachment? {
            places[SessionLinkStore.seenKey(issue, session)].map { attachments[$0] }
        }

        func isAttached(_ session: String) -> Bool { placesOfSession[session] != nil }

        mutating func attach(_ record: SessionLinkRecord) {
            guard let issue = record.issue, let kind = record.kind, let via = record.via,
                  attachment(issue, record.session) == nil else { return }
            places[SessionLinkStore.seenKey(issue, record.session)] = attachments.count
            placesOfSession[record.session, default: []].append(attachments.count)
            attachments.append(SessionAttachment(issue: issue, kind: kind, session: record.session, tool: record.tool ?? "unknown",
                                                 since: record.at, via: via, lastSeen: nil))
        }

        /// A sighting of a session, for one issue or for the session as a whole.
        mutating func see(_ record: SessionLinkRecord) {
            lastStamp[SessionLinkStore.seenKey(record.issue, record.session)] = record.at
            let seen: [Int]
            if let issue = record.issue {
                seen = places[SessionLinkStore.seenKey(issue, record.session)].map { [$0] } ?? []
            } else {
                seen = placesOfSession[record.session] ?? []
            }
            for index in seen { attachments[index].lastSeen = record.at }
        }
    }

    private static func fold(_ records: [SessionLinkRecord]) -> State {
        var state = State()
        for record in records {
            switch record.op {
            case .attach: state.attach(record)
            case .seen: state.see(record)
            }
        }
        return state
    }

    fileprivate static func seenKey(_ issue: String?, _ session: String) -> String {
        "\(session)\u{1F}\(issue?.lowercased() ?? "")"
    }

    private static func trim(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The file keeps whole seconds, so what attach returns equals what is read back.
    private static func whole(_ date: Date) -> Date { Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down)) }

    // MARK: File

    private func load() throws -> [SessionLinkRecord] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let text = try String(contentsOf: url, encoding: .utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return JSONLinesFile.decode(SessionLinkRecord.self, from: text, using: decoder, owner: "session links").records
    }

    private func append(_ record: SessionLinkRecord) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let line = try encoder.encode(record) + Data("\n".utf8)
        try JSONLinesFile.append(line, to: url)
    }
}
