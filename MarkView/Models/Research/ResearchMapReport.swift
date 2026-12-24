import Foundation

/// The narrative report of a research map (feature mind-map, REQ-013, DEC-014). The model writes the prose; this
/// module does everything that has to be exact, so the result does not depend on which model wrote it:
///
///  - `prompt` gives the model the map (every node id, the evidence and its numbered sources) and the answer format;
///  - `parse` reads the model's JSON answer;
///  - `check` finds what is wrong with it (a node not covered, a citation or a path or a link that is not in the map, a
///    node-by-node list instead of a story, a broken placeholder, HTML) and `repairPrompt` turns that into the next
///    request (the job allows two repair rounds);
///  - `assemble` expands the placeholders (the map's own diagrams and images, new diagrams the Graph Creator's
///    generator made), builds the Sources list from the evidence of the map and returns the final Markdown.
///
/// Pure (Foundation and ResearchMapDocument), so `tools/tests` can compile it alone.
enum ResearchMapReport {
    // MARK: Limits

    /// At most this many new diagrams can be requested for one report.
    static let maxDiagrams = 8
    static let minSections = 3
    /// The diagram kinds a request may name; they are the raw values of `DiagramKind` (DiagramAI.swift).
    static let diagramKinds = ["sequence", "flowchart", "dataflow", "architecture", "er", "deployment", "pipeline"]
    /// Lists must not carry more than this share of the prose (by characters), once they are longer than `listCharsFloor`.
    static let maxListShare = 0.5
    static let listCharsFloor = 300
    /// A map of at least `outlineMinHeadings` nodes is a node-by-node outline when the report has at least
    /// `max(outlineMinHeadings, outlineHeadingRatio × nodes)` headings (sections and the headings inside them).
    static let outlineMinHeadings = 7
    static let outlineHeadingRatio = 0.6
    /// A section with less prose than this is thin; more than `max(1, sections / 4)` thin sections is a list in disguise.
    static let thinSectionChars = 100
    /// The prose of the whole report is at least `min(proseCharsCap, proseCharsPerNode × nodes)` characters.
    static let proseCharsPerNode = 40
    static let proseCharsCap = 4000
    /// Longest description and evidence text given to the model.
    static let descriptionCap = 1200
    static let evidenceCap = 300
    static let maxListedIDs = 40

    // MARK: Types

    /// One numbered source of the report: a web address, or a project file (all the evidence that cites one of its lines).
    struct Source: Equatable {
        var number: Int
        /// A web address, or a project path without its `:line` suffix.
        var location: String
        var isWeb: Bool
        /// The lines or ranges the evidence names (`61`, `10-20`), ascending and without repeats.
        var lines: [String]
        /// The label of each piece of evidence that cites this source, in map order.
        var labels: [ResearchMap.Label]
    }

    struct Draft: Equatable {
        struct Section: Equatable {
            var heading: String
            var markdown: String
            /// The ids of the nodes the section accounts for.
            var covers: [String]
        }
        struct Diagram: Equatable {
            /// `d1`, `d2` …; placed in a section with `{{diagram:d1}}`.
            var id: String
            /// One of `diagramKinds`.
            var kind: String
            /// What the diagram must show; the generator's prompt.
            var what: String
        }
        var title: String
        var sections: [Section]
        var diagrams: [Diagram]
        /// The heading of the Sources list in the report's language (empty: "Sources").
        var sourcesHeading = ""
    }

    enum Failure: Error, Equatable {
        /// No JSON object with a `sections` list was found in the answer.
        case noJSON
        /// A JSON object was found, but a part of it has the wrong shape.
        case malformed(String)

        var message: String {
            switch self {
            case .noJSON: return "The answer contained no JSON object with a \"sections\" list."
            case .malformed(let why): return "The JSON answer has the wrong shape: \(why)"
            }
        }
    }

    struct Problem: Equatable {
        enum Code: String {
            case structure, missingNodes, unknownNodes, badCitation, badPlaceholder, badNodePlaceholder
            case badDiagramRequest, tooManyDiagrams, diagramNotPlaced, diagramPlacedTwice
            case nodeList, headingPerNode, thinProse, tooShort
            case unsafe, invented, rawDiagram, rawImage
        }
        var code: Code
        /// Written for the model: says what is wrong and what to do.
        var message: String
    }

    struct Assembled: Equatable {
        var markdown: String
        /// Requested diagrams that were not supplied (the generator failed) or that failed the safety scan: left out.
        var droppedDiagrams: [String]
        /// Visual nodes of the map whose diagram or image could not be read from their description: left out.
        var emptyVisuals: [String]
    }

    // MARK: Sources

    /// The numbered sources of the map: the distinct web addresses and project files its evidence cites, numbered in
    /// map order. Citations in the report (`[3]`) refer to these numbers.
    static func sources(of map: ResearchMap) -> [Source] {
        var list: [Source] = []
        var index: [String: Int] = [:]
        for node in map.nodes {
            for item in node.evidence {
                let parts = splitSource(item.source)
                guard !parts.location.isEmpty else { continue }
                let at: Int
                if let known = index[parts.location] {
                    at = known
                } else {
                    at = list.count
                    index[parts.location] = at
                    list.append(Source(number: at + 1, location: parts.location, isWeb: parts.isWeb, lines: [], labels: []))
                }
                if let line = parts.lines, !list[at].lines.contains(line) { list[at].lines.append(line) }
                list[at].labels.append(item.label)
            }
        }
        for i in list.indices {
            // Lines read in ascending order, however the evidence is spread over the map.
            list[i].lines.sort { (Int($0.prefix { $0.isNumber }) ?? 0) < (Int($1.prefix { $0.isNumber }) ?? 0) }
        }
        return list
    }

    /// A source as the evidence stores it: a web address, or `path`, `path:61`, `path:10-20`.
    static func splitSource(_ source: String) -> (location: String, lines: String?, isWeb: Bool) {
        let text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("http://") || text.lowercased().hasPrefix("https://") { return (text, nil, true) }
        if let range = text.range(of: #":\d+(-\d+)?$"#, options: .regularExpression) {
            return (String(text[..<range.lowerBound]), String(text[text.index(after: range.lowerBound)...]), false)
        }
        return (text, nil, false)
    }
}
