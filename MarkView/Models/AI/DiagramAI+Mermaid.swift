import Foundation

/// A checked diagram as text: Mermaid for the canvas and for other renderers, the Markdown file and its name.
extension DiagramAI {
    /// A sequence diagram (`sequenceDiagram`): one participant per node, one message per edge, in the order of the edges.
    static func sequenceMermaid(_ spec: DiagramSpec) -> String {
        // Never interpolate model text as Mermaid syntax or HTML.
        func label(_ text: String) -> String {
            text.map { ch -> String in
                if ch.isLetter || ch.isNumber || " .,_()-/".contains(ch) { return String(ch) }
                return " "
            }.joined()
        }
        var lines = ["sequenceDiagram"]
        for (i, node) in spec.nodes.enumerated() { lines.append("participant p\(i) as \(label(node.label))") }
        let ids = Dictionary(spec.nodes.enumerated().map { ($0.element.id, "p\($0.offset)") }, uniquingKeysWith: { a, _ in a })
        for edge in spec.edges {
            if let from = ids[edge.from], let to = ids[edge.to] { lines.append("\(from)->>\(to): \(label(edge.label))") }
        }
        return lines.joined(separator: "\n")
    }

    /// The diagram as plain Mermaid for a node description: no editor markers and no comment lines, so that any Mermaid
    /// renderer draws it. A `sequence` diagram is a real `sequenceDiagram`; the other kinds are flowcharts.
    static func plainMermaid(_ spec: DiagramSpec, kind: DiagramKind) -> String {
        if kind == .sequence { return sequenceMermaid(spec) }
        // The editor's own parser reads bare edge labels; the Mermaid library does not accept brackets in them, so they are quoted here.
        let edge = constantRegex(#"^(\S+) -->\|(.*)\| (\S+)$"#)
        return mermaid(spec).components(separatedBy: "\n").filter { !$0.hasPrefix("%%") }.map { line -> String in
            let range = NSRange(line.startIndex..., in: line)
            guard let match = edge.firstMatch(in: line, range: range), let from = Range(match.range(at: 1), in: line),
                  let label = Range(match.range(at: 2), in: line), let to = Range(match.range(at: 3), in: line) else { return line }
            let text = line[label].replacingOccurrences(of: "\"", with: "'")
            return "\(line[from]) -->|\"\(text)\"| \(line[to])"
        }.joined(separator: "\n")
    }

    // MARK: - Mermaid

    private static let kindColors: [String: String] = [
        "service": "#4ec9b0", "database": "#c586c0", "api": "#569cd6", "queue": "#ce9178", "cache": "#d7ba7d",
        "gateway": "#dcdcaa", "worker": "#ce9178", "ui": "#9cdcfe", "library": "#808080", "external": "#f44747",
        "process": "#4ec9b0", "data": "#c586c0", "decision": "#d7ba7d", "actor": "#9cdcfe", "config": "#808080",
    ]

    /// The diagram in the strict Mermaid subset the editor's interactive canvas reads: one node per
    /// line, one edge per line, `:::kind` classes, `%% src` and `%% note` comment lines. Stock Mermaid
    /// renders it too.
    static func mermaid(_ spec: DiagramSpec) -> String {
        var lines = ["%%INTERACTIVE", "flowchart \(spec.direction)"]
        lines += classLines(spec.nodes)
        lines += nodeLines(spec.nodes)
        for e in spec.edges { lines.append("\(e.from) -->|\(e.label)| \(e.to)") }
        lines += commentLines(spec)
        return lines.joined(separator: "\n")
    }

    private static func classLines(_ nodes: [DiagramSpec.Node]) -> [String] {
        Set(nodes.map(\.kind)).sorted().map { kind in
            let color = kindColors[kind] ?? "#808080"
            return "classDef \(kind) fill:\(color)26,stroke:\(color),stroke-width:1.5px"
        }
    }

    /// The grouped nodes in their subgraphs, in the order the groups first appear, then the ungrouped ones.
    private static func nodeLines(_ nodes: [DiagramSpec.Node]) -> [String] {
        func nodeLine(_ n: DiagramSpec.Node, indent: String) -> String {
            "\(indent)\(n.id)[\"\(n.label)\"]:::\(n.kind)"
        }
        var lines: [String] = []
        var groupNames: [String] = []
        for n in nodes { if let g = n.group, !groupNames.contains(g) { groupNames.append(g) } }
        for (i, name) in groupNames.enumerated() {
            lines.append("subgraph g\(i + 1)[\"\(name)\"]")
            for n in nodes where n.group == name { lines.append(nodeLine(n, indent: "  ")) }
            lines.append("end")
        }
        for n in nodes where n.group == nil { lines.append(nodeLine(n, indent: "")) }
        return lines
    }

    /// The `%% src`, `%% note` and `%% evidence` lines the canvas reads.
    private static func commentLines(_ spec: DiagramSpec) -> [String] {
        var lines: [String] = []
        for n in spec.nodes {
            if let s = n.source { lines.append("%% src \(n.id) \(s)") }
            if let note = n.note { lines.append("%% note \(n.id) \(note)") }
        }
        for e in spec.edges { if let ev = e.evidence { lines.append("%% evidence \(e.from) \(e.to) \(ev)") } }
        return lines
    }

    /// The Markdown file: what the diagram answers, the diagram, and a legend that lists every
    /// component with its role and file, so the page is useful without the canvas.
    static func markdown(_ spec: DiagramSpec) -> String {
        var out = "# \(spec.title)\n\n**Question:** \(spec.question)\n\n**Takeaway:** \(spec.takeaway)\n\n"
        out += "```mermaid\n\(mermaid(spec))\n```\n\n## Components\n\n"
        for n in spec.nodes {
            out += "- **\(n.label)** (\(n.kind))"
            if let note = n.note { out += " — \(note)" }
            if let s = n.source { out += " — `\(s)`" }
            out += "\n"
        }
        if let omitted = spec.omitted { out += "\n## Left out\n\n\(omitted)\n" }
        return out
    }

    /// A file name that does not overwrite an existing file: graph-x.md, graph-x-2.md, ...
    static func freeURL(in folder: URL, base: String) -> URL {
        let fm = FileManager.default
        var url = folder.appendingPathComponent("\(base).md")
        var n = 2
        while fm.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base)-\(n).md")
            n += 1
        }
        return url
    }
}
