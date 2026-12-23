import Foundation
import OSLog
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// End-to-End QA (feature end-to-end-qa, DEC-006 and DEC-014): where scenarios and runs live. Reusable assets (scenarios) are in
// `.markview/qa/`, which may be committed; runs, with their frames and video, are in `.dde/qa/`, which carries its own
// `.gitignore`. Foundation only.

enum QAStoreError: Error, Equatable {
    case badID(String)
    /// The folder of a run leads out of `.dde/qa/runs/` (a link to somewhere else).
    case outsideRuns(String)
}

extension QAStoreError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .badID(let id): return "\"\(id)\" is not a run or scenario id."
        case .outsideRuns(let id): return "The folder of run \(id) leads out of the runs folder."
        }
    }
}

/// What deleting runs did: the folders removed, and the runs that could not be removed with the reason of the first.
struct QARunDeletion: Equatable {
    var deleted = 0
    var failed = 0
    var firstFailure: String?
}

/// A file in the scenarios folder that could not be used, kept as it is and reported.
struct QAUnreadable: Equatable {
    var file: String
    var message: String
}

struct QAScenarioListing: Equatable {
    var scenarios: [QAScenario]
    var unreadable: [QAUnreadable]
}

enum QAStore {
    static func configFolder(_ root: URL) -> URL { root.appendingPathComponent(".markview/qa", isDirectory: true) }
    static func scenariosFolder(_ root: URL) -> URL { configFolder(root).appendingPathComponent("scenarios", isDirectory: true) }

    static func localFolder(_ root: URL) -> URL { ProjectPaths.qaFolder(root) }
    static func runsFolder(_ root: URL) -> URL { localFolder(root).appendingPathComponent("runs", isDirectory: true) }
    static func runFolder(_ root: URL, runID: String) -> URL { runsFolder(root).appendingPathComponent(safeID(runID), isDirectory: true) }
    static func runURL(_ root: URL, runID: String) -> URL { runFolder(root, runID: runID).appendingPathComponent("run.json") }

    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// An id is a file name: lower-case letters, digits and single dashes.
    static func safeID(_ text: String) -> String {
        var slug = ""
        for character in text.lowercased() {
            let plain = character.isASCII && (character.isLetter || character.isNumber)
            if plain { slug.append(character) } else if !slug.hasSuffix("-") { slug.append("-") }
        }
        slug = slug.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return String((slug.isEmpty ? "scenario" : slug).prefix(60))
    }

    /// An id for a new scenario from its title that no existing scenario uses.
    static func newScenarioID(title: String, existing: Set<String>) -> String {
        let base = safeID(title)
        if !existing.contains(base) { return base }
        var number = 2
        while existing.contains("\(base)-\(number)") { number += 1 }
        return "\(base)-\(number)"
    }

    /// `yyyyMMdd-HHmmss-xxxx` in UTC: sorts by time, and the suffix tells two runs of the same second apart.
    static func newRunID(at date: Date, suffix: String = String(UUID().uuidString.prefix(4)).lowercased()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "\(formatter.string(from: date))-\(safeID(suffix))"
    }

