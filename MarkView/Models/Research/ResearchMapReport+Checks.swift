import Foundation

/// What is wrong with a draft: coverage, citations, shape and safety.
extension ResearchMapReport {
    // MARK: Checks

    /// What is wrong with the draft, in the order a repair should read it. Empty: the draft can be assembled.
    static func check(draft: Draft, map: ResearchMap) -> [Problem] {
        var problems: [Problem] = []
        problems += structureProblems(draft)
        problems += coverageProblems(draft, map: map)
        problems += citationProblems(draft, sourceCount: sources(of: map).count)
        problems += placeholderProblems(draft, map: map)
        problems += shapeProblems(draft, map: map)
        problems += safetyProblems(draft, map: map)
        return problems
    }

    private static func structureProblems(_ draft: Draft) -> [Problem] {
        var problems: [Problem] = []
        if draft.sections.count < minSections {
            problems.append(Problem(code: .structure, message: "The report has \(draft.sections.count) section(s); write at least \(minSections): an introduction, the body, and the conclusions with the open questions."))
        }
        if let first = draft.sections.first, proseCharacters(first.markdown) == 0 {
            problems.append(Problem(code: .structure, message: "The first section is the introduction and needs prose: the question and the answer in brief."))
        }
        if draft.sections.contains(where: { $0.heading.isEmpty }) {
            problems.append(Problem(code: .structure, message: "Every section needs a heading."))
        }
        return problems
    }

    private static func coverageProblems(_ draft: Draft, map: ResearchMap) -> [Problem] {
        let known = Set(map.nodes.map { $0.id })
        let covered = Set(draft.sections.flatMap { $0.covers })
        var problems: [Problem] = []
        let missing = map.nodes.filter { !covered.contains($0.id) }
        if !missing.isEmpty {
            let listed = missing.prefix(maxListedIDs).map { "\($0.id) \"\(oneLine($0.title))\"" }.joined(separator: "; ")
            let more = missing.count > maxListedIDs ? " and \(missing.count - maxListedIDs) more" : ""
            problems.append(Problem(code: .missingNodes, message: "These nodes are not covered by any section: \(listed)\(more). Tell their content in the section where it belongs and add their ids to that section's \"covers\"."))
        }
        let unknown = Array(Set(draft.sections.flatMap { $0.covers }.filter { !known.contains($0) })).sorted()
        if !unknown.isEmpty {
            problems.append(Problem(code: .unknownNodes, message: "\"covers\" names ids that are not nodes of the map: \(unknown.prefix(maxListedIDs).joined(separator: ", ")). Use only the node ids given."))
        }
        return problems
    }

    private static func citationProblems(_ draft: Draft, sourceCount: Int) -> [Problem] {
        var bad = Set<Int>()
        for section in draft.sections {
            for number in citations(in: section.markdown) where number < 1 || number > sourceCount { bad.insert(number) }
        }
        guard !bad.isEmpty else { return [] }
        let range = sourceCount == 0 ? "The map has no sources, so the report must contain no citations." : "The sources are numbered [1] to [\(sourceCount)]."
        let listed = bad.sorted().prefix(maxListedIDs).map { "[\($0)]" }.joined(separator: ", ")
        return [Problem(code: .badCitation, message: "These citations do not exist: \(listed). \(range) If you mean an array index or similar, put it in backticks.")]
    }

    /// The source numbers cited in a section: `[3]`, `[3, 5]`, `[3-5]`. Code and links are left alone.
    static func citations(in markdown: String) -> [Int] {
        let text = withoutCode(markdown)
        var numbers: [Int] = []
        for match in matches(#"\[(\d[\d,;\s\-–]*)\](?!\()"#, in: text) {
            for part in match[1].split(whereSeparator: { ",; ".contains($0) }) {
                let bounds = part.split(whereSeparator: { "-–".contains($0) }).compactMap { Int($0) }
                if bounds.count == 2, bounds[0] <= bounds[1], bounds[1] - bounds[0] <= 200 {
                    numbers.append(contentsOf: bounds[0]...bounds[1])
                } else {
                    numbers.append(contentsOf: bounds)
                }
            }
        }
        return numbers
    }

    // MARK: Shape: a story, not an outline

    /// How much of the report is headings, lists and running prose.
    private struct TextShape {
        var headings: Int
        var listChars = 0
        var proseChars = 0
        /// Sections with almost no prose.
        var thin = 0

        init(of sections: [Draft.Section]) {
            headings = sections.count
            for section in sections { add(section) }
        }

        private mutating func add(_ section: Draft.Section) {
            var sectionProse = 0
            for line in ResearchMapReport.classify(section.markdown) {
                switch line.kind {
                case .heading: headings += 1
                case .bullet: listChars += line.text.count
                case .paragraph: sectionProse += line.text.count
                default: break
                }
            }
            proseChars += sectionProse
            if sectionProse < ResearchMapReport.thinSectionChars { thin += 1 }
        }
    }

