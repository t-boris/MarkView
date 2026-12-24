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
        let (manifestURL, spansURL) = try bundleFiles(in: bundleURL)

        // 1. Validate manifest.json strictly (fail-closed) and verify gitCommit exists in repoRoot.
        let manifest = try OrganismTraceManifest.load(at: manifestURL, bundleURL: bundleURL)
        try OrganismTraceSnapshotResolver.verifyGitCommitExists(manifest.gitCommit, in: repoRoot)

        // 2. Parse & validate OTLP spans (including revision conflict checks) before any disk persistence.
        let parsedOTLP = try OrganismOTLPParser.parse(at: spansURL, expectedGitCommit: manifest.gitCommit)

        // 3. Determine recording start time origin (elapsed time 0).
        let recordingStartUnixNano = manifest.recordingStartUnixNano
            ?? parsedOTLP.resourceRecordingStartUnixNano
            ?? parsedOTLP.earliestSpanStartUnixNano
            ?? 0

        // 4. Resolve, verify, and persist/reuse the bound organism snapshot artifact.
        let snapshotArtifact = try OrganismTraceSnapshotResolver.resolveOrBuild(
            manifest: manifest, bundleURL: bundleURL, repoRoot: repoRoot
        )

        // 5. Freeze span resolutions using the mappings in effect at import time (DEC-008).
        let effectiveMappings = mappings ?? loadMappings(in: repoRoot)
        let importedSpans = OrganismImportedSpanBuilder(
            recordingStartUnixNano: recordingStartUnixNano, model: snapshotArtifact.model, mappings: effectiveMappings
        ).spans(from: parsedOTLP.spans)

        // 6. Derive causally backed message links, observation gaps, and total duration.
        var recording = OrganismImportedRecording(
            identity: OrganismRecordingIdentity(
                recordingId: manifest.recordingId,
                name: manifest.name,
                snapshotId: snapshotArtifact.model.snapshotId,
                gitRevision: manifest.gitCommit,
                sourceKind: snapshotArtifact.model.sourceKind
            ),
            timing: OrganismRecordingTiming(
                recordingStartUnixNano: recordingStartUnixNano,
                durationMs: durationMs(of: importedSpans)
            ),
            content: OrganismRecordingContent(
                spans: importedSpans,
                messageLinks: OrganismMessageLinker.links(in: importedSpans),
                observationGaps: OrganismObservationGapFinder.gaps(in: importedSpans)
            ),
            appliedMappings: effectiveMappings
        )

        recording.boundaryRules = try boundaryRules?(recording.snapshotId)

        // 7. Persist recording artifact separately from snapshot artifacts under `.dde/organism/recordings/`.
        try saveRecording(recording, in: repoRoot)
        OrganismPlaybackEngine.prepareTimeline(&recording, mappings: effectiveMappings)
        return recording
    }

    private static func bundleFiles(in bundleURL: URL) throws -> (manifest: URL, spans: URL) {
        let manifestURL = bundleURL.appendingPathComponent("manifest.json")
        let spansURL = bundleURL.appendingPathComponent("spans.json")
        guard isFile(manifestURL) else { throw OrganismTraceImportError.missingManifest(manifestURL.path) }
        guard isFile(spansURL) else { throw OrganismTraceImportError.missingSpans(spansURL.path) }
        return (manifestURL, spansURL)
    }

    private static func isFile(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && !isDir.boolValue
    }

    /// The latest offset any span or event reaches, never negative.
    private static func durationMs(of spans: [OrganismImportedSpan]) -> Double {
        spans.reduce(0.0) { latest, span in
            span.events.reduce(max(latest, span.endOffsetMs)) { max($0, $1.offsetMs) }
        }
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
        let code = OrganismSpanCodeLocation(
            filePath: span.codeFilePath, functionName: span.codeFunctionName, lineNumber: span.codeLineNumber
        )
        return OrganismSpanResolver.resolve(
            OrganismSpanQuery(serviceName: span.serviceName, operationName: span.name, attributes: span.attributes, code: code),
            against: model, mappings: mappings
        )
    }
}
