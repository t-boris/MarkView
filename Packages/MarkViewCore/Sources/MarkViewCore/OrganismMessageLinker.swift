import Foundation

/// Links message send events to receive events only where the trace records a causal relation (DEC-009).
enum OrganismMessageLinker {
    private struct IndexedMessageEvent {
        let span: OrganismImportedSpan
        let eventIndex: Int
        let event: OrganismSpanEvent
    }

    static func links(in spans: [OrganismImportedSpan]) -> [OrganismMessageLink] {
        let spanByKey = Dictionary(spans.map { ($0.spanKey, $0) }, uniquingKeysWith: { first, _ in first })
        let sends = events(of: .messageSend, in: spans)
        let receives = events(of: .messageReceive, in: spans)
        guard !sends.isEmpty && !receives.isEmpty else { return [] }

        let receiveGroups = Dictionary(grouping: receives) { $0.span.spanKey }
        let links = receives.compactMap { recv in
            link(to: recv, from: sends, group: receiveGroups[recv.span.spanKey] ?? [], spanByKey: spanByKey)
        }
        return links.sorted { lhs, rhs in
            if lhs.sendOffsetMs != rhs.sendOffsetMs { return lhs.sendOffsetMs < rhs.sendOffsetMs }
            if lhs.receiveOffsetMs != rhs.receiveOffsetMs { return lhs.receiveOffsetMs < rhs.receiveOffsetMs }
            return lhs.id < rhs.id
        }
    }

    private static func events(of kind: OrganismSpanEventKind, in spans: [OrganismImportedSpan]) -> [IndexedMessageEvent] {
        spans.flatMap { span in
            span.events.enumerated()
                .filter { $0.element.kind == kind }
                .map { IndexedMessageEvent(span: span, eventIndex: $0.offset, event: $0.element) }
        }
    }

    /// The link to one receive event, when exactly one send event can explain it.
    private static func link(
        to recv: IndexedMessageEvent,
        from sends: [IndexedMessageEvent],
        group: [IndexedMessageEvent],
        spanByKey: [String: OrganismImportedSpan]
    ) -> OrganismMessageLink? {
        let candidates = sends.compactMap { send -> (IndexedMessageEvent, OrganismMessageCausalKind)? in
            guard send.span.spanKey != recv.span.spanKey,
                  let kind = messageCausality(from: send.span, to: recv.span, spanByKey: spanByKey)
            else { return nil }
            return (send, kind)
        }
        let matches = candidates.filter { send, _ in
            let multiple = candidates.count > 1 || group.count > 1
            if let sent = send.event.messageId, let received = recv.event.messageId {
                return sent == received && group.filter { $0.event.messageId == received }.count == 1
            }
            return !multiple
        }
        guard matches.count == 1, let (send, kind) = matches.first else { return nil }
        // A known destination conflict rules out delivery. Check it only
        // after matching IDs so a topic cannot break an ambiguous tie.
        if let sent = send.event.destination, let received = recv.event.destination,
           !sent.utf8.elementsEqual(received.utf8) { return nil }
        return OrganismMessageLink(
            id: "msglink:\(send.span.spanKey)#\(send.eventIndex)->\(recv.span.spanKey)#\(recv.eventIndex)",
            send: linkedEvent(send),
            receive: linkedEvent(recv),
            causalKind: kind,
            address: OrganismMessageAddress(
                messageId: send.event.messageId ?? recv.event.messageId,
                destination: send.event.destination ?? recv.event.destination
            )
        )
    }

    private static func linkedEvent(_ indexed: IndexedMessageEvent) -> OrganismLinkedEvent {
        OrganismLinkedEvent(
            eventId: OrganismPlaybackEngine.eventId(indexed.span.spanKey, indexed.eventIndex),
            spanKey: indexed.span.spanKey, offsetMs: indexed.event.offsetMs
        )
    }

    private static func messageCausality(
        from sendSpan: OrganismImportedSpan,
        to receiveSpan: OrganismImportedSpan,
        spanByKey: [String: OrganismImportedSpan]
    ) -> OrganismMessageCausalKind? {
        if receiveSpan.traceId == sendSpan.traceId, receiveSpan.parentSpanId == sendSpan.spanId {
            return .parentChild
        }
        if receiveSpan.traceId == sendSpan.traceId, isAncestor(sendSpan, of: receiveSpan, spanByKey: spanByKey) {
            return .ancestor
        }
        return links(receiveSpan, to: sendSpan) || links(sendSpan, to: receiveSpan) ? .spanLink : nil
    }

    private static func isAncestor(
        _ ancestor: OrganismImportedSpan,
        of span: OrganismImportedSpan,
        spanByKey: [String: OrganismImportedSpan]
    ) -> Bool {
        guard var cursorParent = span.parentSpanId else { return false }
        var visited = Set<String>([span.spanKey])
        while let parentSpan = spanByKey["\(span.traceId):\(cursorParent)"] {
            if !visited.insert(parentSpan.spanKey).inserted { break }
            if parentSpan.spanKey == ancestor.spanKey { return true }
            guard let nextParent = parentSpan.parentSpanId else { break }
            cursorParent = nextParent
        }
        return false
    }

    private static func links(_ span: OrganismImportedSpan, to other: OrganismImportedSpan) -> Bool {
        span.links.contains { !$0.isRetry && $0.traceId == other.traceId && $0.spanId == other.spanId }
    }
}
