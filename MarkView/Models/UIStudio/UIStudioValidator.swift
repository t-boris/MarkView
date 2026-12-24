import Foundation

/// Schema checks of rules, entities and records (SIM-06): required fields, types, enumerations, references.
enum StudioValidator {
    static let methods: Set<String> = ["GET", "POST", "PUT", "PATCH", "DELETE"]
    static let types: Set<String> = ["string", "integer", "number", "boolean", "object", "array"]
    static let maxRules = 60, maxEntities = 30, maxRecords = 1_000, maxSize = 1_000_000

    static func problems(record: StudioJSON, entity: StudioEntity, state: [String: [StudioJSON]], spec: StudioEnvironmentSpec) -> [String] {
        guard let fields = record.objectValue else { return ["\(entity.name): a record must be a JSON object"] }
        var problems: [String] = []
        guard let id = fields[entity.idField], id.identityKey != nil, ["string", "integer"].contains(id.typeName) else {
            return ["\(entity.name): every record needs a string or integer \(entity.idField)"]
        }
        for field in entity.fields {
            guard let value = fields[field.name], !value.isNull else {
                if field.required { problems.append("\(entity.name) \(id.identityKey ?? ""): \(field.name) is required") }
                continue
            }
            let label = "\(entity.name) \(id.identityKey ?? ""): \(field.name)"
            problems += valueProblems(value, of: field, label: label, state: state, spec: spec)
        }
        return problems
    }

    /// What is wrong with one field's value: its type, its enumeration and the record it points at.
    private static func valueProblems(_ value: StudioJSON, of field: StudioField, label: String, state: [String: [StudioJSON]],
                                      spec: StudioEnvironmentSpec) -> [String] {
        var problems: [String] = []
        let type = value.typeName
        let fits = type == field.type || (field.type == "number" && type == "integer")
        if !fits { problems.append("\(label) must be \(field.type), not \(type)") }
        if let allowed = field.enumValues, let text = value.identityKey, !allowed.contains(text) {
            problems.append("\(label) must be one of \(allowed.joined(separator: ", "))")
        }
        if let target = field.references, let key = value.identityKey {
            let targetID = spec.entity(target)?.idField ?? "id"
            if !(state[target] ?? []).contains(where: { $0[targetID]?.identityKey == key }) {
                problems.append("\(label) points at \(target) \(key), which does not exist")
            }
        }
        return problems
    }

    /// A name a body key can have: a list's wrapper (`items`) or an envelope's result key, never a template or JSON text.
    static func isPlainKey(_ text: String) -> Bool {
        text.range(of: #"^[A-Za-z_][A-Za-z0-9_.-]{0,63}$"#, options: .regularExpression) != nil
    }
}