    private static func shapeProblems(_ draft: Draft, map: ResearchMap) -> [Problem] {
        var problems: [Problem] = []
        let nodes = map.nodes.count
        let text = TextShape(of: draft.sections)
        let headings = text.headings, listChars = text.listChars, proseChars = text.proseChars, thin = text.thin
        if nodes >= outlineMinHeadings, Double(headings) >= max(Double(outlineMinHeadings), (outlineHeadingRatio * Double(nodes)).rounded(.up)) {
            problems.append(Problem(code: .headingPerNode, message: "The report has \(headings) headings for \(nodes) nodes: that is an outline that follows the tree. Merge the nodes into fewer sections, one story per section (roughly one section per branch, not per node), and tell how the findings connect."))
        }
        let total = listChars + proseChars
        if listChars > listCharsFloor, total > 0, Double(listChars) / Double(total) > maxListShare {
            let percent = Int((Double(listChars) / Double(total) * 100).rounded())
            problems.append(Problem(code: .nodeList, message: "\(percent)% of the text is bullet points. Rewrite the lists as connected paragraphs; keep a list only where the content really is a list."))
        }
        if thin > max(1, draft.sections.count / 4) {
            problems.append(Problem(code: .thinProse, message: "\(thin) of \(draft.sections.count) sections have almost no prose (under \(thinSectionChars) characters outside lists). Write each section as paragraphs."))
        }
        let wanted = min(proseCharsCap, proseCharsPerNode * nodes)
        if proseChars < wanted {
            problems.append(Problem(code: .tooShort, message: "The report has \(proseChars) characters of prose for \(nodes) nodes; it needs at least \(wanted) to account for everything the map found. Tell the findings, not only that they exist."))
        }
        return problems
    }

    // MARK: Safety: nothing the map does not contain

    private static func safetyProblems(_ draft: Draft, map: ResearchMap) -> [Problem] {
        var problems: [Problem] = []
        let known = knownText(map)
        var unsafe: [String] = []
        var invented: [String] = []
        var rawDiagram = false
        var rawImage = false
        let texts = [draft.title, draft.sourcesHeading] + draft.sections.map { $0.heading } + draft.sections.map { $0.markdown }
        for text in texts {
            if let reason = unsafeReason(text) { unsafe.append(reason) }
        }
        for section in draft.sections {
            if section.markdown.range(of: #"(?m)^\s*(```|~~~)\s*mermaid"#, options: [.regularExpression, .caseInsensitive]) != nil { rawDiagram = true }
            let plain = withoutFences(section.markdown)
            if plain.contains("![") { rawImage = true }
            invented += inventedTargets(in: plain, known: known)
        }
        if let first = unsafe.first {
            problems.append(Problem(code: .unsafe, message: "The text contains \(first). Use plain Markdown only: no HTML, no scripts, no javascript: links, no click directives."))
        }
        if rawDiagram {
            problems.append(Problem(code: .rawDiagram, message: "Do not write Mermaid blocks. Request a diagram in \"diagrams\" and place it with {{diagram:dN}}."))
        }
        if rawImage {
            problems.append(Problem(code: .rawImage, message: "Do not write images. Images of the map are placed with {{node:ID}}."))
        }
        if !invented.isEmpty {
            let listed = Array(Set(invented)).sorted().prefix(8).joined(separator: ", ")
            problems.append(Problem(code: .invented, message: "These links or file paths are not in the map: \(listed). Mention only files and addresses that the map itself names, and cite sources by number."))
        }
        return problems
    }

    /// What is unsafe in a piece of model text, or nil.
    static func unsafeReason(_ text: String) -> String? {
        if text.range(of: #"(?i)javascript\s*:|\]\(\s*(vbscript|data)\s*:"#, options: .regularExpression) != nil {
            return "a javascript:, vbscript: or data: link"
        }
        let plain = withoutCode(text)
        if plain.range(of: #"(?i)<\s*script"#, options: .regularExpression) != nil { return "a <script> tag" }
        if plain.range(of: #"<\/?[A-Za-z][A-Za-z0-9-]*(\s[^<>]*)?\/?>|<!--"#, options: .regularExpression) != nil { return "HTML tags (put code in backticks)" }
        if text.range(of: #"(?m)^\s*click\s+\S+\s+(href|call|callback)\b"#, options: .regularExpression) != nil { return "a click directive" }
        return nil
    }

    /// Links, web addresses and file paths in the text that the map does not contain.
    private static func inventedTargets(in markdown: String, known: String) -> [String] {
        var invented: [String] = []
        let prose = withoutInlineCode(markdown)
        for match in matches(#"\[[^\]]*\]\(\s*([^)\s]+)[^)]*\)"#, in: prose) where !known.contains(match[1]) { invented.append(match[1]) }
        for match in matches(#"https?://[^\s)<>\]]+"#, in: prose) {
            let url = match[0].trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?'\""))
            if !known.contains(url) { invented.append(url) }
        }
        for match in matches(#"`([^`\s*<>{}]+/[^`\s*<>{}]*\.[A-Za-z0-9]{1,8})(:[0-9]+(-[0-9]+)?)?`"#, in: markdown) where !known.contains(match[1]) {
            invented.append(match[1])
        }
        return invented
    }

    /// Everything the map says, in one string: a path or an address in the report must occur in it.
    private static func knownText(_ map: ResearchMap) -> String {
        var parts = [map.question, map.title]
        for node in map.nodes {
            parts.append(node.title)
            parts.append(node.description)
            for item in node.evidence {
                parts.append(item.text)
                parts.append(splitSource(item.source).location)
            }
        }
        parts.append(contentsOf: map.targets)
        parts.append(contentsOf: map.attachments)
        return parts.joined(separator: "\n")
    }
}
