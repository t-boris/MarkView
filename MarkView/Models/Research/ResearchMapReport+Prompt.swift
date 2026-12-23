import Foundation

/// What the model is asked: the map with its numbered sources, the answer format and the repair request.
extension ResearchMapReport {
    // MARK: The request

    /// The system prompt and the user prompt for the model. `language` is the language the person chose at export time
    /// ("English", "Русский" …); nil or empty: the report follows the language of the map's question.
    static func prompt(map: ResearchMap, mapName: String, language: String? = nil) -> (system: String, user: String) {
        (systemPrompt(language: language), userPrompt(map: map, mapName: mapName))
    }

    /// The instruction that fixes the language of the report.
    static func languageInstruction(_ language: String?) -> String {
        let name = oneLine(language ?? "")
        guard !name.isEmpty else { return "Write the whole report in the language of the question." }
        return "Write the whole report in \(name): the title, the section headings, the text and the heading of the Sources list. Keep node titles you quote, file paths, web addresses, Mermaid code and code identifiers exactly as they are; do not translate them."
    }

    static func systemPrompt(language: String?) -> String {
        var lines = [
            "You write a report from a research map. The map is the researcher's working structure: a tree of nodes with descriptions and evidence. The report is a document the researcher will share with people who have never seen the map.",
            "",
            "Write a narrative: connected prose that tells what was asked, what was found, how the findings fit together, what follows from them and what is still open.",
            "- Start with an introduction: the question and the answer in brief.",
            "- Then sections that follow the logic of the map's branches. A section groups related nodes into one story; it is not one heading per node.",
            "- Finish with the conclusions and with the open questions and assumptions.",
            "- Say how sure each claim is: facts come from the project or from external sources, inferences and open assumptions are said to be inferences and assumptions.",
            "",
            "NEVER write a node-by-node outline or a bullet per node. Do not mirror the tree. Paragraphs are the default; use a list only where the content is a real list (steps, options, a short set of criteria). Do not write node ids or the word \"node\" in the text.",
            "Every node of the map must be accounted for: its content is told in the section that covers it, and the section names it in \"covers\". A node that only supports a larger point is still listed in \"covers\" of the section that tells that point. Every node id must appear in the \"covers\" of at least one section.",
            "",
            "Sources: the user message numbers the sources of the map ([1], [2] …). Cite a claim by writing its number in square brackets after it, for example \"The vocabulary has ten values [3].\" Cite only numbers from that list. Never invent a source, a file path or a web address; mention only files and addresses that appear in the map.",
            "",
            "Pictures: some nodes are diagram or image nodes. Put one where it belongs by writing {{node:ID}} on a line of its own. Use it only for nodes marked as diagram or image nodes. Do not write Mermaid blocks, images or HTML yourself.",
            "Where a new diagram would help the reader (a process, a flow of decisions, a set of components), request it: add it to \"diagrams\" with an id (d1, d2 …), a kind and what it must show, and write {{diagram:d1}} on a line of its own where it belongs. At most \(maxDiagrams) diagrams, and only where they really help. Kinds: \(diagramKinds.joined(separator: ", ")). Place every requested diagram exactly once.",
            "Wrap code, file names and paths in backticks. Use no HTML.",
            "",
            "Answer with one JSON object and nothing else:",
            "{\"title\": \"report title\",",
            " \"sections\": [{\"heading\": \"...\", \"markdown\": \"...\", \"covers\": [\"n1\", \"n2\"]}],",
            " \"diagrams\": [{\"id\": \"d1\", \"kind\": \"flowchart\", \"what\": \"...\"}],",
            " \"sourcesHeading\": \"the word for Sources in the report's language\"}",
            "\"markdown\" is the text of the section without its heading. \"diagrams\" may be empty.",
        ]
        lines.append("")
        lines.append(languageInstruction(language))
        return lines.joined(separator: "\n")
    }

    static func userPrompt(map: ResearchMap, mapName: String) -> String {
        let all = sources(of: map)
        var numbers: [String: Int] = [:]
        for source in all { numbers[source.location] = source.number }
        var out = headerLines(map, mapName: mapName)
        out += sourceLines(all)
        out.append("")
        out.append("NODES, parents first:")
        for node in map.nodes { out += nodeLines(node, numbers: numbers) }
        out += connectionLines(map)
        out += visualNodeLines(map)
        out.append("")
        out.append("Write the report now. Answer with the JSON object only.")
        return out.joined(separator: "\n")
    }

    /// The map's name, status, size and question.
    private static func headerLines(_ map: ResearchMap, mapName: String) -> [String] {
        var out = ["MAP FILE: \(mapName)"]
        out.append("STATUS: \(map.status.rawValue)" + (map.status == .incomplete && !map.incompleteReason.isEmpty ? " (\(oneLine(map.incompleteReason)))" : ""))
        if map.status != .complete { out.append("The research is not complete: say so in the report and what it means for the conclusions.") }
        out.append("NODES: \(map.nodes.count)")
        out.append("")
        out.append("QUESTION:")
        out.append(map.question.trimmingCharacters(in: .whitespacesAndNewlines))
        out.append("")
        return out
    }

