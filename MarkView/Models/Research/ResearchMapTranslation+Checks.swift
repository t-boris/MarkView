import Foundation

/// What is wrong with an answer, and what to ask for again.
extension ResearchMapTranslation {

    // MARK: - Checks

    struct Problem: Equatable, Sendable {
        enum Severity: Sendable { case error, warning }
        /// The node id, or empty for the map.
        var node: String
        /// missing, unknown, duplicate, title, tags, evidence, description, address, code, fences, diagram, untranslated.
        var code: String
        var severity: Severity
        var message: String
    }

    /// What is worth asking the model again: an `.error` (the node's translation is unusable) and a `diagram`
    /// (usable except for the Mermaid structure; if it stays wrong the original blocks are kept). Warnings only report.
    static func repairable(_ problems: [Problem]) -> [Problem] {
        problems.filter { $0.severity == .error || $0.code == "diagram" }
    }

    /// The node ids to ask for again, in order.
    static func repairIds(_ problems: [Problem]) -> [String] {
        var seen = Set<String>(), result: [String] = []
        for problem in repairable(problems) where !problem.node.isEmpty && seen.insert(problem.node).inserted { result.append(problem.node) }
        return result
    }

    /// What to add to the request when the answer is asked for again (for the nodes of `repairIds`).
    static func repairPrompt(problems: [Problem]) -> String {
        let items = repairable(problems).map { "- \($0.node.isEmpty ? "map" : $0.node): \($0.message)" }
        return """


        Your previous answer had these problems; fix every one. Answer with the JSON object of the same format \
        that contains ONLY the nodes listed here (ids: \(repairIds(problems).joined(separator: ", "))), each one complete:
        \(items.prefix(30).joined(separator: "\n"))
        """
    }

    /// Checks the answer for the nodes `ids` against the map as it is (before `apply`).
    static func check(answer: Answer, map: ResearchMap, ids: [String]) -> [Problem] {
        var problems: [Problem] = []
        let wanted = Set(ids)
        var seen = Set<String>()
        for node in answer.nodes {
            if !wanted.contains(node.id) || map.node(node.id) == nil {
                problems.append(Problem(node: node.id, code: "unknown", severity: .warning, message: "`\(node.id)` is not a node you were given; it is ignored"))
            } else if !seen.insert(node.id).inserted {
                problems.append(Problem(node: node.id, code: "duplicate", severity: .warning, message: "`\(node.id)` is answered twice; the first answer is used"))
            }
        }
        // One node after the other in the order asked, so that a repair asks for them in map order.
        for id in ids {
            guard let original = map.node(id) else { continue }
            if let node = answer.nodes.first(where: { $0.id == id }) {
                problems += check(node, against: original)
            } else {
                problems.append(Problem(node: id, code: "missing", severity: .error, message: "there is no entry for this node; translate it"))
            }
        }
        return problems
    }

    private static func check(_ node: Answer.Node, against original: ResearchMap.Node) -> [Problem] {
        // Addresses, code and diagrams are compared as the description would be stored.
        let description = ResearchMap.clean(description: node.description)
        var problems = titleProblems(node, against: original)
            + tagProblems(node, against: original)
            + evidenceProblems(node, against: original)
            + descriptionProblems(description, against: original)
        guard !original.description.isEmpty || !original.evidence.isEmpty else { return problems }
        let translatedEvidence = node.evidence.count == original.evidence.count ? node.evidence : []
        if !translatedEvidence.isEmpty || original.evidence.isEmpty {
            problems += preservationProblems(description: description, evidence: translatedEvidence, against: original)
        }
        if !original.description.isEmpty && !description.isEmpty {
            problems += markdownProblems(description, against: original)
        }
        problems += untranslatedEvidenceProblems(translatedEvidence, against: original)
        return problems
    }

    private static func error(_ original: ResearchMap.Node, _ code: String, _ message: String) -> Problem {
        Problem(node: original.id, code: code, severity: .error, message: message)
    }

    private static func warning(_ original: ResearchMap.Node, _ code: String, _ message: String) -> Problem {
        Problem(node: original.id, code: code, severity: .warning, message: message)
    }

