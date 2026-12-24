import Foundation

// MARK: - Writing

extension ResearchMap {
    /// The canonical Markdown file (DEC-006). Parsing it gives back an equal map.
    func markdown() -> String {
        var body: [String] = []
        body.append("# " + (title.isEmpty ? "Research" : title))
        body.append("")
        body.append("## Question")
        body.append("")
        body.append(question)
        body.append("")
        body.append("## Map")
        body.append("")
        body.append(contentsOf: outlineLines())
        body.append(contentsOf: connectionLines())
        body.append("")
        body.append("## Nodes")
        for node in nodes { body.append(contentsOf: Self.nodeSection(node)) }
        for extra in extraSections {
            body.append("")
            body.append(extra)
        }
        return writtenFrontMatter().join(body: body.joined(separator: "\n"))
    }

    /// The front matter as read, with the keys the app knows brought up to date.
    private func writtenFrontMatter() -> FrontMatter {
        var front = self.front
        front.set("type", "research-map")
        front.set("id", id)
        front.set("title", title)
        front.set("question", Self.firstLine(question))
        front.set("created", created)
        front.set("status", status.rawValue)
        front.set("incomplete", status == .incomplete && !incompleteReason.isEmpty ? incompleteReason : nil)
        for (key, values) in [("targets", targets), ("attachments", attachments), ("web_queries", webQueries)] {
            if values.isEmpty { front[key] = nil } else { front.set(key, list: values) }
        }
        return front
    }

    private func outlineLines() -> [String] {
        var depths: [String: Int] = [:]
        return nodes.map { node in
            let depth = node.parent.isEmpty ? 0 : (depths[node.parent] ?? 0) + 1
            depths[node.id] = depth
            return String(repeating: "  ", count: depth) + "- " + Self.outline(node)
        }
    }

    private func connectionLines() -> [String] {
        guard !links.isEmpty else { return [] }
        return ["", "## Connections", ""] + links.compactMap { link in
            guard let a = node(link.from), let b = node(link.to) else { return nil }
            return "- \(Self.outline(a)) ↔ \(Self.outline(b))"
        }
    }

    private static func nodeSection(_ node: Node) -> [String] {
        var body = ["", "### \(node.title) {#\(node.id)}"]
        let props = propertyLines(node)
        if !props.isEmpty {
            body.append("")
            body.append(contentsOf: props)
        }
        if !node.description.isEmpty {
            body.append("")
            body.append(contentsOf: escapeStructure(node.description.components(separatedBy: "\n")))
        }
        if !node.evidence.isEmpty {
            body.append("")
            body.append("#### Evidence")
            body.append("")
            body.append(contentsOf: node.evidence.map(evidenceLine))
        }
        return body
    }

    /// The property list of a node; a property without a value is left out.
    private static func propertyLines(_ node: Node) -> [String] {
        func text(_ value: String) -> String? { value.isEmpty ? nil : value }
        let properties: [(String, String?)] = [
            ("tags", node.tags.isEmpty ? nil : node.tags.joined(separator: ", ")),
            ("color", text(node.color)),
            ("icon", text(node.icon)),
            ("image", text(node.image)),
            ("number", node.number.map(String.init)),
            ("shape", text(node.shape)),
            ("width", node.width.map(String.init)),
            ("height", node.height.map(String.init)),
            ("visual", text(node.visual)),
            ("layout", text(node.layout)),
            ("position", node.x.flatMap { x in node.y.map { y in "\(x), \(y)" } }),
        ]
        return properties.compactMap { key, value in value.map { "- \(key): " + $0 } }
    }

    private static func outline(_ node: Node) -> String {
        let title = node.title.replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
        return "[\(title)](#\(node.id))"
    }

    /// Escapes the lines of a description that would read as structure when the file is parsed.
    private static func escapeStructure(_ lines: [String]) -> [String] {
        var inFence: String?
        return lines.map { line in
            trackFence(line, open: &inFence)
            if inFence == nil, looksStructural(line) || (line.hasPrefix("\\#") && looksStructural(String(line.dropFirst()))) {
                return "\\" + line
            }
            return line
        }
    }

    private static func evidenceLine(_ evidence: Evidence) -> String {
        var text = evidence.text.replacingOccurrences(of: "\n", with: " ")
        guard !evidence.source.isEmpty else {
            text = text.replacingOccurrences(of: " — ", with: " – ")
            return "- [\(evidence.label.rawValue)] \(text)"
        }
        let source = evidence.source.lowercased().hasPrefix("http") ? "<\(evidence.source)>" : "`\(evidence.source)`"
        // The source is what follows the LAST " — ", so a dash inside the text of a sourced finding is safe.
        return "- [\(evidence.label.rawValue)] \(text) — \(source)"
    }
}
