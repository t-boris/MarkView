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

// MARK: - Causal Message Links, Observation Gaps & Recordings

/// Recorded causal evidence connecting a `markview.message.send` event to a `markview.message.receive` event.
public enum OrganismMessageCausalKind: String, Codable, Equatable, Hashable, Sendable {
    case parentChild
    case ancestor
    case spanLink
}

/// One end of a message link: the event, the span that holds it and when it happened.
public struct OrganismLinkedEvent: Equatable, Hashable, Sendable {
    public var eventId: String?
    public var spanKey: String
    public var offsetMs: Double

    /// Creates one end of a message link.
    public init(eventId: String? = nil, spanKey: String, offsetMs: Double) {
        self.eventId = eventId
        self.spanKey = spanKey
        self.offsetMs = offsetMs
    }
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

    /// Connects the send event to the receive event that causally followed it.
    public init(
        id: String,
        send: OrganismLinkedEvent,
        receive: OrganismLinkedEvent,
        causalKind: OrganismMessageCausalKind,
        address: OrganismMessageAddress = .init()
    ) {
        self.id = id
        self.sendEventId = send.eventId
        self.receiveEventId = receive.eventId
        self.sendSpanKey = send.spanKey
        self.sendOffsetMs = send.offsetMs
        self.receiveSpanKey = receive.spanKey
        self.receiveOffsetMs = receive.offsetMs
        self.causalKind = causalKind
        self.messageId = address.messageId
        self.destination = address.destination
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

    /// Creates a gap; its duration is the distance between the two offsets.
    public init(
        id: String,
        parentSpanKey: String? = nil,
        startOffsetMs: Double,
        endOffsetMs: Double,
        reason: String
    ) {
        self.id = id
        self.parentSpanKey = parentSpanKey
        self.startOffsetMs = startOffsetMs
        self.endOffsetMs = endOffsetMs
        self.durationMs = endOffsetMs - startOffsetMs
        self.reason = reason
    }
}

/// Which recording this is and the source snapshot it is bound to.
public struct OrganismRecordingIdentity: Equatable, Hashable, Sendable {
    public var recordingId: String
    public var name: String
    public var snapshotId: String
    public var gitRevision: String
    public var sourceKind: OrganismSourceKind

    /// Creates a recording identity.
    public init(recordingId: String, name: String, snapshotId: String, gitRevision: String, sourceKind: OrganismSourceKind) {
        self.recordingId = recordingId
        self.name = name
        self.snapshotId = snapshotId
        self.gitRevision = gitRevision
        self.sourceKind = sourceKind
    }
}

/// When a recording started, how long it ran and when it was imported.
public struct OrganismRecordingTiming: Equatable, Sendable {
    public var recordingStartUnixNano: Int64
    public var durationMs: Double
    public var importedAt: Date

    /// Creates the timing of a recording.
    public init(recordingStartUnixNano: Int64, durationMs: Double, importedAt: Date = Date()) {
        self.recordingStartUnixNano = recordingStartUnixNano
        self.durationMs = durationMs
        self.importedAt = importedAt
    }
}

/// The imported spans and what was derived from them.
public struct OrganismRecordingContent: Equatable, Sendable {
    public var spans: [OrganismImportedSpan]
    public var messageLinks: [OrganismMessageLink]
    public var observationGaps: [OrganismObservationGap]

    /// Creates the content of a recording.
    public init(
        spans: [OrganismImportedSpan],
        messageLinks: [OrganismMessageLink] = [],
        observationGaps: [OrganismObservationGap] = []
    ) {
        self.spans = spans
        self.messageLinks = messageLinks
        self.observationGaps = observationGaps
    }
}

/// How many spans of a recording were mapped, failed, retried or waited.
public struct OrganismSpanCounts: Equatable, Hashable, Sendable {
    public let total: Int
    public let mapped: Int
    public let errors: Int
    public let retries: Int
    public let waits: Int

    public var unmapped: Int { total - mapped }

    /// Counts the given spans.
    public init(spans: [OrganismImportedSpan]) {
        total = spans.count
        mapped = spans.filter { $0.resolution.status == .mapped }.count
        errors = spans.filter { $0.statusCode == .error }.count
        retries = spans.filter(\.isRetryAttempt).count
        waits = spans.filter(\.isWaitingInterval).count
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

    /// Summarizes a recording from its identity, duration and span counts.
    public init(identity: OrganismRecordingIdentity, importedAt: Date, durationMs: Double, counts: OrganismSpanCounts) {
        self.recordingId = identity.recordingId
        self.name = identity.name
        self.snapshotId = identity.snapshotId
        self.gitRevision = identity.gitRevision
        self.sourceKind = identity.sourceKind
        self.importedAt = importedAt
        self.durationMs = durationMs
        self.spanCount = counts.total
        self.mappedSpanCount = counts.mapped
        self.unmappedSpanCount = counts.unmapped
        self.errorCount = counts.errors
        self.retryCount = counts.retries
        self.waitCount = counts.waits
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

    /// Creates a recording bound to the snapshot named by `identity`.
    public init(
        schemaVersion: Int = OrganismTraceConstants.recordingSchemaVersion,
        identity: OrganismRecordingIdentity,
        timing: OrganismRecordingTiming,
        content: OrganismRecordingContent,
        appliedMappings: OrganismMappingTable = .empty
    ) {
        self.schemaVersion = schemaVersion
        self.recordingId = identity.recordingId
        self.name = identity.name
        self.snapshotId = identity.snapshotId
        self.gitRevision = identity.gitRevision
        self.sourceKind = identity.sourceKind
        self.recordingStartUnixNano = timing.recordingStartUnixNano
        self.durationMs = timing.durationMs
        self.importedAt = timing.importedAt
        self.spans = content.spans
        self.messageLinks = content.messageLinks
        self.observationGaps = content.observationGaps
        self.appliedMappings = appliedMappings
    }

    /// Computes a lightweight summary of this imported recording.
    public var summary: OrganismRecordingSummary {
        OrganismRecordingSummary(
            identity: OrganismRecordingIdentity(
                recordingId: recordingId, name: name, snapshotId: snapshotId,
                gitRevision: gitRevision, sourceKind: sourceKind
            ),
            importedAt: importedAt,
            durationMs: durationMs,
            counts: OrganismSpanCounts(spans: spans)
        )
    }
}
