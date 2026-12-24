import Foundation

/// Reading and writing of recordings and the project mapping table under `.dde/organism/`.
extension OrganismTraceImporter {
    /// Lists summaries of all readable persisted recordings in `repoRoot`, most recently imported first.
    public static func loadRecordings(in repoRoot: URL) -> [OrganismRecordingSummary] {
        let folder = ProjectPaths.organismRecordingsFolder(repoRoot)
        let fm = FileManager.default
        guard fm.fileExists(atPath: folder.path) else { return [] }
        let entries: [String]
        do {
            entries = try fm.contentsOfDirectory(atPath: folder.path)
        } catch {
            AppLog.store.warning("OrganismTraceImporter.loadRecordings: could not list recordings (\(error.localizedDescription))")
            return []
        }

        let decoder = OrganismTraceJSON.makeDecoder()
        var summaries: [OrganismRecordingSummary] = []
        for entry in entries.sorted() where entry.hasSuffix(".json") {
            let fileURL = folder.appendingPathComponent(entry)
            guard ProjectPaths.containsStrictly(fileURL, root: folder) else { continue }
            let data: Data
            do {
                data = try Data(contentsOf: fileURL)
            } catch {
                AppLog.store.warning("OrganismTraceImporter.loadRecordings: could not read recording (\(error.localizedDescription))")
                continue
            }
            if let recording = StoredJSON.decode(
                OrganismImportedRecording.self, from: data, using: decoder, owner: "OrganismTraceImporter.loadRecordings"
            ) {
                summaries.append(recording.summary)
            }
        }
        return summaries.sorted { lhs, rhs in
            lhs.importedAt != rhs.importedAt ? lhs.importedAt > rhs.importedAt : lhs.recordingId < rhs.recordingId
        }
    }

    /// Loads one persisted recording by `id`, returning `nil` if absent and throwing on unreadable JSON.
    public static func loadRecording(id: String, in repoRoot: URL) throws -> OrganismImportedRecording? {
        let fileURL = try recordingFileURL(id: id, in: repoRoot)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        let data = try Data(contentsOf: fileURL)
        do {
            var recording = try OrganismTraceJSON.makeDecoder().decode(OrganismImportedRecording.self, from: data)
            try reevaluate(&recording, in: repoRoot)
            return recording
        } catch {
            if error is OrganismTraceImportError { throw error }
            AppLog.store.warning("OrganismTraceImporter.loadRecording: failed to decode recording (\(StoredJSON.describe(error)))")
            throw error
        }
    }

    /// Applies today's screening and derivation rules to a stored recording without changing its mappings.
    private static func reevaluate(_ recording: inout OrganismImportedRecording, in repoRoot: URL) throws {
        // Pre-Atlas imports predate project overrides. Never consult a mutable
        // snapshot rules file to interpret their original calls.
        if recording.boundaryRules == nil {
            recording.boundaryRules = OrganismBoundaryRules(snapshotId: recording.snapshotId)
        }
        if recording.sourceKind == .localEdits {
            try OrganismTraceSnapshotResolver.checkCapture(recording.snapshotId, gitCommit: recording.gitRevision, in: repoRoot)
        }
        // Re-evaluate legacy artifacts. Older imports could link ambiguous
        // events by timestamp and retained unscreened attributes.
        let legacy = recording.schemaVersion < 2
        recording.spans = recording.spans.map { rescreened($0, legacy: legacy) }
        recording.messageLinks = OrganismMessageLinker.links(in: recording.spans)
        recording.observationGaps = OrganismObservationGapFinder.gaps(in: recording.spans)
        OrganismPlaybackEngine.prepareTimeline(&recording, mappings: loadMappings(in: repoRoot))
    }

    private static func rescreened(_ original: OrganismImportedSpan, legacy: Bool) -> OrganismImportedSpan {
        var span = original
        span.statusMessage = OrganismTraceRedaction.screenedMessage(span.statusMessage)
        span.attributes = OrganismTraceRedaction.screened(span.attributes, legacy: legacy, types: span.attributeTypes)
        for i in span.events.indices {
            let event = span.events[i]
            span.events[i].attributes = OrganismTraceRedaction.screened(
                event.attributes, legacy: legacy, types: event.attributeTypes
            )
        }
        for i in span.links.indices {
            span.links[i].attributes = OrganismTraceRedaction.screened(span.links[i].attributes, legacy: legacy)
        }
        return span
    }

    /// Deletes a persisted recording artifact by `id` if it exists.
    public static func deleteRecording(id: String, in repoRoot: URL) throws {
        let fileURL = try recordingFileURL(id: id, in: repoRoot)
        if FileManager.default.fileExists(atPath: fileURL.path) {
            try FileManager.default.removeItem(at: fileURL)
        }
    }

    /// Loads the project's reusable trace-to-source mapping table from `.dde/organism/trace-mappings.json`.
    public static func loadMappings(in repoRoot: URL) -> OrganismMappingTable {
        let fileURL = ProjectPaths.organismMappingsFile(repoRoot)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return .empty }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            AppLog.store.warning("OrganismTraceImporter.loadMappings: could not read mappings file (\(error.localizedDescription))")
            return .empty
        }
        return StoredJSON.decode(
            OrganismMappingTable.self, from: data, using: OrganismTraceJSON.makeDecoder(), owner: "OrganismTraceImporter.loadMappings"
        ) ?? .empty
    }

    /// Atomically persists the project's trace-to-source mapping table to `.dde/organism/trace-mappings.json`.
    public static func saveMappings(_ mappings: OrganismMappingTable, in repoRoot: URL) throws {
        let data = try OrganismTraceJSON.makeEncoder().encode(mappings)
        try AtomicFile.write(data, to: ProjectPaths.organismMappingsFile(repoRoot))
    }

    private static func recordingFileURL(id: String, in repoRoot: URL) throws -> URL {
        let folder = ProjectPaths.organismRecordingsFolder(repoRoot)
        let safeKey = OrganismSnapshotIdentity.safeFilename(for: id)
        let fileURL = folder.appendingPathComponent("\(safeKey).json")
        guard ProjectPaths.containsStrictly(fileURL, root: folder) else {
            throw OrganismError.invalidRelativePath(safeKey)
        }
        return fileURL
    }

    @discardableResult
    static func saveRecording(_ recording: OrganismImportedRecording, in repoRoot: URL) throws -> URL {
        let fileURL = try recordingFileURL(id: recording.recordingId, in: repoRoot)
        let data = try OrganismTraceJSON.makeEncoder().encode(recording)
        try AtomicFile.write(data, to: fileURL)
        return fileURL
    }
}
