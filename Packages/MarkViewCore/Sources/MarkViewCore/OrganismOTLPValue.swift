import Foundation

/// A typed OTLP `AnyValue`, kept so nested types survive comparison.
enum OrganismOTLPValue: Equatable, Encodable, Sendable {
    case string(String), int(Int64), double(Double), bool(Bool), bytes(String)
    case array([OrganismOTLPValue]), kvList([(String, OrganismOTLPValue)])

    static func == (lhs: OrganismOTLPValue, rhs: OrganismOTLPValue) -> Bool {
        switch (lhs, rhs) {
        case (.string(let a), .string(let b)): return a == b
        case (.int(let a), .int(let b)): return a == b
        case (.double(let a), .double(let b)): return a == b
        case (.bool(let a), .bool(let b)): return a == b
        case (.bytes(let a), .bytes(let b)): return a == b
        case (.array(let a), .array(let b)): return a == b
        case (.kvList(let a), .kvList(let b)):
            return a.count == b.count && zip(a, b).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
        default: return false
        }
    }

    var typeName: String {
        switch self {
        case .string: return "string"
        case .int: return "int64"
        case .double: return "double"
        case .bool: return "bool"
        case .bytes: return "bytes"
        case .array: return "array"
        case .kvList: return "key/value list"
        }
    }

    // Use typed JSON for collections. Delimiters inside strings, nested
    // element types and array order matter. Key/value order does not.
    func encode(to encoder: Encoder) throws {
        var value = encoder.unkeyedContainer()
        try value.encode(typeName)
        switch self {
        case .array(let items):
            try value.encode(items)
        case .kvList(let pairs):
            var entries = value.nestedUnkeyedContainer()
            for (key, item) in pairs.sorted(by: { $0.0.utf8.lexicographicallyPrecedes($1.0.utf8) }) {
                var entry = entries.nestedUnkeyedContainer()
                try entry.encode(key)
                try entry.encode(item)
            }
        default:
            try value.encode(stringRepresentation())
        }
    }

    func stringRepresentation() throws -> String {
        switch self {
        case .string(let s): return s
        case .int(let i): return String(i)
        case .double(let d): return String(d)
        case .bool(let b): return b ? "true" : "false"
        case .bytes(let b): return b
        case .array, .kvList:
            guard !containsRedaction else { return "[REDACTED]" }
            return String(decoding: try JSONEncoder().encode(self), as: UTF8.self)
        }
    }

    // A partially masked field cannot establish equality or a change.
    private var containsRedaction: Bool {
        switch self {
        case .string("[REDACTED]"): return true
        case .array(let items): return items.contains(where: \.containsRedaction)
        case .kvList(let pairs): return pairs.contains { $0.1.containsRedaction }
        default: return false
        }
    }

    var int64Value: Int64? {
        switch self {
        case .int(let i): return i
        case .string(let s): return OrganismTraceJSON.strictBase10Int64(s)
        default: return nil
        }
    }
}
