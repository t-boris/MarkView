import Foundation

extension OrganismComparisonEngine {
    /// The run and message events one difference of a pair points at; both runs when it names no event.
    private struct PairEvents {
        var run = "both"
        var eventIdA: String?
        var eventIdB: String?
    }

    /// Chronological divergence entries with source resolutions for drill-down navigation.
    static func divergences(
        pairs: [OrganismSpanComparisonPair], unpaired: [OrganismUnpairedSpan]
    ) -> [OrganismComparisonDivergence] {
        var result = pairs.flatMap(pairDivergences)
        result += unpaired.filter { $0.reason == .noCounterpart }.map(makeDivergence)
        return result.sorted { lhs, rhs in
            if lhs.offsetMs != rhs.offsetMs { return lhs.offsetMs < rhs.offsetMs }
            if lhs.run != rhs.run { return lhs.run < rhs.run }
            if lhs.kind.rawValue != rhs.kind.rawValue { return lhs.kind.rawValue < rhs.kind.rawValue }
            return lhs.id < rhs.id
        }
    }

    private static func pairDivergences(_ pair: OrganismSpanComparisonPair) -> [OrganismComparisonDivergence] {
        spanDivergences(pair)
            + pair.crossings.flatMap { crossingDivergences($0, of: pair) }
            + eventDivergences(pair)
    }

    private static func entry(
        _ kind: OrganismDivergenceKind, of pair: OrganismSpanComparisonPair, at offset: Double,
        summary: String, events: PairEvents = PairEvents()
    ) -> OrganismComparisonDivergence {
        OrganismComparisonDivergence(
            id: "div:\(kind.rawValue):\(pair.id):\(events.eventIdA ?? events.eventIdB ?? "")",
            kind: kind,
            summary: "\(pair.stepKey) (attempt \(pair.attemptNumber)) · \(summary)",
            timing: (offset, max(pair.durationMsA, pair.durationMsB)),
            subject: .init(run: events.run, stepKey: pair.stepKey, attemptNumber: pair.attemptNumber,
                           spanKeyA: pair.spanKeyA, spanKeyB: pair.spanKeyB,
                           eventIdA: events.eventIdA, eventIdB: events.eventIdB, resolution: pair.resolution)
        )
    }

    private static func spanDivergences(_ pair: OrganismSpanComparisonPair) -> [OrganismComparisonDivergence] {
        let start = min(pair.startOffsetMsA, pair.startOffsetMsB)
        var result: [OrganismComparisonDivergence] = []
        if !pair.statusMatches {
            result.append(entry(.statusMismatch, of: pair, at: start,
                                summary: "Status: A=\(pair.statusA.rawValue), B=\(pair.statusB.rawValue)"))
        }
        if pair.startDeltaMs != 0 || pair.durationDeltaMs != 0 {
            let offset = pair.startDeltaMs != 0 ? start : min(pair.endOffsetMsA, pair.endOffsetMsB)
            result.append(entry(.timingMismatch, of: pair, at: offset, summary: "Elapsed timing differs"))
        }
        return result
    }

    private static func crossingDivergences(
        _ crossing: OrganismMessageComparison, of pair: OrganismSpanComparisonPair
    ) -> [OrganismComparisonDivergence] {
        let offset = min(crossing.offsetMsA, crossing.offsetMsB)
        let events = PairEvents(eventIdA: crossing.eventIdA, eventIdB: crossing.eventIdB)
        var result: [OrganismComparisonDivergence] = []
        if crossing.offsetMsA != crossing.offsetMsB {
            result.append(entry(.timingMismatch, of: pair, at: offset,
                                summary: "Message event time: A=\(crossing.offsetMsA) ms, B=\(crossing.offsetMsB) ms",
                                events: events))
        }
        if crossing.fields.contains(where: { $0.result == .changed }) {
            result.append(entry(.payloadChanged, of: pair, at: offset, summary: "Captured payload differs", events: events))
        }
        return result
    }

    /// As with spans, only an event whose direction and destination the other run never recorded is a
    /// supported difference; ambiguous repeats and unknown destinations stay listed without that claim.
    private static func eventDivergences(_ pair: OrganismSpanComparisonPair) -> [OrganismComparisonDivergence] {
        pair.unpairedEvents.filter { $0.reason == .noCounterpart }.map { event in
            let inA = event.run == "A"
            let direction = event.kind == .messageSend ? "send to" : "receive from"
            return entry(inA ? .onlyInA : .onlyInB, of: pair, at: event.offsetMs,
                         summary: "Observed only in Run \(event.run): \(direction) \(event.destination ?? "")",
                         events: PairEvents(run: event.run, eventIdA: inA ? event.eventId : nil,
                                            eventIdB: inA ? nil : event.eventId))
        }
    }

    private static func makeDivergence(for unpaired: OrganismUnpairedSpan) -> OrganismComparisonDivergence {
        let (kind, summary) = difference(of: unpaired)
        return OrganismComparisonDivergence(
            id: "div:\(unpaired.run):\(kind.rawValue):\(unpaired.spanKey)",
            kind: kind,
            summary: summary,
            timing: (unpaired.startOffsetMs, unpaired.durationMs),
            subject: .init(run: unpaired.run, stepKey: unpaired.stepKey, attemptNumber: unpaired.attemptNumber,
                           spanKeyA: unpaired.run == "A" ? unpaired.spanKey : nil,
                           spanKeyB: unpaired.run == "B" ? unpaired.spanKey : nil,
                           resolution: unpaired.resolution)
        )
    }

    private static func difference(of unpaired: OrganismUnpairedSpan) -> (OrganismDivergenceKind, String) {
        let stepLabel = unpaired.stepKey ?? unpaired.name
        if unpaired.isRetryAttempt {
            let attemptText = unpaired.attemptNumber.map { " (attempt \($0))" } ?? ""
            return (.retryAdded, "Run \(unpaired.run) executed retry \(stepLabel)\(attemptText)")
        }
        if unpaired.isWaitingInterval {
            let waitLabel = unpaired.waitKind.map { " (\($0))" } ?? ""
            let duration = String(format: "%.1f", unpaired.durationMs)
            return (.waitAdded, "Run \(unpaired.run) recorded explicit wait\(waitLabel) for \(duration) ms")
        }
        return (unpaired.run == "A" ? .onlyInA : .onlyInB,
                "Observed only in Run \(unpaired.run): \(stepLabel) (\(unpaired.reason.rawValue))")
    }
}
