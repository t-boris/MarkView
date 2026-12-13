import Foundation

// MARK: - Constants

/// Schema version constants and thresholds for Code Organism trace import and playback (REQ-004, REQ-005).
public enum OrganismTraceConstants {
    public static let manifestSchemaVersion = 1
    /// Version 2 keeps nested OTLP types and collection boundaries in the saved attributes.
    public static let recordingSchemaVersion = 2
    public static let mappingTableSchemaVersion = 1
    /// Minimum uncovered interval inside a parent span reported as an observation gap (ms).
    public static let minimumObservationGapMs: Double = 1.0
}

// MARK: - Project Trace-to-Source Mapping Table (DEC-008)

/// Explicit mapping from an OpenTelemetry `(service, operation)` pair to a module, file, or function.
public struct OrganismServiceOperationMapping: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var service: String
    public var operation: String
    /// `"module" | "file" | "function"`
    public var targetKind: String
    public var modulePath: String?
    public var filePath: String?
    public var enclosingType: String?
    public var functionName: String?
    public var line: Int?

    public init(
        id: String = UUID().uuidString.lowercased(),
        service: String,
        operation: String,
        targetKind: String,
        modulePath: String? = nil,
        filePath: String? = nil,
        enclosingType: String? = nil,
        functionName: String? = nil,
        line: Int? = nil
    ) {
        self.id = id
        self.service = service
        self.operation = operation
        self.targetKind = targetKind
        self.modulePath = modulePath
        self.filePath = filePath
        self.enclosingType = enclosingType
        self.functionName = functionName
        self.line = line
    }
}

/// Explicit fallback mapping from an OpenTelemetry `service.name` to a single module organ.
public struct OrganismServiceModuleMapping: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var service: String
    public var modulePath: String

    public init(
        id: String = UUID().uuidString.lowercased(),
        service: String,
        modulePath: String
    ) {
        self.id = id
        self.service = service
        self.modulePath = modulePath
    }
}

/// A project rule applies to a specific message operation on one complete snapshot.
public struct OrganismPayloadMapping: Codable, Equatable, Hashable, Sendable {
    public var snapshotId: String
    public var service: String
    public var operation: String
    public var direction: String
    public var destination: String?
    public var attribute: String
    public var field: String
    public var scope: String?
}

/// Each competing claim remains inspectable, including when the value is absent.
public struct OrganismPayloadBinding: Codable, Equatable, Hashable, Sendable {
    public enum Status: String, Codable, Sendable {
        case captured, unavailable, redacted, conflict
    }

    public var field: String
    public var attribute: String
    public var scope: String
    public var annotation: String?
    public var mappings: [OrganismPayloadMapping]
    public var status: Status
    public var valueType: String?
}

/// Reusable per-project trace-to-source mapping table stored in `.dde/organism/trace-mappings.json` (DEC-008).
public struct OrganismMappingTable: Codable, Equatable, Hashable, Sendable {
    public var schemaVersion: Int
    public var serviceOperations: [OrganismServiceOperationMapping]
    public var serviceModules: [OrganismServiceModuleMapping]

    public var payloadMappings: [OrganismPayloadMapping]

    public static let empty = OrganismMappingTable()

    public init(
        schemaVersion: Int = OrganismTraceConstants.mappingTableSchemaVersion,
        serviceOperations: [OrganismServiceOperationMapping] = [],
        serviceModules: [OrganismServiceModuleMapping] = [],
        payloadMappings: [OrganismPayloadMapping] = []
    ) {
        self.schemaVersion = schemaVersion
        self.serviceOperations = serviceOperations
        self.serviceModules = serviceModules
        self.payloadMappings = payloadMappings
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case serviceOperations
        case serviceModules
        case payloadMappings
        case mappings
    }

    private struct ProfileTarget: Decodable {
        var kind: String
        var modulePath: String?
        var filePath: String?
        var enclosingType: String?
        var functionName: String?
        var line: Int?
    }

    private struct ProfileMappingEntry: Decodable {
        var id: String?
        var service: String
        var operation: String?
        var target: ProfileTarget
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion)
            ?? OrganismTraceConstants.mappingTableSchemaVersion
        self.payloadMappings = try container.decodeIfPresent([OrganismPayloadMapping].self, forKey: .payloadMappings) ?? []
        let decodedOps = try container.decodeIfPresent([OrganismServiceOperationMapping].self, forKey: .serviceOperations)
        let decodedMods = try container.decodeIfPresent([OrganismServiceModuleMapping].self, forKey: .serviceModules)

