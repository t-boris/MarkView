import Foundation

/// The answer schemas several steps share, and the objects written from an answer.
extension FeatureAssistant {
    // MARK: - Schemas

    static let optionSchema: [String: Any] = [
        "type": "object",
        "properties": ["label": ["type": "string"], "text": ["type": "string"],
                       "pros": ["type": "array", "items": ["type": "string"]],
                       "cons": ["type": "array", "items": ["type": "string"]]],
        "required": ["label", "text", "pros", "cons"],
    ]

    /// Every dimension with its state and a short note: what is known, or what is still missing.
    static let understandingSchema: [String: Any] = [
        "type": "array",
        "items": ["type": "object",
                  "properties": ["dimension": ["type": "string", "enum": FeatureVocabulary.understanding],
                                 "state": ["type": "string", "enum": FeatureVocabulary.understandingStates],
                                 "note": ["type": "string"]],
                  "required": ["dimension", "state", "note"]],
    ]

    static let requirementSchema: [String: Any] = [
        "type": "object",
        "properties": ["title": ["type": "string"], "statement": ["type": "string"],
                       "req_type": ["type": "string", "enum": FeatureVocabulary.requirementTypes],
                       "acceptance_criteria": ["type": "array", "items": ["type": "string"]]],
        "required": ["title", "statement", "req_type", "acceptance_criteria"],
    ]

    /// A refinement of an existing requirement.
    static var requirementUpdateSchema: [String: Any] {
        object(["id": string, "statement": string, "acceptance_criteria": strings])
    }

    static let decisionSchema: [String: Any] = [
        "type": "object",
        "properties": ["title": ["type": "string"], "context": ["type": "string"],
                       "alternatives": ["type": "array", "items": ["type": "string"]],
                       "decision": ["type": "string"], "reason": ["type": "string"], "consequences": ["type": "string"]],
        "required": ["title", "context", "alternatives", "decision", "reason", "consequences"],
    ]

    static func object(_ properties: [String: Any], required: [String]? = nil) -> [String: Any] {
        ["type": "object", "properties": properties, "required": required ?? Array(properties.keys)]
    }

    static func array(_ items: [String: Any]) -> [String: Any] { ["type": "array", "items": items] }
    static let string: [String: Any] = ["type": "string"]
    static let strings: [String: Any] = ["type": "array", "items": ["type": "string"]]

    /// The decision schema with further properties, all of them required.
    static func extendedDecisionSchema(adding extra: [String: Any]) -> [String: Any] {
        var properties = decisionSchema["properties"] as? [String: Any] ?? [:]
        properties.merge(extra) { _, new in new }
        return object(properties)
    }

    // MARK: - Writing objects from answers

    func options(_ list: [[String: Any]]) -> YAMLValue {
        .list(list.map { option in
            .map([("label", .string(option["label"] as? String ?? "")), ("text", .string(option["text"] as? String ?? "")),
                  ("pros", .list((option["pros"] as? [String] ?? []).map { .string($0) })),
                  ("cons", .list((option["cons"] as? [String] ?? []).map { .string($0) }))])
        })
    }

    @discardableResult
    func makeRequirement(_ r: [String: Any], in slug: String, sources: [String], decisions: [String],
                                 provenance: String) -> FeatureObject? {
        let criteria = (r["acceptance_criteria"] as? [String] ?? []).map { "- [ ] \($0)" }.joined(separator: "\n")
        let body = "## Statement\n\n\(r["statement"] as? String ?? "")\n\n## Acceptance Criteria\n\n\(criteria)\n"
        // After Explore, a requirement the resolution or a consolidation writes is approved at once.
        let status = store.feature(slug).map(store.isPastExplore) == true ? "approved" : "draft"
        return store.create(.requirement, in: slug, FeatureObjectDraft(
            title: r["title"] as? String ?? "Requirement",
            fields: [("status", .string(status)), ("req_type", .string(r["req_type"] as? String ?? "functional")),
                     ("depends_on", .list([])), ("decisions", .list(decisions.map { .string($0) })),
                     ("sources", .list(sources.map { .string($0) })), ("issues", .list([]))],
            body: body, provenance: provenance))
    }

    @discardableResult
    func makeDecision(_ d: [String: Any], in slug: String, status: String, sources: [String],
                              provenance: String) -> FeatureObject? {
        let alternatives = (d["alternatives"] as? [String] ?? []).enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        let body = """
        ## Context

        \(d["context"] as? String ?? "")

        ## Alternatives

        \(alternatives)

        ## Decision

        \(d["decision"] as? String ?? "")

        ## Reason

        \(d["reason"] as? String ?? "")

        ## Consequences

        \(d["consequences"] as? String ?? "")
        """
        return store.create(.decision, in: slug, FeatureObjectDraft(
            title: d["title"] as? String ?? "Decision",
            fields: [("status", .string(status)), ("sources", .list(sources.map { .string($0) })),
                     ("produces", .list([]))],
            body: body, provenance: provenance))
    }
}
