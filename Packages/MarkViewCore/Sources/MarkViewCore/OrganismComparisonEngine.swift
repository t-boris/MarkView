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
    case onlyInA
    case onlyInB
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

    public init(
        id: String,
        stepKey: String,
        attemptNumber: Int,
        spanKeyA: String,
        spanKeyB: String,
        nameA: String,
        nameB: String,
        startOffsetMsA: Double,
        endOffsetMsA: Double,
        durationMsA: Double,
        startOffsetMsB: Double,
        endOffsetMsB: Double,
        durationMsB: Double,
        durationDeltaMs: Double,
        startDeltaMs: Double,
        statusA: OrganismSpanStatusCode,
        statusB: OrganismSpanStatusCode,
        statusMatches: Bool,
        isWaitingInterval: Bool,
        resolution: OrganismSpanResolution
    ) {
        self.id = id
        self.stepKey = stepKey
        self.attemptNumber = attemptNumber
        self.spanKeyA = spanKeyA
        self.spanKeyB = spanKeyB
        self.nameA = nameA
        self.nameB = nameB
        self.startOffsetMsA = startOffsetMsA
        self.endOffsetMsA = endOffsetMsA
        self.durationMsA = durationMsA
        self.startOffsetMsB = startOffsetMsB
        self.endOffsetMsB = endOffsetMsB
        self.durationMsB = durationMsB
        self.durationDeltaMs = durationDeltaMs
        self.startDeltaMs = startDeltaMs
        self.statusA = statusA
        self.statusB = statusB
        self.statusMatches = statusMatches
        self.isWaitingInterval = isWaitingInterval
        self.resolution = resolution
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

    public init(
        run: String,
        spanKey: String,
        name: String,
        stepKey: String? = nil,
        attemptNumber: Int? = nil,
        startOffsetMs: Double,
        endOffsetMs: Double,
        durationMs: Double,
        statusCode: OrganismSpanStatusCode,
        isRetryAttempt: Bool = false,
        retryOfSpanKey: String? = nil,
        isWaitingInterval: Bool = false,
        waitKind: String? = nil,
        reason: OrganismUnpairedReason,
        resolution: OrganismSpanResolution
    ) {
        self.run = run
        self.spanKey = spanKey
        self.name = name
        self.stepKey = stepKey
        self.attemptNumber = attemptNumber
        self.startOffsetMs = startOffsetMs
        self.endOffsetMs = endOffsetMs
        self.durationMs = durationMs
        self.statusCode = statusCode
        self.isRetryAttempt = isRetryAttempt
        self.retryOfSpanKey = retryOfSpanKey
        self.isWaitingInterval = isWaitingInterval
        self.waitKind = waitKind
        self.reason = reason
        self.resolution = resolution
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
    public var summary: String
    public var resolution: OrganismSpanResolution

    public init(
        id: String,
        kind: OrganismDivergenceKind,
        offsetMs: Double,
        durationMs: Double,
        run: String,
        stepKey: String? = nil,
        attemptNumber: Int? = nil,
        spanKeyA: String? = nil,
        spanKeyB: String? = nil,
        summary: String,
        resolution: OrganismSpanResolution
    ) {
        self.id = id
        self.kind = kind
        self.offsetMs = offsetMs
        self.durationMs = durationMs
        self.run = run
        self.stepKey = stepKey
        self.attemptNumber = attemptNumber
        self.spanKeyA = spanKeyA
        self.spanKeyB = spanKeyB
        self.summary = summary
        self.resolution = resolution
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

    public init(
        snapshotId: String,
        recordingA: OrganismRecordingSummary,
        recordingB: OrganismRecordingSummary,
        totalDurationMs: Double,
        pairs: [OrganismSpanComparisonPair],
        onlyInA: [OrganismUnpairedSpan],
        onlyInB: [OrganismUnpairedSpan],
        divergences: [OrganismComparisonDivergence]
    ) {
        self.snapshotId = snapshotId
        self.recordingA = recordingA
        self.recordingB = recordingB
        self.totalDurationMs = totalDurationMs
        self.pairs = pairs
        self.onlyInA = onlyInA
        self.onlyInB = onlyInB
        self.divergences = divergences
    }
}

// MARK: - Comparison Engine

/// Pure same-snapshot two-trace comparison engine (REQ-006, DEC-010).
public enum OrganismComparisonEngine {
    private struct CompositeKey: Hashable, Sendable {
        let stepKey: String
        let attemptNumber: Int
    }

    /// Compares `recordingA` and `recordingB` on a shared elapsed-time axis (`t = 0` at each recording's start).
    /// Throws `OrganismTraceImportError.incompatibleSnapshotsForComparison` if `snapshotId` differs,
    /// even when both recordings share the same base `gitRevision`.
    public static func compare(
        _ recordingA: OrganismImportedRecording,
        _ recordingB: OrganismImportedRecording
    ) throws -> OrganismTraceComparison {
        guard recordingA.snapshotId == recordingB.snapshotId else {
            throw OrganismTraceImportError.incompatibleSnapshotsForComparison(
                snapshotA: recordingA.snapshotId,
                snapshotB: recordingB.snapshotId
            )
        }

        // Index spans carrying valid comparison fields `(non-empty stepKey, attemptNumber >= 1)`.
        var byKeyA: [CompositeKey: [OrganismImportedSpan]] = [:]
        var byKeyB: [CompositeKey: [OrganismImportedSpan]] = [:]

        for span in recordingA.spans {
            if let key = compositeKey(for: span) {
                byKeyA[key, default: []].append(span)
            }
        }
        for span in recordingB.spans {
            if let key = compositeKey(for: span) {
                byKeyB[key, default: []].append(span)
            }
        }

        var pairs: [OrganismSpanComparisonPair] = []
        var onlyInA: [OrganismUnpairedSpan] = []
        var onlyInB: [OrganismUnpairedSpan] = []

        for span in recordingA.spans {
            guard let key = compositeKey(for: span) else {
                onlyInA.append(makeUnpaired(span, run: "A", reason: .missingFields))
                continue
            }
            let listA = byKeyA[key] ?? []
            let listB = byKeyB[key] ?? []
            if listA.count == 1 && listB.count == 1, let counterpart = listB.first {
                let resolution = span.resolution.status == .mapped ? span.resolution : counterpart.resolution
                pairs.append(
                    OrganismSpanComparisonPair(
                        id: "\(key.stepKey)#\(key.attemptNumber)",
                        stepKey: key.stepKey,
                        attemptNumber: key.attemptNumber,
                        spanKeyA: span.spanKey,
                        spanKeyB: counterpart.spanKey,
                        nameA: span.name,
                        nameB: counterpart.name,
                        startOffsetMsA: span.startOffsetMs,
                        endOffsetMsA: span.endOffsetMs,
                        durationMsA: span.durationMs,
                        startOffsetMsB: counterpart.startOffsetMs,
                        endOffsetMsB: counterpart.endOffsetMs,
                        durationMsB: counterpart.durationMs,
                        durationDeltaMs: counterpart.durationMs - span.durationMs,
                        startDeltaMs: counterpart.startOffsetMs - span.startOffsetMs,
                        statusA: span.statusCode,
                        statusB: counterpart.statusCode,
                        statusMatches: span.statusCode == counterpart.statusCode,
                        isWaitingInterval: span.isWaitingInterval || counterpart.isWaitingInterval,
                        resolution: resolution
                    )
                )
            } else if listA.count > 1 || listB.count > 1 {
                onlyInA.append(makeUnpaired(span, run: "A", reason: .ambiguousKey))
            } else {
                onlyInA.append(makeUnpaired(span, run: "A", reason: .noCounterpart))
            }
        }

        for span in recordingB.spans {
            guard let key = compositeKey(for: span) else {
                onlyInB.append(makeUnpaired(span, run: "B", reason: .missingFields))
                continue
            }
            let listA = byKeyA[key] ?? []
            let listB = byKeyB[key] ?? []
            if listA.count == 1 && listB.count == 1 {
                continue
            } else if listA.count > 1 || listB.count > 1 {
                onlyInB.append(makeUnpaired(span, run: "B", reason: .ambiguousKey))
            } else {
                onlyInB.append(makeUnpaired(span, run: "B", reason: .noCounterpart))
            }
        }

        pairs.sort { lhs, rhs in
            let lStart = min(lhs.startOffsetMsA, lhs.startOffsetMsB)
            let rStart = min(rhs.startOffsetMsA, rhs.startOffsetMsB)
            if lStart != rStart { return lStart < rStart }
            if lhs.stepKey != rhs.stepKey { return lhs.stepKey < rhs.stepKey }
            return lhs.attemptNumber < rhs.attemptNumber
        }
        onlyInA.sort { lhs, rhs in
            if lhs.startOffsetMs != rhs.startOffsetMs { return lhs.startOffsetMs < rhs.startOffsetMs }
            return lhs.spanKey < rhs.spanKey
        }
        onlyInB.sort { lhs, rhs in
            if lhs.startOffsetMs != rhs.startOffsetMs { return lhs.startOffsetMs < rhs.startOffsetMs }
            return lhs.spanKey < rhs.spanKey
        }

        // Collect chronological divergence entries with source resolutions for drill-down navigation.
        var divergences: [OrganismComparisonDivergence] = []

        for pair in pairs where !pair.statusMatches {
            divergences.append(
                OrganismComparisonDivergence(
                    id: "div:status:\(pair.id)",
                    kind: .statusMismatch,
                    offsetMs: min(pair.startOffsetMsA, pair.startOffsetMsB),
                    durationMs: max(pair.durationMsA, pair.durationMsB),
                    run: "both",
                    stepKey: pair.stepKey,
                    attemptNumber: pair.attemptNumber,
                    spanKeyA: pair.spanKeyA,
                    spanKeyB: pair.spanKeyB,
                    summary: "\(pair.stepKey) (attempt \(pair.attemptNumber)) status diverged: A=\(pair.statusA.rawValue), B=\(pair.statusB.rawValue)",
                    resolution: pair.resolution
                )
            )
        }

        for item in onlyInA {
            divergences.append(makeDivergence(for: item))
        }
        for item in onlyInB {
            divergences.append(makeDivergence(for: item))
        }

        divergences.sort { lhs, rhs in
            if lhs.offsetMs != rhs.offsetMs { return lhs.offsetMs < rhs.offsetMs }
            if lhs.run != rhs.run { return lhs.run < rhs.run }
            if lhs.kind.rawValue != rhs.kind.rawValue { return lhs.kind.rawValue < rhs.kind.rawValue }
            return lhs.id < rhs.id
        }

        return OrganismTraceComparison(
            snapshotId: recordingA.snapshotId,
            recordingA: recordingA.summary,
            recordingB: recordingB.summary,
            totalDurationMs: max(recordingA.durationMs, recordingB.durationMs),
            pairs: pairs,
            onlyInA: onlyInA,
            onlyInB: onlyInB,
            divergences: divergences
        )
    }

    // MARK: - Helpers

    private static func compositeKey(for span: OrganismImportedSpan) -> CompositeKey? {
        guard let stepKey = span.stepKey?.trimmingCharacters(in: .whitespacesAndNewlines),
              !stepKey.isEmpty,
              let attempt = span.attemptNumber,
              attempt >= 1 else {
            return nil
        }
        return CompositeKey(stepKey: stepKey, attemptNumber: attempt)
    }

    private static func makeUnpaired(
        _ span: OrganismImportedSpan,
        run: String,
        reason: OrganismUnpairedReason
    ) -> OrganismUnpairedSpan {
        OrganismUnpairedSpan(
            run: run,
            spanKey: span.spanKey,
            name: span.name,
            stepKey: span.stepKey,
            attemptNumber: span.attemptNumber,
            startOffsetMs: span.startOffsetMs,
            endOffsetMs: span.endOffsetMs,
            durationMs: span.durationMs,
            statusCode: span.statusCode,
            isRetryAttempt: span.isRetryAttempt,
            retryOfSpanKey: span.retryOfSpanKey,
            isWaitingInterval: span.isWaitingInterval,
            waitKind: span.waitKind,
            reason: reason,
            resolution: span.resolution
        )
    }

    private static func makeDivergence(for unpaired: OrganismUnpairedSpan) -> OrganismComparisonDivergence {
        let kind: OrganismDivergenceKind
        let summary: String
        let stepLabel = unpaired.stepKey ?? unpaired.name

        if unpaired.isRetryAttempt {
            kind = .retryAdded
            let attemptText = unpaired.attemptNumber.map { " (attempt \($0))" } ?? ""
            summary = "Run \(unpaired.run) executed retry \(stepLabel)\(attemptText)"
        } else if unpaired.isWaitingInterval {
            kind = .waitAdded
            let waitLabel = unpaired.waitKind.map { " (\($0))" } ?? ""
            summary = "Run \(unpaired.run) recorded explicit wait\(waitLabel) for \(String(format: "%.1f", unpaired.durationMs)) ms"
        } else {
            kind = unpaired.run == "A" ? .onlyInA : .onlyInB
            summary = "Observed only in Run \(unpaired.run): \(stepLabel) (\(unpaired.reason.rawValue))"
        }

        return OrganismComparisonDivergence(
            id: "div:\(unpaired.run):\(kind.rawValue):\(unpaired.spanKey)",
            kind: kind,
            offsetMs: unpaired.startOffsetMs,
            durationMs: unpaired.durationMs,
            run: unpaired.run,
            stepKey: unpaired.stepKey,
            attemptNumber: unpaired.attemptNumber,
            spanKeyA: unpaired.run == "A" ? unpaired.spanKey : nil,
            spanKeyB: unpaired.run == "B" ? unpaired.spanKey : nil,
            summary: summary,
            resolution: unpaired.resolution
        )
    }
}
