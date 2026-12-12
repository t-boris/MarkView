import Foundation

/// Imports local OpenTelemetry recording bundles, validates revision and snapshot contracts (DEC-006, DEC-007),
/// resolves spans against bound snapshots using the 3-tier precedence order (DEC-008), extracts playback signals
/// and comparison fields (DEC-009, DEC-010), and persists recordings and project mapping tables under `.dde/organism/`.
public enum OrganismTraceImporter {

    // MARK: - Public Import & Persistence API

    /// Validates, resolves, binds to its exact source snapshot, and persists a local recording bundle.
    @discardableResult
    public static func importRecording(
        bundleURL: URL,
        repoRoot: URL,
        mappings: OrganismMappingTable? = nil,
        boundaryRules: ((String) throws -> OrganismBoundaryRules)? = nil
    ) throws -> OrganismImportedRecording {
        let manifestURL = bundleURL.appendingPathComponent("manifest.json")
        let spansURL = bundleURL.appendingPathComponent("spans.json")

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: manifestURL.path, isDirectory: &isDir), !isDir.boolValue else {
            throw OrganismTraceImportError.missingManifest(manifestURL.path)
        }
        isDir = false
        guard FileManager.default.fileExists(atPath: spansURL.path, isDirectory: &isDir), !isDir.boolValue else {
            throw OrganismTraceImportError.missingSpans(spansURL.path)
        }

        // 1. Validate manifest.json strictly (fail-closed) and verify gitCommit exists in repoRoot.
        let manifest = try parseAndValidateManifest(at: manifestURL, bundleURL: bundleURL)
        try verifyGitCommitExists(manifest.gitCommit, in: repoRoot)

        // 2. Parse & validate OTLP spans (including revision conflict checks) before any disk persistence.
        let parsedOTLP = try parseAndValidateOTLP(at: spansURL, expectedGitCommit: manifest.gitCommit)

        // 3. Determine recording start time origin (elapsed time 0).
        let recordingStartUnixNano = manifest.recordingStartUnixNano
            ?? parsedOTLP.resourceRecordingStartUnixNano
            ?? parsedOTLP.earliestSpanStartUnixNano
            ?? 0

        // 4. Resolve, verify, and persist/reuse the bound organism snapshot artifact.
        let snapshotArtifact = try resolveOrBuildSnapshot(manifest: manifest, bundleURL: bundleURL, repoRoot: repoRoot)

        // 5. Freeze span resolutions using the mappings in effect at import time (DEC-008).
        let effectiveMappings = mappings ?? loadMappings(in: repoRoot)
        let importedSpans = buildImportedSpans(
            from: parsedOTLP.spans,
            recordingStartUnixNano: recordingStartUnixNano,
            model: snapshotArtifact.model,
            mappings: effectiveMappings
        )

        // 6. Derive causally backed message links, observation gaps, and total duration.
        let messageLinks = buildCausalMessageLinks(spans: importedSpans)
        let observationGaps = computeObservationGaps(spans: importedSpans)
        var maxOffsetMs = 0.0
        for span in importedSpans {
            if span.endOffsetMs > maxOffsetMs { maxOffsetMs = span.endOffsetMs }
            for event in span.events where event.offsetMs > maxOffsetMs { maxOffsetMs = event.offsetMs }
        }

        var recording = OrganismImportedRecording(
            schemaVersion: OrganismTraceConstants.recordingSchemaVersion,
            recordingId: manifest.recordingId,
            name: manifest.name,
            snapshotId: snapshotArtifact.model.snapshotId,
            gitRevision: manifest.gitCommit,
            sourceKind: snapshotArtifact.model.sourceKind,
            recordingStartUnixNano: recordingStartUnixNano,
            durationMs: max(0.0, maxOffsetMs),
            importedAt: Date(),
            spans: importedSpans,
            messageLinks: messageLinks,
            observationGaps: observationGaps,
            appliedMappings: effectiveMappings
        )

        recording.boundaryRules = try boundaryRules?(recording.snapshotId)

