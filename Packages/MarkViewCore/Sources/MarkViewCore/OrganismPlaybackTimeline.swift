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
            recording.spans[i].events = boundEvents(of: recording.spans[i], rules: rules)
        }
    }

    /// The events of `span`, with message events identified and their payload fields bound.
    private static func boundEvents(
        of span: OrganismImportedSpan, rules: [OrganismPayloadMapping]
    ) -> [OrganismSpanEvent] {
        let operationRules = rules.filter {
            !$0.service.isEmpty && !$0.operation.isEmpty && $0.service == span.serviceName && $0.operation == span.name
        }
        let counts = Dictionary(grouping: span.events, by: \.kind).mapValues(\.count)
        return span.events.enumerated().map { index, item -> OrganismSpanEvent in
            var event = item
            guard event.kind == .messageSend || event.kind == .messageReceive else { return event }
            event.occurrenceId = eventId(span.spanKey, index)
            event.bindings = bindings(for: event, span: span, rules: operationRules, unique: counts[event.kind] == 1)
            return event
        }
    }

    private static let payloadFieldPrefix = "markview.payload.field."

    /// One statement that an attribute carries a payload field.
    private struct Claim: Hashable {
        let scope: String
        let attribute: String
        let field: String

        /// The captured attributes the claim refers to.
        func attributes(event: OrganismSpanEvent, span: OrganismImportedSpan) -> [String: String] {
            scope == "span" ? span.attributes : event.attributes
        }

        /// Scope and attribute together, to find two fields claiming one value.
        var source: String { scope + "." + attribute }
    }

    private static func bindings(
        for event: OrganismSpanEvent, span: OrganismImportedSpan, rules: [OrganismPayloadMapping], unique: Bool
    ) -> [OrganismPayloadBinding] {
        let annotations = annotationClaims(of: event)
        let matches = ruleClaims(rules, for: event, unique: unique)
        // A project can retain an alias used only by older instrumentation.
        // A rule for a missing attribute cannot contradict a captured value.
        func present(_ claim: Claim) -> Bool {
            claim.attributes(event: event, span: span)[claim.attribute] != nil
        }
        let allClaims = Set(annotations.keys).union(matches.keys)
        let captured = Set(allClaims.filter(present).map(\.field))
        let claims = allClaims.filter { present($0) || !captured.contains($0.field) || annotations[$0] != nil }
        let byField = Dictionary(grouping: claims, by: \.field)
        let byAttribute = Dictionary(grouping: claims, by: \.source)
        return claims.sorted { ($0.field, $0.scope, $0.attribute) < ($1.field, $1.scope, $1.attribute) }.map { claim in
            let value = claim.attributes(event: event, span: span)[claim.attribute]
            let type = (claim.scope == "span" ? span.attributeTypes : event.attributeTypes)?[claim.attribute]
            let conflicting = byField[claim.field]?.count != 1 || byAttribute[claim.source]?.count != 1
            return OrganismPayloadBinding(
                field: claim.field, attribute: claim.attribute, scope: claim.scope,
                annotation: annotations[claim], mappings: matches[claim] ?? [],
                status: conflicting ? .conflict : status(of: claim.attribute, value: value), valueType: type
            )
        }
    }

    /// The claims the instrumentation wrote on the event itself, with the annotating attribute of each.
    private static func annotationClaims(of event: OrganismSpanEvent) -> [Claim: String] {
        var annotations: [Claim: String] = [:]
        for (key, field) in event.attributes where key.hasPrefix(payloadFieldPrefix) {
            let name = String(key.dropFirst(payloadFieldPrefix.count))
            guard !name.isEmpty, !field.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  event.attributeTypes == nil || event.attributeTypes?[key] == "string" else { continue }
            annotations[Claim(scope: "event", attribute: name, field: field)] = key
        }
        return annotations
    }

    /// The claims of the project's mapping rules that apply to this event. A span-scoped rule
    /// applies only when the event is the span's only one of its kind (`unique`).
    private static func ruleClaims(
        _ rules: [OrganismPayloadMapping], for event: OrganismSpanEvent, unique: Bool
    ) -> [Claim: [OrganismPayloadMapping]] {
        let direction = event.kind == .messageSend ? "send" : "receive"
        var matches: [Claim: [OrganismPayloadMapping]] = [:]
        for rule in rules where rule.direction == direction {
            let scope = rule.scope ?? "event"
            guard scope == "event" || (scope == "span" && unique),
                  rule.destination == nil || rule.destination == event.destination,
                  !rule.attribute.isEmpty, !rule.field.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            matches[Claim(scope: scope, attribute: rule.attribute, field: rule.field), default: []].append(rule)
        }
        return matches
    }

    /// What is known of an uncontested claim's value.
    private static func status(of attribute: String, value: String?) -> OrganismPayloadBinding.Status {
        if attribute.hasPrefix(payloadFieldPrefix) || value == nil { return .unavailable }
        return value == "[REDACTED]" ? .redacted : .captured
    }
}
