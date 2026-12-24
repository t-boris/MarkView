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
        let activeSpans = recording.spans.filter {
            isIntervalActive(start: $0.startOffsetMs, end: $0.endOffsetMs, at: elapsedMs)
        }

        let spanPulses = activeSpans
            .filter { $0.resolution.status != .unmapped }
            .compactMap { spanPulse(for: $0, spanByKey: spanByKey, at: elapsedMs) }
        // Causally backed message pulses (never fabricated for unlinked send/receive events).
        let linkPulses = recording.messageLinks.compactMap {
            messagePulse(for: $0, spanByKey: spanByKey, at: elapsedMs)
        }

        // Active unobserved gaps (explicitly distinct from unmapped observed spans).
        let activeGapIds = recording.observationGaps
            .filter { isIntervalActive(start: $0.startOffsetMs, end: $0.endOffsetMs, at: elapsedMs) }
            .map(\.id)

        return OrganismPlaybackFrame(
            elapsedMs: elapsedMs,
            spans: spanActivity(all: recording.spans, active: activeSpans, at: elapsedMs),
            activeGapIds: activeGapIds,
            activePulses: (spanPulses + linkPulses).sorted {
                ($0.startOffsetMs, $0.id) < ($1.startOffsetMs, $1.id)
            },
            occurredMessageEvents: messageEvents(in: recording.spans, upTo: elapsedMs)
        )
    }

    private static func spanActivity(
        all: [OrganismImportedSpan], active: [OrganismImportedSpan], at elapsedMs: Double
    ) -> OrganismPlaybackFrame.SpanActivity {
        // Persistent error markers appear once the error span starts and remain after playback completes.
        let failed = all.filter { $0.statusCode == .error && $0.startOffsetMs <= elapsedMs + epsilon }
        return OrganismPlaybackFrame.SpanActivity(
            active: active.map(\.spanKey),
            waiting: active.filter(\.isWaitingInterval).map(\.spanKey),
            unmapped: active.filter { $0.resolution.status == .unmapped }.map(\.spanKey),
            errorMarkers: failed.map(\.spanKey)
        )
    }

    /// Separately timestamped message send and receive events that occurred at or before `elapsedMs`, in time order.
    private static func messageEvents(
        in spans: [OrganismImportedSpan], upTo elapsedMs: Double
    ) -> [OrganismPlaybackMessageEvent] {
        let occurred = spans.flatMap { span in
            span.events.enumerated().compactMap { index, event -> OrganismPlaybackMessageEvent? in
                guard event.kind == .messageSend || event.kind == .messageReceive,
                      event.offsetMs <= elapsedMs + epsilon else { return nil }
                return OrganismPlaybackMessageEvent(
                    id: eventId(span.spanKey, index),
                    spanKey: span.spanKey,
                    message: .init(
                        kind: event.kind, offsetMs: event.offsetMs,
                        messageId: event.messageId, destination: event.destination
                    ),
                    resolution: span.resolution
                )
            }
        }
        return occurred.sorted { ($0.offsetMs, $0.spanKey, $0.id) < ($1.offsetMs, $1.spanKey, $1.id) }
    }

    /// The pulse that leads into an active mapped span: its retry link, or else the call from a mapped parent.
    private static func spanPulse(
        for span: OrganismImportedSpan, spanByKey: [String: OrganismImportedSpan], at elapsedMs: Double
    ) -> OrganismActivePulse? {
        // Explicitly linked retry pulse (repeats pulse at target cell even when revisiting the same cell).
        if span.isRetryAttempt, let retryOfKey = span.retryOfSpanKey {
            return retryPulse(for: span, retryOf: retryOfKey, previous: spanByKey[retryOfKey], at: elapsedMs)
        }
        guard !span.isWaitingInterval,
              let parentId = span.parentSpanId,
              let parent = spanByKey["\(span.traceId):\(parentId)"],
              parent.resolution.status == .mapped else { return nil }
        return OrganismActivePulse(
            identity: .init(id: "pulse:call:\(parent.spanKey)->\(span.spanKey)", kind: .parentChild),
            source: .init(spanKey: parent.spanKey, resolution: parent.resolution),
            target: .init(spanKey: span.spanKey, resolution: span.resolution),
            timing: timing(start: span.startOffsetMs, end: span.endOffsetMs, at: elapsedMs),
            label: span.name
        )
    }

    private static func retryPulse(
        for span: OrganismImportedSpan, retryOf retryOfKey: String,
        previous: OrganismImportedSpan?, at elapsedMs: Double
    ) -> OrganismActivePulse {
        let mappedPrevious = previous.flatMap { $0.resolution.status == .mapped ? $0 : nil }
        let label = span.attemptNumber.map { "\(span.name) (attempt \($0))" } ?? "\(span.name) (retry)"
        return OrganismActivePulse(
            identity: .init(id: "pulse:retry:\(retryOfKey)->\(span.spanKey)", kind: .retry),
            source: .init(spanKey: retryOfKey, resolution: mappedPrevious?.resolution ?? span.resolution),
            target: .init(spanKey: span.spanKey, resolution: span.resolution),
            timing: timing(start: span.startOffsetMs, end: span.endOffsetMs, at: elapsedMs),
            label: label
        )
    }

    private static func messagePulse(
        for link: OrganismMessageLink, spanByKey: [String: OrganismImportedSpan], at elapsedMs: Double
    ) -> OrganismActivePulse? {
        let start = link.sendOffsetMs
        let end = max(link.sendOffsetMs, link.receiveOffsetMs)
        guard isIntervalActive(start: start, end: end, at: elapsedMs),
              let sendSpan = spanByKey[link.sendSpanKey],
              let recvSpan = spanByKey[link.receiveSpanKey],
              sendSpan.resolution.status == .mapped,
              recvSpan.resolution.status == .mapped else { return nil }
        return OrganismActivePulse(
            identity: .init(id: "pulse:msg:\(link.id)", kind: .message),
            source: .init(spanKey: link.sendSpanKey, resolution: sendSpan.resolution),
            target: .init(spanKey: link.receiveSpanKey, resolution: recvSpan.resolution),
            timing: timing(start: start, end: end, at: elapsedMs),
            label: link.destination ?? link.messageId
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

    private static func timing(start: Double, end: Double, at elapsedMs: Double) -> OrganismActivePulse.Timing {
        OrganismActivePulse.Timing(
            startOffsetMs: start, endOffsetMs: end, progress: progress(start: start, end: end, at: elapsedMs)
        )
    }

    private static func progress(start: Double, end: Double, at elapsedMs: Double) -> Double {
        let span = end - start
        guard span > epsilon else { return 1.0 }
        return min(1.0, max(0.0, (elapsedMs - start) / span))
    }
}
