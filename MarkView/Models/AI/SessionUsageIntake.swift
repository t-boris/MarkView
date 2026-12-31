import Foundation
import os
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Keeps the usage ledger current with the assistants' own session logs. It is the one reader of those logs in the app: the
/// usage indicators, the Cockpit panel and the AI Usage screen read the ledger it fills, and none of them opens a log.
///
/// A reading looks at every log file and reads what was appended since the last one, the newest files first, so the figures
/// of today are right before those of last month. Readings follow the changes in the log folders, at most one every `gap`
/// seconds. On a Mac with months of logs the first reading takes a while: `reading` says how far it is and `pause()` stops it.
///
/// `readNow(since:)` is for a figure somebody is about to save (what a Cockpit step used, the subagents of a call whose
/// session is deleted next): it reads the files written since that moment, ahead of everything else, and returns when they
/// are in the ledger. It reads them also while the person has the reading stopped: stopping is for the history.
@MainActor
final class SessionUsageIntake: ObservableObject {
    static let shared = SessionUsageIntake(ledger: AssistantUsage.ledger, home: AssistantUsage.logsHome)

    /// How far a reading is.
    struct Reading: Equatable, Sendable {
        var began: Date
        var files: Int
        var filesRead = 0
        var bytes: UInt64
        var bytesRead: UInt64 = 0
    }

    /// The reading under way that has something to read; nil when there is none.
    @Published private(set) var reading: Reading?
    /// Goes up whenever a reading changed the ledger: a figure made from the ledger before it is out of date.
    @Published private(set) var version = 0
    /// The person stopped the reading of the history. It goes on when they say so, and when the app starts again.
    @Published private(set) var paused = false
    /// Why an assistant's logs give the ledger nothing, by assistant; no entry for an assistant whose logs are read.
    @Published private(set) var problems: [CLITool: String] = [:]

    /// The least time between the starts of two readings that follow changes in the logs.
    nonisolated static let gap: TimeInterval = 10
    /// How often a long reading says that the ledger has more than before.
    private static let versionEvery: TimeInterval = 2

    private let readings: SessionLogReadings
    private let tasks = TaskBag()
    private var monitors: [ProjectChangeMonitor] = []
    /// The log folders followed so far.
    private var followed: Set<String> = []
    private var watching = false
    private var running = false
    /// The running reading takes every file; false for one that reads only what somebody waits for.
    private var runningAll = false
    /// The logs changed while a reading ran: another one follows it.
    private var again = false
    private var lastBegan = Date.distantPast
    private var lastVersion = Date.distantPast
    /// Callers of `readNow` the next reading is for, and those the running one answers.
    private var waiting: [(since: Date, continuation: CheckedContinuation<Void, Never>)] = []
    private var serving: [CheckedContinuation<Void, Never>] = []

    private static let delayKey = "delay"
    private static let readingKey = "reading"

    init(ledger: UsageLedger, home: URL) {
        readings = SessionLogReadings(
            readers: CLITool.usageTracked.compactMap { SessionLogReader(agent: $0, ledger: ledger, home: home) }, ledger: ledger)
    }

    /// Starts following the logs: a reading now, and one after every change in the log folders.
    func start() {
        guard !watching else { return }
        watching = true
        follow()
        request()
    }

    /// Follows the log folders that exist and are not followed yet. An assistant first used while MarkView runs has none when
    /// the app starts: its folder is followed from the first reading after it appeared.
    private func follow() {
        for folder in readings.watchedDirectories where !followed.contains(folder.path) && FileManager.default.fileExists(atPath: folder.path) {
            followed.insert(folder.path)
            monitors.append(ProjectChangeMonitor(root: folder, includeGenerated: true) { [weak self] in
                // task: hops onto the main actor from the file-system event callback; it only asks for a reading
                Task { @MainActor [weak self] in self?.request() }
            })
        }
    }

    /// Reads what the logs hold of the time since `since` and returns when it is in the ledger.
    func readNow(since: Date) async {
        await withCheckedContinuation { continuation in
            waiting.append((since, continuation))
            if !running {
                begin()
            } else if runningAll {
                // A reading of everything may take minutes: it ends after the part it is writing and goes on afterwards.
                readings.stop()
            }
        }
    }

    /// Stops the reading of the history after the part being written. What was read stays; the rest is read after `resume()`.
    func pause() {
        guard !paused else { return }
        paused = true
        tasks.cancel(key: Self.delayKey)
        if running && runningAll { readings.stop() }
    }

    func resume() {
        guard paused else { return }
        paused = false
        request()
    }

    // MARK: - One reading at a time