        if decodedOps != nil || decodedMods != nil {
            self.serviceOperations = decodedOps ?? []
            self.serviceModules = decodedMods ?? []
            return
        }

        // Also accept the profile-document `"mappings": [...]` authoring format seamlessly.
        let profileEntries = try container.decodeIfPresent([ProfileMappingEntry].self, forKey: .mappings) ?? []
        var ops: [OrganismServiceOperationMapping] = []
        var mods: [OrganismServiceModuleMapping] = []
        for (idx, entry) in profileEntries.enumerated() {
            let entryId = entry.id ?? "mapping-\(idx + 1)"
            if let operation = entry.operation, !operation.isEmpty {
                ops.append(
                    OrganismServiceOperationMapping(
                        id: entryId,
                        service: entry.service,
                        operation: operation,
                        targetKind: entry.target.kind,
                        modulePath: entry.target.modulePath,
                        filePath: entry.target.filePath,
                        enclosingType: entry.target.enclosingType,
                        functionName: entry.target.functionName,
                        line: entry.target.line
                    )
                )
            } else if entry.target.kind == "module", let modulePath = entry.target.modulePath, !modulePath.isEmpty {
                mods.append(
                    OrganismServiceModuleMapping(
                        id: entryId,
                        service: entry.service,
                        modulePath: modulePath
                    )
                )
            }
        }
        self.serviceOperations = ops
        self.serviceModules = mods
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(serviceOperations, forKey: .serviceOperations)
        try container.encode(serviceModules, forKey: .serviceModules)
        if !payloadMappings.isEmpty { try container.encode(payloadMappings, forKey: .payloadMappings) }
    }
}

// MARK: - Span Status, Resolution, Links & Events

/// OpenTelemetry span status code normalized for Code Organism playback and comparison.
public enum OrganismSpanStatusCode: String, Codable, Equatable, Hashable, Sendable {
    case unset
    case ok
    case error
}

/// Whether a span resolved to a unique source target in its bound snapshot.
public enum OrganismSpanResolutionStatus: String, Codable, Equatable, Hashable, Sendable {
    case mapped
    case unmapped
}

/// Which tier of the 3-tier resolution order produced the span's source mapping (DEC-008).
public enum OrganismSpanResolutionSource: String, Codable, Equatable, Hashable, Sendable {
    case projectServiceOperation
    case codeAttributes
    case projectServiceOnly
    case none
}

/// Target granularity reached when mapping a span to the bound organism snapshot.
public enum OrganismSpanResolutionPrecision: String, Codable, Equatable, Hashable, Sendable {
    case function
    case file
    case module
    case none
}

/// Immutable source-mapping resolution stored with an imported span.
public struct OrganismSpanResolution: Codable, Equatable, Hashable, Sendable {
    public var status: OrganismSpanResolutionStatus
    public var source: OrganismSpanResolutionSource
    public var precision: OrganismSpanResolutionPrecision
    public var moduleId: String?
    public var fileId: String?
    public var functionId: String?
    public var filePath: String?
    public var line: Int?
    public var label: String?

    public static let unmapped = OrganismSpanResolution(
        status: .unmapped,
        source: .none,
        precision: .none
    )

    public init(
        status: OrganismSpanResolutionStatus,
        source: OrganismSpanResolutionSource,
        precision: OrganismSpanResolutionPrecision,
        moduleId: String? = nil,
        fileId: String? = nil,
        functionId: String? = nil,
        filePath: String? = nil,
        line: Int? = nil,
        label: String? = nil
    ) {
        self.status = status
        self.source = source
        self.precision = precision
        self.moduleId = moduleId
        self.fileId = fileId
        self.functionId = functionId
        self.filePath = filePath
        self.line = line
        self.label = label
    }
}

/// Preserved OTLP span link, flagging explicit retry links (`markview.retry == true`).
public struct OrganismSpanLink: Codable, Equatable, Hashable, Sendable {
    public var traceId: String
    public var spanId: String
    public var isRetry: Bool
    public var attributes: [String: String]

    public init(
        traceId: String,
        spanId: String,
        isRetry: Bool = false,
        attributes: [String: String] = [:]
    ) {
        self.traceId = traceId
        self.spanId = spanId
        self.isRetry = isRetry
        self.attributes = attributes
    }
}

/// Categorized OpenTelemetry span event kind under MarkView Profile v1 (DEC-009).
public enum OrganismSpanEventKind: String, Codable, Equatable, Hashable, Sendable {
    case messageSend
    case messageReceive
    case exception
    case other
}

