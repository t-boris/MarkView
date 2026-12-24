import Foundation

/// From a checked draft to the final Markdown: expanded placeholders and the Sources list.
extension ResearchMapReport {
    // MARK: Assembling

    /// The final Markdown: title, the sections with their placeholders expanded, and the Sources list. `diagrams` maps a
    /// requested diagram id to its Mermaid source (or a fenced block); an id that is missing is dropped from the text and
    /// reported. A visual node the model did not place is put at the end of the first section that covers it.
    static func assemble(draft: Draft, map: ResearchMap, diagrams: [String: String],
                         mapName: String = "", date: String = "") -> Assembled {
        var assembly = Assembly(draft: draft, map: map, diagrams: diagrams)
        var out = titleLines(draft, map: map, mapName: mapName, date: date)
        for (index, section) in draft.sections.enumerated() {
            out.append("## " + oneLine(section.heading))
            out.append("")
            var body = assembly.expand(section.markdown)
            body += assembly.unplacedBlocks(of: section, isLast: index == draft.sections.count - 1, in: draft)
            out.append(contentsOf: body)
            out.append("")
        }
        out.append(contentsOf: sourcesSection(map, heading: draft.sourcesHeading))
        return Assembled(markdown: tidy(out), droppedDiagrams: assembly.dropped, emptyVisuals: assembly.empty)
    }

    private static func titleLines(_ draft: Draft, map: ResearchMap, mapName: String, date: String) -> [String] {
        let title = oneLine(draft.title).isEmpty ? oneLine(map.title) : oneLine(draft.title)
        var out = ["# " + title, ""]
        let byline = [mapName.isEmpty ? "" : "`" + mapName.replacingOccurrences(of: "`", with: "'") + "`", date].filter { !$0.isEmpty }
        if !byline.isEmpty {
            out.append("*" + byline.joined(separator: " · ") + "*")
            out.append("")
        }
        return out
    }

    /// The expansion of the placeholders, with what has been placed and what had to be left out so far.
    private struct Assembly {
        let map: ResearchMap
        let diagrams: [String: String]
        /// Visual nodes no section places with a placeholder.
        var unplaced: [String]
        var placedNodes = Set<String>()
        var dropped: [String] = []
        var empty: [String] = []

        init(draft: Draft, map: ResearchMap, diagrams: [String: String]) {
            self.map = map
            self.diagrams = diagrams
            let referenced = Set(draft.sections.flatMap { section in
                ResearchMapReport.placeholders(in: section.markdown).found.compactMap { placeholder -> String? in
                    if case .node(let id) = placeholder { return id }
                    return nil
                }
            })
            unplaced = map.nodes.filter { !$0.visual.isEmpty && !referenced.contains($0.id) }.map { $0.id }
        }

        /// One section's Markdown with its placeholder lines expanded and its headings kept below the section's own.
        mutating func expand(_ markdown: String) -> [String] {
            var out: [String] = []
            for line in ResearchMapReport.classify(markdown) {
                switch line.kind {
                case .placeholder:
                    out += block(forPlaceholder: line.text)
                case .heading:
                    let trimmed = line.text.trimmingCharacters(in: .whitespaces)
                    let level = trimmed.prefix { $0 == "#" }.count
                    out.append(String(repeating: "#", count: min(6, max(3, level))) + trimmed.dropFirst(level))
                default:
                    out.append(line.text)
                }
            }
            return out
        }

