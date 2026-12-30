import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The person's choices of agent and model (`CockpitModelChoices`) and their file. They are the person's, not a project's: the
/// same models are chosen in every project, so every window's Cockpit shares the one store and sees a change at once. The file
/// is read and written off the main thread; a change made before it was read is applied to what was read.
@MainActor
final class CockpitModelChoicesStore: ObservableObject {
    /// The choices of the person at this Mac: `Application Support/MarkView/cockpit-model-choices.json`.
    static let person = CockpitModelChoicesStore(file: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MarkView", isDirectory: true).appendingPathComponent("cockpit-model-choices.json"))

    @Published private(set) var choices = CockpitModelChoices()
    /// Why the choices could not be read or kept; nil while all is well.
    @Published private(set) var problem: String?

    private let file: URL
    private var isRead = false
    private var waiting: [(inout CockpitModelChoices) -> Void] = []
    private var reading: Task<Void, Never>?
    private var writing: Task<Void, Never>?
    private nonisolated static let format = SchemaVersionedStore<CockpitModelChoices>()

    init(file: URL) {
        self.file = file
        let file = file
        // task: reads the file once; the store lives as long as the app (or the test that made it)
        reading = Task { [weak self] in
            let loaded = await Task.detached { Self.format.load(from: file) }.value
            loaded.logProblem("CockpitModelChoicesStore")
            guard let self else { return }
            self.problem = loaded.problem
            var read = loaded.value ?? CockpitModelChoices()
            let changes = self.waiting
            self.waiting = []
            for change in changes { change(&read) }
            self.isRead = true
            if read != self.choices { self.choices = read }
            if !changes.isEmpty { self.write(read) }
        }
    }

    /// Changes the choices and keeps them.
    func change(_ edit: @escaping (inout CockpitModelChoices) -> Void) {
        var next = choices
        edit(&next)
        guard isRead else {
            // Shown at once; applied again to the file's content when it has been read.
            waiting.append(edit)
            if next != choices { choices = next }
            return
        }
        guard next != choices else { return }
        choices = next
        write(next)
    }

    /// Ends when the file was read and every change made so far was written.
    func settled() async {
        await reading?.value
        await writing?.value
    }

    private func write(_ value: CockpitModelChoices) {
        let file = file, earlier = writing
        // task: writes in the order of the changes; each waits for the one before it
        writing = Task { [weak self] in
            await earlier?.value
            do {
                try await Task.detached {
                    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try Self.format.save(value, to: file)
                }.value
                self?.problem = nil
            } catch {
                AppLog.store.error("CockpitModelChoicesStore: \(error.localizedDescription, privacy: .public)")
                self?.problem = "Your model choices could not be saved: \(error.localizedDescription)"
            }
        }
    }
}
