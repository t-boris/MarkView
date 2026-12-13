// MARK: - Playback State Models (REQ-005)

/// Causal pulse category rendered on the 3D organism during trace playback.
public enum OrganismPulseKind: String, Codable, Equatable, Hashable, Sendable {
    case parentChild
    case message
    case retry
}

/// Active causal pulse animating between two mapped source targets at a playback instant.
public struct OrganismActivePulse: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var kind: OrganismPulseKind
    public var fromSpanKey: String
    public var toSpanKey: String
    public var fromResolution: OrganismSpanResolution
    public var toResolution: OrganismSpanResolution
    public var startOffsetMs: Double
    public var endOffsetMs: Double
    public var progress: Double
    public var label: String?

    public init(
        id: String,
        kind: OrganismPulseKind,
        fromSpanKey: String,
        toSpanKey: String,
        fromResolution: OrganismSpanResolution,
        toResolution: OrganismSpanResolution,
        startOffsetMs: Double,
        endOffsetMs: Double,
        progress: Double,
        label: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.fromSpanKey = fromSpanKey
        self.toSpanKey = toSpanKey
        self.fromResolution = fromResolution
        self.toResolution = toResolution
        self.startOffsetMs = startOffsetMs
        self.endOffsetMs = endOffsetMs
        self.progress = progress
        self.label = label
    }
}

/// Profiled message send or receive event that has occurred at or before the current playback instant.
public struct OrganismPlaybackMessageEvent: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var spanKey: String
    public var kind: OrganismSpanEventKind
    public var offsetMs: Double
    public var messageId: String?
    public var destination: String?
    public var resolution: OrganismSpanResolution

    public init(
        id: String,
        spanKey: String,
        kind: OrganismSpanEventKind,
        offsetMs: Double,
        messageId: String? = nil,
        destination: String? = nil,
        resolution: OrganismSpanResolution
    ) {
        self.id = id
        self.spanKey = spanKey
        self.kind = kind
        self.offsetMs = offsetMs
        self.messageId = messageId
        self.destination = destination
        self.resolution = resolution
    }
}

/// Complete deterministic playback state at one elapsed-time instant `elapsedMs` (REQ-005).
public struct OrganismPlaybackFrame: Codable, Equatable, Sendable {
    public var elapsedMs: Double
    public var activeSpanKeys: [String]
    public var activeWaitingSpanKeys: [String]
    public var activeUnmappedSpanKeys: [String]
    public var activeGapIds: [String]
    public var activePulses: [OrganismActivePulse]
    public var occurredMessageEvents: [OrganismPlaybackMessageEvent]
    public var errorMarkerSpanKeys: [String]

    public init(
        elapsedMs: Double,
        activeSpanKeys: [String],
        activeWaitingSpanKeys: [String],
        activeUnmappedSpanKeys: [String],
        activeGapIds: [String],
        activePulses: [OrganismActivePulse],
        occurredMessageEvents: [OrganismPlaybackMessageEvent],
        errorMarkerSpanKeys: [String]
    ) {
        self.elapsedMs = elapsedMs
        self.activeSpanKeys = activeSpanKeys
        self.activeWaitingSpanKeys = activeWaitingSpanKeys
        self.activeUnmappedSpanKeys = activeUnmappedSpanKeys
        self.activeGapIds = activeGapIds
        self.activePulses = activePulses
        self.occurredMessageEvents = occurredMessageEvents
        self.errorMarkerSpanKeys = errorMarkerSpanKeys
    }
}

// MARK: - Playback Evaluator

/// Pure, deterministic time-and-causality playback evaluator for imported Code Organism recordings (REQ-005).
public enum OrganismPlaybackEngine {
    private static let epsilon: Double = 1e-9