/// Independently timestamped span event preserved at import time.
public struct OrganismSpanEvent: Codable, Equatable, Hashable, Sendable {
    public var name: String
    public var kind: OrganismSpanEventKind
    public var timeUnixNano: Int64
    public var offsetMs: Double
    public var messageId: String?
    public var destination: String?
    public var occurrenceId: String?
    public var bindings: [OrganismPayloadBinding]?
    public var attributeTypes: [String: String]?
    public var attributes: [String: String]

    public init(
        name: String,
        kind: OrganismSpanEventKind,
        timeUnixNano: Int64,
        offsetMs: Double,
        messageId: String? = nil,
        destination: String? = nil,
        attributes: [String: String] = [:]
    ) {
        self.name = name
        self.kind = kind
        self.timeUnixNano = timeUnixNano
        self.offsetMs = offsetMs
        self.messageId = messageId
        self.destination = destination
        self.attributes = attributes
    }
}

/// Imported OpenTelemetry span normalized with elapsed timing, profile signals, and frozen resolution.
public struct OrganismImportedSpan: Codable, Equatable, Hashable, Sendable {
    public var spanKey: String
    public var traceId: String
    public var spanId: String
    public var parentSpanId: String?
    public var name: String
    public var serviceName: String
    public var startUnixNano: Int64
    public var endUnixNano: Int64
    public var startOffsetMs: Double
    public var endOffsetMs: Double
    public var durationMs: Double
    public var statusCode: OrganismSpanStatusCode
    public var statusMessage: String?
    public var isWaitingInterval: Bool
    public var waitKind: String?
    public var isRetryAttempt: Bool
    public var retryOfSpanKey: String?
    public var stepKey: String?
    public var attemptNumber: Int?
    public var codeFilePath: String?
    public var codeFunctionName: String?
    public var codeLineNumber: Int?
    public var links: [OrganismSpanLink]
    public var events: [OrganismSpanEvent]
    public var attributeTypes: [String: String]?
    public var attributes: [String: String]
    public var resolution: OrganismSpanResolution

    public init(
        spanKey: String,
        traceId: String,
        spanId: String,
        parentSpanId: String? = nil,
        name: String,
        serviceName: String,
        startUnixNano: Int64,
        endUnixNano: Int64,
        startOffsetMs: Double,
        endOffsetMs: Double,
        durationMs: Double,
        statusCode: OrganismSpanStatusCode,
        statusMessage: String? = nil,
        isWaitingInterval: Bool = false,
        waitKind: String? = nil,
        isRetryAttempt: Bool = false,
        retryOfSpanKey: String? = nil,
        stepKey: String? = nil,
        attemptNumber: Int? = nil,
        codeFilePath: String? = nil,
        codeFunctionName: String? = nil,
        codeLineNumber: Int? = nil,
        links: [OrganismSpanLink] = [],
        events: [OrganismSpanEvent] = [],
        attributes: [String: String] = [:],
        resolution: OrganismSpanResolution = .unmapped
    ) {
        self.spanKey = spanKey
        self.traceId = traceId
        self.spanId = spanId
        self.parentSpanId = parentSpanId
        self.name = name
        self.serviceName = serviceName
        self.startUnixNano = startUnixNano
        self.endUnixNano = endUnixNano
        self.startOffsetMs = startOffsetMs
        self.endOffsetMs = endOffsetMs
        self.durationMs = durationMs
        self.statusCode = statusCode
        self.statusMessage = statusMessage
        self.isWaitingInterval = isWaitingInterval
        self.waitKind = waitKind
        self.isRetryAttempt = isRetryAttempt
        self.retryOfSpanKey = retryOfSpanKey
        self.stepKey = stepKey
        self.attemptNumber = attemptNumber
        self.codeFilePath = codeFilePath
        self.codeFunctionName = codeFunctionName
        self.codeLineNumber = codeLineNumber
        self.links = links
        self.events = events
        self.attributes = attributes
        self.resolution = resolution
    }
}

// MARK: - Causal Message Links, Observation Gaps & Recordings

/// Recorded causal evidence connecting a `markview.message.send` event to a `markview.message.receive` event.
public enum OrganismMessageCausalKind: String, Codable, Equatable, Hashable, Sendable {
    case parentChild
    case ancestor
    case spanLink
}

