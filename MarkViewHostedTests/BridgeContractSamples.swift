import Foundation
@testable import MarkView

/// Sample payloads built from the contract, and copies of them broken one rule at a time.
struct BridgeContractSamples {
    typealias Spec = (type: String, optional: Bool, options: [String: Any])

    let definitions: [String: Any]

    private func parts(_ spec: Any) -> (type: String, optional: Bool, options: [String: Any]) {
        if let name = spec as? String { return name.hasSuffix("?") ? (String(name.dropLast()), true, [:]) : (name, false, [:]) }
        let object = spec as! [String: Any]
        var name = object["type"] as! String
        var optional = object["optional"] as? Bool ?? false
        if name.hasSuffix("?") { name.removeLast(); optional = true }
        return (name, optional, object)
    }

    /// The spec a definition name stands for, or the spec itself.
    func resolved(_ spec: Any) -> Spec {
        let p = parts(spec)
        if let definition = definitions[p.type] {
            let inner = parts(definition)
            return (inner.type, p.optional || inner.optional, inner.options)
        }
        return p
    }

    func sample(_ spec: Any) -> Any {
        let p = resolved(spec)
        switch p.type {
        case "string":
            return sampleString(p)
        case "int":
            return Int(p.options["min"] as? Double ?? 0)
        case "number":
            return 12.5
        case "boolean":
            return true
        case "object":
            var out: [String: Any] = [:]
            for (name, field) in (p.options["fields"] as? [String: Any] ?? [:]) { out[name] = sample(field) }
            return out
        case "array":
            return p.options["items"].map { [sample($0)] } ?? []
        default:
            return "any"
        }
    }

    private func sampleString(_ p: Spec) -> String {
        if let allowed = p.options["enum"] as? [String] { return allowed[0] }
        if p.options["format"] as? String == "uuid" { return "8E1C4B52-0C2E-4D77-9A53-0F0B2E5A7C11" }
        return "sample"
    }

    func payloadSpec(_ message: [String: Any]) -> Any {
        if let fields = message["fields"] { return ["type": "object", "fields": fields] as [String: Any] }
        return ["type": "array", "items": message["items"]!] as [String: Any]
    }

    /// Copies of `value` broken one rule at a time: (what was broken, the broken value).
    func mutations(_ spec: Any, _ value: Any) -> [(String, Any)] {
        let p = resolved(spec)
        switch p.type {
        case "string":
            return stringMutations(p)
        case "int", "number":
            return numberMutations(p)
        case "boolean":
            return [("not a boolean", "true"), ("a number", 1)]
        case "object":
            return objectMutations(p, value)
        case "array":
            return arrayMutations(p, value)
        default:
            return []
        }
    }

    private func stringMutations(_ p: Spec) -> [(String, Any)] {
        var out: [(String, Any)] = []
        out.append(("not a string", 7))
        if p.options["nonEmpty"] as? Bool == true { out.append(("empty", "")) }
        if p.options["enum"] != nil { out.append(("not a declared value", "no-such-value")) }
        if p.options["format"] as? String == "uuid" { out.append(("not a UUID", "not-a-uuid")) }
        return out
    }

    private func numberMutations(_ p: Spec) -> [(String, Any)] {
        var out: [(String, Any)] = []
        out.append(("not a number", "7"))
        out.append(("a boolean", true))
        if p.type == "int" { out.append(("fractional", 1.5)) }
        if let min = p.options["min"] as? Double { out.append(("below minimum", min - 1)) }
        if let max = p.options["max"] as? Double { out.append(("above maximum", max + 1)) }
        return out
    }

    private func objectMutations(_ p: Spec, _ value: Any) -> [(String, Any)] {
        var out: [(String, Any)] = []
        out.append(("not an object", "text"))
        let fields = p.options["fields"] as? [String: Any] ?? [:]
        let object = value as! [String: Any]
        for (name, field) in fields {
            if !resolved(field).optional {
                out += absenceMutations(of: name, in: object)
            }
            for (what, replacement) in mutations(field, object[name]!) {
                var broken = object; broken[name] = replacement
                out.append(("\(name): \(what)", broken))
            }
        }
        return out
    }

    private func absenceMutations(of name: String, in object: [String: Any]) -> [(String, Any)] {
        var out: [(String, Any)] = []
        var broken = object; broken.removeValue(forKey: name)
        out.append(("\(name) missing", broken))
        var nulled = object; nulled[name] = NSNull()
        out.append(("\(name) null", nulled))
        return out
    }

    private func arrayMutations(_ p: Spec, _ value: Any) -> [(String, Any)] {
        var out: [(String, Any)] = []
        out.append(("not an array", "text"))
        if let items = p.options["items"], let array = value as? [Any], let first = array.first {
            for (what, replacement) in mutations(items, first) { out.append(("[0]: \(what)", [replacement])) }
        }
        if let maxItems = p.options["maxItems"] as? Int { out.append(("too many items", Array(repeating: "x", count: maxItems + 1))) }
        return out
    }
}
