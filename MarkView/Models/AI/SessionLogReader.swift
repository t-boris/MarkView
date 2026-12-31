import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// A log file of an assistant with something in it that the ledger has not read.
struct SessionLogFile: Sendable {
    let url: URL
    let size: UInt64
    /// The bytes read before; 0 for a new file and for one that was rewritten since.
    let read: UInt64
    let modified: Date

    var unread: UInt64 { size - read }
}

/// What looking at an assistant's log folders found.
struct SessionLogSurvey: Sendable {
    /// Newest first.
    var unread: [SessionLogFile] = []
    /// Files read before that are no longer there; empty when a folder could not be listed.
    var gone: [String] = []
}

/// Reads the session logs of one assistant into the usage ledger (`UsageLedger`): every model call of every session, whoever
/// started it, becomes one entry. The assistant's format says what a line means (`SessionLogFormat`), `SessionLogFold` makes the
/// entries, and this class reads the files: each from where the last reading stopped, a part at a time, and each part is
/// written together with the place it ends at, so a part is counted once however the reading is interrupted.
///
/// A session MarkView told the ledger about is filed under what it said (a tab, a Cockpit step, its task); of a session a
/// one-shot call of MarkView keeps, only the calls of its subagents are taken, as parts of that call, since the call writes
/// what its own conversation used; every other session is one started outside MarkView, counted for the project its folder
/// is or lies in.
// unchecked Sendable: used only on `SessionUsageIntake`'s serial queue (or by one test), so two threads never touch it at once.
final class SessionLogReader: @unchecked Sendable {
    let agent: CLITool
    private let format: any SessionLogFormat
    private let roots: [URL]
    private let ledger: UsageLedger
    private let dates = SessionLogLine.timestampFormatter()
    /// How far each file is read, as the ledger has it; loaded when first needed.
    private var offsets: [String: UInt64]?
    /// The lines read since the app started that state usage, and those of them a call was read from.
    private var stated = 0
    private var counted = 0
    private var unreadable = false

    /// Nil for an assistant that keeps no session logs that can be read (`CLITool.hasLocalLogs`).
    init?(agent: CLITool, ledger: UsageLedger, home: URL) {
        guard let usage = agent.provider.usage, let format = usage.localLogs else { return nil }
        self.agent = agent
        self.format = format
        self.ledger = ledger
        roots = format.roots(in: home.appendingPathComponent(usage.dataDirectoryName))
    }

    /// The directories to watch for changes.
    var watchedDirectories: [URL] { roots }

    /// Why the assistant's logs give the ledger nothing; nil while they are read.
    var problem: String? {
        if !roots.contains(where: { FileManager.default.fileExists(atPath: $0.path) }) { return "No local logs in ~/\(agent.dataDirectoryName)" }
        if unreadable { return "Could not read the logs in ~/\(agent.dataDirectoryName)" }
        if stated > 0 && counted == 0 { return "\(agent.displayName) log format not recognised" }
        return nil
    }

    // MARK: - What there is to read

    func survey() -> SessionLogSurvey {
        var survey = SessionLogSurvey()
        let known = knownOffsets()
        var seen = Set<String>()
        var listed = true
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        for root in roots where FileManager.default.fileExists(atPath: root.path) {
            guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else {
                listed = false
                continue
            }
            for case let url as URL in enumerator where url.pathExtension == "jsonl" {
                guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
                seen.insert(url.path)
                let size = UInt64(max(0, values.fileSize ?? 0))
                let read = known[url.path] ?? 0
                guard size != read else { continue }
                // A file shorter than what was read of it was written anew: it is read from its start, and a call read
                // before is the same entry again.
                survey.unread.append(SessionLogFile(url: url, size: size, read: size < read ? 0 : read,
                                                    modified: values.contentModificationDate ?? .distantPast))
            }
        }
        survey.unread.sort { $0.modified > $1.modified }
        if listed {
            let prefixes = roots.map { $0.path.hasSuffix("/") ? $0.path : $0.path + "/" }
            survey.gone = known.keys.filter { path in !seen.contains(path) && prefixes.contains(where: path.hasPrefix) }
        }
        return survey
    }