    /// Creates `.dde/qa/` with a `.gitignore` that ignores everything in it: runs hold frames and video.
    static func prepareLocalFolder(_ root: URL) {
        let folder = localFolder(root)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            // What is written into the folder next reports its own failure to the person.
            AppLog.store.error("QA local folder could not be created: \(error.localizedDescription)")
        }
        let ignore = folder.appendingPathComponent(".gitignore")
        if !FileManager.default.fileExists(atPath: ignore.path) {
            do {
                try AtomicFile.write("# End-to-End QA runs: recordings, frames and evidence stay out of Git.\n*\n", to: ignore)
            } catch {
                AppLog.store.error("QA .gitignore could not be written: \(error.localizedDescription)")
            }
        }
    }

    static func save<T: Encodable>(_ value: T, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try AtomicFile.write(encoder.encode(value), to: url)
    }

    // MARK: Scenarios

    private struct SchemaProbe: Decodable { var schema: Int? }

    /// Every scenario file. A file that is damaged, made by a newer MarkView or named for a different id is reported and left alone.
    static func loadScenarios(_ root: URL) -> QAScenarioListing {
        let files = ((try? FileManager.default.contentsOfDirectory(at: scenariosFolder(root), includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        var scenarios: [QAScenario] = []
        var unreadable: [QAUnreadable] = []
        for file in files {
            let name = file.lastPathComponent
            guard let data = try? Data(contentsOf: file) else {
                unreadable.append(QAUnreadable(file: name, message: "The file could not be read."))
                continue
            }
            if let probe = try? decoder.decode(SchemaProbe.self, from: data), let schema = probe.schema, schema > QAScenario.currentSchema {
                unreadable.append(QAUnreadable(file: name, message: "Made by a newer version of MarkView."))
                continue
            }
            let scenario: QAScenario
            do { scenario = try decoder.decode(QAScenario.self, from: data) }
            catch DecodingError.dataCorrupted(let context) where context.codingPath.last?.stringValue == "startupPolicy" {
                unreadable.append(QAUnreadable(file: name, message: "Unsupported native startup policy."))
                continue
            } catch {
                unreadable.append(QAUnreadable(file: name, message: "Not a QA scenario."))
                continue
            }
            guard safeID(scenario.id) == scenario.id, name == scenario.id + ".json" else {
                unreadable.append(QAUnreadable(file: name, message: "The scenario id does not match the file name."))
                continue
            }
            scenarios.append(scenario)
        }
        scenarios.sort { ($0.title.lowercased(), $0.id) < ($1.title.lowercased(), $1.id) }
        return QAScenarioListing(scenarios: scenarios, unreadable: unreadable)
    }

    /// A save must never replace a file that differs from the last version loaded or saved by this window.
    static func scenarioChangedOnDisk(expected: QAScenario?, data: Data?, exists: Bool) -> Bool {
        if !exists { return expected != nil }
        guard let data, let actual = try? decoder.decode(QAScenario.self, from: data) else { return true }
        guard let expected else { return true }
        // The file encoder rounds dates to seconds. Compare the same representation so our own
        // successful save is not mistaken for an external edit on the next keystroke.
        guard let encoded = try? encoder.encode(expected), let normalized = try? decoder.decode(QAScenario.self, from: encoded) else { return true }
        return actual != normalized
    }

    static func saveScenario(_ scenario: QAScenario, root: URL) throws {
        guard safeID(scenario.id) == scenario.id else { throw QAStoreError.badID(scenario.id) }
        try save(scenario, to: scenariosFolder(root).appendingPathComponent(scenario.id + ".json"))
    }

    static func deleteScenario(_ id: String, root: URL) {
        guard safeID(id) == id else { return }
        do {
            try FileManager.default.removeItem(at: scenariosFolder(root).appendingPathComponent(id + ".json"))
        } catch {
            // The file stays, so the next load lists the scenario again.
            AppLog.store.error("QA scenario could not be deleted: \(error.localizedDescription)")
        }
    }

    // MARK: Runs

    /// Runs are the machine's own data in `.dde/qa/`: an enveloped, schema-versioned file, unlike the scenarios in `.markview/qa/` that
    /// a team commits and edits by hand.
    private static let runStore = SchemaVersionedStore<QARunRecord>()

    static func saveRun(_ run: QARunRecord, root: URL) throws {
        guard safeID(run.id) == run.id else { throw QAStoreError.badID(run.id) }
        prepareLocalFolder(root)
        try runStore.save(run, to: runURL(root, runID: run.id))
    }

    /// The run, or nil when there is none or its file cannot be read (logged and left as it is; a save copies it to a backup first).
    static func loadRun(_ root: URL, runID: String) -> QARunRecord? {
        guard safeID(runID) == runID else { return nil }
        return readRun(at: runURL(root, runID: runID))
    }

    /// The runs on this Mac, newest first.
    static func loadRuns(_ root: URL) -> [QARunRecord] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: runsFolder(root), includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { readRun(at: $0.appendingPathComponent("run.json")) }.sorted { $0.startedAt > $1.startedAt }
    }

    private static func readRun(at url: URL) -> QARunRecord? {
        let result = runStore.load(from: url)
        result.logProblem("QA")
        return result.value
    }

    // MARK: Deleting runs (Q-010)

    /// The folder of a run, when it is there and really inside `runs/`. An id that is not a plain run id is refused, and so is a folder
    /// that is a link leading out of `runs/`. Nil when there is no such folder.
    private static func containedRunFolder(_ root: URL, runID: String) throws -> URL? {
        guard safeID(runID) == runID else { throw QAStoreError.badID(runID) }
        let folder = runFolder(root, runID: runID)
        guard (try? FileManager.default.attributesOfItem(atPath: folder.path)) != nil else { return nil }
        guard ProjectPaths.containsStrictly(folder, root: runsFolder(root)) else { throw QAStoreError.outsideRuns(runID) }
        return folder
    }

    /// Removes a run from the disk (its `run.json`, frames and recordings), not to the Trash: the point is to free the space. True when the
    /// folder was removed, false when there was none.
    @discardableResult
    static func deleteRun(_ root: URL, runID: String) throws -> Bool {
        guard let folder = try containedRunFolder(root, runID: runID) else { return false }
        try FileManager.default.removeItem(at: folder)
        return true
    }

    /// Deletes each run; one that cannot be deleted is counted and the others still go.
    static func deleteRuns(_ root: URL, runIDs: [String]) -> QARunDeletion {
        var result = QARunDeletion()
        for id in runIDs {
            do {
                if try deleteRun(root, runID: id) { result.deleted += 1 }
            } catch {
                result.failed += 1
                if result.firstFailure == nil { result.firstFailure = "\(id): \(error.localizedDescription)" }
            }
        }
        return result
    }

    /// The bytes in the files of these runs. A run that is not there, or is refused, counts for nothing.
    static func sizeOfRuns(_ root: URL, runIDs: [String]) -> Int64 {
        let keys: [URLResourceKey] = [.fileSizeKey, .isRegularFileKey]
        var total: Int64 = 0
        for id in runIDs {
            guard let folder = try? containedRunFolder(root, runID: id),
                  let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else { continue }
            while let file = walker.nextObject() as? URL {
                guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
                total += Int64(values.fileSize ?? 0)
            }
        }
        return total
    }
}
