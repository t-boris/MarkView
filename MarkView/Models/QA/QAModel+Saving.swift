import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Saving the open scenario a moment after each edit, never over a file that changed outside, and reading it again.
extension QAModel {
    func saveSoon() {
        saveTask?.cancel()
        let delay = saveDelay
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled, let self else { return }
            self.saveTask = nil
            if let scenario = self.current { self.save(scenario) }
        }
    }

    /// Saves at once whatever waits for the delay: before another scenario opens, the project changes or the tab goes away.
    func flush() {
        guard saveTask != nil else { return }
        saveTask?.cancel()
        saveTask = nil
        if let scenario = current { save(scenario) }
    }

    func save(_ scenario: QAScenario) {
        guard let root else { return }
        let key = root.path + "/" + scenario.id
        let previous = writeTail
        writesPending += 1
        writeTail = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            let expected = self.diskVersions[key]
            let alreadyConflicted = self.conflictedFiles.contains(key)
            let result = await Task.detached(priority: .utility) {
                Self.write(scenario, root: root, expected: expected, alreadyConflicted: alreadyConflicted)
            }.value
            self.writesPending -= 1
            if result.conflicted { self.conflictedFiles.insert(key) } else { self.diskVersions[key] = scenario }
            if result.kept { self.unsavedConflicts.remove(key) } else { self.unsavedConflicts.insert(key) }
            if let message = result.message { self.notice = message }
        }
    }

    /// How one write of a scenario ended.
    private struct WriteResult: Sendable {
        var message: String?
        /// The file on disk is not the one last read, so it was left as it is.
        var conflicted: Bool
        /// The local edits are on disk: in the scenario's file or in a backup.
        var kept: Bool
    }

    /// Writes the scenario, or a backup of it when its file changed outside. Disk work: never on the main thread.
    private nonisolated static func write(_ scenario: QAScenario, root: URL, expected: QAScenario?, alreadyConflicted: Bool) -> WriteResult {
        let url = QAStore.scenariosFolder(root).appendingPathComponent(scenario.id + ".json")
        let exists = FileManager.default.fileExists(atPath: url.path)
        // A file that exists and cannot be read counts as changed outside, so it is not overwritten.
        let actual = try? Data(contentsOf: url)
        if alreadyConflicted || QAStore.scenarioChangedOnDisk(expected: expected, data: actual, exists: exists) {
            return backUp(scenario, root: root)
        }
        do {
            try QAStore.saveScenario(scenario, root: root)
            return WriteResult(message: nil, conflicted: false, kept: true)
        } catch {
            return WriteResult(message: "The scenario could not be saved: \(error.localizedDescription)", conflicted: true, kept: false)
        }
    }

    private nonisolated static func backUp(_ scenario: QAScenario, root: URL) -> WriteResult {
        do {
            let backup = QAStore.configFolder(root).appendingPathComponent("conflicts", isDirectory: true)
                .appendingPathComponent("\(scenario.id)-\(UUID().uuidString).json")
            try QAStore.save(scenario, to: backup)
            return WriteResult(message: "The scenario changed on disk. Your local edits were saved to \(backup.path); the external file was not overwritten. Reload after reviewing both copies.",
                               conflicted: true, kept: true)
        } catch {
            return WriteResult(message: "The scenario changed on disk and the local copy could not be saved: \(error.localizedDescription)", conflicted: true, kept: false)
        }
    }

    /// Reload explicitly only after pending writes have completed; conflicting local edits have a separate backup.
    func reloadCurrent() {
        guard let root else { return }
        guard saveTask == nil, writesPending == 0 else {
            notice = "Wait for pending scenario edits to finish saving, then reload."
            return
        }
        let id = current?.id
        if let id, unsavedConflicts.contains(root.path + "/" + id) {
            notice = "The local edits could not be backed up. Save a copy before reloading."
            return
        }
        tasks.store(Task { [weak self] in
            let listing = await Task.detached(priority: .userInitiated) { QAStore.loadScenarios(root) }.value
            guard !Task.isCancelled, let self, self.root == root, self.current?.id == id, self.saveTask == nil, self.writesPending == 0 else { return }
            self.scenarios = listing.scenarios
            self.unreadable = listing.unreadable
            guard let id else { self.notice = "Scenario list refreshed."; return }
            guard let refreshed = listing.scenarios.first(where: { $0.id == id }) else {
                self.notice = listing.unreadable.first(where: { $0.file == id + ".json" })?.message ?? "The scenario is no longer on disk."
                return
            }
            let key = root.path + "/" + id
            self.diskVersions[key] = refreshed
            self.conflictedFiles.remove(key)
            self.current = refreshed
            self.selectedNode = nil; self.selectedEdge = nil; self.lit = nil
            self.gate = nil
            self.cancelSummary()
            self.refreshSummary()
            self.notice = "Scenario reloaded from disk. Review the plan again before running."
        }, for: "refresh")
    }
}