/// Causally backed connection between a profiled message send event and message receive event (DEC-009).
public struct OrganismMessageLink: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var sendEventId: String?
    public var receiveEventId: String?
    public var sendSpanKey: String
    public var sendOffsetMs: Double
    public var receiveSpanKey: String
    public var receiveOffsetMs: Double
    public var causalKind: OrganismMessageCausalKind
    public var messageId: String?
    public var destination: String?

    public init(
        id: String,
        sendEventId: String? = nil,
        receiveEventId: String? = nil,
        sendSpanKey: String,
        sendOffsetMs: Double,
        receiveSpanKey: String,
        receiveOffsetMs: Double,
        causalKind: OrganismMessageCausalKind,
        messageId: String? = nil,
        destination: String? = nil
    ) {
        self.id = id
        self.sendEventId = sendEventId
        self.receiveEventId = receiveEventId
        self.sendSpanKey = sendSpanKey
        self.sendOffsetMs = sendOffsetMs
        self.receiveSpanKey = receiveSpanKey
        self.receiveOffsetMs = receiveOffsetMs
        self.causalKind = causalKind
        self.messageId = messageId
        self.destination = destination
    }
}

/// Unobserved time segment inside a parent span not covered by any recorded child span (REQ-004, REQ-005).
public struct OrganismObservationGap: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var parentSpanKey: String?
    public var startOffsetMs: Double
    public var endOffsetMs: Double
    public var durationMs: Double
    public var reason: String

    public init(
        id: String,
        parentSpanKey: String? = nil,
        startOffsetMs: Double,
        endOffsetMs: Double,
        durationMs: Double,
        reason: String
    ) {
        self.id = id
        self.parentSpanKey = parentSpanKey
        self.startOffsetMs = startOffsetMs
        self.endOffsetMs = endOffsetMs
        self.durationMs = durationMs
        self.reason = reason
    }
}

/// Lightweight summary returned for the recording picker and comparison headers.
public struct OrganismRecordingSummary: Codable, Equatable, Hashable, Sendable {
    public var recordingId: String
    public var name: String
    public var snapshotId: String
    public var gitRevision: String
    public var sourceKind: OrganismSourceKind
    public var importedAt: Date
    public var durationMs: Double
    public var spanCount: Int
    public var mappedSpanCount: Int
    public var unmappedSpanCount: Int
    public var errorCount: Int
    public var retryCount: Int
    public var waitCount: Int

    public init(
        recordingId: String,
        name: String,
        snapshotId: String,
        gitRevision: String,
        sourceKind: OrganismSourceKind,
        importedAt: Date,
        durationMs: Double,
        spanCount: Int,
        mappedSpanCount: Int,
        unmappedSpanCount: Int,
        errorCount: Int,
        retryCount: Int,
        waitCount: Int
    ) {
        self.recordingId = recordingId
        self.name = name
        self.snapshotId = snapshotId
        self.gitRevision = gitRevision
        self.sourceKind = sourceKind
        self.importedAt = importedAt
        self.durationMs = durationMs
        self.spanCount = spanCount
        self.mappedSpanCount = mappedSpanCount
        self.unmappedSpanCount = unmappedSpanCount
        self.errorCount = errorCount
        self.retryCount = retryCount
        self.waitCount = waitCount
    }
}

