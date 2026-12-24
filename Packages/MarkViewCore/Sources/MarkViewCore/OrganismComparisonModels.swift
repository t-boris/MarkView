import Foundation

// MARK: - Two-Trace Comparison Models (REQ-006, DEC-010)

/// Why an observed span could not be uniquely paired across the two compared recordings.
public enum OrganismUnpairedReason: String, Codable, Equatable, Hashable, Sendable {
    case missingFields
    case ambiguousKey
    case noCounterpart
}

/// Category of difference identified between two same-snapshot recordings.
public enum OrganismDivergenceKind: String, Codable, Equatable, Hashable, Sendable {
    case retryAdded
    case waitAdded
    case statusMismatch
    case timingMismatch
    case payloadChanged
    case onlyInA
    case onlyInB
}

/// Matched message events inside a uniquely paired step. Evidence stays on each recording's event.
public struct OrganismMessageComparison: Codable, Equatable, Hashable, Sendable {
    /// One mapped payload field of a matched message and how its value compares.
    public struct Field: Codable, Equatable, Hashable, Sendable {
        /// Whether the captured values of the two runs are the same, differ, or were not both captured.
        public enum Result: String, Codable, Sendable {
            case unchanged, changed, unavailable
        }

        public var name: String
        public var result: Result
    }

    public var eventIdA: String
    public var eventIdB: String
    public var offsetMsA: Double
    public var offsetMsB: Double
    public var fields: [Field]
}

/// Observed send or receive inside a uniquely paired step that has no unique counterpart in the other run.
/// `missingFields` means an unknown destination, `ambiguousKey` a direction and destination repeated in either run.
public struct OrganismUnpairedMessageEvent: Codable, Equatable, Hashable, Sendable {
    /// `"A"` or `"B"`
    public var run: String
    public var eventId: String
    public var kind: OrganismSpanEventKind
    public var destination: String?
    public var offsetMs: Double
    public var reason: OrganismUnpairedReason
}

/// Uniquely paired span occurrence across Run A and Run B matched by `(stepKey, attemptNumber)`.
public struct OrganismSpanComparisonPair: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var stepKey: String
    public var attemptNumber: Int
    public var spanKeyA: String
    public var spanKeyB: String
    public var nameA: String
    public var nameB: String
    public var startOffsetMsA: Double
    public var endOffsetMsA: Double
    public var durationMsA: Double
    public var startOffsetMsB: Double
    public var endOffsetMsB: Double
    public var durationMsB: Double
    public var durationDeltaMs: Double
    public var startDeltaMs: Double
    public var statusA: OrganismSpanStatusCode
    public var statusB: OrganismSpanStatusCode
    public var statusMatches: Bool
    public var isWaitingInterval: Bool
    public var resolution: OrganismSpanResolution
    public var crossings: [OrganismMessageComparison]
    public var unpairedEvents: [OrganismUnpairedMessageEvent]

    init(
        stepKey: String,
        attemptNumber: Int,
        a: OrganismImportedSpan,
        b: OrganismImportedSpan,
        messages: OrganismMessagePairing
    ) {
        self.id = "\(stepKey)#\(attemptNumber)"
        self.stepKey = stepKey
        self.attemptNumber = attemptNumber
        spanKeyA = a.spanKey
        spanKeyB = b.spanKey
        nameA = a.name
        nameB = b.name
        startOffsetMsA = a.startOffsetMs
        endOffsetMsA = a.endOffsetMs
        durationMsA = a.durationMs
        startOffsetMsB = b.startOffsetMs
        endOffsetMsB = b.endOffsetMs
        durationMsB = b.durationMs
        durationDeltaMs = b.durationMs - a.durationMs
        startDeltaMs = b.startOffsetMs - a.startOffsetMs
        statusA = a.statusCode
        statusB = b.statusCode
        statusMatches = a.statusCode == b.statusCode
        isWaitingInterval = a.isWaitingInterval || b.isWaitingInterval
        resolution = a.resolution.status == .mapped ? a.resolution : b.resolution
        crossings = messages.crossings
        unpairedEvents = messages.unpaired
    }
}

