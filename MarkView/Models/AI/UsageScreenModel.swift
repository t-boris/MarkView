import Combine
import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// A feature or a bug a chat can be filed under.
struct UsageAssignable: Identifiable, Hashable, Sendable {
    var task: UsageTask
    var title: String
    /// What it is and how far it is: "Feature · in-progress".
    var note: String

    var id: String { task.key }
}

/// What a window knows of the tasks of its project. The AI Usage screen names a task, opens it and offers it for a chat
/// through this, so the screen names no feature domain.
@MainActor
struct UsageTaskDirectory {
    /// The title of a feature, a bug or a QA scenario of the project; nil for one the project does not have.
    let title: (UsageTask) -> String?
    /// The titles of the project's Cockpit runs by run id, read from their files.
    let runTitles: () async -> [String: String]
    /// Shows the task in the window.
    let open: (UsageTask) -> Void
    /// The features and bugs a chat can be filed under, those being worked on first.
    let assignable: () -> [UsageAssignable]
}

/// The AI Usage tool of a window (feature ai-usage-ledger, REQ-007): what the person chose to see, and the report the ledger
/// gives for it. The ledger is read off the main thread, again after every write to it while the screen is shown; a screen
/// nobody looks at reads nothing and catches up when it is shown.
@MainActor
final class UsageScreenModel: ObservableObject {
    @Published private(set) var query = UsageQuery()
    /// Nil until the ledger was read for the first time.
    @Published private(set) var report: UsageReport?
    /// Why the ledger refused the last assignment; nil when it did not.
    @Published private(set) var problem: String?
    /// The titles of this project's Cockpit runs, by run id.
    @Published private(set) var runTitles: [String: String] = [:]

    /// The reading of the assistants' logs, whose progress the screen shows.
    let intake: SessionUsageIntake
    /// The project of the window's folder as the ledger names it; nil while the window has no folder.
    private(set) var project: String?

    private let ledger: UsageLedger
    private let directory: UsageTaskDirectory
    private let tasks = TaskBag()
    private var changes: AnyCancellable?
    private var visible = false
    /// The ledger changed, or the query did, while nobody looked.
    private var stale = true
    private var loading = false
    /// The ledger changed while it was being read.
    private var again = false
    /// The next reading that follows a write starts no sooner: a reading of a large ledger takes seconds.
    private var earliest = Date.distantPast
    private var restored = false
    private var asked: UsageTask?
    private var askedRuns: Set<String> = []

    /// The least time between two readings that follow writes.
    static let pace: TimeInterval = 2
    private static let loadKey = "load"
    private static let paceKey = "pace"
    private static let namesKey = "names"

    init(ledger: UsageLedger, intake: SessionUsageIntake, directory: UsageTaskDirectory) {
        self.ledger = ledger
        self.intake = intake
        self.directory = directory
        changes = NotificationCenter.default.publisher(for: UsageLedger.didChange, object: ledger)
            .throttle(for: .seconds(Self.pace), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in
                // task: hops onto the main actor from the notification's callback; it only asks for a reading
                Task { @MainActor [weak self] in self?.ledgerChanged() }
            }
    }

    // MARK: - The window

    /// The tool is opened for the folder `root`.
    func prepare(_ root: URL) {
        let opened = AssistantUsage.project(root)
        guard opened != project else { return }
        project = opened
        report = nil
        runTitles = [:]
        askedRuns = []
        stale = true
        if visible { load() }
    }

    /// The window lets go of its folder.
    func projectClosed() {
        tasks.cancelAll()
        loading = false
        again = false
        project = nil
        report = nil
        problem = nil
    }

    /// The screen is on the window: it shows the ledger as it is now. `kept` is what the window kept of the person's choices;
    /// it is taken the first time, since afterwards the choices are this model's and the window only follows them.
    func appeared(restoring kept: UsageQuery.Kept) {
        visible = true
        if !restored {
            restored = true
            query.kept = kept
        }
        showAsked()
        if stale || report?.query != query { load() }
    }

    /// The whole of `task`, a task of the window's project: asked for by the line on a feature or a bug. The screen shows it
    /// as soon as it is on the window, over the choices the window kept.
    func show(_ task: UsageTask) {
        asked = task
        if visible { showAsked() }
    }

