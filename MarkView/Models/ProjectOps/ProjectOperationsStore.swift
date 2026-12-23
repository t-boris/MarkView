import AppKit
import Combine
import Foundation
import UserNotifications
import MarkViewCore

@MainActor
final class ProjectOperationsStore: ObservableObject {
    private static var stores: [String: ProjectOperationsStore] = [:]
    /// The store of a project folder; the first window that asks makes it, and its questions go through that window's `prompts`.
    static func forRoot(_ root: URL, prompts: any UserPrompts) -> ProjectOperationsStore {
        let canonical = ProjectOperationDiscovery.canonical(root)
        if let existing = stores[canonical.path] { return existing }
        let store = ProjectOperationsStore(root: canonical, prompts: prompts)
        stores[canonical.path] = store
        return store
    }

    static func existing(rootPath: String) -> ProjectOperationsStore? {
        stores[ProjectOperationDiscovery.canonical(URL(fileURLWithPath: rootPath)).path]
    }

    static func stopAllBeforeQuit(prompts: any UserPrompts) async -> Bool {
        let active = stores.values.flatMap { $0.runs.values }.filter(\.isActive)
        guard !active.isEmpty else { await finishWritesBeforeQuit(); return true }
        let stop = UserPrompt(
            title: "Stop running project operations before quitting?",
            detail: active.map { $0.snapshot.label + ($0.snapshot.environment.map { " (\($0))" } ?? "") }.joined(separator: "\n"),
            buttons: ["Keep working", "Stop operations and quit"])
        guard prompts.confirm(stop, proceedingWith: 1) else { return false }
        for store in stores.values { store.cancelForClose() }
        while stores.values.contains(where: { $0.runs.values.contains(where: \.isActive) }) {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        await finishWritesBeforeQuit()
        return true
    }

    /// The edits and run records the person's last actions started are on disk before the application ends, and the reads and the
    /// discovery that were running stop.
    private static func finishWritesBeforeQuit() async {
        for store in stores.values {
            store.discoveryTask?.cancel()
            store.tasks.cancelAll()
            await store.writes.drain()
        }
    }

    let root: URL
    /// How the store asks the person before it runs, adopts, accepts, rejects or cancels something (`AR-22`).
    let prompts: any UserPrompts
    @Published var document = ProjectOperationsDocument()
    @Published var fileError: String?
    @Published var hasFile = false
    @Published var lastRuns: [String: ProjectOperationLastRun] = [:]
    @Published var runs: [String: ProjectOperationRun] = [:]
    @Published var revision = 0
    @Published var message: String? { didSet { revision += 1 } }
    @Published var discoveryPhase: String?
    @Published var discoveryReport: ProjectOperationDiscoveryReport?
    @Published var sourcesChanged = false
    var discoveryTask: Task<Void, Never>?
    /// The reads this store starts (the history, the operations file, the sources' signature) and the start of a run: they end with the
    /// store, which is one per project folder for as long as the application runs, and a second start of one kind replaces the first.
    let tasks = TaskBag()
    /// The edits and the run records, written in the order they were asked for (see `ProjectOperationWrites`).
    let writes: ProjectOperationWrites
    /// The poll that reads the definition file again, a job of the app's scheduler (`AR-19`): paused while the app is in the background.
    private var pollKey: String { "project-operations-" + root.path }
    private var lastFileData: Data?
    private var refreshInFlight = false
    private var stalenessTick = 0
    var stalenessInFlight = false
    @TaskLocal static var suppressSystemNotifications = false
    var suppressNotifications = false
    let notificationsEnabled: Bool

    private init(root: URL, prompts: any UserPrompts) {
        notificationsEnabled = !Self.suppressSystemNotifications
        self.root = root
        self.prompts = prompts
        writes = ProjectOperationWrites(root: root)
        if UNUserNotificationCenter.current().delegate == nil {
            UNUserNotificationCenter.current().delegate = ProjectOperationNotificationRouter.shared
        }
        refresh()
        tasks.store(Task {
            let previous = (try? await Task.detached { try ProjectOperationHistory.load(root: root) }.value) ?? [:]
            for (id, var record) in previous where record.state == "running" || record.state == "cancelling" {
                record.state = "interrupted"
                record.ended = Date()
                writes.record(record)
                lastRuns[id] = record
            }
            for (id, record) in previous where lastRuns[id] == nil { lastRuns[id] = record }
            revision += 1
        }, for: "history")
        let key = pollKey
        PollingScheduler.app.every(1.5, key: key) { [weak self] in
            guard let self else { PollingScheduler.app.stop(key: key); return }
            self.refresh()
            self.stalenessTick += 1
            if self.stalenessTick >= 10 {
                self.stalenessTick = 0
                self.checkSourceSignature()
            }
        }
        if Settings.standard.contains(fingerprintsKey) { checkSourceSignature() }
    }

    var operations: [ProjectOperation] { fileError == nil ? document.operations.filter { !$0.deleted } : [] }
    var deployOperations: [ProjectOperation] { operations.filter { $0.kind == "deploy" } }
    /// The operations shown up front (`ProjectOperation.primary`); the rest are found by search.
    var primaryOperations: [ProjectOperation] {
        let running = Set(runs.filter { $0.value.isActive }.keys)
        return ProjectOperation.primary(operations, running: running, lastStarted: lastRuns.mapValues(\.started))
    }
    var readOnly: Bool { document.version > 1 }

    func state(id: String) -> String? { runs[id]?.state ?? lastRuns[id]?.state }

    func unavailability(for operation: ProjectOperation) -> String? {
        if readOnly { return "Operations file version \(document.version) requires a newer MarkView." }
        let path = Self.resolve(operation.cwd, root: root)
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path.path, isDirectory: &directory) && directory.boolValue
            ? nil : "Working directory unavailable: " + path.path
    }