        // 7. Persist recording artifact separately from snapshot artifacts under `.dde/organism/recordings/`.
        try saveRecording(recording, in: repoRoot)
        OrganismPlaybackEngine.prepareTimeline(&recording, mappings: effectiveMappings)
        return recording
    }

    /// Resolves a span against `model` using the normative 3-tier order (DEC-008):
    /// 1. Project `serviceOperations` mapping (module, file, or function) if unique.
    /// 2. Standard OpenTelemetry code attributes (same rules across every language) if unique.
    /// 3. Project `serviceModules` (service-only) mapping if it resolves to a single unique module.
    /// 4. Unmapped fallback (visible on timeline without map highlight).
    public static func resolveSpan(
        _ span: OrganismImportedSpan,
        against model: OrganismProgramModel,
        mappings: OrganismMappingTable
    ) -> OrganismSpanResolution {
        resolveRawSpan(
            serviceName: span.serviceName, operationName: span.name, attributes: span.attributes,
            codeFilePath: span.codeFilePath, codeFunctionName: span.codeFunctionName,
            codeLineNumber: span.codeLineNumber, against: model, mappings: mappings
        )
    }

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

        let decoder = makeDecoder()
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
            var recording = try makeDecoder().decode(OrganismImportedRecording.self, from: data)
            // Pre-Atlas imports predate project overrides. Never consult a mutable
            // snapshot rules file to interpret their original calls.
            if recording.boundaryRules == nil {
                recording.boundaryRules = OrganismBoundaryRules(snapshotId: recording.snapshotId)
            }
            if recording.sourceKind == .localEdits {
                try checkCapture(recording.snapshotId, gitCommit: recording.gitRevision, in: repoRoot)
            }
            // Re-evaluate legacy artifacts. Older imports could link ambiguous
            // events by timestamp and retained unscreened attributes.
            let legacy = recording.schemaVersion < 2
            recording.spans = recording.spans.map { original in
                var span = original
                span.statusMessage = screenedMessage(span.statusMessage)
                span.attributes = screened(span.attributes, legacy: legacy, types: span.attributeTypes)
                for i in span.events.indices {
                    let event = span.events[i]
                    span.events[i].attributes = screened(event.attributes, legacy: legacy, types: event.attributeTypes)
                }
                for i in span.links.indices {
                    span.links[i].attributes = screened(span.links[i].attributes, legacy: legacy)
                }
                return span
            }
            recording.messageLinks = buildCausalMessageLinks(spans: recording.spans)
            recording.observationGaps = computeObservationGaps(spans: recording.spans)
            OrganismPlaybackEngine.prepareTimeline(&recording, mappings: loadMappings(in: repoRoot))
            return recording
        } catch {
            if error is OrganismTraceImportError { throw error }
            AppLog.store.warning("OrganismTraceImporter.loadRecording: failed to decode recording (\(StoredJSON.describe(error)))")
            throw error
        }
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
            OrganismMappingTable.self, from: data, using: makeDecoder(), owner: "OrganismTraceImporter.loadMappings"
        ) ?? .empty
    }

    /// Atomically persists the project's trace-to-source mapping table to `.dde/organism/trace-mappings.json`.
    public static func saveMappings(_ mappings: OrganismMappingTable, in repoRoot: URL) throws {
        let data = try makeEncoder().encode(mappings)
        try AtomicFile.write(data, to: ProjectPaths.organismMappingsFile(repoRoot))
    }

    // MARK: - Internal Parsed Types

    private struct ParsedManifest: Sendable {
        let gitCommit: String
        let recordingId: String
        let name: String
        let recordingStartUnixNano: Int64?
        let sourceKind: OrganismSourceKind
        let sourceSnapshotId: String?
        let capturedFiles: [String]
        let deletedFiles: [String]
    }

    private enum OTLPValue: Equatable, Encodable, Sendable {
        case string(String), int(Int64), double(Double), bool(Bool), bytes(String)
        case array([OTLPValue]), kvList([(String, OTLPValue)])

        static func == (lhs: OTLPValue, rhs: OTLPValue) -> Bool {
            switch (lhs, rhs) {
            case (.string(let a), .string(let b)): return a == b
            case (.int(let a), .int(let b)): return a == b
            case (.double(let a), .double(let b)): return a == b
            case (.bool(let a), .bool(let b)): return a == b
            case (.bytes(let a), .bytes(let b)): return a == b
            case (.array(let a), .array(let b)): return a == b
            case (.kvList(let a), .kvList(let b)):
                return a.count == b.count && zip(a, b).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
            default: return false
            }
        }

        var typeName: String {
            switch self {
            case .string: return "string"
            case .int: return "int64"
            case .double: return "double"
            case .bool: return "bool"
            case .bytes: return "bytes"
            case .array: return "array"
            case .kvList: return "key/value list"
            }
        }

        // Use typed JSON for collections. Delimiters inside strings, nested
        // element types and array order matter. Key/value order does not.
        func encode(to encoder: Encoder) throws {
            var value = encoder.unkeyedContainer()
            try value.encode(typeName)
            switch self {
            case .array(let items):
                try value.encode(items)
            case .kvList(let pairs):
                var entries = value.nestedUnkeyedContainer()
                for (key, item) in pairs.sorted(by: { $0.0.utf8.lexicographicallyPrecedes($1.0.utf8) }) {
                    var entry = entries.nestedUnkeyedContainer()
                    try entry.encode(key)
                    try entry.encode(item)
                }
            default:
                try value.encode(stringRepresentation())
            }
        }

        func stringRepresentation() throws -> String {
            switch self {
            case .string(let s): return s
            case .int(let i): return String(i)
            case .double(let d): return String(d)
            case .bool(let b): return b ? "true" : "false"
            case .bytes(let b): return b
            case .array, .kvList:
                guard !containsRedaction else { return "[REDACTED]" }
                return String(decoding: try JSONEncoder().encode(self), as: UTF8.self)
            }
        }

        // A partially masked field cannot establish equality or a change.
        private var containsRedaction: Bool {
            switch self {
            case .string("[REDACTED]"): return true
            case .array(let items): return items.contains(where: \.containsRedaction)
            case .kvList(let pairs): return pairs.contains { $0.1.containsRedaction }
            default: return false
            }
        }

        var int64Value: Int64? {
            switch self {
            case .int(let i): return i
            case .string(let s): return parseStrictBase10Int64(s)
            default: return nil
            }
        }
    }

    private struct RawOTLPEvent: Sendable {
        let name: String
        let timeUnixNano: Int64
        let typedAttributes: [String: OTLPValue]
        let attributes: [String: String]
    }

    private struct RawOTLPLink: Sendable {
        let traceId: String
        let spanId: String
        let isRetry: Bool
        let attributes: [String: String]
    }

    private struct RawOTLPSpan: Sendable {
        let traceId: String
        let spanId: String
        let parentSpanId: String?
        let name: String
        let serviceName: String
        let startUnixNano: Int64
        let endUnixNano: Int64
        let statusCode: OrganismSpanStatusCode
        let statusMessage: String?
        let typedAttributes: [String: OTLPValue]
        let attributes: [String: String]
        let links: [RawOTLPLink]
        let events: [RawOTLPEvent]
    }

    private struct ParsedOTLPPayload: Sendable {
        let spans: [RawOTLPSpan]
        let resourceRecordingStartUnixNano: Int64?
        let earliestSpanStartUnixNano: Int64?
    }

    // MARK: - Manifest Parsing & Validation

    private static func parseAndValidateManifest(at manifestURL: URL, bundleURL: URL) throws -> ParsedManifest {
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

        guard let rawSchema = dict["schemaVersion"], !(rawSchema is NSNull), let schemaVersion = strictInt(rawSchema) else {
            throw OrganismTraceImportError.invalidManifestSchemaVersion(nil)
        }
        guard schemaVersion == OrganismTraceConstants.manifestSchemaVersion else {
            throw OrganismTraceImportError.invalidManifestSchemaVersion(schemaVersion)
        }

        let rawCommit = dict["gitCommit"] as? String
        guard let gitCommit = rawCommit, OrganismSnapshotIdentity.isValidCommitHash(gitCommit) else {
            throw OrganismTraceImportError.missingOrInvalidGitCommit(rawCommit)
        }

        let recordingId = try optionalNonEmptyString(dict["recordingId"], field: "manifest.recordingId")
            ?? UUID().uuidString.lowercased()
        let fallbackName = nonEmpty(bundleURL.lastPathComponent) ?? "Recording"
        let name = try optionalNonEmptyString(dict["name"], field: "manifest.name") ?? fallbackName

        var recordingStartUnixNano: Int64?
        if let rawStart = dict["recordingStartUnixNano"], !(rawStart is NSNull) {
            guard let parsed = parseOTLPInt64(rawStart), parsed > 0 else {
                throw OrganismTraceImportError.invalidComparisonFields("manifest.recordingStartUnixNano must be a positive integer.")
            }
            recordingStartUnixNano = parsed
        }

        var explicitSourceMode: String?
        if let rawMode = dict["sourceMode"], !(rawMode is NSNull) {
            guard let modeStr = rawMode as? String, modeStr == "committed" || modeStr == "local-edits" else {
                throw OrganismTraceImportError.invalidOTLPJSON("manifest.sourceMode must be \"committed\" or \"local-edits\".")
            }
            explicitSourceMode = modeStr
        }

        let sourceSnapshotId = try optionalNonEmptyString(dict["sourceSnapshotId"], field: "manifest.sourceSnapshotId")
        let capturedFiles = try parseManifestPathArray(dict["capturedFiles"], fieldName: "capturedFiles")
        let deletedFiles = try parseManifestPathArray(dict["deletedFiles"], fieldName: "deletedFiles")
        if !Set(capturedFiles).isDisjoint(with: Set(deletedFiles)) {
            throw OrganismTraceImportError.invalidOTLPJSON("manifest.capturedFiles and manifest.deletedFiles must not overlap.")
        }

        let committedId = OrganismSnapshotIdentity.committedId(gitRevision: gitCommit)
        let sourceKind: OrganismSourceKind
        if let mode = explicitSourceMode {
            if mode == "local-edits" {
                sourceKind = .localEdits
            } else {
                if let snapId = sourceSnapshotId, snapId != committedId {
                    throw OrganismTraceImportError.snapshotBaseCommitMismatch(snapshotId: snapId, gitCommit: gitCommit)
                }
                if !capturedFiles.isEmpty || !deletedFiles.isEmpty {
                    throw OrganismTraceImportError.invalidOTLPJSON("Committed recording cannot declare capturedFiles or deletedFiles.")
                }
                sourceKind = .committed
            }
        } else if let snapId = sourceSnapshotId {
            if snapId == committedId {
                sourceKind = .committed
            } else if snapId.hasPrefix("commit:") {
                throw OrganismTraceImportError.snapshotBaseCommitMismatch(snapshotId: snapId, gitCommit: gitCommit)
            } else {
                sourceKind = .localEdits
            }
        } else {
            sourceKind = .committed
        }

        if sourceKind == .localEdits {
            guard let snapId = sourceSnapshotId, !snapId.isEmpty else {
                throw OrganismTraceImportError.missingSourceSnapshotId
            }
            let parts = snapId.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 3, parts[0] == "local", parts[1] == Substring(gitCommit), !parts[2].isEmpty else {
                throw OrganismTraceImportError.snapshotBaseCommitMismatch(snapshotId: snapId, gitCommit: gitCommit)
            }
        }

        return ParsedManifest(
            gitCommit: gitCommit, recordingId: recordingId, name: name,
            recordingStartUnixNano: recordingStartUnixNano, sourceKind: sourceKind,
            sourceSnapshotId: sourceSnapshotId, capturedFiles: capturedFiles, deletedFiles: deletedFiles
        )
    }

    private static func optionalNonEmptyString(_ raw: Any?, field: String) throws -> String? {
        guard let raw, !(raw is NSNull) else { return nil }
        guard let str = raw as? String else {
            throw OrganismTraceImportError.invalidOTLPJSON("\(field) must be a string")
        }
        return nonEmpty(str)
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

    private static func verifyGitCommitExists(_ gitCommit: String, in repoRoot: URL) throws {
        let res = Subprocess.runBlocking(SubprocessSpec(
            executable: "git", arguments: ["-C", repoRoot.path, "rev-parse", "--verify", "\(gitCommit)^{commit}"], timeout: 15
        ))
        let resolved = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard res.succeeded, resolved == gitCommit else {
            throw OrganismTraceImportError.missingOrInvalidGitCommit(gitCommit)
        }
    }

    // MARK: - OTLP/JSON Parsing & Signal Validation

    private static func parseAndValidateOTLP(at spansURL: URL, expectedGitCommit: String) throws -> ParsedOTLPPayload {
        let data: Data
        do { data = try Data(contentsOf: spansURL) } catch {
            throw OrganismTraceImportError.missingSpans(spansURL.path)
        }
        let jsonObject: Any
        do { jsonObject = try JSONSerialization.jsonObject(with: data, options: []) } catch {
            throw OrganismTraceImportError.invalidOTLPJSON("spans.json is not valid JSON: \(error.localizedDescription)")
        }
        guard let root = jsonObject as? [String: Any], let resourceSpansArray = root["resourceSpans"] as? [Any] else {
            throw OrganismTraceImportError.invalidOTLPJSON("spans.json must be an OTLP object with a resourceSpans array")
        }

        var parsedSpans: [RawOTLPSpan] = []
        var identities = Set<String>()
        var resourceStartNs: Int64?
        var earliestSpanStartNs: Int64?

        for rawRS in resourceSpansArray {
            guard let rsDict = rawRS as? [String: Any] else {
                throw OrganismTraceImportError.invalidOTLPJSON("Each resourceSpans entry must be an object")
            }
            let resourceAttrs = try parseOTLPAttributes((rsDict["resource"] as? [String: Any])?["attributes"])

            // Enforce revision consistency across every resource group (Profile §3 check #4).
            for revKey in ["markview.git.commit", "vcs.revision.id"] {
                if let val = resourceAttrs.typed[revKey] {
                    let text = try val.stringRepresentation().trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty && text != expectedGitCommit {
                        throw OrganismTraceImportError.conflictingGitCommit(manifest: expectedGitCommit, spanMetadata: text)
                    }
                }
            }

            if let startVal = resourceAttrs.typed["markview.recording.start_unix_nano"] {
                guard let parsedStart = startVal.int64Value, parsedStart > 0 else {
                    throw OrganismTraceImportError.invalidComparisonFields("markview.recording.start_unix_nano must be a positive integer.")
                }
                if let existing = resourceStartNs, existing != parsedStart {
                    throw OrganismTraceImportError.invalidComparisonFields("Conflicting markview.recording.start_unix_nano across resources.")
                }
                resourceStartNs = parsedStart
            }

            let serviceName = resourceAttrs.flat["service.name"] ?? ""
            let rawScopeSpans = rsDict["scopeSpans"] ?? rsDict["instrumentationLibrarySpans"]
            guard let rawScopeSpans, !(rawScopeSpans is NSNull) else { continue }
            guard let scopeSpansArray = rawScopeSpans as? [Any] else {
                throw OrganismTraceImportError.invalidOTLPJSON("scopeSpans must be an array")
            }
            for rawSS in scopeSpansArray {
                guard let ssDict = rawSS as? [String: Any] else {
                    throw OrganismTraceImportError.invalidOTLPJSON("Each scopeSpans entry must be an object")
                }
                guard let rawSpans = ssDict["spans"], !(rawSpans is NSNull) else { continue }
                guard let spansArray = rawSpans as? [Any] else {
                    throw OrganismTraceImportError.invalidOTLPJSON("spans must be an array")
                }
                for rawSpan in spansArray {
                    let span = try parseOTLPSpan(rawSpan, serviceName: serviceName)
                    if earliestSpanStartNs.map({ span.startUnixNano < $0 }) ?? true {
                        earliestSpanStartNs = span.startUnixNano
                    }
                    guard identities.insert(span.traceId + ":" + span.spanId).inserted else {
                        throw OrganismTraceImportError.invalidOTLPJSON("Duplicate span identity in recording")
                    }
                    parsedSpans.append(span)
                }
            }
        }

        return ParsedOTLPPayload(
            spans: parsedSpans,
            resourceRecordingStartUnixNano: resourceStartNs,
            earliestSpanStartUnixNano: earliestSpanStartNs
        )
    }

    private static func parseOTLPSpan(_ raw: Any, serviceName: String) throws -> RawOTLPSpan {
        guard let dict = raw as? [String: Any] else {
            throw OrganismTraceImportError.invalidOTLPJSON("Each span must be an object")
        }
        guard let traceId = dict["traceId"] as? String, !traceId.isEmpty,
              let spanId = dict["spanId"] as? String, !spanId.isEmpty else {
            throw OrganismTraceImportError.invalidOTLPJSON("Span is missing non-empty traceId or spanId")
        }
        guard let startNs = parseOTLPInt64(dict["startTimeUnixNano"]), startNs >= 0,
              let endNs = parseOTLPInt64(dict["endTimeUnixNano"]), endNs >= startNs else {
            throw OrganismTraceImportError.invalidOTLPJSON("Span \(spanId) has invalid start/end timestamps")
        }

        let spanAttrs = try parseOTLPAttributes(dict["attributes"])
        let links = try parseOTLPLinks(dict["links"])
        let events = try parseOTLPEvents(dict["events"])

        var (statusCode, statusMessage) = parseOTLPStatus(dict["status"])
        if let exceptionEvent = events.first(where: { $0.name == "exception" }) {
            statusCode = .error
            if statusMessage == nil {
                statusMessage = screenedMessage(exceptionEvent.attributes["exception.message"])
            }
        }

        return RawOTLPSpan(
            traceId: traceId, spanId: spanId, parentSpanId: nonEmpty(dict["parentSpanId"] as? String),
            name: (dict["name"] as? String) ?? "", serviceName: serviceName,
            startUnixNano: startNs, endUnixNano: endNs, statusCode: statusCode, statusMessage: statusMessage,
            typedAttributes: spanAttrs.typed, attributes: spanAttrs.flat, links: links, events: events
        )
    }

    private static func parseOTLPStatus(_ raw: Any?) -> (OrganismSpanStatusCode, String?) {
        guard let dict = raw as? [String: Any] else { return (.unset, nil) }
        let message = screenedMessage(dict["message"] as? String)
        if let intCode = strictInt(dict["code"]) {
            return (intCode == 1 ? .ok : (intCode == 2 ? .error : .unset), message)
        }
        if let strCode = dict["code"] as? String {
            switch strCode {
            case "STATUS_CODE_OK", "OK": return (.ok, message)
            case "STATUS_CODE_ERROR", "ERROR": return (.error, message)
            default: return (.unset, message)
            }
        }
        return (.unset, message)
    }

    private static func parseOTLPLinks(_ raw: Any?) throws -> [RawOTLPLink] {
        guard let raw, !(raw is NSNull) else { return [] }
        guard let arr = raw as? [Any] else { throw OrganismTraceImportError.invalidOTLPJSON("span.links must be an array") }
        return try arr.map { item in
            guard let dict = item as? [String: Any] else {
                throw OrganismTraceImportError.invalidOTLPJSON("Each span link must be an object")
            }
            let traceId = (dict["traceId"] as? String) ?? ""
            let spanId = (dict["spanId"] as? String) ?? ""
            let attrs = try parseOTLPAttributes(dict["attributes"])
            let isRetry = !traceId.isEmpty && !spanId.isEmpty && attrs.typed["markview.retry"] == .bool(true)
            return RawOTLPLink(traceId: traceId, spanId: spanId, isRetry: isRetry, attributes: attrs.flat)
        }
    }

    private static func parseOTLPEvents(_ raw: Any?) throws -> [RawOTLPEvent] {
        guard let raw, !(raw is NSNull) else { return [] }
        guard let arr = raw as? [Any] else { throw OrganismTraceImportError.invalidOTLPJSON("span.events must be an array") }
        return try arr.map { item in
            guard let dict = item as? [String: Any] else {
                throw OrganismTraceImportError.invalidOTLPJSON("Each span event must be an object")
            }
            let name = (dict["name"] as? String) ?? ""
            guard let timeNs = parseOTLPInt64(dict["timeUnixNano"]), timeNs >= 0 else {
                throw OrganismTraceImportError.invalidOTLPJSON("Span event '\(name)' is missing valid timeUnixNano")
            }
            let attrs = try parseOTLPAttributes(dict["attributes"])
            return RawOTLPEvent(name: name, timeUnixNano: timeNs, typedAttributes: attrs.typed, attributes: attrs.flat)
        }
    }

    // Libraries may embed arbitrary response bodies or credentials in a
    // diagnostic. Preserve the error code, exception type and interval.
    private static func screenedMessage(_ value: String?) -> String? {
        nonEmpty(value).map { _ in "[REDACTED]" }
    }

    private static func sensitive(_ key: String) -> Bool {
        let name = key.lowercased().filter { $0.isLetter || $0.isNumber }
        return ["authorization", "cookie", "password", "credential", "secret", "apikey",
                "statusmessage", "exceptionmessage", "stacktrace", "errormessage",
                "token", "header", "documentbody", "documentcontent", "requestbody", "responsebody"]
            .contains { name.contains($0) }
    }

    private static func screened(
        _ attributes: [String: String], legacy: Bool = false, types: [String: String]? = nil
    ) -> [String: String] {
        var safe = attributes
        for (key, value) in attributes {
            if sensitive(key) && !key.hasPrefix("markview.payload.field.") {
                safe[key] = "[REDACTED]"
            } else if legacy {
                // The old delimiter format cannot recover nested sensitive
                // keys or values reliably. Do not expose or compare it.
                let type = types?[key]
                let untyped = type == nil && ((value.hasPrefix("[") && value.hasSuffix("]"))
                    || (value.hasPrefix("{") && value.hasSuffix("}")))
                if type == "array" || type == "key/value list" || untyped { safe[key] = "[REDACTED]" }
            }
        }
        return safe
    }

    private static func parseOTLPAttributes(_ raw: Any?) throws -> (typed: [String: OTLPValue], flat: [String: String]) {
        guard let raw, !(raw is NSNull) else { return ([:], [:]) }
        guard let arr = raw as? [Any] else {
            throw OrganismTraceImportError.invalidOTLPJSON("OTLP attributes must be an array of KeyValue objects")
        }
        var typed: [String: OTLPValue] = [:]
        var flat: [String: String] = [:]
        for item in arr {
            guard let kv = item as? [String: Any], let key = kv["key"] as? String,
                  let rawVal = kv["value"], !(rawVal is NSNull),
                  let parsed = parseOTLPAnyValue(rawVal) else { continue }
            guard typed[key] == nil else {
                throw OrganismTraceImportError.invalidOTLPJSON("Duplicate OTLP attribute key")
            }
            typed[key] = parsed
            flat[key] = try parsed.stringRepresentation()
        }
        return (typed, screened(flat))
    }

    private static func parseOTLPAnyValue(_ raw: Any) -> OTLPValue? {
        guard let dict = raw as? [String: Any] else { return nil }
        if let s = dict["stringValue"] as? String { return .string(s) }
        if let b = strictBool(dict["boolValue"]) { return .bool(b) }
        if let i = parseOTLPInt64(dict["intValue"]) { return .int(i) }
        if let d = strictDouble(dict["doubleValue"]) { return .double(d) }
        if let bytes = dict["bytesValue"] as? String { return .bytes(bytes) }
        if let arrDict = dict["arrayValue"] as? [String: Any], let values = arrDict["values"] as? [Any] {
            let items = values.compactMap { parseOTLPAnyValue($0) }
            guard items.count == values.count else { return nil }
            return .array(items)
        }
        if let kvDict = dict["kvlistValue"] as? [String: Any], let values = kvDict["values"] as? [Any] {
            let pairs: [(String, OTLPValue)] = values.compactMap { item in
                guard let entry = item as? [String: Any], let key = entry["key"] as? String,
                      let valObj = entry["value"], let parsed = parseOTLPAnyValue(valObj) else { return nil }
                return (key, sensitive(key) ? .string("[REDACTED]") : parsed)
            }
            guard pairs.count == values.count, Set(pairs.map(\.0)).count == pairs.count else { return nil }
            return .kvList(pairs)
        }
        return nil
    }

    // MARK: - Snapshot Resolution & Reuse

    private static func checkCapture(_ snapshotId: String, gitCommit: String, in repoRoot: URL) throws {
        let root = ProjectPaths.organismSourcesFolder(repoRoot)
        let directory = root.appendingPathComponent(OrganismSnapshotIdentity.safeFilename(for: snapshotId), isDirectory: true)
        guard ProjectPaths.containsStrictly(directory, root: root), directoryExists(directory) else {
            throw OrganismTraceImportError.snapshotNotFound(snapshotId)
        }
        let actual = try OrganismModelBuilder.capturedIdentity(in: directory, baseCommit: gitCommit)
        guard actual == snapshotId else {
            throw OrganismTraceImportError.sourceDigestMismatch(expected: snapshotId, actual: actual)
        }
    }

    private static func resolveOrBuildSnapshot(
        manifest: ParsedManifest,
        bundleURL: URL,
        repoRoot: URL
    ) throws -> OrganismSnapshotArtifact {
        switch manifest.sourceKind {
        case .committed:
            let snapshotId = OrganismSnapshotIdentity.committedId(gitRevision: manifest.gitCommit)
            if let existing = try loadVerifiedSnapshot(snapshotId: snapshotId, gitCommit: manifest.gitCommit, in: repoRoot) {
                return existing
            }
            let model = try OrganismModelBuilder.buildFromGitRevision(repoRoot: repoRoot, gitRevision: manifest.gitCommit)
            let layout = computeCarriedOrInitialLayout(for: model, preferredBaseSnapshotId: nil, in: repoRoot)
            let artifact = OrganismSnapshotArtifact(model: model, layout: layout, capturedSourcesRelativePath: nil)
            try OrganismStorage.saveSnapshot(artifact, in: repoRoot)
            return artifact

        case .localEdits:
            guard let snapshotId = manifest.sourceSnapshotId, !snapshotId.isEmpty else {
                throw OrganismTraceImportError.missingSourceSnapshotId
            }
            let overlayDir = bundleURL.appendingPathComponent("source", isDirectory: true)
            let capturedDir = ProjectPaths.organismSourcesFolder(repoRoot)
                .appendingPathComponent(OrganismSnapshotIdentity.safeFilename(for: snapshotId), isDirectory: true)

            if directoryExists(overlayDir) {
                try validateOverlayDirectory(overlayDir, capturedFiles: manifest.capturedFiles)
                let (computedId, effectiveFiles) = try OrganismModelBuilder.materializeLocalOverlaySnapshot(
                    repoRoot: repoRoot, baseCommit: manifest.gitCommit,
                    overlayDirectory: overlayDir, deletedFiles: manifest.deletedFiles
                )
                guard computedId == snapshotId else {
                    throw OrganismTraceImportError.sourceDigestMismatch(expected: snapshotId, actual: computedId)
                }
                if directoryExists(capturedDir) {
                    try checkCapture(snapshotId, gitCommit: manifest.gitCommit, in: repoRoot)
                } else {
                    try OrganismStorage.persistCapturedSources(effectiveFiles, snapshotId: snapshotId, in: repoRoot)
                }
                if let existing = try loadVerifiedSnapshot(snapshotId: snapshotId, gitCommit: manifest.gitCommit, in: repoRoot) {
                    return existing
                }
                return try buildAndSaveCapturedSnapshot(
                    capturedDir: capturedDir, snapshotId: snapshotId, gitCommit: manifest.gitCommit, in: repoRoot
                )
            }

            try checkCapture(snapshotId, gitCommit: manifest.gitCommit, in: repoRoot)
            if let existing = try loadVerifiedSnapshot(snapshotId: snapshotId, gitCommit: manifest.gitCommit, in: repoRoot) {
                return existing
            }
            return try buildAndSaveCapturedSnapshot(
                capturedDir: capturedDir, snapshotId: snapshotId, gitCommit: manifest.gitCommit, in: repoRoot
            )

        case .liveWorkspace:
            throw OrganismTraceImportError.invalidOTLPJSON("Live workspace mode cannot be imported as a recorded trace snapshot.")
        }
    }

    private static func loadVerifiedSnapshot(
        snapshotId: String,
        gitCommit: String,
        in repoRoot: URL
    ) throws -> OrganismSnapshotArtifact? {
        guard let existing = try OrganismStorage.loadSnapshot(snapshotId: snapshotId, in: repoRoot) else { return nil }
        guard existing.model.gitRevision == gitCommit else {
            throw OrganismTraceImportError.snapshotBaseCommitMismatch(snapshotId: snapshotId, gitCommit: gitCommit)
        }
        return existing
    }

    private static func buildAndSaveCapturedSnapshot(
        capturedDir: URL,
        snapshotId: String,
        gitCommit: String,
        in repoRoot: URL
    ) throws -> OrganismSnapshotArtifact {
        let model = try OrganismModelBuilder.buildFromCapturedDirectory(
            sourceDirectory: capturedDir, snapshotId: snapshotId, gitRevision: gitCommit
        )
        let baseSnapshotId = OrganismSnapshotIdentity.committedId(gitRevision: gitCommit)
        let layout = computeCarriedOrInitialLayout(for: model, preferredBaseSnapshotId: baseSnapshotId, in: repoRoot)
        let artifact = OrganismSnapshotArtifact(
            model: model, layout: layout,
            capturedSourcesRelativePath: OrganismStorage.capturedSourcesRelativePath(for: snapshotId, in: repoRoot)
        )
        try OrganismStorage.saveSnapshot(artifact, in: repoRoot)
        return artifact
    }

    private static func validateOverlayDirectory(_ overlayDir: URL, capturedFiles: [String]) throws {
        let fm = FileManager.default
        let canonicalOverlay = ProjectPaths.canonical(overlayDir)
        for relPath in capturedFiles {
            let candidate = canonicalOverlay.appendingPathComponent(relPath)
            guard fm.fileExists(atPath: candidate.path) else {
                throw OrganismTraceImportError.invalidOTLPJSON("Captured source file missing under source/: \(relPath)")
            }
            let values = try candidate.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isSymbolicLink != true, values.isRegularFile == true,
                  ProjectPaths.containsStrictly(candidate, root: canonicalOverlay) else {
                throw OrganismTraceImportError.invalidOTLPJSON("Captured source file invalid or escapes source/: \(relPath)")
            }
        }
        if let enumerator = fm.enumerator(at: canonicalOverlay, includingPropertiesForKeys: [.isSymbolicLinkKey]) {
            while let item = enumerator.nextObject() as? URL {
                let values = try item.resourceValues(forKeys: [.isSymbolicLinkKey])
                if values.isSymbolicLink == true && !ProjectPaths.containsStrictly(item, root: canonicalOverlay) {
                    throw OrganismTraceImportError.invalidOTLPJSON("Bundle source/ contains a symbolic link escaping bundle root.")
                }
            }
        }
    }

    private static func computeCarriedOrInitialLayout(
        for model: OrganismProgramModel,
        preferredBaseSnapshotId: String?,
        in repoRoot: URL
    ) -> OrganismLayoutSnapshot {
        var previous: OrganismSnapshotArtifact?
        if let preferred = preferredBaseSnapshotId {
            do { previous = try OrganismStorage.loadSnapshot(snapshotId: preferred, in: repoRoot) } catch {
                AppLog.store.warning("OrganismTraceImporter: could not load base snapshot (\(StoredJSON.describe(error)))")
            }
        }
        if previous == nil {
            for summary in OrganismStorage.listSnapshots(in: repoRoot) where summary.snapshotId != model.snapshotId {
                do {
                    if let loaded = try OrganismStorage.loadSnapshot(snapshotId: summary.snapshotId, in: repoRoot) {
                        previous = loaded
                        break
                    }
                } catch { continue }
            }
        }
        guard let prev = previous else { return OrganismLayoutEngine.computeInitialLayout(model: model) }
        let renames = prev.model.gitRevision == model.gitRevision
            ? [:]
            : OrganismModelBuilder.detectGitRenames(repoRoot: repoRoot, fromCommit: prev.model.gitRevision, toCommit: model.gitRevision)
        return OrganismLayoutEngine.carryForwardLayout(
            newModel: model, previousLayout: prev.layout, previousModel: prev.model, gitRenames: renames
        )
    }

    // MARK: - Span Conversion & Signal Extraction

    private static func buildImportedSpans(
        from rawSpans: [RawOTLPSpan],
        recordingStartUnixNano: Int64,
        model: OrganismProgramModel,
        mappings: OrganismMappingTable
    ) -> [OrganismImportedSpan] {
        rawSpans.map { raw in
            let spanKey = "\(raw.traceId):\(raw.spanId)"
            let startOffsetMs = Double(raw.startUnixNano - recordingStartUnixNano) / 1_000_000.0
            let endOffsetMs = Double(raw.endUnixNano - recordingStartUnixNano) / 1_000_000.0
            let durationMs = Double(raw.endUnixNano - raw.startUnixNano) / 1_000_000.0
            let isWait = raw.name == "markview.wait"
            let waitKind = isWait ? nonEmpty(raw.attributes["markview.wait.kind"]) : nil

            let links = raw.links.map { OrganismSpanLink(traceId: $0.traceId, spanId: $0.spanId, isRetry: $0.isRetry, attributes: $0.attributes) }
            let retryLink = links.first { $0.isRetry }
            let attemptNumber = raw.typedAttributes["markview.attempt"]?.int64Value.flatMap { $0 >= 1 ? Int($0) : nil }

            let codeFilePath = nonEmpty(raw.attributes["code.file.path"]) ?? nonEmpty(raw.attributes["code.filepath"])
            let codeFunctionName = nonEmpty(raw.attributes["code.function.name"]) ?? nonEmpty(raw.attributes["code.function"])
            let codeLineNumber = (raw.typedAttributes["code.line.number"]?.int64Value ?? raw.typedAttributes["code.lineno"]?.int64Value)
                .flatMap { $0 >= 1 ? Int($0) : nil }

            let events: [OrganismSpanEvent] = raw.events.map { ev in
                let kind: OrganismSpanEventKind = switch ev.name {
                case "markview.message.send": .messageSend
                case "markview.message.receive": .messageReceive
                case "exception": .exception
                default: .other
                }
                var event = OrganismSpanEvent(
                    name: ev.name, kind: kind, timeUnixNano: ev.timeUnixNano,
                    offsetMs: Double(ev.timeUnixNano - recordingStartUnixNano) / 1_000_000.0,
                    messageId: nonEmpty(ev.attributes["markview.message.id"]) ?? nonEmpty(ev.attributes["messaging.message.id"]),
                    destination: nonEmpty(ev.attributes["messaging.destination.name"]),
                    attributes: ev.attributes
                )
                event.attributeTypes = ev.typedAttributes.mapValues(\.typeName)
                return event
            }.sorted { $0.timeUnixNano != $1.timeUnixNano ? $0.timeUnixNano < $1.timeUnixNano : $0.name < $1.name }

            let resolution = resolveRawSpan(
                serviceName: raw.serviceName, operationName: raw.name, attributes: raw.attributes,
                codeFilePath: codeFilePath, codeFunctionName: codeFunctionName, codeLineNumber: codeLineNumber,
                against: model, mappings: mappings
            )

            var span = OrganismImportedSpan(
                spanKey: spanKey, traceId: raw.traceId, spanId: raw.spanId, parentSpanId: raw.parentSpanId,
                name: raw.name, serviceName: raw.serviceName,
                startUnixNano: raw.startUnixNano, endUnixNano: raw.endUnixNano,
                startOffsetMs: startOffsetMs, endOffsetMs: endOffsetMs, durationMs: durationMs,
                statusCode: raw.statusCode, statusMessage: raw.statusMessage,
                isWaitingInterval: isWait, waitKind: waitKind,
                isRetryAttempt: retryLink != nil, retryOfSpanKey: retryLink.map { "\($0.traceId):\($0.spanId)" },
                stepKey: nonEmpty(raw.attributes["markview.step.key"]), attemptNumber: attemptNumber,
                codeFilePath: codeFilePath, codeFunctionName: codeFunctionName, codeLineNumber: codeLineNumber,
                links: links, events: events, attributes: raw.attributes, resolution: resolution
            )
            span.attributeTypes = raw.typedAttributes.mapValues(\.typeName)
            return span
        }.sorted { lhs, rhs in
            if lhs.startUnixNano != rhs.startUnixNano { return lhs.startUnixNano < rhs.startUnixNano }
            if lhs.endUnixNano != rhs.endUnixNano { return lhs.endUnixNano < rhs.endUnixNano }
            return lhs.spanKey < rhs.spanKey
        }
    }

    // MARK: - 3-Tier Trace-to-Source Mapping Resolution (DEC-008)

    private static func resolveRawSpan(
        serviceName: String,
        operationName: String,
        attributes: [String: String],
        codeFilePath: String?,
        codeFunctionName: String?,
        codeLineNumber: Int?,
        against model: OrganismProgramModel,
        mappings: OrganismMappingTable
    ) -> OrganismSpanResolution {
        if let tier1 = resolveTier1ServiceOperation(
            serviceName: serviceName, operationName: operationName, attributes: attributes,
            against: model, mappings: mappings.serviceOperations
        ) { return tier1 }

        if let tier2 = resolveTier2CodeAttributes(
            codeFilePath: codeFilePath, codeFunctionName: codeFunctionName, codeLineNumber: codeLineNumber,
            codeNamespace: nonEmpty(attributes["code.namespace"]), against: model
        ) { return tier2 }

        if let tier3 = resolveTier3ServiceOnly(
            serviceName: serviceName, against: model, mappings: mappings.serviceModules
        ) { return tier3 }

        return .unmapped
    }

    private static func resolveTier1ServiceOperation(
        serviceName: String,
        operationName: String,
        attributes: [String: String],
        against model: OrganismProgramModel,
        mappings: [OrganismServiceOperationMapping]
    ) -> OrganismSpanResolution? {
        guard !serviceName.isEmpty, !mappings.isEmpty else { return nil }
        var candidateOps: [String] = operationName.isEmpty ? [] : [operationName]
        for attrKey in ["code.operation", "operation.name"] {
            if let op = nonEmpty(attributes[attrKey]), !candidateOps.contains(op) { candidateOps.append(op) }
        }
        for opName in candidateOps {
            let matchingEntries = mappings.filter { $0.service == serviceName && $0.operation == opName }
            guard !matchingEntries.isEmpty else { continue }
            var resolvedTargets: [OrganismSpanResolution] = []
            for entry in matchingEntries {
                if let res = resolveServiceOperationEntry(entry, against: model), !resolvedTargets.contains(res) {
                    resolvedTargets.append(res)
                }
            }
            return resolvedTargets.count == 1 ? resolvedTargets[0] : nil
        }
        return nil
    }

    private static func resolveServiceOperationEntry(
        _ entry: OrganismServiceOperationMapping,
        against model: OrganismProgramModel
    ) -> OrganismSpanResolution? {
        let normMod = entry.modulePath.flatMap(nonEmpty).map(normalizeModulePath)
        let normFile = entry.filePath.flatMap(nonEmpty).map(OrganismModelBuilder.normalizeRelativePath)
        let enclosingType = nonEmpty(entry.enclosingType)
        let functionName = nonEmpty(entry.functionName)

        switch entry.targetKind {
        case "function":
            guard functionName != nil || (normFile != nil && entry.line != nil) else { return nil }
            var candidates = model.functions
            if let normMod { candidates = candidates.filter { $0.modulePath == normMod } }
            if let normFile { candidates = candidates.filter { $0.filePath == normFile } }
            if let enclosingType { candidates = candidates.filter { $0.enclosingType == enclosingType } }

            if let functionName {
                let parsed = parseCodeFunctionIdentifier(functionName, namespace: enclosingType)
                let exactQualified = candidates.filter { $0.qualifiedName == functionName }
                if exactQualified.count == 1 {
                    candidates = exactQualified
                } else if let parsedType = parsed.enclosingType {
                    let typed = candidates.filter { $0.enclosingType == parsedType && $0.name == parsed.name }
                    candidates = !typed.isEmpty ? typed : candidates.filter { $0.name == parsed.name }
                } else {
                    candidates = candidates.filter { $0.name == parsed.name || $0.name == functionName }
                }
            }
            if candidates.count > 1, let line = entry.line {
                let containing = innermostFunctionsContaining(line: line, in: candidates)
                if !containing.isEmpty { candidates = containing }
            } else if functionName == nil, let line = entry.line {
                candidates = innermostFunctionsContaining(line: line, in: candidates)
            }
            guard candidates.count == 1, let fn = candidates.first else { return nil }
            return functionResolution(fn, requestedLine: entry.line, source: .projectServiceOperation)

        case "file":
            guard let normFile, !normFile.isEmpty else { return nil }
            let candidates = model.files.filter { $0.filePath == normFile && (normMod == nil || $0.modulePath == normMod) }
            guard candidates.count == 1, let file = candidates.first else { return nil }
            return OrganismSpanResolution(
                status: .mapped, source: .projectServiceOperation, precision: .file,
                moduleId: file.moduleId, fileId: file.id, filePath: file.filePath, line: entry.line ?? 1, label: file.filePath
            )

        case "module":
            guard let normMod, !normMod.isEmpty else { return nil }
            let candidates = model.modules.filter { $0.modulePath == normMod }
            guard candidates.count == 1, let mod = candidates.first else { return nil }
            return OrganismSpanResolution(
                status: .mapped, source: .projectServiceOperation, precision: .module, moduleId: mod.id, label: mod.modulePath
            )

        default:
            return nil
        }
    }

    private static func resolveTier2CodeAttributes(
        codeFilePath: String?,
        codeFunctionName: String?,
        codeLineNumber: Int?,
        codeNamespace: String?,
        against model: OrganismProgramModel
    ) -> OrganismSpanResolution? {
        if let rawFile = codeFilePath, let file = matchUniqueFile(rawPath: rawFile, in: model.files) {
            let fileFunctions = model.functions.filter { $0.fileId == file.id }
            if let rawFn = codeFunctionName {
                if let fn = matchUniqueFunction(
                    rawName: rawFn, namespace: codeNamespace, lineNumber: codeLineNumber,
                    in: fileFunctions, allowModulePrefixFallback: true
                ) {
                    return functionResolution(fn, requestedLine: codeLineNumber, source: .codeAttributes)
                }
            } else if let line = codeLineNumber {
                let containing = innermostFunctionsContaining(line: line, in: fileFunctions)
                if containing.count == 1, let fn = containing.first {
                    return functionResolution(fn, requestedLine: line, source: .codeAttributes)
                }
            }
            return OrganismSpanResolution(
                status: .mapped, source: .codeAttributes, precision: .file,
                moduleId: file.moduleId, fileId: file.id, filePath: file.filePath, line: codeLineNumber ?? 1, label: file.filePath
            )
        }

        if let rawFn = codeFunctionName,
           let fn = matchUniqueFunction(
            rawName: rawFn, namespace: codeNamespace, lineNumber: codeLineNumber,
            in: model.functions, allowModulePrefixFallback: false
           ) {
            return functionResolution(fn, requestedLine: codeLineNumber, source: .codeAttributes)
        }
        return nil
    }

    private static func resolveTier3ServiceOnly(
        serviceName: String,
        against model: OrganismProgramModel,
        mappings: [OrganismServiceModuleMapping]
    ) -> OrganismSpanResolution? {
        guard !serviceName.isEmpty else { return nil }
        var matchedModules: [OrganismModule] = []
        var seenIds = Set<String>()
        for entry in mappings where entry.service == serviceName {
            let normMod = normalizeModulePath(entry.modulePath)
            guard !normMod.isEmpty else { continue }
            for mod in model.modules where mod.modulePath == normMod && seenIds.insert(mod.id).inserted {
                matchedModules.append(mod)
            }
        }
        guard matchedModules.count == 1, let onlyMod = matchedModules.first else { return nil }
        return OrganismSpanResolution(
            status: .mapped, source: .projectServiceOnly, precision: .module, moduleId: onlyMod.id, label: onlyMod.modulePath
        )
    }

    private static func functionResolution(
        _ fn: OrganismFunction,
        requestedLine: Int?,
        source: OrganismSpanResolutionSource
    ) -> OrganismSpanResolution {
        let endLine = fn.sourceLocation.endLine ?? fn.sourceLocation.line
        let line = requestedLine.flatMap { ($0 >= fn.sourceLocation.line && $0 <= endLine) ? $0 : nil } ?? fn.sourceLocation.line
        return OrganismSpanResolution(
            status: .mapped, source: source, precision: .function,
            moduleId: fn.moduleId, fileId: fn.fileId, functionId: fn.id,
            filePath: fn.filePath, line: line, label: fn.qualifiedName
        )
    }

    private static func matchUniqueFile(rawPath: String, in files: [OrganismFile]) -> OrganismFile? {
        let slashNormalized = rawPath.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\\", with: "/")
        guard !slashNormalized.isEmpty else { return nil }
        let relNormalized = OrganismModelBuilder.normalizeRelativePath(slashNormalized)
        if let exact = files.first(where: { $0.filePath == relNormalized }) { return exact }

        let anchored = slashNormalized.hasPrefix("/") ? slashNormalized : "/" + slashNormalized
        let prefixed = files.filter { anchored.hasSuffix("/" + $0.filePath) }
        if !prefixed.isEmpty {
            let maxLen = prefixed.map { $0.filePath.count }.max() ?? 0
            let longest = prefixed.filter { $0.filePath.count == maxLen }
            return longest.count == 1 ? longest[0] : nil
        }

        if !slashNormalized.hasPrefix("/"), !relNormalized.isEmpty {
            let suffixMatches = files.filter { $0.filePath.hasSuffix("/" + relNormalized) }
            if suffixMatches.count == 1 { return suffixMatches[0] }
        }
        return nil
    }

    private static func matchUniqueFunction(
        rawName: String,
        namespace: String?,
        lineNumber: Int?,
        in functions: [OrganismFunction],
        allowModulePrefixFallback: Bool
    ) -> OrganismFunction? {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        func pickUnique(_ matches: [OrganismFunction]) -> OrganismFunction? {
            if matches.count == 1 { return matches[0] }
            if matches.count > 1, let lineNumber {
                let narrowed = innermostFunctionsContaining(line: lineNumber, in: matches)
                if narrowed.count == 1 { return narrowed[0] }
            }
            return nil
        }

        if let hit = pickUnique(functions.filter { $0.qualifiedName == trimmed }) { return hit }

        let parsed = parseCodeFunctionIdentifier(trimmed, namespace: namespace)
        if let enclosing = parsed.enclosingType {
            if let hit = pickUnique(functions.filter { $0.enclosingType == enclosing && $0.name == parsed.name }) {
                return hit
            }
            let pkgMatches = functions.filter { fn in
                fn.enclosingType == nil && fn.name == parsed.name
                    && (allowModulePrefixFallback || fn.modulePath.split(separator: "/").last == Substring(enclosing))
            }
            if let hit = pickUnique(pkgMatches) { return hit }
        }
        if parsed.enclosingType == nil || allowModulePrefixFallback {
            if let hit = pickUnique(functions.filter { $0.name == parsed.name || $0.name == trimmed }) { return hit }
        }
        return nil
    }

    private static func parseCodeFunctionIdentifier(_ raw: String, namespace: String?) -> (enclosingType: String?, name: String) {
        var working = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if working.hasSuffix(")"), let openIdx = working.lastIndex(of: "(") {
            let lastSep = working.lastIndex(where: { $0 == "." || $0 == ":" || $0 == "/" })
            if lastSep.map({ openIdx > $0 }) ?? true { working = String(working[..<openIdx]) }
        }
        if let slashIdx = working.lastIndex(of: "/") { working = String(working[working.index(after: slashIdx)...]) }
        working = working.replacingOccurrences(of: "::", with: ".")

        if let closeParenDot = working.range(of: ")."),
           let openParen = working[..<closeParenDot.lowerBound].lastIndex(of: "(") {
            let receiver = cleanTypeToken(String(working[working.index(after: openParen)..<closeParenDot.lowerBound]))
            let method = String(working[closeParenDot.upperBound...])
            if !method.isEmpty { return (receiver.isEmpty ? nil : receiver, method) }
        }

        let parts = working.split(separator: ".").map(String.init).filter { !$0.isEmpty }
        if parts.count >= 2 {
            let typeName = cleanTypeToken(parts[parts.count - 2])
            return (typeName.isEmpty ? nil : typeName, parts.last ?? working)
        }
        let fnName = parts.first ?? working
        if let ns = namespace.flatMap(nonEmpty) {
            let nsParts = ns.replacingOccurrences(of: "::", with: ".").split(separator: ".").map(String.init)
            if let lastNS = nsParts.last, !lastNS.isEmpty { return (cleanTypeToken(lastNS), fnName) }
        }
        return (nil, fnName)
    }

    private static func cleanTypeToken(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: CharacterSet(charactersIn: " \t*()&"))
        if let bracketIdx = s.firstIndex(of: "[") { s = String(s[..<bracketIdx]) }
        if let angleIdx = s.firstIndex(of: "<") { s = String(s[..<angleIdx]) }
        return s.trimmingCharacters(in: CharacterSet(charactersIn: " \t*"))
    }

    private static func innermostFunctionsContaining(line: Int, in functions: [OrganismFunction]) -> [OrganismFunction] {
        let containing = functions.filter { fn in
            fn.sourceLocation.line <= line && line <= (fn.sourceLocation.endLine ?? fn.sourceLocation.line)
        }
        guard containing.count > 1 else { return containing }
        let minSpan = containing.map { ($0.sourceLocation.endLine ?? $0.sourceLocation.line) - $0.sourceLocation.line }.min() ?? 0
        return containing.filter { (($0.sourceLocation.endLine ?? $0.sourceLocation.line) - $0.sourceLocation.line) == minSpan }
    }

    private static func normalizeModulePath(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed == "." ? "." : OrganismModelBuilder.normalizeRelativePath(trimmed)
    }

    // MARK: - Causal Message Linking (DEC-009)

    private struct IndexedMessageEvent {
        let span: OrganismImportedSpan
        let eventIndex: Int
        let event: OrganismSpanEvent
    }

    private static func buildCausalMessageLinks(spans: [OrganismImportedSpan]) -> [OrganismMessageLink] {
        let spanByKey = Dictionary(spans.map { ($0.spanKey, $0) }, uniquingKeysWith: { first, _ in first })
        var sends: [IndexedMessageEvent] = []
        var receives: [IndexedMessageEvent] = []
        for span in spans {
            for (idx, ev) in span.events.enumerated() {
                if ev.kind == .messageSend { sends.append(IndexedMessageEvent(span: span, eventIndex: idx, event: ev)) }
                else if ev.kind == .messageReceive { receives.append(IndexedMessageEvent(span: span, eventIndex: idx, event: ev)) }
            }
        }
        guard !sends.isEmpty && !receives.isEmpty else { return [] }

        var links: [OrganismMessageLink] = []
        let receiveGroups = Dictionary(grouping: receives) { $0.span.spanKey }
        for recv in receives {
            let candidates = sends.compactMap { send -> (IndexedMessageEvent, OrganismMessageCausalKind)? in
                guard send.span.spanKey != recv.span.spanKey,
                      let kind = messageCausality(from: send.span, to: recv.span, spanByKey: spanByKey)
                else { return nil }
                return (send, kind)
            }
            let group = receiveGroups[recv.span.spanKey] ?? []
            let matches = candidates.filter { send, _ in
                let multiple = candidates.count > 1 || group.count > 1
                if let sent = send.event.messageId, let received = recv.event.messageId {
                    return sent == received && group.filter { $0.event.messageId == received }.count == 1
                }
                return !multiple
            }
            guard matches.count == 1, let (send, kind) = matches.first else { continue }
            // A known destination conflict rules out delivery. Check it only
            // after matching IDs so a topic cannot break an ambiguous tie.
            if let sent = send.event.destination, let received = recv.event.destination,
               !sent.utf8.elementsEqual(received.utf8) { continue }
            links.append(OrganismMessageLink(
                id: "msglink:\(send.span.spanKey)#\(send.eventIndex)->\(recv.span.spanKey)#\(recv.eventIndex)",
                sendEventId: OrganismPlaybackEngine.eventId(send.span.spanKey, send.eventIndex),
                receiveEventId: OrganismPlaybackEngine.eventId(recv.span.spanKey, recv.eventIndex),
                sendSpanKey: send.span.spanKey, sendOffsetMs: send.event.offsetMs,
                receiveSpanKey: recv.span.spanKey, receiveOffsetMs: recv.event.offsetMs,
                causalKind: kind, messageId: send.event.messageId ?? recv.event.messageId,
                destination: send.event.destination ?? recv.event.destination
            ))
        }
        return links.sorted { lhs, rhs in
            if lhs.sendOffsetMs != rhs.sendOffsetMs { return lhs.sendOffsetMs < rhs.sendOffsetMs }
            if lhs.receiveOffsetMs != rhs.receiveOffsetMs { return lhs.receiveOffsetMs < rhs.receiveOffsetMs }
            return lhs.id < rhs.id
        }
    }

    private static func messageCausality(
        from sendSpan: OrganismImportedSpan,
        to receiveSpan: OrganismImportedSpan,
        spanByKey: [String: OrganismImportedSpan]
    ) -> OrganismMessageCausalKind? {
        if receiveSpan.traceId == sendSpan.traceId, receiveSpan.parentSpanId == sendSpan.spanId {
            return .parentChild
        }
        if receiveSpan.traceId == sendSpan.traceId, var cursorParent = receiveSpan.parentSpanId {
            var visited = Set<String>([receiveSpan.spanKey])
            while let parentSpan = spanByKey["\(receiveSpan.traceId):\(cursorParent)"] {
                if !visited.insert(parentSpan.spanKey).inserted { break }
                if parentSpan.spanKey == sendSpan.spanKey { return .ancestor }
                guard let nextParent = parentSpan.parentSpanId else { break }
                cursorParent = nextParent
            }
        }
        let receiveLinksSend = receiveSpan.links.contains { !$0.isRetry && $0.traceId == sendSpan.traceId && $0.spanId == sendSpan.spanId }
        let sendLinksReceive = sendSpan.links.contains { !$0.isRetry && $0.traceId == receiveSpan.traceId && $0.spanId == receiveSpan.spanId }
        return (receiveLinksSend || sendLinksReceive) ? .spanLink : nil
    }

    // MARK: - Observation Gaps Computation (REQ-004, REQ-005)

    private static func computeObservationGaps(spans: [OrganismImportedSpan]) -> [OrganismObservationGap] {
        var childrenByParentKey: [String: [OrganismImportedSpan]] = [:]
        for span in spans {
            if let parentId = span.parentSpanId {
                childrenByParentKey["\(span.traceId):\(parentId)", default: []].append(span)
            }
        }

        var gaps: [OrganismObservationGap] = []
        let minGap = OrganismTraceConstants.minimumObservationGapMs

        // A quiet interval between independent spans has no parent.
        var coveredUntil = 0.0
        for span in spans.sorted(by: { $0.startOffsetMs < $1.startOffsetMs }) {
            if span.startOffsetMs - coveredUntil >= minGap {
                gaps.append(OrganismObservationGap(
                    id: "gap:recording#\(gaps.count)", startOffsetMs: coveredUntil, endOffsetMs: span.startOffsetMs,
                    durationMs: span.startOffsetMs - coveredUntil, reason: "unobserved_interval"
                ))
            }
            coveredUntil = max(coveredUntil, span.endOffsetMs)
        }
        for parent in spans where parent.endOffsetMs > parent.startOffsetMs {
            guard let children = childrenByParentKey[parent.spanKey], !children.isEmpty else { continue }
            let rawIntervals: [(start: Double, end: Double)] = children.compactMap { child in
                let s = max(parent.startOffsetMs, child.startOffsetMs)
                let e = min(parent.endOffsetMs, child.endOffsetMs)
                return e > s ? (s, e) : nil
            }.sorted { $0.start != $1.start ? $0.start < $1.start : $0.end < $1.end }

            var merged: [(start: Double, end: Double)] = []
            for interval in rawIntervals {
                if let last = merged.last, interval.start <= last.end {
                    merged[merged.count - 1].end = max(last.end, interval.end)
                } else {
                    merged.append(interval)
                }
            }

            var cursor = parent.startOffsetMs
            var gapIndex = 0
            for covered in merged {
                let delta = covered.start - cursor
                if delta >= minGap {
                    gapIndex += 1
                    gaps.append(OrganismObservationGap(
                        id: "gap:\(parent.spanKey)#\(gapIndex)", parentSpanKey: parent.spanKey,
                        startOffsetMs: cursor, endOffsetMs: covered.start, durationMs: delta, reason: "unobserved_interval"
                    ))
                }
                cursor = max(cursor, covered.end)
            }
            let trailing = parent.endOffsetMs - cursor
            if trailing >= minGap {
                gapIndex += 1
                gaps.append(OrganismObservationGap(
                    id: "gap:\(parent.spanKey)#\(gapIndex)", parentSpanKey: parent.spanKey,
                    startOffsetMs: cursor, endOffsetMs: parent.endOffsetMs, durationMs: trailing, reason: "unobserved_interval"
                ))
            }
        }

        return gaps.sorted { lhs, rhs in
            if lhs.startOffsetMs != rhs.startOffsetMs { return lhs.startOffsetMs < rhs.startOffsetMs }
            if lhs.endOffsetMs != rhs.endOffsetMs { return lhs.endOffsetMs < rhs.endOffsetMs }
            return lhs.id < rhs.id
        }
    }

    // MARK: - Persistence & Strict JSON Helpers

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
    private static func saveRecording(_ recording: OrganismImportedRecording, in repoRoot: URL) throws -> URL {
        let fileURL = try recordingFileURL(id: recording.recordingId, in: repoRoot)
        let data = try makeEncoder().encode(recording)
        try AtomicFile.write(data, to: fileURL)
        return fileURL
    }

    private static func directoryExists(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    private static func strictBool(_ raw: Any?) -> Bool? {
        guard let num = raw as? NSNumber, CFGetTypeID(num) == CFBooleanGetTypeID() else { return nil }
        return num.boolValue
    }

    private static func strictInt(_ raw: Any?) -> Int? {
        guard let num = raw as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID() else { return nil }
        let dbl = num.doubleValue
        return (dbl.isFinite && dbl == floor(dbl)) ? num.intValue : nil
    }

    private static func strictDouble(_ raw: Any?) -> Double? {
        guard let num = raw as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID() else { return nil }
        let dbl = num.doubleValue
        return dbl.isFinite ? dbl : nil
    }

    private static func parseOTLPInt64(_ raw: Any?) -> Int64? {
        guard let raw, !(raw is NSNull) else { return nil }
        if let s = raw as? String { return parseStrictBase10Int64(s) }
        guard let num = raw as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID() else { return nil }
        switch CFNumberGetType(num) {
        case .float32Type, .float64Type, .floatType, .doubleType, .cgFloatType:
            let dbl = num.doubleValue
            return Int64(exactly: dbl)
        default:
            return num.int64Value
        }
    }

    private static func parseStrictBase10Int64(_ raw: String) -> Int64? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let body = (trimmed.first == "-" || trimmed.first == "+") ? trimmed.dropFirst() : trimmed[...]
        guard !body.isEmpty, body.allSatisfy({ $0 >= "0" && $0 <= "9" }) else { return nil }
        return Int64(trimmed)
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
