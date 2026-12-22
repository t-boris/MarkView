import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The Audit tool of a window (Project Audit, REQ-001): it measures the project when the person asks, keeps the last finished
/// run under `.dde/audit`, and holds what the tab is looking at (the period of the hotspots and the chosen modules).
/// Nothing runs by itself: opening the project or the tab only reads the saved run. The measurement runs off the main
/// actor; the host owns it in a `TaskBag`, so cancelling, switching the folder and closing the window end it.
@MainActor
final class AuditHost: ObservableObject {
    /// What a run is doing, for the progress line.
    enum Stage: Equatable {
        case listing
        case measuring(files: Int)
        case history
    }

    /// The last finished run of the open project, or nil when it was never audited.
    @Published private(set) var run: AuditRun?
    /// The stage of the run in progress, or nil when none is running.
    @Published private(set) var stage: Stage?
    /// Why the saved run cannot be shown or the last run did not finish.
    @Published private(set) var problem: String?
    /// The period the hotspots are ranked for; changing it re-ranks the saved run without measuring again (REQ-003).
    @Published var period: AuditPeriod = .sixMonths
    /// The modules the tab shows; empty is the whole project (REQ-010).
    @Published var scope: Set<String> = []

    private let tasks = TaskBag()
    private var root: URL?
    private static let store = SchemaVersionedStore<AuditRun>()
    private static let runKey = "run"

    static func runFile(_ root: URL) -> URL {
        ProjectPaths.auditFolder(root).appendingPathComponent("last-run.json")
    }

    /// What opening the Audit tab does: the saved run of the folder is read.
    func prepare(_ root: URL) { setRoot(root) }

    /// The folder finished opening. A run measuring another folder is dropped.
    func projectOpened(_ root: URL) { setRoot(root) }

    /// The window lets go of its folder.
    func projectClosed() { setRoot(nil) }

    /// The window closes: nothing it started goes on.
    func close() { tasks.cancelAll() }

    private func setRoot(_ newRoot: URL?) {
        guard root?.standardizedFileURL != newRoot?.standardizedFileURL else { return }
        tasks.cancelAll()
        root = newRoot
        stage = nil
        scope = []
        run = nil
        problem = nil
        guard let newRoot else { return }
        let loaded = Self.store.load(from: Self.runFile(newRoot))
        loaded.logProblem("AuditHost")
        run = loaded.value
        problem = loaded.problem
    }

    /// Run audit: lists and measures the project, reads its history, and replaces the shown run when it is finished.
    func start() {
        guard stage == nil, let root else { return }
        stage = .listing
        problem = nil
        tasks.store(Task { [weak self] in
            let started = Date()
            let files = await AuditSource.readFiles(root: root)
            guard !Task.isCancelled else { return }
            self?.stage = .measuring(files: files.texts.count)
            let measured = await AuditSource.measure(files.texts)
            guard !Task.isCancelled else { return }
            self?.stage = .history
            let git = await AuditSource.readGit(root: root)
            guard !Task.isCancelled, let self, self.root?.standardizedFileURL == root.standardizedFileURL else { return }
            // Whole seconds: the saved file keeps no fraction, and the run shown must equal the run read back.
            let finished = AuditRun(date: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)), commit: git.commit, uncommittedFiles: git.uncommittedFiles, history: git.history,
                                    files: measured.map(\.file), functions: measured.flatMap(\.functions),
                                    types: measured.flatMap(\.types), skipped: files.skipped)
            self.finish(finished, root: root, seconds: Date().timeIntervalSince(started))
        }, for: Self.runKey)
    }

    /// Cancel: the run stops and the previous result stays.
    func cancel() {
        tasks.cancel(key: Self.runKey)
        stage = nil
    }

    private func finish(_ finished: AuditRun, root: URL, seconds: TimeInterval) {
        stage = nil
        run = finished
        scope = scope.intersection(finished.modules)
        do {
            try FileManager.default.createDirectory(at: ProjectPaths.auditFolder(root), withIntermediateDirectories: true)
            try Self.store.save(finished, to: Self.runFile(root))
            problem = nil
        } catch {
            problem = "The run is shown but could not be saved: \(error.localizedDescription)"
        }
        // Counts and the duration only; no path and no file content (REQ-009).
        AppLog.store.info("Audit run: \(finished.files.count) files, \(finished.functions.count) functions, \(Int(seconds * 1000)) ms")
    }

    // MARK: What the tab shows

    /// The paths of the chosen scope in the shown run.
    var scopePaths: Set<String> { run?.paths(inModules: scope) ?? [] }

    /// Shows one module, or the whole project for nil.
    func show(module: String?) {
        scope = module.map { [$0] } ?? []
    }

    func toggle(module: String) {
        if scope.contains(module) { scope.remove(module) } else { scope.insert(module) }
    }
}