    /// What one read of the definition file found.
    private enum DefinitionRead: Sendable {
        case failed(String)
        case file(ProjectOperationsDocument, data: Data?, exists: Bool)
    }

    func refresh() {
        guard !refreshInFlight else { return }
        refreshInFlight = true
        let root = self.root
        tasks.store(Task {
            let result = await Task.detached { ProjectOperationsStore.readDefinition(root: root) }.value
            refreshInFlight = false
            adopt(result)
        }, for: "refresh")
    }

    private nonisolated static func readDefinition(root: URL) -> DefinitionRead {
        let file = ProjectOperationsFile.url(root: root)
        let exists = FileManager.default.fileExists(atPath: file.path)
        do {
            let data = exists ? try Data(contentsOf: file) : nil
            let document = try ProjectOperationsFile.read(root: root)
            return .file(document, data: data, exists: exists)
        } catch { return .failed(error.localizedDescription) }
    }

    private func adopt(_ result: DefinitionRead) {
        switch result {
        case .failed(let error):
            if fileError != error { fileError = error; revision += 1 }
        case .file(let next, let data, let exists):
            guard lastFileData != data || fileError != nil else { return }
            document = next
            lastFileData = data
            hasFile = exists
            fileError = nil
            noteChangedDefinitions(next)
            revision += 1
        }
    }

    /// Tells each run whether its operation still reads as it did when the run started.
    private func noteChangedDefinitions(_ next: ProjectOperationsDocument) {
        for (id, run) in runs {
            if let current = next.operations.first(where: { $0.id == id && !$0.deleted }) {
                run.definitionNotice = current.command != run.snapshot.command || current.cwd != run.snapshot.cwd
                    ? "Definition changed since this run started" : nil
            } else {
                run.definitionNotice = "Operation removed since this run started"
            }
        }
    }