    /// Forgets how far files that are gone were read; what was read from them stays in the ledger.
    func forget(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        do {
            try ledger.forgetLogs(paths)
            for path in paths { offsets?[path] = nil }
        } catch {
            AppLog.app.error("[SessionLogReader] marks not removed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func knownOffsets() -> [String: UInt64] {
        if let offsets { return offsets }
        let loaded = ledger.logOffsets()
        offsets = loaded
        return loaded
    }

    // MARK: - Reading a file

    /// Reads the unread part of `file` into the ledger. `projects` are the folders MarkView knows as projects. `goOn` is asked
    /// after every part written; reading stops there when it says no, and the next reading goes on from that place. `advanced`
    /// is told the bytes of each part.
    func read(_ file: SessionLogFile, projects: [String], advanced: (UInt64) -> Void, goOn: () -> Bool) {
        do {
            let handle = try FileHandle(forReadingFrom: file.url)
            defer { try? handle.close() }
            var fold = SessionLogFold(assistant: agent.rawValue, state: state(of: file))
            try handle.seek(toOffset: file.read)
            var offset = file.read
            var carry = Data()
            var more = true
            while more && offset + UInt64(carry.count) < file.size {
                // The reads and JSONSerialization's objects are autoreleased; drain them per part.
                try autoreleasepool {
                    let count = Int(min(Self.partSize, file.size - offset - UInt64(carry.count)))
                    guard let part = try handle.read(upToCount: count), !part.isEmpty else { more = false; return }
                    carry.append(part)
                    // Only complete lines; a line being written is read next time.
                    guard let lastNewline = carry.lastIndex(of: 0x0A) else { return }
                    take(carry[carry.startIndex..<lastNewline], into: &fold)
                    let taken = UInt64(lastNewline - carry.startIndex + 1)
                    carry = Data(carry[(lastNewline + 1)...])
                    offset += taken
                    try write(fold.drain(), of: file, upTo: offset, state: fold.state, projects: projects)
                    advanced(taken)
                }
                if !goOn() { break }
            }
        } catch {
            unreadable = true
            AppLog.app.error("[SessionLogReader] \(self.agent.rawValue, privacy: .public): a log was not read: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static let partSize: UInt64 = 8 << 20

    /// The state the reading of `file` stopped in. A state that is missing or cannot be read stands for a file read from its
    /// start: the caller's offset is then 0 as well, or the lines up to it are read without their context once.
    private func state(of file: SessionLogFile) -> SessionLogState {
        guard file.read > 0, let stored = ledger.logState(of: file.url.path) else { return SessionLogState() }
        do {
            return try JSONDecoder().decode(SessionLogState.self, from: Data(stored.utf8))
        } catch {
            AppLog.app.error("[SessionLogReader] the state of a log was not read: \(error.localizedDescription, privacy: .public)")
            return SessionLogState()
        }
    }

    private func take(_ lines: Data, into fold: inout SessionLogFold) {
        var lineStart = lines.startIndex
        while lineStart < lines.endIndex {
            let lineEnd = lines[lineStart...].firstIndex(of: 0x0A) ?? lines.endIndex
            let line = lines[lineStart..<lineEnd]
            lineStart = lineEnd + 1
            // Most lines (tool output, attachments) say nothing the account needs: skip them without decoding.
            guard format.markers.contains(where: { line.range(of: $0) != nil }) else { continue }
            switch format.read(line: Data(line), dates: dates) {
            case .nothing:
                continue
            case .unrecognised:
                stated += 1
            case .events(let events):
                for event in events {
                    if case .call = event { (stated, counted) = (stated + 1, counted + 1) }
                    fold.take(event)
                }
            }
        }
    }

    private func write(_ read: (entries: [UsageEntry], turns: [UsageTurnWork]), of file: SessionLogFile, upTo offset: UInt64,
                       state: SessionLogState, projects: [String]) throws {
        var told: [String: [UsageAttribution]] = [:]
        func known(_ session: String, at moment: Date) -> UsageAttribution? {
            guard !session.isEmpty else { return nil }
            let all = told[session] ?? ledger.attributions(assistant: agent.rawValue, session: session)
            told[session] = all
            return all.last { $0.since <= moment }
        }
        let entries = read.entries.compactMap { found -> UsageEntry? in
            var entry = found
            guard let attribution = known(entry.session, at: entry.started) else {
                entry.project = UsageFolders.project(of: entry.folder, among: projects)
                return entry
            }
            if let call = attribution.call {
                // A session a one-shot call of MarkView keeps: the call's own entry holds what the session's own conversation
                // used, as its run reported it. What its subagents used is in no report: those calls are parts of the call.
                guard entry.detail == SessionLogFold.subagent else { return nil }
                (entry.run, entry.operation, entry.detail, entry.seconds) = (call.key, call.operation, call.detail, 0)
            }
            (entry.project, entry.source, entry.task) = (attribution.project, attribution.source, attribution.task)
            if let work = attribution.work { entry.work = work }
            return entry
        }
        // A type of work somebody declared for the session is not replaced by what its turns show.
        let turns = read.turns.filter { turn in
            let latest = entries.last { $0.session == turn.session }?.started ?? Date()
            return known(turn.session, at: latest)?.work == nil
        }
        let text = String(decoding: try JSONEncoder().encode(state), as: UTF8.self)
        try ledger.record(entries, turns: turns, mark: UsageLogMark(path: file.url.path, offset: offset, state: text))
        offsets?[file.url.path] = offset
        // What MarkView was told about a session between the look above and the writing found none of these entries yet:
        // it is applied to them now. (A session a one-shot call keeps is told before its log is read.)
        for (session, before) in told {
            for attribution in ledger.attributions(assistant: agent.rawValue, session: session)
            where attribution.call == nil && !before.contains(attribution) {
                try ledger.attribute(attribution)
            }
        }
    }
}