    private static func sourceLines(_ all: [Source]) -> [String] {
        var out = ["SOURCES (cite by number):"]
        if all.isEmpty { out.append("(none: the map cites no file or web address, so write no citations)") }
        for source in all {
            let lines = source.lines.isEmpty ? "" : " (lines " + source.lines.joined(separator: ", ") + ")"
            out.append("[\(source.number)] \(source.location)\(lines)")
        }
        return out
    }

    /// One node with its description and evidence; `numbers` are the source numbers by location.
    private static func nodeLines(_ node: ResearchMap.Node, numbers: [String: Int]) -> [String] {
        var out = ["", nodeHeader(node)]
        let description = describedText(node)
        if !description.isEmpty { out.append("  description: " + cap(description, descriptionCap)) }
        if !node.evidence.isEmpty { out.append("  evidence:") }
        for item in node.evidence {
            let parts = splitSource(item.source)
            let cite = numbers[parts.location].map { " [source \($0)]" } ?? ""
            out.append("    - [\(item.label.rawValue)] \(cap(oneLine(item.text), evidenceCap))\(cite)")
        }
        return out
    }

    private static func connectionLines(_ map: ResearchMap) -> [String] {
        let links = map.links.compactMap { link -> String? in
            guard let a = map.node(link.from), let b = map.node(link.to) else { return nil }
            return "\(a.id) \"\(oneLine(a.title))\" <-> \(b.id) \"\(oneLine(b.title))\""
        }
        guard !links.isEmpty else { return [] }
        return ["", "CONNECTIONS (the researcher linked these nodes as related):"] + links
    }

    private static func visualNodeLines(_ map: ResearchMap) -> [String] {
        let visual = map.nodes.filter { !$0.visual.isEmpty }
        guard !visual.isEmpty else { return [] }
        return ["", "DIAGRAM AND IMAGE NODES (place with {{node:ID}} on a line of its own, next to the text about it):"]
            + visual.map { "\($0.id) \"\(oneLine($0.title))\" (\($0.visual))" }
    }

    private static func nodeHeader(_ node: ResearchMap.Node) -> String {
        var line = "NODE \(node.id) | " + (node.parent.isEmpty ? "root" : "parent \(node.parent)") + " | \"\(oneLine(node.title))\""
        if !node.tags.isEmpty { line += " | tags: " + node.tags.joined(separator: ", ") }
        if !node.visual.isEmpty { line += " | \(node.visual) node" }
        return line
    }

    /// The description as the model should read it: a visual node's own diagram or image is replaced by a marker, so the
    /// model neither copies the diagram's source nor the image's path.
    private static func describedText(_ node: ResearchMap.Node) -> String {
        var text = node.description
        if node.visual == "diagram", let source = ResearchMap.diagramSource(in: text) {
            text = text.replacingOccurrences(of: "```mermaid\n" + source + "\n```", with: "[the diagram]")
        }
        if node.visual == "image", let image = ResearchMap.imageSource(in: text) {
            text = text.replacingOccurrences(of: "![\(image.alt)](\(image.src))", with: "[the image: \(image.alt)]")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: "\n    ")
    }

    /// The JSON Schema of the answer, for `CLICompletion.Request.jsonSchema`.
    static var answerSchema: [String: Any] {
        let text: [String: Any] = ["type": "string"]
        return [
            "type": "object",
            "properties": [
                "title": text,
                "sections": ["type": "array", "items": [
                    "type": "object",
                    "properties": ["heading": text, "markdown": text, "covers": ["type": "array", "items": text]],
                    "required": ["heading", "markdown", "covers"],
                ] as [String: Any]] as [String: Any],
                "diagrams": ["type": "array", "items": [
                    "type": "object",
                    "properties": ["id": text, "kind": ["type": "string", "enum": diagramKinds] as [String: Any], "what": text],
                    "required": ["id", "kind", "what"],
                ] as [String: Any]] as [String: Any],
                "sourcesHeading": text,
            ] as [String: Any],
            "required": ["title", "sections", "diagrams"],
        ]
    }

    /// The next request after a failed check: what is wrong, and the previous answer when the job passes it in.
    static func repairPrompt(problems: [Problem], previousAnswer: String? = nil) -> String {
        var out = ["Your report did not pass these checks. Fix every one of them and answer again with the complete JSON object in the same format (all sections, not only the changed ones)."]
        out.append("")
        for (index, problem) in problems.enumerated() { out.append("\(index + 1). \(problem.message)") }
        if let previousAnswer, !previousAnswer.isEmpty {
            out.append("")
            out.append("YOUR PREVIOUS ANSWER:")
            out.append(previousAnswer)
        }
        return out.joined(separator: "\n")
    }
}