    /// Applies one UI action to the operations file. The edits are written one at a time in the order they were asked for, each on
    /// top of the file as the one before it left it (`ProjectOperationWrites`), so none is dropped by another; it reloads first, so a
    /// hand edit or git update is not lost either.
    func change(_ edit: @escaping @Sendable (inout ProjectOperationsDocument) throws -> Void) {
        writes.edit(edit) { [self] result in
            switch result {
            case .success(let next):
                document = next
                fileError = nil
                refresh()
            case .failure(let error):
                fileError = error.localizedDescription
                revision += 1
            }
        }
    }

    func save(_ operation: ProjectOperation) {
        change { document in
            try operation.validate()
            if let index = document.operations.firstIndex(where: { $0.id == operation.id }) {
                document.operations[index] = operation
            } else {
                document.operations.append(operation)
            }
        }
    }

    func edit(id: String?, presenter: (any ProjectOperationsPresenter)? = nil) {
        guard !readOnly else { return }
        if let id, let operation = operations.first(where: { $0.id == id }) {
            presenter?.showOperationEditor(ProjectOperationEditRequest(operation: operation))
        } else if id == nil {
            presenter?.showOperationEditor(ProjectOperationEditRequest(operation: nil))
        }
    }

    func newID(kind: String, environment: String, target: String, label: String) -> String {
        let base = [kind, environment, target].filter { !$0.isEmpty }.joined(separator: "-")
        let source = base.isEmpty ? label : base
        let slug = source.lowercased().replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let stem = slug.isEmpty ? "operation" : slug
        var candidate = stem
        var number = 2
        let ids = Set(document.operations.map(\.id))
        while ids.contains(candidate) { candidate = "\(stem)-\(number)"; number += 1 }
        return candidate
    }

    func delete(id: String) {
        change { document in
            guard let index = document.operations.firstIndex(where: { $0.id == id }) else { return }
            if document.operations[index].origin == "discovered" { document.operations[index].deleted = true }
            else { document.operations.remove(at: index) }
        }
    }

    func adoptDiscovered(id: String) {
        guard let operation = operations.first(where: { $0.id == id }), let discovered = operation.discovered else { return }
        let adopt = UserPrompt(
            title: "Adopt the discovered command?",
            detail: "Command:\n\(discovered.command)\n\nWorking directory:\n\(discovered.cwd)",
            buttons: ["Keep current", "Adopt discovered"])
        guard prompts.confirm(adopt, proceedingWith: 1) else { return }
        change { document in
            guard let index = document.operations.firstIndex(where: { $0.id == id }),
                  let discovered = document.operations[index].discovered else { return }
            document.operations[index].command = discovered.command
            document.operations[index].cwd = discovered.cwd
        }
    }

    nonisolated static func resolve(_ path: String, root: URL) -> URL {
        if path == "~" { return FileManager.default.homeDirectoryForCurrentUser }
        if path.hasPrefix("~/") {
            return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(String(path.dropFirst(2))).standardizedFileURL
        }
        if path.hasPrefix("/") { return URL(fileURLWithPath: path).standardizedFileURL }
        return root.appendingPathComponent(path).standardizedFileURL
    }

    nonisolated static func storedPath(_ url: URL, root: URL) -> String {
        let target = url.standardizedFileURL.path
        let base = root.standardizedFileURL.path
        if target == base { return "." }
        if target.hasPrefix(base + "/") { return String(target.dropFirst(base.count + 1)) }
        let parent = root.deletingLastPathComponent().standardizedFileURL.path
        if target.hasPrefix(parent + "/") { return "../" + String(target.dropFirst(parent.count + 1)) }
        let grandparent = root.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL.path
        if target.hasPrefix(grandparent + "/") { return "../../" + String(target.dropFirst(grandparent.count + 1)) }
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        if target == home { return "~" }
        if target.hasPrefix(home + "/") { return "~/" + String(target.dropFirst(home.count + 1)) }
        if target.hasPrefix("/Users/") {
            let components = target.split(separator: "/")
            if components.count >= 2 {
                return "/Users/<user>/" + components.dropFirst(2).joined(separator: "/")
            }
        }
        return target
    }
}
