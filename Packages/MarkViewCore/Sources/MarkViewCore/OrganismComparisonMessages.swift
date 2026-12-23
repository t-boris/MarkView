import Foundation

/// The message events of two paired spans: the matched crossings and every event left without a counterpart.
struct OrganismMessagePairing {
    var crossings: [OrganismMessageComparison] = []
    var unpaired: [OrganismUnpairedMessageEvent] = []
}

extension OrganismComparisonEngine {
    fileprivate struct CrossingKey: Hashable {
        let kind: OrganismSpanEventKind
        let destination: String
    }

    fileprivate typealias Observed = (id: String, event: OrganismSpanEvent)
    fileprivate typealias CapturedValue = (raw: String, type: String?)

    /// The send and receive events of one span, split by whether their destination is known.
    fileprivate struct ObservedMessages {
        var known: [CrossingKey: [Observed]] = [:]
        var unknown: [Observed] = []

        init(_ span: OrganismImportedSpan) {
            for (index, event) in span.events.enumerated() {
                guard event.kind == .messageSend || event.kind == .messageReceive else { continue }
                let id = event.occurrenceId ?? OrganismPlaybackEngine.eventId(span.spanKey, index)
                if let destination = event.destination, !destination.isEmpty {
                    known[CrossingKey(kind: event.kind, destination: destination), default: []].append((id, event))
                } else {
                    unknown.append((id, event))
                }
            }
        }
    }

    /// Pairs the message events of two paired spans (profile §5.4): one event per direction and known destination
    /// on each side. Every other send or receive is returned unpaired; time, order and values never pair events.
    static func compareMessages(_ spanA: OrganismImportedSpan, _ spanB: OrganismImportedSpan) -> OrganismMessagePairing {
        let eventsA = ObservedMessages(spanA)
        let eventsB = ObservedMessages(spanB)
        var result = OrganismMessagePairing()
        result.unpaired += leftOver(eventsA.unknown, run: "A", reason: .missingFields)
        result.unpaired += leftOver(eventsB.unknown, run: "B", reason: .missingFields)
        for key in Set(eventsA.known.keys).union(eventsB.known.keys) {
            let listA = eventsA.known[key] ?? []
            let listB = eventsB.known[key] ?? []
            guard listA.count == 1, listB.count == 1, let a = listA.first, let b = listB.first else {
                let reason: OrganismUnpairedReason = listA.count > 1 || listB.count > 1 ? .ambiguousKey : .noCounterpart
                result.unpaired += leftOver(listA, run: "A", reason: reason)
                result.unpaired += leftOver(listB, run: "B", reason: reason)
                continue
            }
            result.crossings.append(OrganismMessageComparison(
                eventIdA: a.id, eventIdB: b.id, offsetMsA: a.event.offsetMs, offsetMsB: b.event.offsetMs,
                fields: comparedFields((a.event, spanA), (b.event, spanB))
            ))
        }
        result.crossings.sort { ($0.offsetMsA, $0.eventIdA) < ($1.offsetMsA, $1.eventIdA) }
        result.unpaired.sort { ($0.offsetMs, $0.run, $0.eventId) < ($1.offsetMs, $1.run, $1.eventId) }
        return result
    }

    private static func leftOver(
        _ events: [Observed], run: String, reason: OrganismUnpairedReason
    ) -> [OrganismUnpairedMessageEvent] {
        events.map {
            OrganismUnpairedMessageEvent(run: run, eventId: $0.id, kind: $0.event.kind, destination: $0.event.destination,
                                         offsetMs: $0.event.offsetMs, reason: reason)
        }
    }

    private static func comparedFields(
        _ a: (event: OrganismSpanEvent, span: OrganismImportedSpan),
        _ b: (event: OrganismSpanEvent, span: OrganismImportedSpan)
    ) -> [OrganismMessageComparison.Field] {
        let bindingsA = Dictionary(grouping: a.event.bindings ?? [], by: \.field)
        let bindingsB = Dictionary(grouping: b.event.bindings ?? [], by: \.field)
        return Set(bindingsA.keys).union(bindingsB.keys).sorted().map { field in
            OrganismMessageComparison.Field(name: field, result: compareField(
                capturedValue(bindingsA[field], event: a.event, span: a.span),
                capturedValue(bindingsB[field], event: b.event, span: b.span)
            ))
        }
    }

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
}
