import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// unchecked Sendable: the formatter is private and every use is serialized by the lock.
private final class TransitionTimestampFormatter: @unchecked Sendable {
    private let lock = NSLock()
    private let formatter: ISO8601DateFormatter = {
        let value = ISO8601DateFormatter()
        value.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return value
    }()

    func string(from date: Date) -> String { lock.withLock { formatter.string(from: date) } }
    func date(from text: String) -> Date? { lock.withLock { formatter.date(from: text) } }
}

/// One line of `.dde/lifecycle/transitions.jsonl`.
struct TransitionRecord: Codable, Equatable, Identifiable, Sendable {
    enum Phase: String, Codable, Sendable {
        /// Journal: the operation is about to write the status.
        case begin
        /// The status was written and the transition counts.
        case applied
        /// The operation finished after an interruption (the status had been written, the record had not).
        case recovered
        /// The operation did not change the status (stale, write failure, interrupted before the write).
        case aborted
        /// A request that the rules refused (kept so the person can inspect blocked transitions, REQ-004).
        case rejected
        /// The stored status changed outside the service (DEC-015); `verified` is false until confirmed.
        case external
        /// Evidence now confirms an externally edited or overridden completion.
        case confirmed
        /// First sight of an issue: the status the history starts from.
        case baseline
        /// Outcome of a GitHub close or reopen (`githubOutcome`).
        case github
        /// A rule variant was assigned to the item (`to` is the variant id, `from` the earlier one; feature-3, DEC-019, DEC-024).
        case assignment
        /// A person's note that is evidence: manual work has started, or a delivery event happened (`humanEvidence`).
        case evidence
    }

    /// What a person's evidence note is about (REQ-004, DEC-018).
    enum HumanEvidenceKind: String, Codable, Sendable {
        case start
        case delivery
    }

    /// The operation id: the begin and the applied record of one transition share it.
    var id: UUID = UUID()
    var phase: Phase
    var command: String = ""
    var kind: IssueKind
    var issue: String
    var from: String = ""
    var to: String = ""
    var actor: LifecycleActor
    var at: Date = Date()
    var reason: String?
    var transitionKind: TransitionKind?
    var override: Bool = false
    var bypassed: [LifecycleCondition] = []
    var missing: [LifecycleCondition] = []
    var evidence: [String] = []
    var message: String?
    /// `external` records: false until confirmed. Others: nil.
    var verified: Bool?
    /// `github` records: the target ("#294") and how the write ended. `evidence` records of a delivery: the event.
    var target: String?
    var githubOutcome: GitHubWriteOutcome?
    /// The revision of the project workflow and the rule variant the record was decided under (feature-3, DEC-026); nil on
    /// records written before workflows existed.
    var workflowRevision: Int?
    var variant: String?
    var humanEvidence: HumanEvidenceKind?
    /// Workspace-relative path of a bug report (e.g. "docs/bugs/BUG-134-foo.md"), when known. Disambiguates reports sharing
    /// the same displayed bug ID; nil on older records or feature records.
    var reportPath: String? = nil

    /// The record changed the issue's status (or established it).
    var setsStatus: Bool {
        switch phase {
        case .applied, .recovered, .external, .baseline: return true
        default: return false
        }
    }
}

/// How a GitHub close or reopen ended (REQ-004 criterion 4).
enum GitHubWriteOutcome: String, Codable, Sendable {
    /// GitHub showed the new state afterwards.
    case confirmed
    /// GitHub refused or the call failed and the state is unchanged.
    case failed
    /// The call did not answer and the state afterwards could not be read: neither success nor failure is known.
    case unconfirmed
}

// MARK: - Storage

protocol TransitionStorage: AnyObject {
    func append(_ record: TransitionRecord) throws
    /// Every record, oldest first. Damaged lines are skipped.
    func load() throws -> [TransitionRecord]
}

/// `.dde/lifecycle/transitions.jsonl` of a project: append-only, one JSON object per line.
final class FileTransitionStorage: TransitionStorage {
    let url: URL
    private let lock = NSLock()

    /// What identifies the file as it was read. An append changes its size and a rewrite its modification time or identity, so a
    /// change by this app, another window or another process always shows.
    private struct Signature: Equatable {
        let size: Int64
        let seconds: Int
        let nanoseconds: Int
        let inode: UInt64
        let device: Int32
    }

    /// The records as last decoded, with the signature of the file they came from. Decoding every record (the ISO 8601 times above
    /// all) takes tens of milliseconds, and the lifecycle code asks for the history of each work item in turn, so without this a
    /// check of a project with 150 items re-read the whole log 150 times on the main thread (BUG-117).
    private var cached: (signature: Signature, records: [TransitionRecord])?

    init(url: URL) { self.url = url }

    convenience init(projectRoot: URL) {
        self.init(url: ProjectPaths.transitionsLog(projectRoot))
    }

    /// Times are kept to the millisecond, so what is read back orders against an observation made a moment before it.
    private static func timeFormatter() -> TransitionTimestampFormatter {
        TransitionTimestampFormatter()
    }

    private static func encoder() -> JSONEncoder {
        let formatter = timeFormatter()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(formatter.string(from: date))
        }
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    func append(_ record: TransitionRecord) throws {
        let line = try Self.encoder().encode(record) + Data("\n".utf8)
        lock.lock(); defer { lock.unlock() }
        let before = Self.signature(of: url)
        let prior = cached
        try JSONLinesFile.append(line, to: url)
        // Reuse the decoded history only when this append was the sole file change. A short or
        // concurrent write, replacement, or missing final newline forces the next load to re-read it.
        if let before, let prior, prior.signature == before, let after = Self.signature(of: url),
           after.inode == before.inode, after.device == before.device,
           after.size == before.size + Int64(line.count) {
            let formatter = Self.timeFormatter()
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .custom { decoder in
                let text = try decoder.singleValueContainer().decode(String.self)
                guard let date = formatter.date(from: text) else {
                    throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a time: \(text)"))
                }
                return date
            }
            // A line that does not read back as written leaves no cache: the next load reads the file again.
            if let normalized = StoredJSON.decode(TransitionRecord.self, from: line, using: decoder, owner: "transition log") {
                cached = (after, prior.records + [normalized])
                return
            }
        }
        cached = nil
    }

    private static func signature(of url: URL) -> Signature? {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        return Signature(size: Int64(info.st_size), seconds: info.st_mtimespec.tv_sec, nanoseconds: info.st_mtimespec.tv_nsec,
                         inode: info.st_ino, device: info.st_dev)
    }

    func load() throws -> [TransitionRecord] {
        lock.lock(); defer { lock.unlock() }
        // Taken before the read: a write that lands in between leaves the cache one step behind the file, never ahead of it.
        guard let signature = Self.signature(of: url) else { cached = nil; return [] }
        if let cached, cached.signature == signature { return cached.records }
        let text = try String(contentsOf: url, encoding: .utf8)
        let formatter = Self.timeFormatter()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            guard let date = formatter.date(from: text) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a time: \(text)"))
            }
            return date
        }
        let records = JSONLinesFile.decode(TransitionRecord.self, from: text, using: decoder, owner: "transition log").records
        cached = (signature, records)
        return records
    }
}