    private static func titleProblems(_ node: Answer.Node, against original: ResearchMap.Node) -> [Problem] {
        let title = squeeze(node.title)
        if title.isEmpty { return [error(original, "title", "the title is empty")] }
        guard title.count > ResearchMap.titleLimit else { return [] }
        return [error(original, "title", "the title has \(title.count) characters; at most \(ResearchMap.titleLimit)")]
    }

    private static func tagProblems(_ node: Answer.Node, against original: ResearchMap.Node) -> [Problem] {
        guard !original.tags.isEmpty && ResearchMap.clean(tags: node.tags).isEmpty else { return [] }
        return [error(original, "tags", "the node has tags (\(original.tags.joined(separator: ", "))); translate them")]
    }

    private static func evidenceProblems(_ node: Answer.Node, against original: ResearchMap.Node) -> [Problem] {
        if node.evidence.count != original.evidence.count {
            return [error(original, "evidence",
                          "expected \(original.evidence.count) evidence text(s), got \(node.evidence.count); one translated text per evidence item, in order")]
        }
        guard zip(original.evidence, node.evidence).contains(where: { !$0.text.isEmpty && squeeze($1).isEmpty }) else { return [] }
        return [error(original, "evidence", "an evidence text is empty")]
    }

    private static func descriptionProblems(_ description: String, against original: ResearchMap.Node) -> [Problem] {
        var problems: [Problem] = []
        if description.count > ResearchMap.descriptionLimit { problems.append(error(original, "description", "the description is too long")) }
        if !original.description.isEmpty && description.isEmpty {
            problems.append(error(original, "description", "the description is empty; translate it"))
        }
        return problems
    }

    /// Addresses and inline code must come back as they were.
    private static func preservationProblems(description: String, evidence: [String], against original: ResearchMap.Node) -> [Problem] {
        var problems: [Problem] = []
        let before = [original.description] + original.evidence.map(\.text)
        let after = [description] + evidence
        if addresses(in: before) != addresses(in: after) {
            problems.append(error(original, "address",
                                  "a web address, link target or image address was changed or lost; keep every address exactly as it is"))
        }
        if inlineCode(in: before) != inlineCode(in: after) {
            problems.append(error(original, "code", "text in `inline code` was changed or lost; keep it exactly as it is"))
        }
        return problems
    }

    /// Code blocks and Mermaid blocks of the description, and whether its prose was translated at all.
    private static func markdownProblems(_ description: String, against original: ResearchMap.Node) -> [Problem] {
        var problems: [Problem] = []
        if codeBlocks(in: original.description) != codeBlocks(in: description) {
            problems.append(error(original, "code", "a fenced code block was changed or lost; keep it exactly as it is"))
        }
        problems += diagramProblems(description, against: original)
        if prose(of: original.description) == prose(of: description), prose(of: original.description).count > 40 {
            problems.append(warning(original, "untranslated", "the description looks untranslated"))
        }
        return problems
    }

    private static func diagramProblems(_ description: String, against original: ResearchMap.Node) -> [Problem] {
        let before = mermaidBlocks(in: original.description), after = mermaidBlocks(in: description)
        guard before.count == after.count else {
            return [error(original, "fences",
                          "the description has \(before.count) mermaid block(s); the answer has \(after.count). Keep every block")]
        }
        return zip(before, after).enumerated()
            .filter { skeleton(ofMermaid: $0.element.0.source) != skeleton(ofMermaid: $0.element.1.source) }
            .map { warning(original, "diagram",
                           "mermaid block \($0.offset + 1) changed its structure; keep every line, id and arrow and translate only the label text") }
    }

    private static func untranslatedEvidenceProblems(_ evidence: [String], against original: ResearchMap.Node) -> [Problem] {
        zip(original.evidence, evidence).enumerated()
            .filter { $0.element.0.text == $0.element.1 && $0.element.0.text.count > 40 }
            .map { warning(original, "untranslated", "evidence \($0.offset + 1) looks untranslated") }
    }

    /// One line, single spaces, trimmed: how a title or an evidence text is stored.
    static func squeeze(_ text: String) -> String {
        text.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
            .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
    }
}