/// Span occurrence visible on the shared elapsed-time axis without a unique counterpart in the other run.
public struct OrganismUnpairedSpan: Codable, Equatable, Hashable, Sendable {
    /// `"A"` or `"B"`
    public var run: String
    public var spanKey: String
    public var name: String
    public var stepKey: String?
    public var attemptNumber: Int?
    public var startOffsetMs: Double
    public var endOffsetMs: Double
    public var durationMs: Double
    public var statusCode: OrganismSpanStatusCode
    public var isRetryAttempt: Bool
    public var retryOfSpanKey: String?
    public var isWaitingInterval: Bool
    public var waitKind: String?
    public var reason: OrganismUnpairedReason
    public var resolution: OrganismSpanResolution

    init(_ span: OrganismImportedSpan, run: String, reason: OrganismUnpairedReason) {
        self.run = run
        spanKey = span.spanKey
        name = span.name
        stepKey = span.stepKey
        attemptNumber = span.attemptNumber
        startOffsetMs = span.startOffsetMs
        endOffsetMs = span.endOffsetMs
        durationMs = span.durationMs
        statusCode = span.statusCode
        isRetryAttempt = span.isRetryAttempt
        retryOfSpanKey = span.retryOfSpanKey
        isWaitingInterval = span.isWaitingInterval
        waitKind = span.waitKind
        self.reason = reason
        resolution = span.resolution
    }
}

/// Chronologically ordered difference entry linking directly back to observed spans and snapshot source.
public struct OrganismComparisonDivergence: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var kind: OrganismDivergenceKind
    public var offsetMs: Double
    public var durationMs: Double
    /// `"A"`, `"B"`, or `"both"`
    public var run: String
    public var stepKey: String?
    public var attemptNumber: Int?
    public var spanKeyA: String?
    public var spanKeyB: String?
    public var eventIdA: String?
    public var eventIdB: String?
    public var summary: String
    public var resolution: OrganismSpanResolution

    /// Where a difference was observed: the run, the step and the spans and events it links back to.
    struct Subject {
        var run: String
        var stepKey: String?
        var attemptNumber: Int?
        var spanKeyA: String?
        var spanKeyB: String?
        var eventIdA: String?
        var eventIdB: String?
        var resolution: OrganismSpanResolution
    }

    init(
        id: String,
        kind: OrganismDivergenceKind,
        summary: String,
        timing: (offsetMs: Double, durationMs: Double),
        subject: Subject
    ) {
        self.id = id
        self.kind = kind
        self.summary = summary
        offsetMs = timing.offsetMs
        durationMs = timing.durationMs
        run = subject.run
        stepKey = subject.stepKey
        attemptNumber = subject.attemptNumber
        spanKeyA = subject.spanKeyA
        spanKeyB = subject.spanKeyB
        eventIdA = subject.eventIdA
        eventIdB = subject.eventIdB
        resolution = subject.resolution
    }
}

/// Complete comparison artifact produced from two recordings bound to the exact same source snapshot.
public struct OrganismTraceComparison: Codable, Equatable, Sendable {
    public var snapshotId: String
    public var recordingA: OrganismRecordingSummary
    public var recordingB: OrganismRecordingSummary
    public var totalDurationMs: Double
    public var pairs: [OrganismSpanComparisonPair]
    public var onlyInA: [OrganismUnpairedSpan]
    public var onlyInB: [OrganismUnpairedSpan]
    public var divergences: [OrganismComparisonDivergence]

    /// Both recordings belong to one snapshot, which the engine checks before it builds a comparison.
    init(
        _ a: OrganismImportedRecording,
        _ b: OrganismImportedRecording,
        pairs: [OrganismSpanComparisonPair],
        unpaired: (onlyInA: [OrganismUnpairedSpan], onlyInB: [OrganismUnpairedSpan]),
        divergences: [OrganismComparisonDivergence]
    ) {
        snapshotId = a.snapshotId
        recordingA = a.summary
        recordingB = b.summary
        totalDurationMs = max(a.durationMs, b.durationMs)
        self.pairs = pairs
        onlyInA = unpaired.onlyInA
        onlyInB = unpaired.onlyInB
        self.divergences = divergences
    }
}
