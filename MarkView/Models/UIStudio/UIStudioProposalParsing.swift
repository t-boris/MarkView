import Foundation

/// Reading the environment agent's answer.
extension StudioPrompts {
    /// The proposal in an answer of `preparationSchema` (records and fixed bodies arrive as JSON text, so the schema stays
    /// strict for every assistant).
    static func proposal(from structured: Any?) -> StudioProposal? {
        guard let object = structured as? [String: Any] else { return nil }
        var proposal = StudioProposal()
        proposal.unsupported = object["unsupported"] as? Bool ?? false
        proposal.reason = object["reason"] as? String ?? ""
        proposal.assumptions = object["assumptions"] as? [String] ?? []
        proposal.entities = rows(object["entities"]).compactMap(entity(from:))
        for group in rows(object["records"]) {
            guard let entity = group["entity"] as? String, let text = group["json"] as? String,
                  let records = StudioJSON(text: text)?.arrayValue else { continue }
            proposal.records[entity, default: []] += records
        }
        proposal.rules = rows(object["rules"]).compactMap(rule(from:))
        if let items = object["envelopes"] as? [[String: Any]] {
            proposal.envelopes = items.compactMap(envelope(from:))
        }
        return proposal
    }

    private static func rows(_ value: Any?) -> [[String: Any]] { value as? [[String: Any]] ?? [] }

    /// A string that says something; an empty one stands for "none" in a strict schema.
    private static func nonEmptyText(_ value: Any?) -> String? { (value as? String).flatMap { $0.isEmpty ? nil : $0 } }

    private static func entity(from row: [String: Any]) -> StudioEntity? {
        guard let name = row["name"] as? String else { return nil }
        let fields = rows(row["fields"]).compactMap(field(from:))
        return StudioEntity(name: name, idField: nonEmptyText(row["idField"]) ?? "id", fields: fields)
    }

    private static func field(from row: [String: Any]) -> StudioField? {
        guard let name = row["name"] as? String, let type = row["type"] as? String else { return nil }
        let values = (row["enumValues"] as? [String]).flatMap { $0.isEmpty ? nil : $0 }
        return StudioField(name: name, type: type, required: row["required"] as? Bool ?? false,
                           enumValues: values, references: nonEmptyText(row["references"]))
    }

    private static func rule(from row: [String: Any]) -> StudioRule? {
        guard let id = row["id"] as? String, let method = row["method"] as? String, let path = row["path"] as? String,
              let operation = (row["operation"] as? String).flatMap(StudioRule.Operation.init(rawValue:)) else { return nil }
        var rule = StudioRule(id: id, method: method.uppercased(), path: path, operation: operation)
        rule.entity = nonEmptyText(row["entity"])
        rule.envelope = nonEmptyText(row["envelope"])
        rule.idParam = nonEmptyText(row["idParam"])
        rule.filters = (row["filters"] as? [String]).flatMap { $0.isEmpty ? nil : $0 }
        rule.include = (row["include"] as? [[String: Any]])?.compactMap(include(from:))
        if rule.include?.isEmpty == true { rule.include = nil }
        if operation == .respond { rule.response = fixedResponse(from: row) }
        if operation == .document {
            rule.documentAction = nonEmptyText(row["documentAction"]).flatMap(StudioRule.DocumentAction.init(rawValue:))
            rule.response = documentTemplate(from: row)
        }
        rule.evidence = rows(row["evidence"]).compactMap(evidence(from:))
        rule.origin = .agent
        return rule
    }

    private static func include(from row: [String: Any]) -> StudioInclude? {
        guard let field = row["field"] as? String, let entity = row["entity"] as? String,
              let key = row["foreignKey"] as? String else { return nil }
        return StudioInclude(field: field, entity: entity, foreignKey: key)
    }

    /// The answer of a `respond` rule.
    private static func fixedResponse(from row: [String: Any]) -> StudioFixedResponse {
        StudioFixedResponse(status: (row["responseStatus"] as? NSNumber)?.intValue ?? 200,
                            body: nonEmptyText(row["responseBody"]).flatMap { StudioJSON(text: $0) } ?? .object([:]))
    }

    /// A document answers with the document itself unless a template wraps it.
    private static func documentTemplate(from row: [String: Any]) -> StudioFixedResponse? {
        guard let body = nonEmptyText(row["responseBody"]).flatMap({ StudioJSON(text: $0) }) else { return nil }
        let status = (row["responseStatus"] as? NSNumber).map(\.intValue).flatMap { $0 > 0 ? $0 : nil } ?? 200
        return StudioFixedResponse(status: status, body: body)
    }

    private static func evidence(from row: [String: Any]) -> StudioEvidence? {
        guard let kind = (row["kind"] as? String).flatMap(StudioEvidence.Kind.init(rawValue:)),
              let detail = row["detail"] as? String else { return nil }
        return StudioEvidence(kind: kind, detail: detail)
    }

    private static func envelope(from row: [String: Any]) -> StudioEnvelope? {
        guard let prefix = row["prefix"] as? String, let key = row["resultKey"] as? String else { return nil }
        let fields = (row["successFields"] as? String).flatMap { StudioJSON(text: $0)?.objectValue } ?? [:]
        return StudioEnvelope(prefix: prefix, resultKey: key, successFields: fields,
                              failure: nonEmptyText(row["failure"]).flatMap { StudioJSON(text: $0) })
    }
}
