import Foundation

/// The `{{node:…}}` and `{{diagram:…}}` placeholders of the sections and what is wrong with them.
extension ResearchMapReport {
    // MARK: Placeholders

    enum Placeholder: Equatable {
        case node(String)
        case diagram(String)
    }

    /// The placeholders of a section on lines of their own, and a description of every malformed one.
    static func placeholders(in markdown: String) -> (found: [Placeholder], malformed: [String]) {
        var found: [Placeholder] = []
        var malformed: [String] = []
        for line in classify(markdown) where line.kind != .code {
            let trimmed = line.text.trimmingCharacters(in: .whitespaces)
            if line.kind == .placeholder {
                let inner = String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
                if inner.hasPrefix("node:"), isIdentifier(String(inner.dropFirst(5))) {
                    found.append(.node(String(inner.dropFirst(5))))
                } else if inner.hasPrefix("diagram:"), isIdentifier(String(inner.dropFirst(8))) {
                    found.append(.diagram(String(inner.dropFirst(8))))
                } else {
                    malformed.append("{{\(inner)}} is not a placeholder: write {{node:ID}} or {{diagram:dN}} with an id and nothing else")
                }
            } else if trimmed.contains("{{") || trimmed.contains("}}") {
                malformed.append("\"\(cap(trimmed, 60))\" has a placeholder inside a line: a placeholder stands on a line of its own")
            }
        }
        return (found, malformed)
    }

    private static func isIdentifier(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 40 && text.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
    }

    static func placeholderProblems(_ draft: Draft, map: ResearchMap) -> [Problem] {
        let requests = requestProblems(draft.diagrams)
        let scan = scanPlaceholders(draft, map: map)
        return requests.problems + scanProblems(scan) + placementProblems(draft.diagrams, requested: requests.ids, counts: scan.counts)
    }

    /// What is wrong with the diagram requests, and the ids they use.
    private static func requestProblems(_ requested: [Draft.Diagram]) -> (problems: [Problem], ids: Set<String>) {
        var problems: [Problem] = []
        if requested.count > maxDiagrams {
            problems.append(Problem(code: .tooManyDiagrams, message: "\(requested.count) diagrams are requested; ask for at most \(maxDiagrams), only where they really help."))
        }
        var seen = Set<String>()
        for diagram in requested {
            if let why = requestFault(diagram, seen: &seen) {
                problems.append(Problem(code: .badDiagramRequest, message: "Diagram \"\(diagram.id)\": \(why)."))
            }
        }
        return (problems, seen)
    }

    private static func requestFault(_ diagram: Draft.Diagram, seen: inout Set<String>) -> String? {
        if diagram.id.range(of: #"^d\d+$"#, options: .regularExpression) == nil { return "the id must be d1, d2 …" }
        if !seen.insert(diagram.id).inserted { return "the id is used twice" }
        if !diagramKinds.contains(diagram.kind) { return "the kind must be one of \(diagramKinds.joined(separator: ", "))" }
        return diagram.what.isEmpty ? "\"what\" must say what the diagram shows" : nil
    }

    /// What the placeholders of all sections name.
    private struct PlaceholderScan {
        var malformed: [String] = []
        var badNodes: [String] = []
        var strayDiagrams: [String] = []
        /// How often each requested diagram is placed.
        var counts: [String: Int] = [:]

        mutating func add(_ placeholder: Placeholder, map: ResearchMap, requested: Set<String>) {
            switch placeholder {
            case .node(let id):
                if map.node(id).map({ $0.visual.isEmpty }) ?? true { badNodes.append(id) }
            case .diagram(let id):
                if requested.contains(id) { counts[id, default: 0] += 1 } else { strayDiagrams.append(id) }
            }
        }
    }

    private static func scanPlaceholders(_ draft: Draft, map: ResearchMap) -> PlaceholderScan {
        var scan = PlaceholderScan()
        let requested = Set(draft.diagrams.map(\.id))
        for section in draft.sections {
            let found = placeholders(in: section.markdown)
            scan.malformed += found.malformed
            for placeholder in found.found { scan.add(placeholder, map: map, requested: requested) }
        }
        return scan
    }

    private static func scanProblems(_ scan: PlaceholderScan) -> [Problem] {
        var problems: [Problem] = []
        if !scan.malformed.isEmpty {
            problems.append(Problem(code: .badPlaceholder, message: "Malformed placeholders: " + scan.malformed.prefix(5).joined(separator: "; ") + "."))
        }
        if !scan.badNodes.isEmpty {
            problems.append(Problem(code: .badNodePlaceholder, message: "{{node:ID}} is for diagram and image nodes only; these are not: \(Array(Set(scan.badNodes)).sorted().joined(separator: ", ")). Tell their content in prose instead."))
        }
        if !scan.strayDiagrams.isEmpty {
            problems.append(Problem(code: .badDiagramRequest, message: "{{diagram:…}} names diagrams that are not in \"diagrams\": \(Array(Set(scan.strayDiagrams)).sorted().joined(separator: ", ")). Add them to \"diagrams\" or remove the placeholders."))
        }
        return problems
    }

    /// Every requested diagram is placed exactly once.
    private static func placementProblems(_ diagrams: [Draft.Diagram], requested: Set<String>, counts: [String: Int]) -> [Problem] {
        diagrams.filter { requested.contains($0.id) }.compactMap { diagram in
            let count = counts[diagram.id, default: 0]
            if count == 0 {
                return Problem(code: .diagramNotPlaced, message: "Diagram \(diagram.id) is requested but not placed: write {{diagram:\(diagram.id)}} on a line of its own where it belongs, or drop the request.")
            }
            guard count > 1 else { return nil }
            return Problem(code: .diagramPlacedTwice, message: "Diagram \(diagram.id) is placed \(count) times; place it exactly once.")
        }
    }
}
