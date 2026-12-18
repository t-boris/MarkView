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
    public struct Field: Codable, Equatable, Hashable, Sendable {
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
        resolution: OrganismSpanResolution,
        crossings: [OrganismMessageComparison] = [],
        unpairedEvents: [OrganismUnpairedMessageEvent] = []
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
        self.crossings = crossings
        self.unpairedEvents = unpairedEvents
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
    public var eventIdA: String?
    public var eventIdB: String?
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
        eventIdA: String? = nil,
        eventIdB: String? = nil,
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
        self.eventIdA = eventIdA
        self.eventIdB = eventIdB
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
                let messages = compareMessages(span, counterpart)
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
                        resolution: resolution,
                        crossings: messages.crossings,
                        unpairedEvents: messages.unpaired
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

        for pair in pairs {
            divergences.append(contentsOf: pairDivergences(pair))
        }
        for item in onlyInA + onlyInB where item.reason == .noCounterpart {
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

    private struct CrossingKey: Hashable {
        let kind: OrganismSpanEventKind
        let destination: String
    }

    /// Pairs the message events of two paired spans (profile §5.4): one event per direction and known destination
    /// on each side. Every other send or receive is returned unpaired; time, order and values never pair events.
    private static func compareMessages(
        _ spanA: OrganismImportedSpan, _ spanB: OrganismImportedSpan
    ) -> (crossings: [OrganismMessageComparison], unpaired: [OrganismUnpairedMessageEvent]) {
        typealias Observed = (id: String, event: OrganismSpanEvent)
        func messages(_ span: OrganismImportedSpan) -> (known: [CrossingKey: [Observed]], unknown: [Observed]) {
            var known: [CrossingKey: [Observed]] = [:]
            var unknown: [Observed] = []
            for (index, event) in span.events.enumerated() {
                guard event.kind == .messageSend || event.kind == .messageReceive else { continue }
                let id = event.occurrenceId ?? OrganismPlaybackEngine.eventId(span.spanKey, index)
                if let destination = event.destination, !destination.isEmpty {
                    known[CrossingKey(kind: event.kind, destination: destination), default: []].append((id, event))
                } else {
                    unknown.append((id, event))
                }
            }
            return (known, unknown)
        }

        let eventsA = messages(spanA)
        let eventsB = messages(spanB)
        var crossings: [OrganismMessageComparison] = []
        var unpaired: [OrganismUnpairedMessageEvent] = []
        func leave(_ events: [Observed], run: String, reason: OrganismUnpairedReason) {
            unpaired += events.map {
                OrganismUnpairedMessageEvent(run: run, eventId: $0.id, kind: $0.event.kind, destination: $0.event.destination,
                                             offsetMs: $0.event.offsetMs, reason: reason)
            }
        }
        leave(eventsA.unknown, run: "A", reason: .missingFields)
        leave(eventsB.unknown, run: "B", reason: .missingFields)
        for key in Set(eventsA.known.keys).union(eventsB.known.keys) {
            let listA = eventsA.known[key] ?? []
            let listB = eventsB.known[key] ?? []
            guard listA.count == 1, listB.count == 1, let a = listA.first, let b = listB.first else {
                let reason: OrganismUnpairedReason = listA.count > 1 || listB.count > 1 ? .ambiguousKey : .noCounterpart
                leave(listA, run: "A", reason: reason)
                leave(listB, run: "B", reason: reason)
                continue
            }
            let bindingsA = Dictionary(grouping: a.event.bindings ?? [], by: \.field)
            let bindingsB = Dictionary(grouping: b.event.bindings ?? [], by: \.field)
            let fields = Set(bindingsA.keys).union(bindingsB.keys).sorted().map { field in
                OrganismMessageComparison.Field(name: field, result: compareField(
                    capturedValue(bindingsA[field], event: a.event, span: spanA),
                    capturedValue(bindingsB[field], event: b.event, span: spanB)
                ))
            }
            crossings.append(OrganismMessageComparison(
                eventIdA: a.id, eventIdB: b.id, offsetMsA: a.event.offsetMs, offsetMsB: b.event.offsetMs, fields: fields
            ))
        }
        crossings.sort { ($0.offsetMsA, $0.eventIdA) < ($1.offsetMsA, $1.eventIdA) }
        unpaired.sort { ($0.offsetMs, $0.run, $0.eventId) < ($1.offsetMs, $1.run, $1.eventId) }
        return (crossings, unpaired)
    }

    private typealias CapturedValue = (raw: String, type: String?)

    private static func capturedValue(
        _ bindings: [OrganismPayloadBinding]?, event: OrganismSpanEvent, span: OrganismImportedSpan
    ) -> CapturedValue? {
        guard let bindings, bindings.count == 1, let binding = bindings.first,
              binding.status == .captured, binding.annotation != nil || !binding.mappings.isEmpty else { return nil }
        let attributes = binding.scope == "span" ? span.attributes : event.attributes
        guard let value = attributes[binding.attribute], value != "[REDACTED]" else { return nil }
        return (value, binding.valueType)
    }

    private static func compareField(_ a: CapturedValue?, _ b: CapturedValue?) -> OrganismMessageComparison.Field.Result {
        guard let a, let b else { return .unavailable }
        let typesDiffer = a.type != nil && b.type != nil && a.type != b.type
        return a.raw.utf8.elementsEqual(b.raw.utf8) && !typesDiffer ? .unchanged : .changed
    }

    private static func pairDivergences(_ pair: OrganismSpanComparisonPair) -> [OrganismComparisonDivergence] {
        func entry(
            _ kind: OrganismDivergenceKind, _ offset: Double, _ summary: String, run: String = "both",
            eventIdA: String? = nil, eventIdB: String? = nil
        ) -> OrganismComparisonDivergence {
            OrganismComparisonDivergence(
                id: "div:\(kind.rawValue):\(pair.id):\(eventIdA ?? eventIdB ?? "")",
                kind: kind, offsetMs: offset, durationMs: max(pair.durationMsA, pair.durationMsB),
                run: run, stepKey: pair.stepKey, attemptNumber: pair.attemptNumber,
                spanKeyA: pair.spanKeyA, spanKeyB: pair.spanKeyB, eventIdA: eventIdA, eventIdB: eventIdB,
                summary: "\(pair.stepKey) (attempt \(pair.attemptNumber)) · \(summary)", resolution: pair.resolution
            )
        }

        let start = min(pair.startOffsetMsA, pair.startOffsetMsB)
        var result: [OrganismComparisonDivergence] = []
        if !pair.statusMatches {
            result.append(entry(.statusMismatch, start, "Status: A=\(pair.statusA.rawValue), B=\(pair.statusB.rawValue)"))
        }
        if pair.startDeltaMs != 0 || pair.durationDeltaMs != 0 {
            let offset = pair.startDeltaMs != 0 ? start : min(pair.endOffsetMsA, pair.endOffsetMsB)
            result.append(entry(.timingMismatch, offset, "Elapsed timing differs"))
        }
        for crossing in pair.crossings {
            let offset = min(crossing.offsetMsA, crossing.offsetMsB)
            if crossing.offsetMsA != crossing.offsetMsB {
                result.append(entry(.timingMismatch, offset,
                                    "Message event time: A=\(crossing.offsetMsA) ms, B=\(crossing.offsetMsB) ms",
                                    eventIdA: crossing.eventIdA, eventIdB: crossing.eventIdB))
            }
            if crossing.fields.contains(where: { $0.result == .changed }) {
                result.append(entry(.payloadChanged, offset, "Captured payload differs",
                                    eventIdA: crossing.eventIdA, eventIdB: crossing.eventIdB))
            }
        }
        // As with spans, only an event whose direction and destination the other run never recorded is a
        // supported difference; ambiguous repeats and unknown destinations stay listed without that claim.
        for event in pair.unpairedEvents where event.reason == .noCounterpart {
            let inA = event.run == "A"
            let direction = event.kind == .messageSend ? "send to" : "receive from"
            result.append(entry(inA ? .onlyInA : .onlyInB, event.offsetMs,
                                "Observed only in Run \(event.run): \(direction) \(event.destination ?? "")",
                                run: event.run, eventIdA: inA ? event.eventId : nil, eventIdB: inA ? nil : event.eventId))
        }
        return result
    }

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
