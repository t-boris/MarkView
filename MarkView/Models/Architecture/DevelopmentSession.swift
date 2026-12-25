import Foundation
import MarkViewCore

/// The time a Development session goes by: the moment now, and a wait. The app's is the system's; a test moves its own.
struct DevelopmentClock: Sendable {
    var now: @Sendable () -> Date
    /// Returns after `seconds`, or earlier when its task is cancelled.
    var sleep: @Sendable (TimeInterval) async -> Void

    static let system = DevelopmentClock(now: { Date() }, sleep: { seconds in
        try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
    })
}

/// The Development view of one open project: whether it is on, and the session it shows. The session baseline is the
/// content of the project's files at the first switch-on after the project opened; everything shown is the difference
/// between that baseline and the files now, so a file that is identical to the baseline again is no change. All of it
/// is in memory: nothing about a session is written to disk, and it ends with the project.
///
/// The baseline and the differences come from the same scanner the review of observed file changes uses
/// (`ProjectChangeScanner`), with a baseline of its own; changes arrive through `ProjectChangeWatcher`. The files keep
/// being followed while the view is off, so switching it on again shows what differs then.
///
/// The Organism's diff of the session costs two analyses of the whole project, so it is made only for a project whose
/// Organism the person has analysed in this window: the baseline once, and the files now again after they have been
/// quiet for `organismQuiet` seconds. The marks need none of it: they follow the differing files at once.
@MainActor
final class DevelopmentSession: ObservableObject {
    /// A differing file whose line-by-line difference from the baseline the file change viewer shows.
    struct Inspection {
        let change: ProjectChange
        /// When the session baseline was taken.
        let since: Date
    }

    /// Counts every change of what the pages show: they send the state again when it rises.
    @Published private(set) var revision = 0
    @Published private(set) var inspected: Inspection?

    private(set) var isOn = false
    /// When the session baseline was taken; nil until the view is switched on for the first time.
    private(set) var startedAt: Date?
    /// False while the baseline is being read.
    private(set) var isReady = false
    /// Every file that differs from the baseline now, represented in the X-Ray or not.
    private(set) var changes: [ProjectChange] = []
    private(set) var activity = DevelopmentActivity()
    private(set) var ledger = DevelopmentAnalysisLedger()
    /// The Organism's diff of the session, and whether it is older than the files.
    private(set) var organismDiff: OrganismRevisionDiff?
    var organismBehind: Bool {
        guard let coverage = organismCoverage(), !changes.isEmpty else { return false }
        return organismSignature != signature(of: changes.map(Self.fileChange), includesTestsAndDocs: coverage)
    }
    /// Whether the Organism's diff of the session is made at all: the project's Organism has been analysed here.
    var organismInUse: Bool { organismCoverage() != nil }
    /// The project paths of every file an X-Ray of the project has had an element for in this session: a file that
    /// was removed is still one of them after the X-Ray no longer draws it.
    var representedPaths = Set<String>()
    /// Seconds without a file change before the Organism is analysed again.
    static let organismQuiet: TimeInterval = 5

    private let project: any ProjectProviding
    /// Whether the Organism of the project shows tests and documents, which its diff then covers too; nil while the
    /// project's Organism has not been analysed in this window.
    private let organismCoverage: @MainActor () -> Bool?
    /// The project paths of the files the project's X-Ray has an element for now.
    private let drawnPaths: @MainActor () -> Set<String>
    /// Optional hook triggered once when files are added or deleted while Development is on so the X-Ray can rescan.
    private let onStructureChanged: (@MainActor () -> Void)?
    let clock: DevelopmentClock
    private let scanner = ProjectChangeScanner()
    private var watcher: ProjectChangeWatcher?
    private let tasks = TaskBag()
    /// The project folder the session belongs to.
    private var root: URL?
    /// Rises with every new baseline, so work started for an earlier one is dropped when it ends.
    private(set) var generation = 0
    private var isScanning = false
    private var scanPending = false
    private var isAnalysing = false
    private var analysisPending = false
    private var isAnalysingOrganism = false
    /// The baseline as the Organism reads it, analysed once per session for one choice of tests and documents.
    private var baselineSide: (side: DevelopmentOrganismDiff.Side, includesTestsAndDocs: Bool)?
    /// What the Organism's diff was last computed for.
    private var organismSignature = ""

