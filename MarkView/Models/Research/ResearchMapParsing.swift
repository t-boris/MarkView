import Foundation

// MARK: - Parsing

extension ResearchMap {
    /// Why a file is not a readable map.
    struct Problem: Error, Equatable {
        var message: String
    }

    /// Reads a map from Markdown, tolerating hand edits (DEC-006). Fails only when the file is not a
    /// map: wrong front matter type, front matter the app cannot rewrite safely, or no `## Map` items.
    static func parse(_ text: String) -> Result<ResearchMap, Problem> {
        let (front, body) = FrontMatter.split(text)
        guard front.string("type") == "research-map" else {
            return .failure(Problem(message: "The front matter does not say type: research-map."))
        }
        guard front.isLossless else {
            return .failure(Problem(message: "The front matter has comments or lines the app cannot rewrite safely; remove them in the source."))
        }
        var map = ResearchMap(frontMatter: front)
        let sections = map.readSections(body)
        guard let mapLines = sections.map else { return .failure(Problem(message: "There is no \"## Map\" list.")) }
        let outline = outlineItems(mapLines)
        guard !outline.isEmpty else { return .failure(Problem(message: "The \"## Map\" list has no items.")) }
        map.nodes = outlineNodes(outline, headings: sections.nodes)
        map.normaliseOrder()
        map.readNodeSections(sections.nodes)
        map.readConnections(sections.connections)
        return .success(map)
    }

    /// The fields the front matter holds.
    private init(frontMatter front: FrontMatter) {
        self.init()
        self.front = front
        id = front.string("id")
        created = front.string("created")
        question = front.string("question")
        status = Status(rawValue: front.string("status")) ?? .complete
        incompleteReason = front.string("incomplete")
        targets = front.strings("targets")
        attachments = front.strings("attachments")
        webQueries = front.strings("web_queries")
    }

    /// The lines of the sections the app reads; `map` is nil when there is no `## Map`.
    private struct BodyLines {
        var map: [String]?
        var connections: [String] = []
        var nodes: [String] = []
    }

    /// Reads the question, keeps unknown sections and returns the lines of the structured ones.
    private mutating func readSections(_ body: String) -> BodyLines {
        var lines = BodyLines()
        for section in Self.splitSections(body) {
            switch section.name.lowercased() {
            case "question":
                let q = section.lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !q.isEmpty { question = q }
            case "map": lines.map = section.lines
            case "connections": lines.connections = section.lines
            case "nodes": lines.nodes = section.lines
            default: extraSections.append(section.text)
            }
        }
        return lines
    }

    private struct OutlineItem {
        var id: String?
        var title: String
        /// Index of the item this one is nested under.
        var parentIndex: Int?
    }

    /// The outline: nested list of [Title](#id).
    private static func outlineItems(_ lines: [String]) -> [OutlineItem] {
        var items: [OutlineItem] = []
        var stack: [(indent: Int, index: Int)] = []
        for line in lines {
            guard let item = listItem(line) else { continue }
            while let top = stack.last, top.indent >= item.indent { stack.removeLast() }
            let (title, id) = outlineEntry(item.text)
            items.append(OutlineItem(id: id, title: title, parentIndex: stack.last?.index))
            stack.append((item.indent, items.count - 1))
        }
        return items
    }

    /// The nodes of the outline. A missing or repeated id gets the next number above every id the outline and the
    /// node headings already use.
    private static func outlineNodes(_ items: [OutlineItem], headings: [String]) -> [Node] {
        let used = items.compactMap(\.id) + headings.compactMap { nodeHeading($0)?.id }
        var highest = used.compactMap(idNumber).reduce(0, max)
        var taken = Set<String>()
        var ids: [String] = []
        for item in items {
            var id = item.id ?? ""
            if id.isEmpty || taken.contains(id) {
                highest += 1
                id = "n\(highest)"
            }
            taken.insert(id)
            ids.append(id)
        }
        return items.enumerated().map { i, item in
            // The first top-level item is the root; any other top-level item hangs under it.
            let parent = item.parentIndex.map { ids[$0] } ?? (i == 0 ? "" : ids[0])
            let title = clean(title: item.title)
            return Node(id: ids[i], parent: parent, title: title.isEmpty ? "Untitled" : title)
        }
    }

    /// Per-node sections. Only a heading with a known {#id} starts one.
    private mutating func readNodeSections(_ lines: [String]) {
        var current: String?
        var buffers: [String: [String]] = [:]
        var inFence: String?
        for line in lines {
            Self.trackFence(line, open: &inFence)
            if inFence == nil, let heading = Self.nodeHeading(line) {
                // A heading with an {#id} always starts a section; one that names no node of the list
                // (or a second one for the same node) is an orphan and its text is dropped.
                if node(heading.id) != nil, buffers[heading.id] == nil {
                    current = heading.id
                    buffers[heading.id] = []
                } else {
                    current = nil
                }
                continue
            }
            if let current { buffers[current, default: []].append(line) }
        }
        for (id, lines) in buffers {
            guard let i = index(of: id) else { continue }
            Self.applySection(lines, to: &nodes[i])
        }
    }

