import Foundation

/// The validated contents of a recording bundle's `manifest.json`.
struct OrganismTraceManifest: Sendable {
    let gitCommit: String
    let recordingId: String
    let name: String
    let recordingStartUnixNano: Int64?
    let sourceKind: OrganismSourceKind
    let sources: Sources

    /// The captured source a manifest declares besides its base commit.
    struct Sources: Sendable {
        let sourceSnapshotId: String?
        let capturedFiles: [String]
        let deletedFiles: [String]
    }

    /// Reads and validates the manifest; every rule fails the import.
    static func load(at manifestURL: URL, bundleURL: URL) throws -> OrganismTraceManifest {
        let dict = try readObject(at: manifestURL)
        try checkSchemaVersion(dict)

        let rawCommit = dict["gitCommit"] as? String
        guard let gitCommit = rawCommit, OrganismSnapshotIdentity.isValidCommitHash(gitCommit) else {
            throw OrganismTraceImportError.missingOrInvalidGitCommit(rawCommit)
        }

        let recordingId = try optionalNonEmptyString(dict["recordingId"], field: "manifest.recordingId")
            ?? UUID().uuidString.lowercased()
        let fallbackName = OrganismTraceJSON.nonEmpty(bundleURL.lastPathComponent) ?? "Recording"
        let name = try optionalNonEmptyString(dict["name"], field: "manifest.name") ?? fallbackName
        let recordingStart = try parseRecordingStart(dict)
        let explicitMode = try parseSourceMode(dict)
        let sources = try parseSources(dict)
        let sourceKind = try resolveSourceKind(mode: explicitMode, sources: sources, gitCommit: gitCommit)
        if sourceKind == .localEdits {
            try checkLocalSnapshotId(sources.sourceSnapshotId, gitCommit: gitCommit)
        }

        return OrganismTraceManifest(
            gitCommit: gitCommit, recordingId: recordingId, name: name,
            recordingStartUnixNano: recordingStart, sourceKind: sourceKind, sources: sources
        )
    }

    private static func readObject(at manifestURL: URL) throws -> [String: Any] {
        let data: Data
        do { data = try Data(contentsOf: manifestURL) } catch {
            throw OrganismTraceImportError.missingManifest(manifestURL.path)
        }
        let jsonObject: Any
        do { jsonObject = try JSONSerialization.jsonObject(with: data, options: []) } catch {
            throw OrganismTraceImportError.invalidOTLPJSON("manifest.json is not valid JSON: \(error.localizedDescription)")
        }
        guard let dict = jsonObject as? [String: Any] else {
            throw OrganismTraceImportError.invalidOTLPJSON("manifest.json must be a JSON object")
        }
        return dict
    }

    private static func checkSchemaVersion(_ dict: [String: Any]) throws {
        guard let rawSchema = dict["schemaVersion"], !(rawSchema is NSNull), let schemaVersion = OrganismTraceJSON.strictInt(rawSchema) else {
            throw OrganismTraceImportError.invalidManifestSchemaVersion(nil)
        }
        guard schemaVersion == OrganismTraceConstants.manifestSchemaVersion else {
            throw OrganismTraceImportError.invalidManifestSchemaVersion(schemaVersion)
        }
    }

    private static func parseRecordingStart(_ dict: [String: Any]) throws -> Int64? {
        guard let rawStart = dict["recordingStartUnixNano"], !(rawStart is NSNull) else { return nil }
        guard let parsed = OrganismTraceJSON.int64(rawStart), parsed > 0 else {
            throw OrganismTraceImportError.invalidComparisonFields("manifest.recordingStartUnixNano must be a positive integer.")
        }
        return parsed
    }

    private static func parseSourceMode(_ dict: [String: Any]) throws -> String? {
        guard let rawMode = dict["sourceMode"], !(rawMode is NSNull) else { return nil }
        guard let modeStr = rawMode as? String, modeStr == "committed" || modeStr == "local-edits" else {
            throw OrganismTraceImportError.invalidOTLPJSON("manifest.sourceMode must be \"committed\" or \"local-edits\".")
        }
        return modeStr
    }

    private static func parseSources(_ dict: [String: Any]) throws -> Sources {
        let sourceSnapshotId = try optionalNonEmptyString(dict["sourceSnapshotId"], field: "manifest.sourceSnapshotId")
        let capturedFiles = try parseManifestPathArray(dict["capturedFiles"], fieldName: "capturedFiles")
        let deletedFiles = try parseManifestPathArray(dict["deletedFiles"], fieldName: "deletedFiles")
        if !Set(capturedFiles).isDisjoint(with: Set(deletedFiles)) {
            throw OrganismTraceImportError.invalidOTLPJSON("manifest.capturedFiles and manifest.deletedFiles must not overlap.")
        }
        return Sources(sourceSnapshotId: sourceSnapshotId, capturedFiles: capturedFiles, deletedFiles: deletedFiles)
    }

    /// An explicit `sourceMode` decides; without one the declared snapshot identity does.
    private static func resolveSourceKind(mode: String?, sources: Sources, gitCommit: String) throws -> OrganismSourceKind {
        let committedId = OrganismSnapshotIdentity.committedId(gitRevision: gitCommit)
        let snapshotId = sources.sourceSnapshotId
        if mode == "local-edits" { return .localEdits }
        if mode != nil {
            if let snapId = snapshotId, snapId != committedId {
                throw OrganismTraceImportError.snapshotBaseCommitMismatch(snapshotId: snapId, gitCommit: gitCommit)
            }
            if !sources.capturedFiles.isEmpty || !sources.deletedFiles.isEmpty {
                throw OrganismTraceImportError.invalidOTLPJSON("Committed recording cannot declare capturedFiles or deletedFiles.")
            }
            return .committed
        }
        guard let snapId = snapshotId, snapId != committedId else { return .committed }
        if snapId.hasPrefix("commit:") {
            throw OrganismTraceImportError.snapshotBaseCommitMismatch(snapshotId: snapId, gitCommit: gitCommit)
        }
        return .localEdits
    }

    private static func checkLocalSnapshotId(_ sourceSnapshotId: String?, gitCommit: String) throws {
        guard let snapId = sourceSnapshotId, !snapId.isEmpty else {
            throw OrganismTraceImportError.missingSourceSnapshotId
        }
        let parts = snapId.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "local", parts[1] == Substring(gitCommit), !parts[2].isEmpty else {
            throw OrganismTraceImportError.snapshotBaseCommitMismatch(snapshotId: snapId, gitCommit: gitCommit)
        }
    }

    private static func optionalNonEmptyString(_ raw: Any?, field: String) throws -> String? {
        guard let raw, !(raw is NSNull) else { return nil }
        guard let str = raw as? String else {
            throw OrganismTraceImportError.invalidOTLPJSON("\(field) must be a string")
        }
        return OrganismTraceJSON.nonEmpty(str)
    }

    private static func parseManifestPathArray(_ raw: Any?, fieldName: String) throws -> [String] {
        guard let raw, !(raw is NSNull) else { return [] }
        guard let arr = raw as? [Any] else {
            throw OrganismTraceImportError.invalidOTLPJSON("manifest.\(fieldName) must be an array of strings")
        }
        var paths: [String] = []
        paths.reserveCapacity(arr.count)
        for item in arr {
            guard let path = item as? String,
                  OrganismModelBuilder.isSafeRelativePath(path),
                  path.split(separator: "/").first != ".git" else {
                throw OrganismTraceImportError.invalidOTLPJSON("manifest.\(fieldName) contains an invalid or unsafe path")
            }
            paths.append(path)
        }
        return paths
    }
}