    init(project: any ProjectProviding, drawnPaths: @escaping @MainActor () -> Set<String>,
         organismCoverage: @escaping @MainActor () -> Bool?, clock: DevelopmentClock = .system,
         onStructureChanged: (@MainActor () -> Void)? = nil) {
        self.project = project
        self.drawnPaths = drawnPaths
        self.organismCoverage = organismCoverage
        self.clock = clock
        self.onStructureChanged = onStructureChanged
    }

    // MARK: - The person's controls

    /// Switch the view on or off for every X-Ray tab of the project. The first switch-on takes the baseline; later
    /// ones show the same session.
    func setOn(_ on: Bool) {
        guard on != isOn, !on || project.root != nil else { return }
        isOn = on
        if on, startedAt == nil {
            takeBaseline()
        } else if on {
            analyse()
            analyseOrganism()
        }
        revision += 1
    }

    /// Take a new baseline now: every mark of the session before it is gone, and cannot be brought back.
    func startOver() {
        guard isOn, startedAt != nil else { return }
        takeBaseline()
        revision += 1
    }

    /// Show the line-by-line difference of the file at the project path `path`; false when it does not differ.
    func inspect(_ path: String) -> Bool {
        guard let startedAt, let change = changes.first(where: { $0.path == path }) else { return false }
        inspected = Inspection(change: change, since: startedAt)
        return true
    }

    func endInspection() { inspected = nil }

    /// The project closes or another one opens: the session ends, and the next switch-on starts a new one.
    func reset() {
        clearSession()
        isOn = false
        startedAt = nil
        root = nil
        watcher?.stop()
        watcher = nil
        revision += 1
    }

    // MARK: - Baseline

    private func clearSession() {
        generation += 1
        tasks.cancelAll()
        isReady = false
        isScanning = false
        scanPending = false
        isAnalysing = false
        analysisPending = false
        isAnalysingOrganism = false
        changes = []
        activity = DevelopmentActivity()
        ledger = DevelopmentAnalysisLedger()
        organismDiff = nil
        organismSignature = ""
        baselineSide = nil
        representedPaths = []
        inspected = nil
    }

    private func takeBaseline() {
        guard let root = project.root else { return }
        clearSession()
        self.root = root
        startedAt = clock.now()
        let generation = self.generation
        tasks.store(Task { [weak self, scanner] in
            let opened: Bool
            do {
                try await scanner.open(root)
                opened = true
            } catch is CancellationError {
                return
            } catch {
                AppLog.workspace.error("The Development session could not read the project: \(error.localizedDescription)")
                opened = false
            }
            guard let self, generation == self.generation else { return }
            if opened { self.baselineTaken(root) } else { self.reset() }
        }, for: "baseline")
    }

    private func baselineTaken(_ root: URL) {
        isReady = true
        // What the X-Ray draws at the baseline: a file removed before any tab asked for the state is still one of them.
        representedPaths.formUnion(drawnPaths())
        if watcher?.root != root {
            watcher?.stop()
            let watcher = ProjectChangeWatcher(root: root) { [weak self] in self?.filesChanged() }
            watcher.start()
            self.watcher = watcher
        }
        revision += 1
        // What changed while the baseline was being read is found by the first scan.
        filesChanged()
    }

    // MARK: - Changes

    /// Compare the files with the baseline again; a change that arrives during a scan starts one more scan after it.
    func filesChanged() {
        guard isReady else { return }
        guard !isScanning else { scanPending = true; return }
        isScanning = true
        let generation = self.generation
        tasks.store(Task { [weak self, scanner] in
            let found = try? await scanner.refresh()
            guard let self, generation == self.generation else { return }
            self.isScanning = false
            if let found { self.apply(found) }
            if self.scanPending {
                self.scanPending = false
                self.filesChanged()
            }
        }, for: "scan")
    }

