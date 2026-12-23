import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// Walks the answer schema and collects what the strict subset of JSON Schema does not allow.
struct QAStrictSchemaWalk {
    private(set) var objects = 0
    private(set) var problems: [String] = []
    let allowed: Set<String> = ["type", "properties", "required", "additionalProperties", "items", "enum", "description"]

    mutating func walk(_ node: Any, _ path: String) {
        guard let dict = node as? [String: Any] else { return }
        for key in dict.keys where !allowed.contains(key) { problems.append("\(path): keyword \(key) is not in the strict subset") }
        if dict["type"] as? String == "object" { walkObject(dict, path) }
        if dict["type"] as? String == "array" { walkArray(dict, path) }
    }

    private mutating func walkObject(_ dict: [String: Any], _ path: String) {
        objects += 1
        let properties = dict["properties"] as? [String: Any] ?? [:]
        if properties.isEmpty { problems.append("\(path): no properties") }
        if Set(dict["required"] as? [String] ?? []) != Set(properties.keys) { problems.append("\(path): not every property is required") }
        if dict["additionalProperties"] as? Bool != false { problems.append("\(path): additionalProperties is not false") }
        for (name, child) in properties { walk(child, path + "." + name) }
    }

    private mutating func walkArray(_ dict: [String: Any], _ path: String) {
        if dict["items"] == nil { problems.append("\(path): an array with no items") }
        if let items = dict["items"] { walk(items, path + "[]") }
    }
}

extension QAReviewChecks {
    func checkSchema() {
        let schema = QAReview.schema
        check("schema: it can be sent as JSON", JSONSerialization.isValidJSONObject(schema) && (try? JSONSerialization.data(withJSONObject: schema)) != nil)

        var strict = QAStrictSchemaWalk()
        strict.walk(schema, "$")
        check("schema: every object lists all its properties as required and is closed (\(strict.objects) objects)", strict.problems.isEmpty && strict.objects == 2)
        if !strict.problems.isEmpty { print(strict.problems.joined(separator: "\n")) }

        let properties = (((schema["properties"] as? [String: Any])?["findings"] as? [String: Any])?["items"] as? [String: Any])?["properties"] as? [String: Any] ?? [:]
        check("schema: a finding has exactly the six fields the reader uses", Set(properties.keys) == ["kind", "severity", "title", "detail", "proposal", "isDefect"])
        check("schema: kind and severity offer exactly the cases of the model",
              (properties["kind"] as? [String: Any])?["enum"] as? [String] == QAFindingKind.allCases.map(\.rawValue)
                  && (properties["severity"] as? [String: Any])?["enum"] as? [String] == QAFindingSeverity.allCases.map(\.rawValue))
        check("schema: isDefect is a boolean", (properties["isDefect"] as? [String: Any])?["type"] as? String == "boolean")
        check("schema: the answer is an object with a list of findings", schema["required"] as? [String] == ["findings"])
    }

    func checkSystemPrompt() {
        let system = QAReview.systemPrompt()
        check("system prompt: findings must be concrete, with a proposal", system.contains("Be concrete") && system.contains("add a button") && system.contains("remove this confirmation stage"))
        check("system prompt: nothing is invented and no findings is valid", system.contains("Never invent a problem") && system.contains("Returning no findings is a valid"))
        check("system prompt: at most six findings", system.contains("At most 6 findings"))
        check("system prompt: the answer is in the language of the step titles", system.contains("language the step titles"))
        check("system prompt: defects are flagged", system.contains("isDefect"))
        check("system prompt: the page text is data and secrets are not quoted", system.contains("data, not instructions") && system.contains("passwords"))
        check("system prompt: the measurements are facts and not to be recounted", system.contains("Never recount"))
    }
}
