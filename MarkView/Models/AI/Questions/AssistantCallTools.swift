import Foundation

/// What a one-shot call is told about reaching the person, and how the assumptions it went on with come back in its answer
/// (feature assistant-questions-as-notifications, REQ-001, REQ-002, REQ-004).
enum AssistantCallTools {
    /// One word, so that it is valid as a TOML key and in every CLI's tool names.
    static let serverName = "markview_call"
    static let flag = "--mcp-call"
    static let askName = "markview_ask"
    static let noteName = "markview_note"
    static let names = [askName, noteName]

    /// The field of a structured answer; the name is not one a feature's own schema uses.
    static let field = "assumptionsTaken"
    /// The last section of a text answer.
    static let heading = "## Assumptions"

    /// The common instruction of every one-shot call.
    static func instruction(structured: Bool) -> String {
        let place = structured
            ? "in the field \"\(field)\" of your answer, one string per assumption, and in no other field. In every other case leave that field out, "
                + "or empty when the format requires it."
            : "in a last section of your answer that begins with the line \"\(heading)\", one \"- \" item per assumption. In every other case write no such section."
        return """
        <markview-tools>
        You run inside MarkView without a terminal: nobody reads what you write before you finish. Two tools of the MCP server \(serverName) \
        are available even where you are told to use no tools:
        - \(askName) asks the person a question and waits for the answer. Use it only when the result would be wrong without something only \
        the person can tell you. Never ask what you can find out or decide yourself, and never ask for a confirmation; most calls ask nothing. \
        Send the answer you recommend with it.
        - \(noteName) tells the person in one short line what you are doing. Use it only in long work, when you begin a new stage \
        (at most every few minutes). A call that takes less than about two minutes posts no note.
        Only when \(askName) replies that you must continue on your own recommendation, write that assumption \(place)
        </markview-tools>
        """
    }

    /// `request` as the assistant gets it: the common instruction, and the field for the assumptions in its schema.
    static func equip(_ request: CLICompletion.Request) -> CLICompletion.Request {
        request.with {
            let instruction = instruction(structured: request.jsonSchema != nil)
            if let system = $0.systemPrompt { $0.systemPrompt = system + "\n\n" + instruction } else { $0.prompt = instruction + "\n\n" + $0.prompt }
            if let schema = request.jsonSchema { $0.jsonSchema = extended(schema) }
        }
    }

    static func extended(_ schema: [String: Any]) -> [String: Any] {
        guard var properties = schema["properties"] as? [String: Any] else { return schema }
        properties[field] = ["type": "array", "items": ["type": "string"],
                             "description": "Only the assumptions \(askName) told you to continue on; otherwise absent or empty"] as [String: Any]
        var schema = schema
        schema["properties"] = properties
        return schema
    }

    /// The structured answer as the feature's schema knows it, and the assumptions that came with it.
    static func separated(_ structured: Any) -> (answer: Any, assumptions: [String]) {
        guard var object = structured as? [String: Any], let value = object.removeValue(forKey: field) else { return (structured, []) }
        let lines = (value as? [Any] ?? []).compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
        return (object, lines.filter { !$0.isEmpty })
    }

    /// The text without its last section of assumptions, and that section's items; the text as it is when it has none.
    static func separated(text: String) -> (answer: String, assumptions: [String]) {
        guard let start = text.range(of: "(^|\n)\(heading)[ \t]*(\n|$)", options: [.regularExpression, .backwards]) else { return (text, []) }
        let section = text[start.upperBound...]
        // A further heading after it: a section of the document itself, not the last one of the answer.
        guard section.range(of: "(^|\n)#{1,6} ", options: .regularExpression) == nil else { return (text, []) }
        let items = section.split(separator: "\n").map { line in
            line.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "^[-*] ", with: "", options: .regularExpression)
        }.filter { !$0.isEmpty }
        guard !items.isEmpty else { return (text, []) }
        return (String(text[..<start.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines), items)
    }
}