    /// Evaluates the exact playback state of `recording` at `elapsedMs`.
    /// Pure and stateless: seeking backward or forward to any instant restores the exact state at that time.
    public static func evaluate(
        recording: OrganismImportedRecording,
        at elapsedMs: Double
    ) -> OrganismPlaybackFrame {
        let spanByKey = Dictionary(recording.spans.map { ($0.spanKey, $0) }, uniquingKeysWith: { first, _ in first })

        var activeSpanKeys: [String] = []
        var activeWaitingSpanKeys: [String] = []
        var activeUnmappedSpanKeys: [String] = []
        var activePulses: [OrganismActivePulse] = []
        var occurredMessageEvents: [OrganismPlaybackMessageEvent] = []
        var errorMarkerSpanKeys: [String] = []

        for span in recording.spans {
            // Persistent error markers appear once the error span starts and remain after playback completes.
            if span.statusCode == .error && span.startOffsetMs <= elapsedMs + epsilon {
                errorMarkerSpanKeys.append(span.spanKey)
            }

            // Collect separately timestamped message send & receive events occurred at or before elapsedMs.
            for (idx, event) in span.events.enumerated()
            where (event.kind == .messageSend || event.kind == .messageReceive) && event.offsetMs <= elapsedMs + epsilon {
                occurredMessageEvents.append(
                    OrganismPlaybackMessageEvent(
                        id: eventId(span.spanKey, idx),
                        spanKey: span.spanKey,
                        kind: event.kind,
                        offsetMs: event.offsetMs,
                        messageId: event.messageId,
                        destination: event.destination,
                        resolution: span.resolution
                    )
                )
            }

            guard isIntervalActive(start: span.startOffsetMs, end: span.endOffsetMs, at: elapsedMs) else {
                continue
            }

            activeSpanKeys.append(span.spanKey)

            if span.isWaitingInterval {
                activeWaitingSpanKeys.append(span.spanKey)
            }

            if span.resolution.status == .unmapped {
                activeUnmappedSpanKeys.append(span.spanKey)
                continue
            }

            // Explicitly linked retry pulse (repeats pulse at target cell even when revisiting the same cell).
            if span.isRetryAttempt, let retryOfKey = span.retryOfSpanKey {
                let fromResolution: OrganismSpanResolution
                if let prev = spanByKey[retryOfKey], prev.resolution.status == .mapped {
                    fromResolution = prev.resolution
                } else {
                    fromResolution = span.resolution
                }
                let label: String
                if let attempt = span.attemptNumber {
                    label = "\(span.name) (attempt \(attempt))"
                } else {
                    label = "\(span.name) (retry)"
                }
                activePulses.append(
                    OrganismActivePulse(
                        id: "pulse:retry:\(retryOfKey)->\(span.spanKey)",
                        kind: .retry,
                        fromSpanKey: retryOfKey,
                        toSpanKey: span.spanKey,
                        fromResolution: fromResolution,
                        toResolution: span.resolution,
                        startOffsetMs: span.startOffsetMs,
                        endOffsetMs: span.endOffsetMs,
                        progress: progress(start: span.startOffsetMs, end: span.endOffsetMs, at: elapsedMs),
                        label: label
                    )
                )
            } else if !span.isWaitingInterval,
                      let parentId = span.parentSpanId,
                      let parent = spanByKey["\(span.traceId):\(parentId)"],
                      parent.resolution.status == .mapped {
                activePulses.append(
                    OrganismActivePulse(
                        id: "pulse:call:\(parent.spanKey)->\(span.spanKey)",
                        kind: .parentChild,
                        fromSpanKey: parent.spanKey,
                        toSpanKey: span.spanKey,
                        fromResolution: parent.resolution,
                        toResolution: span.resolution,
                        startOffsetMs: span.startOffsetMs,
                        endOffsetMs: span.endOffsetMs,
                        progress: progress(start: span.startOffsetMs, end: span.endOffsetMs, at: elapsedMs),
                        label: span.name
                    )
                )
            }
        }

        // Causally backed message pulses (never fabricated for unlinked send/receive events).
        for link in recording.messageLinks {
            let start = link.sendOffsetMs
            let end = max(link.sendOffsetMs, link.receiveOffsetMs)
            guard isIntervalActive(start: start, end: end, at: elapsedMs) else { continue }
            guard let sendSpan = spanByKey[link.sendSpanKey],
                  let recvSpan = spanByKey[link.receiveSpanKey],
                  sendSpan.resolution.status == .mapped,
                  recvSpan.resolution.status == .mapped else {
                continue
            }
            activePulses.append(
                OrganismActivePulse(
                    id: "pulse:msg:\(link.id)",
                    kind: .message,
                    fromSpanKey: link.sendSpanKey,
                    toSpanKey: link.receiveSpanKey,
                    fromResolution: sendSpan.resolution,
                    toResolution: recvSpan.resolution,
                    startOffsetMs: start,
                    endOffsetMs: end,
                    progress: progress(start: start, end: end, at: elapsedMs),
                    label: link.destination ?? link.messageId
                )
            )
        }

        // Active unobserved gaps (explicitly distinct from unmapped observed spans).
        let activeGapIds = recording.observationGaps
            .filter { isIntervalActive(start: $0.startOffsetMs, end: $0.endOffsetMs, at: elapsedMs) }
            .map(\.id)

        occurredMessageEvents.sort { lhs, rhs in
            if lhs.offsetMs != rhs.offsetMs { return lhs.offsetMs < rhs.offsetMs }
            if lhs.spanKey != rhs.spanKey { return lhs.spanKey < rhs.spanKey }
            return lhs.id < rhs.id
        }

        activePulses.sort { lhs, rhs in
            if lhs.startOffsetMs != rhs.startOffsetMs { return lhs.startOffsetMs < rhs.startOffsetMs }
            return lhs.id < rhs.id
        }

        return OrganismPlaybackFrame(
            elapsedMs: elapsedMs,
            activeSpanKeys: activeSpanKeys,
            activeWaitingSpanKeys: activeWaitingSpanKeys,
            activeUnmappedSpanKeys: activeUnmappedSpanKeys,
            activeGapIds: activeGapIds,
            activePulses: activePulses,
            occurredMessageEvents: occurredMessageEvents,
            errorMarkerSpanKeys: errorMarkerSpanKeys
        )
    }