    /// The logs changed, or the reading may go on: everything unread is read, not sooner than `gap` after the last time.
    private func request() {
        guard !paused else { return }
        guard !running else { again = true; return }
        let wait = Self.gap - Date().timeIntervalSince(lastBegan)
        guard wait > 0 else { begin(); return }
        guard !tasks.contains(key: Self.delayKey) else { return }
        tasks.store(Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) } catch { return } // cancelled: a reading began, or was stopped
            self?.delayed()
        }, for: Self.delayKey)
    }

    private func delayed() {
        if !running && !paused { begin() }
    }

    /// A reading of what somebody waits for when somebody does, else of everything.
    private func begin() {
        let floor = waiting.map(\.since).min()
        serving = waiting.map(\.continuation)
        waiting = []
        (running, runningAll, again) = (true, floor == nil, false)
        if floor == nil {
            lastBegan = Date()
            tasks.cancel(key: Self.delayKey)
        }
        let projects = Settings.standard.value(Setting.recentProjects)
        readings.goOn()
        tasks.store(Task { [weak self, readings] in
            let (progress, input) = AsyncStream.makeStream(of: Reading.self, bufferingPolicy: .bufferingNewest(1))
            async let outcome = readings.run(projects: projects, floor: floor, report: { input.yield($0) }, ended: { input.finish() })
            for await reading in progress { self?.progressed(reading) }
            self?.finished(await outcome)
        }, for: Self.readingKey)
    }

    private func progressed(_ reading: Reading) {
        self.reading = reading
        guard reading.bytesRead > 0, Date().timeIntervalSince(lastVersion) >= Self.versionEvery else { return }
        lastVersion = Date()
        version += 1
    }

    private func finished(_ outcome: SessionLogReadings.Outcome) {
        running = false
        reading = nil
        if watching { follow() }
        if problems != outcome.problems { problems = outcome.problems }
        if outcome.changed {
            lastVersion = Date()
            version += 1
        }
        let served = serving
        serving = []
        for continuation in served { continuation.resume() }
        if !waiting.isEmpty {
            begin()
        } else if paused {
            return
        } else if outcome.left {
            // Files older than what was asked for, or a reading cut short for somebody who waited.
            begin()
        } else if again {
            request()
        }
    }
}

/// The work of the readings, on one serial queue.
// unchecked Sendable: `readers` and `filedAmong` are touched only on `queue`, a serial queue; `stopped` is behind a lock.
private final class SessionLogReadings: @unchecked Sendable {
    struct Outcome: Sendable {
        /// The ledger has more than before.
        var changed = false
        /// Files with something unread were left: older than the reading was for, or it was stopped.
        var left = false
        var problems: [CLITool: String] = [:]
    }

    private let queue = DispatchQueue(label: "markview.session-usage", qos: .utility)
    private let readers: [SessionLogReader]
    private let ledger: UsageLedger
    private let stopped = OSAllocatedUnfairLock(initialState: false)
    /// The projects the sessions nobody started from MarkView were last filed among.
    private var filedAmong: Set<String>?

    init(readers: [SessionLogReader], ledger: UsageLedger) {
        self.readers = readers
        self.ledger = ledger
    }

    var watchedDirectories: [URL] { readers.flatMap(\.watchedDirectories) }

    /// The reading under way ends after the part it is writing.
    func stop() {
        stopped.withLock { $0 = true }
    }

    /// The next reading runs to its end unless it is stopped after this.
    func goOn() {
        stopped.withLock { $0 = false }
    }

    /// One reading of the assistants' logs, off the caller's thread: of every file, or with `floor` of the files written
    /// since then. `projects` are the folders the person opened as projects; `report` is told how far the reading is, a few
    /// times a second, and `ended` that it will say no more.
    func run(projects: [String], floor: Date?, report: @escaping @Sendable (SessionUsageIntake.Reading) -> Void,
             ended: @escaping @Sendable () -> Void) async -> Outcome {
        await withCheckedContinuation { continuation in
            queue.async {
                let outcome = self.read(projects: projects, floor: floor, report: report)
                ended()
                continuation.resume(returning: outcome)
            }
        }
    }

    private func read(projects: [String], floor: Date?, report: (SessionUsageIntake.Reading) -> Void) -> Outcome {
        var outcome = Outcome()
        var files: [(reader: SessionLogReader, file: SessionLogFile)] = []
        for reader in readers {
            let survey = reader.survey()
            reader.forget(survey.gone)
            files += survey.unread.map { (reader, $0) }
        }
        files.sort { $0.file.modified > $1.file.modified }
        if let floor {
            // A call made since `floor` is in a file written since then.
            let fresh = files.filter { $0.file.modified >= floor.addingTimeInterval(-1) }
            outcome.left = fresh.count < files.count
            files = fresh
        }
        // A project is a folder the person opened as one, or one MarkView made a call or started a session for.
        let known = Set(projects.map { AssistantUsage.project(URL(fileURLWithPath: $0, isDirectory: true)) }).union(ledger.projects())
        var reading = SessionUsageIntake.Reading(began: Date(), files: files.count, bytes: files.reduce(0) { $0 + $1.file.unread })
        var reported = Date.distantPast
        if !files.isEmpty { report(reading) }
        for (reader, file) in files {
            reader.read(file, projects: Array(known), advanced: { bytes in
                reading.bytesRead += bytes
                guard Date().timeIntervalSince(reported) >= 0.25 else { return }
                reported = Date()
                report(reading)
            }, goOn: { !stopped.withLock { $0 } })
            if stopped.withLock({ $0 }) {
                outcome.left = true
                break
            }
            reading.filesRead += 1
        }
        outcome.changed = reading.bytesRead > 0
        if filedAmong != known {
            do {
                if try ledger.fileOutsideSessions(among: Array(known)) > 0 { outcome.changed = true }
                filedAmong = known
            } catch {
                AppLog.app.error("[SessionUsageIntake] sessions were not filed: \(error.localizedDescription, privacy: .public)")
            }
        }
        for reader in readers {
            if let problem = reader.problem { outcome.problems[reader.agent] = problem }
        }
        return outcome
    }
}