    private func showAsked() {
        guard let task = asked else { return }
        asked = nil
        change { $0.show(task) }
    }

    func disappeared() {
        visible = false
    }

    // MARK: - What the person chooses

    func change(_ edit: (inout UsageQuery) -> Void) {
        var changed = query
        edit(&changed)
        guard changed != query else { return }
        query = changed
        load()
    }

    /// Files `chat` under `task`: its calls with no task, and the calls it makes from now on.
    func assign(_ chat: UsageChat, to task: UsageTask) {
        let ledger = ledger
        tasks.store(Task { [weak self] in
            let refusal = await Task.detached { () -> String? in
                do {
                    try ledger.assign(assistant: chat.assistant, session: chat.session, in: chat.project, to: task)
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }.value
            guard let self, !Task.isCancelled else { return }
            self.problem = refusal
            self.load()
        }, for: "assign:" + chat.id)
    }

    func open(_ task: UsageTask) {
        directory.open(task)
    }

    var assignable: [UsageAssignable] { directory.assignable() }

    /// The title the window has for a task of its own project.
    func knownTitle(of task: UsageTask) -> String? {
        task.kind == UsageTask.Kind.cockpit ? runTitles[task.id] : directory.title(task)
    }

    // MARK: - Reading the ledger

    private func ledgerChanged() {
        guard project != nil else { return }
        guard visible else { stale = true; return }
        guard !loading else { again = true; return }
        let wait = earliest.timeIntervalSinceNow
        guard wait > 0 else { load(); return }
        guard !tasks.contains(key: Self.paceKey) else { return }
        tasks.store(Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.load()
        }, for: Self.paceKey)
    }

    private func load() {
        guard let project else { return }
        guard visible else { stale = true; return }
        guard !loading else { again = true; return }
        tasks.cancel(key: Self.paceKey)
        loading = true
        again = false
        stale = false
        let query = query, ledger = ledger, began = Date()
        tasks.store(Task { [weak self] in
            let report = await Task.detached(priority: .userInitiated) {
                UsageReport.make(query, project: project, ledger: ledger)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.loaded(report, for: project, took: Date().timeIntervalSince(began))
        }, for: Self.loadKey)
    }

    private func loaded(_ made: UsageReport, for project: String, took: TimeInterval) {
        loading = false
        earliest = Date().addingTimeInterval(max(Self.pace, 3 * took))
        guard project == self.project, made.query == query else {
            // The person chose something else, or the window another folder, while it was read.
            load()
            return
        }
        report = made
        nameRuns(in: made)
        if again {
            again = false
            ledgerChanged()
        }
    }

    /// Asks the window for the titles of its Cockpit runs when the report shows a run it has no title for. A run that has
    /// none (its file is gone) is asked for once.
    private func nameRuns(in report: UsageReport) {
        var shown = report.rows.map(\.key) + (report.largestTask.map { [$0.key] } ?? [])
        if report.query.by != .task { shown = report.largestTask.map { [$0.key] } ?? [] }
        var runs = Set(shown.filter { self.project(of: $0, in: report.query) == project }
            .compactMap { UsageTask(key: $0.value) }.filter { $0.kind == UsageTask.Kind.cockpit }.map(\.id))
        runs.formUnion(report.calls.filter { $0.project == project }.compactMap(\.task).filter { $0.kind == UsageTask.Kind.cockpit }.map(\.id))
        let missing = runs.subtracting(runTitles.keys).subtracting(askedRuns)
        guard !missing.isEmpty else { return }
        askedRuns.formUnion(missing)
        tasks.store(Task { [weak self] in
            guard let titles = await self?.directory.runTitles(), !Task.isCancelled else { return }
            self?.runTitles = titles
        }, for: Self.namesKey)
    }

    /// The project a row's task belongs to: the row's own, else the one project everything shown is of.
    func project(of key: UsageRowKey, in query: UsageQuery) -> String? {
        key.project ?? query.filters.first { $0.dimension == .project }?.value ?? (query.scope == .project ? project : nil)
    }
}