    /// Returns all unique, ascending event transition timestamps (in ms) for next-event stepping.
    public static func eventTimestamps(for recording: OrganismImportedRecording) -> [Double] {
        var raw: [Double] = []
        raw.reserveCapacity(recording.spans.count * 2 + recording.observationGaps.count * 2)

        for span in recording.spans {
            raw.append(span.startOffsetMs)
            raw.append(span.endOffsetMs)
            for event in span.events {
                raw.append(event.offsetMs)
            }
        }
        for gap in recording.observationGaps {
            raw.append(gap.startOffsetMs)
            raw.append(gap.endOffsetMs)
        }

        guard !raw.isEmpty else { return [] }
        raw.sort()

        var unique: [Double] = []
        unique.reserveCapacity(raw.count)
        for ts in raw {
            if let last = unique.last, abs(ts - last) <= epsilon {
                continue
            }
            unique.append(ts)
        }
        return unique
    }

    /// Returns the first event transition timestamp strictly after `currentMs`, or `nil` at/past the end.
    public static func nextEventTimestamp(
        in recording: OrganismImportedRecording,
        after currentMs: Double
    ) -> Double? {
        eventTimestamps(for: recording).first { $0 > currentMs + epsilon }
    }

    /// Returns the last event transition timestamp strictly before `currentMs`, or `nil` at/before the start.
    public static func previousEventTimestamp(
        in recording: OrganismImportedRecording,
        before currentMs: Double
    ) -> Double? {
        eventTimestamps(for: recording).last { $0 < currentMs - epsilon }
    }

    // MARK: - Helpers

    private static func isIntervalActive(start: Double, end: Double, at elapsedMs: Double) -> Bool {
        if end <= start + epsilon {
            return abs(elapsedMs - start) <= epsilon
        }
        return elapsedMs >= start - epsilon && elapsedMs < end - epsilon
    }

    private static func progress(start: Double, end: Double, at elapsedMs: Double) -> Double {
        let span = end - start
        guard span > epsilon else { return 1.0 }
        return min(1.0, max(0.0, (elapsedMs - start) / span))
    }
}

extension OrganismPlaybackEngine {
    static func eventId(_ spanKey: String, _ index: Int) -> String {
        "\(spanKey):event:\(index)"
    }