    private mutating func readConnections(_ lines: [String]) {
        for line in lines {
            guard let item = Self.listItem(line) else { continue }
            let found = Self.anchorIDs(in: item.text)
            guard found.count >= 2 else { continue }
            let a = found[0], b = found[1]
            if a != b, node(a) != nil, node(b) != nil, !hasLink(a, b) { links.append(Link(from: a, to: b)) }
        }
    }

    /// Puts `nodes` into outline pre-order (children after their parent, siblings in file order).
    mutating func normaliseOrder() {
        guard !nodes.isEmpty else { return }
        var byParent: [String: [Node]] = [:]
        for node in nodes { byParent[node.parent, default: []].append(node) }
        var ordered: [Node] = []
        func walk(_ id: String) {
            for child in byParent[id] ?? [] {
                ordered.append(child)
                walk(child.id)
            }
        }
        if let root = nodes.first(where: { $0.parent.isEmpty }) {
            ordered.append(root)
            walk(root.id)
        }
        if ordered.count == nodes.count { nodes = ordered }
    }

    // MARK: Parsing helpers

    /// The number of an `n<number>` id.
    private static func idNumber(_ id: String) -> Int? {
        id.hasPrefix("n") ? Int(id.dropFirst()) : nil
    }

    private struct Section {
        var name: String
        var lines: [String]
        /// The section as written, heading line included.
        var text: String
    }

