import Foundation

/// What the model is asked, and reading what it answers.
extension ResearchMapTranslation {

    // MARK: - The request

    static func prompt(map: ResearchMap, ids: [String], language: String) -> (system: String, user: String) {
        let system = """
        You translate the texts of a research map into \(language). The map is a tree of nodes; you receive the \
        texts of some of them and answer with the same texts in \(language). Follow these rules without exception.

        1. TRANSLATE EVERYTHING THAT IS READ. Titles, tags, descriptions and evidence texts all become \(language). \
        Keep the meaning, the tone and the level of detail: do not summarise, shorten, merge, reorder or add anything. \
        Titles stay short (one line, at most \(ResearchMap.titleLimit) characters).
        2. KEEP UNCHANGED, character for character: web addresses, file paths, code identifiers, anything in `inline code` \
        or in a fenced code block, link and image addresses (the text of a link is translated, its address is not), numbers, \
        and the names of products, people and companies unless they have a standard form in \(language).
        3. KEEP THE MARKDOWN. Headings, lists, tables, emphasis, links and line breaks stay as they are; only the words change.
        4. MERMAID DIAGRAMS. A ```mermaid block keeps every line, every id, every arrow and every keyword; translate only \
        the readable label text (text in quotes, in brackets, on an arrow, after a colon, after `as`). Never add, remove \
        or reorder a line.
        5. EVIDENCE. `evidence` has exactly one translated text for each evidence item of the node, in the same order. The \
        label and the source shown with an item are context only: do not translate them and do not return them.
        6. If a text is already in \(language), return it as it is.
        Answer only with the JSON object of the schema, with one entry for every node you received.
        """

        let wanted = Set(ids)
        var payload: [String: Any] = [:]
        if let root = map.root, wanted.contains(root.id) {
            payload["title"] = root.title
            payload["question"] = map.question
        }
        payload["nodes"] = map.nodes.filter { wanted.contains($0.id) }.map { node -> [String: Any] in
            [
                "id": node.id,
                "title": node.title,
                "tags": node.tags,
                "description": node.description,
                "evidence": node.evidence.map { ["label": $0.label.rawValue, "source": $0.source, "text": $0.text] },
            ]
        }
        let json = (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys, .withoutEscapingSlashes]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        var user = "Translate these texts into \(language).\n"
        if payload["title"] != nil {
            user += "The input has `title` and `question` of the whole map: translate them too (`title` is the title of the first node).\n"
        } else {
            user += "Answer with an empty string for `title` and `question`: they are not part of this input.\n"
        }
        user += "Answer with the node ids: \(ids.joined(separator: ", ")).\n\nINPUT (JSON):\n\(json)\n"
        return (system, user)
    }

    /// The JSON Schema of the answer, for `CLICompletion.Request.jsonSchema`.
    static var schema: [String: Any] {
        func str(_ description: String) -> [String: Any] { ["type": "string", "description": description] }
        return [
            "type": "object",
            "additionalProperties": false,
            "required": ["title", "question", "nodes"],
            "properties": [
                "title": str("The translated title of the map; an empty string when the input has none."),
                "question": str("The translated question of the map; an empty string when the input has none."),
                "nodes": [
                    "type": "array",
                    "items": [
                        "type": "object",
                        "additionalProperties": false,
                        "required": ["id", "title", "tags", "description", "evidence"],
                        "properties": [
                            "id": str("The node id exactly as received."),
                            "title": str("The translated title."),
                            "tags": ["type": "array", "items": ["type": "string"], "description": "The translated tags."],
                            "description": str("The translated description, Markdown as received."),
                            "evidence": ["type": "array", "items": ["type": "string"],
                                         "description": "One translated text per evidence item, in the same order."],
                        ],
                    ],
                ],
            ],
        ]
    }

    // MARK: - The answer

    struct Answer: Equatable {
        struct Node: Equatable {
            var id: String
            var title: String
            var tags: [String]
            var description: String
            var evidence: [String]
        }
        var title: String?
        var question: String?
        var nodes: [Node]
    }

    struct Failure: Error, Equatable {
        var message: String
    }

    /// Reads the answer: a bare JSON object, a fenced one, or one inside other words. A missing field reads as empty.
    static func parse(answer: String) -> Result<Answer, Failure> {
        guard let object = jsonObject(in: answer) else { return .failure(Failure(message: "the answer was not JSON")) }
        guard let rawNodes = object["nodes"] as? [Any] else { return .failure(Failure(message: "the answer has no `nodes` list")) }
        let nodes = rawNodes.compactMap(node(from:))
        guard !nodes.isEmpty else { return .failure(Failure(message: "the answer has no usable node")) }
        func optional(_ key: String) -> String? {
            let text = (object[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return text?.isEmpty == false ? text : nil
        }
        return .success(Answer(title: optional("title"), question: optional("question"), nodes: nodes))
    }

    /// The JSON object of the answer; a bare list is taken as its `nodes`.
    private static func jsonObject(in answer: String) -> [String: Any]? {
        guard let value = try? JSONSerialization.jsonObject(with: Data(AIJSONSalvage.extractJSONString(from: answer).utf8)) else { return nil }
        if let dictionary = value as? [String: Any] { return dictionary }
        return (value as? [Any]).map { ["nodes": $0] }
    }

    /// One entry of the `nodes` list, or nil when it names no node.
    private static func node(from raw: Any) -> Answer.Node? {
        guard let dictionary = raw as? [String: Any], let id = (dictionary["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !id.isEmpty else { return nil }
        return Answer.Node(id: id, title: dictionary["title"] as? String ?? "", tags: texts(dictionary["tags"]),
                           description: dictionary["description"] as? String ?? "", evidence: texts(dictionary["evidence"]))
    }

    /// The strings of a list; an item may also be an object with a `text`.
    private static func texts(_ value: Any?) -> [String] {
        (value as? [Any] ?? []).compactMap { item in
            if let text = item as? String { return text }
            if let dictionary = item as? [String: Any] { return dictionary["text"] as? String }
            return nil
        }
    }

    /// The answer for the nodes of `repair` replacing those of `base`; nodes only `base` has stay.
    static func merged(_ base: Answer, with repair: Answer) -> Answer {
        var result = base
        for node in repair.nodes {
            if let index = result.nodes.firstIndex(where: { $0.id == node.id }) { result.nodes[index] = node } else { result.nodes.append(node) }
        }
        result.title = repair.title ?? base.title
        result.question = repair.question ?? base.question
        return result
    }
}