        private mutating func block(forPlaceholder text: String) -> [String] {
            let inner = String(text.trimmingCharacters(in: .whitespaces).dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
            if inner.hasPrefix("node:") {
                let id = String(inner.dropFirst(5))
                guard !placedNodes.contains(id) else { return [] }
                placedNodes.insert(id)
                guard let block = ResearchMapReport.visualBlock(map.node(id), empty: &empty) else { return [] }
                return ["", block, ""]
            }
            guard inner.hasPrefix("diagram:") else { return [] }
            let id = String(inner.dropFirst(8))
            guard let source = ResearchMapReport.diagramSource(diagrams[id]) else {
                dropped.append(id)
                return []
            }
            return ["", "```mermaid", source, "```", ""]
        }

        /// The blocks of the unplaced visual nodes this section covers; the last section also takes those no section covers.
        mutating func unplacedBlocks(of section: Draft.Section, isLast: Bool, in draft: Draft) -> [String] {
            let mine = unplaced.filter { id in section.covers.contains(id) || (isLast && !draft.sections.contains { $0.covers.contains(id) }) }
            var out: [String] = []
            for id in mine {
                if let block = ResearchMapReport.visualBlock(map.node(id), empty: &empty) { out += ["", block] }
                placedNodes.insert(id)
            }
            unplaced.removeAll { mine.contains($0) }
            return out
        }
    }

    /// The Mermaid source of a supplied diagram (a bare source or a fenced block), or nil when it is empty or unsafe.
    fileprivate static func diagramSource(_ text: String?) -> String? {
        guard var source = text?.trimmingCharacters(in: .whitespacesAndNewlines), !source.isEmpty else { return nil }
        if source.hasPrefix("```") {
            var lines = source.components(separatedBy: "\n")
            lines.removeFirst()
            if lines.last?.trimmingCharacters(in: .whitespaces).hasPrefix("```") == true { lines.removeLast() }
            source = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !source.isEmpty, unsafeReason(source) == nil, !source.contains("```") else { return nil }
        return source
    }

    /// The diagram fence or the image line of a visual node, or nil (and its id in `empty`) when its description has none.
    fileprivate static func visualBlock(_ node: ResearchMap.Node?, empty: inout [String]) -> String? {
        guard let node, !node.visual.isEmpty else { return nil }
        if node.visual == "diagram", let source = ResearchMap.diagramSource(in: node.description), diagramSource(source) != nil {
            return "```mermaid\n" + source + "\n```"
        }
        if node.visual == "image", let image = ResearchMap.imageSource(in: node.description),
           !image.src.lowercased().hasPrefix("javascript:"), !image.src.lowercased().hasPrefix("data:") {
            let alt = oneLine(image.alt.isEmpty ? node.title : image.alt).replacingOccurrences(of: "]", with: ")").replacingOccurrences(of: "[", with: "(")
            return "![\(alt)](\(image.src))"
        }
        empty.append(node.id)
        return nil
    }

    /// The Sources list, built from the evidence of the map only: every source with its number, where it is cited and how
    /// the evidence that cites it is labelled.
    private static func sourcesSection(_ map: ResearchMap, heading: String) -> [String] {
        let all = sources(of: map)
        guard !all.isEmpty else { return [] }
        var out = ["## " + (heading.isEmpty ? "Sources" : heading), ""]
        for source in all {
            let place = source.isWeb ? "<\(source.location)>" : "`" + source.location.replacingOccurrences(of: "`", with: "'") + "`"
            var line = "- [\(source.number)] " + place
            if !source.lines.isEmpty { line += " (" + source.lines.joined(separator: ", ") + ")" }
            line += " — " + labelSummary(source.labels)
            out.append(line)
        }
        out.append("")
        return out
    }

    private static func labelSummary(_ labels: [ResearchMap.Label]) -> String {
        ResearchMap.Label.allCases.compactMap { label -> String? in
            let count = labels.filter { $0 == label }.count
            return count == 0 ? nil : (count == 1 ? label.rawValue : "\(label.rawValue) ×\(count)")
        }.joined(separator: ", ")
    }

    /// Joins the lines and collapses runs of blank lines to one.
    private static func tidy(_ lines: [String]) -> String {
        var out: [String] = []
        for line in lines {
            if line.trimmingCharacters(in: .whitespaces).isEmpty, out.last?.isEmpty == true { continue }
            out.append(line.trimmingCharacters(in: .whitespaces).isEmpty ? "" : line)
        }
        while out.last?.isEmpty == true { out.removeLast() }
        return out.joined(separator: "\n") + "\n"
    }
}