/// Persisted local recording artifact stored separately from snapshot artifacts under `.dde/organism/recordings/`.
public struct OrganismImportedRecording: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var recordingId: String
    public var name: String
    public var snapshotId: String
    public var gitRevision: String
    public var sourceKind: OrganismSourceKind
    public var recordingStartUnixNano: Int64
    public var durationMs: Double
    public var importedAt: Date
    public var spans: [OrganismImportedSpan]
    public var messageLinks: [OrganismMessageLink]
    public var observationGaps: [OrganismObservationGap]
    public var appliedMappings: OrganismMappingTable
    /// The snapshot's own rules at import, including an explicitly empty set.
    /// Earlier recordings without this field use inference on their bound snapshot.
    public var boundaryRules: OrganismBoundaryRules?
    /// Populated by the playback engine on import and reopen.
    public var playbackTimestamps: [Double]?

    public init(
        schemaVersion: Int = OrganismTraceConstants.recordingSchemaVersion,
        recordingId: String,
        name: String,
        snapshotId: String,
        gitRevision: String,
        sourceKind: OrganismSourceKind,
        recordingStartUnixNano: Int64,
        durationMs: Double,
        importedAt: Date = Date(),
        spans: [OrganismImportedSpan],
        messageLinks: [OrganismMessageLink] = [],
        observationGaps: [OrganismObservationGap] = [],
        appliedMappings: OrganismMappingTable = .empty
    ) {
        self.schemaVersion = schemaVersion
        self.recordingId = recordingId
        self.name = name
        self.snapshotId = snapshotId
        self.gitRevision = gitRevision
        self.sourceKind = sourceKind
        self.recordingStartUnixNano = recordingStartUnixNano
        self.durationMs = durationMs
        self.importedAt = importedAt
        self.spans = spans
        self.messageLinks = messageLinks
        self.observationGaps = observationGaps
        self.appliedMappings = appliedMappings
    }

    /// Computes a lightweight summary of this imported recording.
    public var summary: OrganismRecordingSummary {
        var mapped = 0
        var unmapped = 0
        var errors = 0
        var retries = 0
        var waits = 0
        for span in spans {
            if span.resolution.status == .mapped {
                mapped += 1
            } else {
                unmapped += 1
            }
            if span.statusCode == .error { errors += 1 }
            if span.isRetryAttempt { retries += 1 }
            if span.isWaitingInterval { waits += 1 }
        }
        return OrganismRecordingSummary(
            recordingId: recordingId,
            name: name,
            snapshotId: snapshotId,
            gitRevision: gitRevision,
            sourceKind: sourceKind,
            importedAt: importedAt,
            durationMs: durationMs,
            spanCount: spans.count,
            mappedSpanCount: mapped,
            unmappedSpanCount: unmapped,
            errorCount: errors,
            retryCount: retries,
            waitCount: waits
        )
    }
}

// MARK: - Import & Comparison Errors

/// Fail-closed validation errors for Code Organism trace import and two-trace comparison.
public enum OrganismTraceImportError: Error, LocalizedError, Equatable, Sendable {
    case missingManifest(String)
    case missingSpans(String)
    case invalidManifestSchemaVersion(Int?)
    case missingOrInvalidGitCommit(String?)
    case conflictingGitCommit(manifest: String, spanMetadata: String)
    case missingSourceSnapshotId
    case snapshotBaseCommitMismatch(snapshotId: String, gitCommit: String)
    case snapshotNotFound(String)
    case sourceDigestMismatch(expected: String, actual: String)
    case invalidOTLPJSON(String)
    case invalidComparisonFields(String)
    case incompatibleSnapshotsForComparison(snapshotA: String, snapshotB: String)

    public var errorDescription: String? {
        switch self {
        case .missingManifest(let path):
            return "Recording bundle is missing manifest.json: \(path)"
        case .missingSpans(let path):
            return "Recording bundle is missing spans.json: \(path)"
        case .invalidManifestSchemaVersion(let version):
            if let version {
                return "Unsupported manifest schemaVersion \(version); expected \(OrganismTraceConstants.manifestSchemaVersion)."
            }
            return "Recording manifest is missing a valid integer schemaVersion (expected \(OrganismTraceConstants.manifestSchemaVersion))."
        case .missingOrInvalidGitCommit(let raw):
            if let raw, !raw.isEmpty {
                return "Recording manifest gitCommit is not a valid full Git commit hash in the repository: \(raw)"
            }
            return "Recording manifest is missing a valid full Git commit hash (gitCommit)."
        case .conflictingGitCommit(let manifest, let spanMetadata):
            return "Revision conflict: manifest gitCommit (\(manifest)) conflicts with span resource metadata (\(spanMetadata))."
        case .missingSourceSnapshotId:
            return "Local-edits recording manifest is missing required sourceSnapshotId."
        case .snapshotBaseCommitMismatch(let snapshotId, let gitCommit):
            return "Snapshot identity \(snapshotId) does not match declared base commit \(gitCommit)."
        case .snapshotNotFound(let snapshotId):
            return "Captured source snapshot could not be found for snapshotId: \(snapshotId)."
        case .sourceDigestMismatch(let expected, let actual):
            return "Captured source tree digest mismatch: manifest declared \(expected), materialized \(actual)."
        case .invalidOTLPJSON(let detail):
            return "Invalid recording bundle or OTLP/JSON payload: \(detail)"
        case .invalidComparisonFields(let detail):
            return "Invalid comparison or timing fields in recording: \(detail)"
        case .incompatibleSnapshotsForComparison(let snapshotA, let snapshotB):
            return "Cannot compare recordings from different source snapshots: \(snapshotA) vs \(snapshotB)."
        }
    }
}
