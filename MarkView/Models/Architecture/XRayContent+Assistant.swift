import Foundation

/// What the assistant is asked about a file, and how its answer becomes an outline.
extension XRayContent {
    // MARK: - Documents: the assistant

    static var documentSchema: [String: Any] { [
        "type": "object",
        "properties": [
            "collections": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": [
                        "name": ["type": "string"],
                        "summary": ["type": "string"],
                        "groups": [
                            "type": "array",
                            "items": [
                                "type": "object",
                                "properties": [
                                    "name": ["type": "string"],
                                    "items": [
                                        "type": "array",
                                        "items": [
                                            "type": "object",
                                            "properties": [
                                                "name": ["type": "string"],
                                                "line": ["type": "integer"],
                                                "summary": ["type": "string"],
                                            ],
                                            "required": ["name", "line"],
                                        ],
                                    ],
                                ],
                                "required": ["name", "items"],
                            ],
                        ],
                    ],
                    "required": ["name", "groups"],
                ],
            ],
        ],
        "required": ["collections"],
    ] }

    /// Labels drawn on the diagram follow the file's language (English for code); only the
    /// summaries follow the AI language setting.
    static func languageLine(summaries: String) -> String {
        "Every name — collections, parts, types and items — is a label on the diagram: write it in the "
            + "language the file itself is written in (English for code and for English documents), item names "
            + "as they appear in the file. Write only the summaries in \(summaries)."
    }

    static func codeSystemPrompt(languageLine: String) -> String {
        """
        You split a long source file logically for a diagram that drills down from the file to \
        every function in it. Identify areas of responsibility a reader would name ("Terminal \
        sessions", "Prompt buttons", "Persistence"), not just "types" and "functions". Make a \
        separate PART only when it contains at least four elements; otherwise combine it with a \
        related part. Within each part, group elements by their role (e.g. "Model", "Public API", \
        "Event handlers", "Rendering", "Helpers", "Networking") only when a group contains at \
        least four elements. Use one group with an empty name for an unsplit part. One part is fine \
        when the file has too few elements to split usefully. List EVERY type, function, method \
        and notable property — never sample: its name as written in the code, the 1-based line \
        where it starts (lines are numbered), and what it does in at most 12 words. Put each \
        element in exactly one part, in file order. Return each PART as one collection (name = \
        the part, summary = what it is responsible for) whose groups are the element roles.
        \(languageLine)
        """
    }

    static func htmlSystemPrompt(languageLine: String) -> String {
        """
        Map the meaningful UI regions of this HTML file for a navigable diagram. Group related
        regions by responsibility only when the groups help navigation. Include significant
        elements with IDs, semantic sections, headings and script behavior, but skip repetitive
        styling wrappers. Use each element's ID or heading as its name when available. Give its
        1-based source line and a summary of at most 12 words. Put each item in one collection
        and list items in file order. Return collections, groups and items in the given schema.
        \(languageLine)
        """
    }

    static func documentSystemPrompt(languageLine: String) -> String {
        """
        You map what a document is made of, for a diagram that drills down from the document to \
        every single thing it lists. Find the COLLECTIONS of like things the document holds — for \
        example issues, bugs, tasks, user stories, requirements, decisions, risks, open questions, \
        features, API endpoints, commands, settings, people, glossary terms, test cases, meetings, \
        chapters. For each collection give a short name ("Issues") and a one-line summary, and split \
        its items into TYPES: use the categories the document itself uses (labels, kind, severity, \
        priority, status, the heading they sit under); if it uses none, choose the most useful \
        classification (2-8 types). Use a single group with an empty name only when a collection is \
        too small to split. List EVERY item — never sample or stop early: its name as written in the \
        document (short, at most 10 words), the 1-based line number where it starts (lines are \
        numbered), and a summary of at most 15 words (leave summaries out when a collection has more \
        than 150 items). A document that is plain prose with no collection gets one collection \
        "Sections" whose items are its main sections, typed by the part of the document they belong to.
        \(languageLine)
        """
    }

    /// The document with line numbers (clipped to `maxLines`), for the prompt.
    static func numbered(_ text: String, name: String) -> String {
        let lines = text.editorLines.map(String.init)
        var out = "File: \(name) (\(lines.count) lines)\n\n"
        for (index, line) in lines.prefix(maxLines).enumerated() { out += "\(index + 1)| \(line)\n" }
        if lines.count > maxLines { out += "… (\(lines.count - maxLines) more lines not shown)\n" }
        return out
    }

    /// The assistant's answer as an outline; lines are clamped to the file and anchors read
    /// from it.
    static func assistantOutline(from object: [String: Any], text: String, signature: String, language: String) -> Outline {
        let lines = text.editorLines.map(String.init)
        let collections = (object["collections"] as? [[String: Any]] ?? []).compactMap { assistantCollection(from: $0, lines: lines) }
        return Outline(signature: signature, collections: collections, source: "ai", language: language)
    }

    private static func assistantCollection(from raw: [String: Any], lines: [String]) -> Collection? {
        let groups = (raw["groups"] as? [[String: Any]] ?? []).compactMap { assistantGroup(from: $0, lines: lines) }
        let name = cleaned(raw["name"])
        guard !groups.isEmpty, !name.isEmpty else { return nil }
        let summary = cleaned(raw["summary"])
        return Collection(name: name, summary: summary.isEmpty ? nil : summary, groups: groups)
    }

    private static func assistantGroup(from raw: [String: Any], lines: [String]) -> Group? {
        let items = (raw["items"] as? [[String: Any]] ?? []).compactMap { assistantItem(from: $0, lines: lines) }
        return items.isEmpty ? nil : Group(name: cleaned(raw["name"]), items: items)
    }

    private static func assistantItem(from raw: [String: Any], lines: [String]) -> Item? {
        let name = cleaned(raw["name"])
        guard !name.isEmpty else { return nil }
        let line = min(max((raw["line"] as? Int) ?? 1, 1), max(lines.count, 1))
        let summary = cleaned(raw["summary"])
        return Item(name: name, line: line, summary: summary.isEmpty ? nil : summary,
                    anchor: lines.indices.contains(line - 1) ? anchor(lines[line - 1]) : nil)
    }

    private static func cleaned(_ value: Any?) -> String {
        ((value as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A markdown line as rendered text: list markers, heading hashes, emphasis and table
    /// pipes removed.
    static func anchor(_ line: String) -> String? {
        var text = line.trimmingCharacters(in: .whitespaces)
        text = text.replacingOccurrences(of: #"^(#{1,6}|[-*+]|\d+[.)])\s+(\[[ xX]\]\s+)?"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        text = text.filter { !"*_`|>".contains($0) }.trimmingCharacters(in: .whitespaces)
        guard text.count >= 3 else { return nil }
        return String(text.prefix(60))
    }
}