    private func apply(_ found: [ProjectChange]) {
        let before = changes.map(Self.fileChange)
        let after = found.map(Self.fileChange)
        changes = found
        activity.observe(after, at: clock.now())
        ledger.keep(only: Set(after.map(\.path)))
        if let inspected {
            self.inspected = found.first { $0.path == inspected.change.path }.map { Inspection(change: $0, since: inspected.since) }
        }
        scheduleQuietMoment()
        guard before != after else { return }
        let beforeAdded = Set(before.filter { $0.status == .added }.map(\.path))
        let afterAdded = Set(after.filter { $0.status == .added }.map(\.path))
        if isOn, !afterAdded.subtracting(beforeAdded).isEmpty {
            onStructureChanged?()
        }
        revision += 1
        analyse()
        analyseOrganism()
    }

    static func fileChange(_ change: ProjectChange) -> DevelopmentFileChange {
        let status: DevelopmentStatus
        switch change.kind {
        case .added: status = .added
        case .modified: status = .modified
        case .deleted: status = .removed
        }
        return DevelopmentFileChange(path: change.path, status: status, fingerprint: change.fingerprint)
    }

    /// The indicator of a file stops animating 60 seconds after its last change: draw again at that moment.
    private func scheduleQuietMoment() {
        guard let moment = activity.nextQuietMoment(after: clock.now()) else {
            tasks.cancel(key: "quiet")
            return
        }
        let delay = max(0.05, moment.timeIntervalSince(clock.now()))
        tasks.store(Task { [weak self, clock] in
            await clock.sleep(delay)
            guard let self, !Task.isCancelled else { return }
            self.revision += 1
            self.scheduleQuietMoment()
        }, for: "quiet")
    }

    // MARK: - Analysis

    /// Measure the differing files that changed since their last analysis. Only while the view is on; one analysis
    /// at a time, and one more after it when the files changed meanwhile.
    private func analyse() {
        guard isOn, isReady else { return }
        guard !isAnalysing else { analysisPending = true; return }
        let pending = Set(ledger.pending(changes.map(Self.fileChange)).map(\.path))
        guard !pending.isEmpty else { return }
        isAnalysing = true
        let work = changes.filter { pending.contains($0.path) }
        let generation = self.generation
        tasks.store(Task { [weak self] in
            let analyses = await Task.detached(priority: .utility) { DevelopmentMeasures.analyses(of: work) }.value
            guard let self, generation == self.generation else { return }
            self.isAnalysing = false
            for (path, analysis) in analyses { self.ledger.record(analysis, for: path) }
            self.revision += 1
            if self.analysisPending {
                self.analysisPending = false
                self.analyse()
            }
        }, for: "analysis")
    }

    // MARK: - The Organism's diff

    /// What an Organism diff is computed for: the differing files with their content, and what the Organism covers.
    private func signature(of current: [DevelopmentFileChange], includesTestsAndDocs: Bool) -> String {
        "\(includesTestsAndDocs)|" + current.map { "\($0.path)\u{0}\($0.fingerprint)" }.joined(separator: "\u{1}")
    }

    /// Bring the Organism's diff up to date once the files have been quiet: a change that arrives before then starts
    /// the wait again, and one that arrives during the analysis starts another after it.
    func analyseOrganism() {
        guard isOn, isReady, !isAnalysingOrganism, let coverage = organismCoverage() else { return }
        let current = changes.map(Self.fileChange)
        let wanted = signature(of: current, includesTestsAndDocs: coverage)
        guard wanted != organismSignature else { tasks.cancel(key: "organism"); return }
        guard !current.isEmpty else {
            tasks.cancel(key: "organism")
            organismSignature = wanted
            organismDiff = nil
            revision += 1
            return
        }
        let generation = self.generation
        let knownSide = baselineSide?.includesTestsAndDocs == coverage ? baselineSide?.side : nil
        tasks.store(Task { [weak self, scanner, clock] in
            await clock.sleep(Self.organismQuiet)
            guard let self, !Task.isCancelled, generation == self.generation else { return }
            self.isAnalysingOrganism = true
            let texts = await scanner.texts()
            let result = await Task.detached(priority: .utility) {
                DevelopmentMeasures.organismDiff(texts: texts, baseline: knownSide, includeTestsAndDocs: coverage)
            }.value
            guard generation == self.generation else { return }
            self.isAnalysingOrganism = false
            self.organismSignature = wanted
            self.organismDiff = result.diff
            self.baselineSide = (side: result.baseline, includesTestsAndDocs: coverage)
            self.revision += 1
            self.analyseOrganism()
        }, for: "organism")
    }
}