    /// `##` sections of the body outside code fences; text before the first is dropped.
    private static func splitSections(_ body: String) -> [Section] {
        var sections: [Section] = []
        var inFence: String?
        for line in body.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            trackFence(line, open: &inFence)
            if inFence == nil, line.hasPrefix("## ") {
                sections.append(Section(name: String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces), lines: [], text: line))
                continue
            }
            if !sections.isEmpty {
                sections[sections.count - 1].lines.append(line)
                sections[sections.count - 1].text += "\n" + line
            }
        }
        return sections.map { section in
            var section = section
            section.text = section.text.trimmingCharacters(in: .newlines)
            return section
        }
    }

    /// Opens or closes the code fence `open` when `line` is a fence marker.
    static func trackFence(_ line: String, open: inout String?) {
        guard let marker = fenceMarker(line) else { return }
        if open == nil { open = marker } else if open == marker { open = nil }
    }

    /// The fence opener/closer a line is (```` ``` ```` or `~~~`), or nil.
    private static func fenceMarker(_ line: String) -> String? {
        let trimmed = line.drop { $0 == " " }
        guard line.count - trimmed.count <= 3 else { return nil }
        if trimmed.hasPrefix("```") { return "`" }
        if trimmed.hasPrefix("~~~") { return "~" }
        return nil
    }

    /// A list item's indentation (tabs count as four spaces) and text after the marker.
    private static func listItem(_ line: String) -> (indent: Int, text: String)? {
        var indent = 0
        var rest = Substring(line)
        while let first = rest.first, first == " " || first == "\t" {
            indent += first == "\t" ? 4 : 1
            rest = rest.dropFirst()
        }
        for marker in ["- ", "* ", "+ "] where rest.hasPrefix(marker) {
            return (indent, String(rest.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces))
        }
        return nil
    }

    /// `[Title](#id)` → (title, id); anything else is a title with no id.
    private static func outlineEntry(_ text: String) -> (String, String?) {
        guard text.hasPrefix("["), text.hasSuffix(")"), let close = text.range(of: "](#", options: .backwards) else {
            return (unescape(text), nil)
        }
        let id = String(text[close.upperBound...].dropLast())
        let title = String(text[text.index(after: text.startIndex)..<close.lowerBound])
        guard !id.isEmpty, id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }) else { return (unescape(text), nil) }
        return (unescape(title), id)
    }

    /// Ids in `(#id)` links of a connection line, in order.
    private static func anchorIDs(in text: String) -> [String] {
        var ids: [String] = []
        var rest = Substring(text)
        while let open = rest.range(of: "(#") {
            let after = rest[open.upperBound...]
            guard let close = after.firstIndex(of: ")") else { break }
            ids.append(String(after[..<close]))
            rest = after[after.index(after: close)...]
        }
        return ids
    }

    /// `### Title {#id}` → (title, id).
    private static func nodeHeading(_ line: String) -> (title: String, id: String)? {
        guard line.hasPrefix("### "), line.hasSuffix("}"), let open = line.range(of: "{#", options: .backwards) else { return nil }
        let id = String(line[open.upperBound...].dropLast())
        guard !id.isEmpty, id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }) else { return nil }
        return (String(line[line.index(line.startIndex, offsetBy: 4)..<open.lowerBound]).trimmingCharacters(in: .whitespaces), id)
    }

    /// Property list, description and evidence of one node section.
    private static func applySection(_ lines: [String], to node: inout Node) {
        var rest = lines[...]
        while let first = rest.first, first.trimmingCharacters(in: .whitespaces).isEmpty { rest = rest.dropFirst() }
        while let first = rest.first, let (key, value) = property(first) {
            propertyReaders[key]?(value, &node)
            rest = rest.dropFirst()
        }
        let (description, evidence) = splitEvidence(rest)
        node.description = clean(description: unescapeStructure(description).joined(separator: "\n"))
        node.evidence = parseEvidence(evidence)
    }

    /// Divides what follows the properties at the `#### Evidence` heading.
    private static func splitEvidence(_ lines: ArraySlice<String>) -> (description: [String], evidence: [String]) {
        var inFence: String?
        for i in lines.indices {
            let line = lines[i]
            trackFence(line, open: &inFence)
            if inFence == nil, isEvidenceHeading(line) {
                return (Array(lines[..<i]), Array(lines[(i + 1)...]))
            }
        }
        return (Array(lines), [])
    }

    private static func isEvidenceHeading(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces).lowercased() == "#### evidence" && !line.hasPrefix(" ")
    }

    /// The node properties the app knows, each with how its written value is read.
    private static let propertyReaders: [String: @Sendable (String, inout Node) -> Void] = [
        "tags": { value, node in node.tags = clean(tags: value.components(separatedBy: ",")) },
        "color": { value, node in node.color = isColor(value) ? value.lowercased() : "" },
        "icon": { value, node in node.icon = clean(icon: value) },
        "image": { value, node in node.image = clean(image: value) },
        "number": { value, node in node.number = Int(value).flatMap { isNumber($0) ? $0 : nil } },
        "shape": { value, node in node.shape = clean(shape: value) },
        "width": { value, node in node.width = Int(value).flatMap { widthRange.contains($0) ? $0 : nil } },
        "height": { value, node in node.height = Int(value).flatMap { heightRange.contains($0) ? $0 : nil } },
        "visual": { value, node in node.visual = clean(visual: value) },
        "layout": { value, node in node.layout = isLayout(value) ? value : "" },
        "position": { value, node in readPosition(value, into: &node) },
    ]

    private static func readPosition(_ value: String, into node: inout Node) {
        let parts = value.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, let x = Int(parts[0]), let y = Int(parts[1]),
              abs(x) <= coordinateLimit, abs(y) <= coordinateLimit else { return }
        node.x = x
        node.y = y
    }

    private static func property(_ line: String) -> (String, String)? {
        guard line.hasPrefix("- ") else { return nil }
        let rest = line.dropFirst(2)
        guard let colon = rest.firstIndex(of: ":") else { return nil }
        let key = rest[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
        guard propertyReaders[key] != nil else { return nil }
        return (key, rest[rest.index(after: colon)...].trimmingCharacters(in: .whitespaces))
    }

    private static func parseEvidence(_ lines: [String]) -> [Evidence] {
        var items: [String] = []
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if line.hasPrefix("- ") || line.hasPrefix("* ") {
                items.append(String(trimmed.dropFirst(2)))
            } else if !items.isEmpty {
                items[items.count - 1] += " " + trimmed
            }
        }
        return items.map { item in
            var label = Label.aiInference
            var rest = Substring(item)
            for candidate in Label.allCases {
                let token = "[" + candidate.rawValue + "]"
                if item.lowercased().hasPrefix(token.lowercased()) {
                    label = candidate
                    rest = rest.dropFirst(token.count)
                    break
                }
            }
            let body = rest.trimmingCharacters(in: .whitespaces)
            guard let dash = body.range(of: " — ", options: .backwards) else {
                return Evidence(label: label, text: body, source: "")
            }
            let source = body[dash.upperBound...].trimmingCharacters(in: .whitespaces)
            return Evidence(label: label, text: String(body[..<dash.lowerBound]).trimmingCharacters(in: .whitespaces),
                            source: cleanSource(source))
        }
    }

    private static func cleanSource(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("<"), s.hasSuffix(">") { s = String(s.dropFirst().dropLast()) }
        if s.hasPrefix("`"), s.hasSuffix("`"), s.count >= 2 { s = String(s.dropFirst().dropLast()) }
        return s
    }

    /// `\[` `\]` in an outline title back to brackets.
    private static func unescape(_ text: String) -> String {
        text.replacingOccurrences(of: "\\[", with: "[").replacingOccurrences(of: "\\]", with: "]")
    }

    /// Removes the escape the writer put before a line that would look like structure.
    private static func unescapeStructure(_ lines: [String]) -> [String] {
        var inFence: String?
        return lines.map { line in
            trackFence(line, open: &inFence)
            guard inFence == nil, line.hasPrefix("\\#"), looksStructural(String(line.dropFirst())) else { return line }
            return String(line.dropFirst())
        }
    }

    /// Lines of a description the parser would take for structure: `## `, `### … {#id}` and `#### Evidence`.
    static func looksStructural(_ line: String) -> Bool {
        line.hasPrefix("## ") || nodeHeading(line) != nil || isEvidenceHeading(line)
    }
}
