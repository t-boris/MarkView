import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// What works of a project went on with because nobody answered their questions, kept with the project and shown over their results
/// (feature assistant-questions-as-notifications, REQ-002). `AIOperation` adds what a call assumed; a job that writes a file files the
/// assumptions of all its calls under that file. One per app: a window shows its project's part.
@MainActor
final class AssistantAssumptions: ObservableObject {
    static let shared = AssistantAssumptions()

    /// Where the person reads the result of a work.
    enum Place: Codable, Equatable, Sendable {
        /// The screen of a feature, by the name of the work's `AssistantWork.Screen`.
        case screen(String)
        /// A file of the project, or the folder of a feature; the path is relative to the project.
        case file(String)

        static func screen(_ screen: AssistantWork.Screen) -> Place { .screen(screen.rawValue) }
        static func file(_ url: URL, in project: URL?) -> Place? {
            project.flatMap { ProjectPaths.relativePath(of: url, under: $0) }.map(Place.file)
        }
    }

    struct Entry: Codable, Equatable, Sendable, Identifiable {
        let id: UUID
        /// The work, as the person knows it.
        let work: String
        let place: Place
        let assumptions: [String]
        let date: Date
    }

    /// The most entries a project keeps; the oldest go first.
    static let limit = 100

    @Published private var entries: [String: [Entry]] = [:]
    private let store = SchemaVersionedStore<[Entry]>()
    private var writing: Task<Void, Never>?

    // MARK: What a window shows

    /// Reads what the project kept, once.
    func load(_ project: URL) {
        guard let key = AssistantQuestions.key(of: project), entries[key] == nil else { return }
        let loaded = store.load(from: ProjectPaths.assistantAssumptionsFile(project))
        loaded.logProblem("Assumptions")
        entries[key] = loaded.value ?? []
    }

    /// Newest first.
    func entries(of project: URL, at place: Place) -> [Entry] {
        AssistantQuestions.key(of: project).flatMap { entries[$0] }?.filter { $0.place == place } ?? []
    }

    // MARK: What works leave

    func add(_ assumptions: [String], by work: String, to place: Place, in project: URL, now: Date = Date()) {
        guard !assumptions.isEmpty else { return }
        change(project) { $0.insert(Entry(id: UUID(), work: work, place: place, assumptions: assumptions, date: now), at: 0) }
    }

    /// What a finished job makes outdated among the entries of its file.
    enum Outdated: Equatable {
        /// The job wrote the whole file again.
        case all
        /// The job did this work on the same subject again.
        case work(String)
        /// The job changed a part: what the other parts assumed still holds.
        case none
    }

    /// Files what the calls of a job assumed under the file (or folder) that holds its result.
    func keep(_ job: AssumptionCollector, for file: URL, in project: URL, outdated: Outdated, now: Date = Date()) {
        let found = job.take()
        guard let place = Place.file(file, in: project) else { return }
        load(project)
        let isOutdated: (Entry) -> Bool = { entry in
            guard entry.place == place else { return false }
            switch outdated {
            case .all: return true
            case .work(let name): return entry.work == name
            case .none: return false
            }
        }
        guard !found.isEmpty || AssistantQuestions.key(of: project).flatMap({ entries[$0] })?.contains(where: isOutdated) == true else { return }
        change(project) { kept in
            kept.removeAll(where: isOutdated)
            kept.insert(contentsOf: found.map { Entry(id: UUID(), work: $0.work, place: place, assumptions: $0.assumptions, date: now) }, at: 0)
        }
    }

    /// The person has read it.
    func dismiss(_ id: UUID, in project: URL) { change(project) { $0.removeAll { $0.id == id } } }

    /// Waits until everything is on disk.
    func finishWrites() async { await writing?.value }

    private func change(_ project: URL, _ edit: (inout [Entry]) -> Void) {
        load(project)
        guard let key = AssistantQuestions.key(of: project) else { return }
        var kept = entries[key] ?? []
        edit(&kept)
        kept = Array(kept.prefix(Self.limit))
        entries[key] = kept
        let (store, file, saved, earlier) = (store, ProjectPaths.assistantAssumptionsFile(project), kept, writing)
        // task: one write after another, in the order of the changes; `finishWrites` waits for the last
        writing = Task.detached(priority: .utility) {
            await earlier?.value
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try store.save(saved, to: file, permissions: 0o600)
            } catch {
                AppLog.store.error("The assumptions of the assistants were not written: \(error.localizedDescription)")
            }
        }
    }
}

/// Gathers what the calls made inside one job assumed: the job knows only at its end which file holds the result.
// unchecked Sendable: `items` is read and written under `lock`.
final class AssumptionCollector: @unchecked Sendable {
    /// The job the current task belongs to; nil outside one.
    @TaskLocal static var current: AssumptionCollector?

    private let lock = NSLock()
    private var items: [(work: String, assumptions: [String])] = []

    func add(_ assumptions: [String], by work: String) {
        guard !assumptions.isEmpty else { return }
        lock.withLock {
            // The batches of one work are one entry, and the same assumption is said once.
            if let index = items.firstIndex(where: { $0.work == work }) {
                items[index].assumptions += assumptions.filter { !items[index].assumptions.contains($0) }
            } else {
                items.append((work, assumptions))
            }
        }
    }

    /// What was gathered so far, once: a job with two results files each part under its own.
    func take() -> [(work: String, assumptions: [String])] {
        lock.withLock {
            defer { items = [] }
            return items
        }
    }
}