    // This projection is rebuilt for each open. In particular, a new rule may explain
    // an old capture without modifying its source resolution or importing it again.
    static func prepareTimeline(_ recording: inout OrganismImportedRecording, mappings: OrganismMappingTable) {
        recording.playbackTimestamps = eventTimestamps(for: recording)
        let rules = mappings.schemaVersion == OrganismTraceConstants.mappingTableSchemaVersion
            ? mappings.payloadMappings.filter { $0.snapshotId == recording.snapshotId } : []
        for i in recording.spans.indices {
            var span = recording.spans[i]
            let operationRules = rules.filter {
                !$0.service.isEmpty && !$0.operation.isEmpty && $0.service == span.serviceName && $0.operation == span.name
            }
            let counts = Dictionary(grouping: span.events, by: \.kind).mapValues(\.count)
            let events = span.events.enumerated().map { index, item -> OrganismSpanEvent in
                var event = item
                guard event.kind == .messageSend || event.kind == .messageReceive else { return event }
                event.occurrenceId = eventId(span.spanKey, index)
                event.bindings = bindings(for: event, span: span, rules: operationRules, unique: counts[event.kind] == 1)
                return event
            }
            span.events = events
            recording.spans[i] = span
        }
    }

    private struct Claim: Hashable {
        let scope: String
        let attribute: String
        let field: String
    }

    private static func bindings(
        for event: OrganismSpanEvent, span: OrganismImportedSpan, rules: [OrganismPayloadMapping], unique: Bool
    ) -> [OrganismPayloadBinding] {
        let prefix = "markview.payload.field."
        let direction = event.kind == .messageSend ? "send" : "receive"
        var annotations: [Claim: String] = [:]
        var matches: [Claim: [OrganismPayloadMapping]] = [:]
        for (key, field) in event.attributes where key.hasPrefix(prefix) {
            let name = String(key.dropFirst(prefix.count))
            guard !name.isEmpty, !field.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  event.attributeTypes == nil || event.attributeTypes?[key] == "string" else { continue }
            annotations[Claim(scope: "event", attribute: name, field: field)] = key
        }
        for rule in rules where rule.direction == direction {
            let scope = rule.scope ?? "event"
            guard scope == "event" || (scope == "span" && unique),
                  rule.destination == nil || rule.destination == event.destination,
                  !rule.attribute.isEmpty, !rule.field.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            matches[Claim(scope: scope, attribute: rule.attribute, field: rule.field), default: []].append(rule)
        }
        // A project can retain an alias used only by older instrumentation.
        // A rule for a missing attribute cannot contradict a captured value.
        func present(_ claim: Claim) -> Bool {
            let attributes = claim.scope == "span" ? span.attributes : event.attributes
            return attributes[claim.attribute] != nil
        }
        let allClaims = Set(annotations.keys).union(matches.keys)
        let captured = Set(allClaims.filter(present).map(\.field))
        let claims = allClaims.filter { present($0) || !captured.contains($0.field) || annotations[$0] != nil }
        let byField = Dictionary(grouping: claims, by: \.field)
        let byAttribute = Dictionary(grouping: claims) { $0.scope + "." + $0.attribute }
        return claims.sorted { ($0.field, $0.scope, $0.attribute) < ($1.field, $1.scope, $1.attribute) }.map { claim in
            let onSpan = claim.scope == "span"
            let value = (onSpan ? span.attributes : event.attributes)[claim.attribute]
            let type = (onSpan ? span.attributeTypes : event.attributeTypes)?[claim.attribute]
            let status: OrganismPayloadBinding.Status
            if byField[claim.field]?.count != 1 || byAttribute[claim.scope + "." + claim.attribute]?.count != 1 {
                status = .conflict
            } else if claim.attribute.hasPrefix(prefix) || value == nil {
                status = .unavailable
            } else if value == "[REDACTED]" {
                status = .redacted
            } else {
                status = .captured
            }
            return OrganismPayloadBinding(
                field: claim.field, attribute: claim.attribute, scope: claim.scope,
                annotation: annotations[claim], mappings: matches[claim] ?? [], status: status, valueType: type
            )
        }
    }
}
