import Foundation
import NaturalLanguage

/// What the agent is told: the system prompt, the prompts of a new, a map and a changed diagram, and the language of a map diagram.
extension DiagramAI {
    // MARK: - Prompts

    static let system = systemPrompt(grounding: groundedInSource)

    /// Rule 4 for diagrams of a project's code.
    private static let groundedInSource = """
    4. GROUNDED IN THE SOURCE. You have Read, Grep and Glob. Before answering, open the files that \
    define the nodes and confirm each edge with Grep. `source` is the project-relative path of the file \
    that defines the node; `evidence` is 'path:line' where the relation is visible. Never invent a path, \
    a component or a relation; when you are not sure, leave it out. A diagram that is smaller and true \
    beats one that is bigger and guessed.
    """

    /// Rule 4 for a diagram of one node of a research map (REQ-012): the node's own text comes first, the project confirms it.
    private static let groundedInNode = """
    4. GROUNDED IN THE NODE. The node's description and evidence are your main source: draw what they say, \
    nothing they do not support. You have Read, Grep and Glob: use them to confirm what concerns the code of \
    the project. `source` is the project-relative path of the file that defines a node, only when a real file \
    does; leave it empty for a step, rule, decision, person or external system. A path you give must exist. \
    `evidence` is 'path:line' where a relation is visible in the code, or empty. Never invent a path, a \
    component or a relation; when you are not sure, leave it out.
    """

    /// The system prompt of the Draw action of a research map node.
    static let mapSystem = systemPrompt(grounding: groundedInNode, noteLanguage: "in the language the prompt asks for")

    private static func systemPrompt(grounding: String, noteLanguage: String = "in the language of the documents") -> String {
    """
    You draw diagrams that people use to understand a real system. A diagram is useful only when it \
    answers one question and can be trusted. Follow these rules without exception.

    1. ONE QUESTION. Decide what the reader must understand, write it as `question` and the answer \
    as `takeaway`. Everything in the diagram serves that question; anything else is left out.
    2. READABLE SIZE. Use 8 to 20 nodes; never more than \(DiagramSpec.maxNodes). When the system is \
    larger, show the level the question needs: merge details into one representative node, group nodes \
    (at most \(DiagramSpec.maxGroups) groups) and say what you left out in `omitted`. Leaving things out \
    is expected; a hairball with everything is useless.
    3. EVERY EDGE MEANS SOMETHING. Each edge points from the caller, producer or dependent to the \
    callee, consumer or dependency, and carries a verb phrase of at most 4 words ('publishes order', \
    'reads config'). No unlabeled edges. No node without at least one edge.
    \(grounding)
    5. NAMES FROM THE CODE. Labels use the names the code and documents use, 1 to 4 words, no sentences. \
    Put explanation in `note`, one sentence, \(noteLanguage).
    6. KIND IS WHAT IT IS. Pick the node kind that matches what the component does, not what its name \
    contains: \(DiagramSpec.nodeKinds.joined(separator: ", ")).
    7. NO NOISE. Skip tests, logging, generic utilities and configuration unless the question is about them.
    Answer only with the JSON object of the schema.
    """
    }

    static func prompt(kind: DiagramKind, instruction: String, sources: [(path: String, text: String)],
                       root: URL) -> String {
        var text = """
        Draw a "\(kind.title)" diagram of the project at \(root.path). Your tools read that folder.

        What this kind of diagram shows: \(kind.guidance)
        \(instruction.isEmpty ? "" : "\nThe user's instruction (it decides the question): \(instruction)\n")
        """
        if sources.isEmpty {
            text += "\nNo documents were selected: work from the code and its documents in the project folder.\n"
        } else {
            text += "\nStart from these documents (read the code they describe to confirm them):\n"
            var budget = 100_000
            for source in sources {
                let part = String(source.text.prefix(min(40_000, budget)))
                budget -= part.count
                text += "\n--- \(source.path)\(part.count < source.text.count ? " (truncated)" : "") ---\n\(part)\n"
                if budget <= 0 { text += "\n(further documents omitted for length; read them if needed)\n"; break }
            }
        }
        return text
    }

    /// The node of a research map a diagram is drawn from.
    struct MapNode {
        /// The research question of the map.
        var question: String
        /// Titles from the root of the map to the node.
        var path: [String]
        var title: String
        /// The node's description without any diagram it already holds.
        var text: String
        var evidence: [(label: String, text: String, source: String)]
    }

    /// The prompt of the Draw action of a research map node (REQ-012): the question of the map, the path from the root to the
    /// node, the node's own text and evidence, and what this kind of diagram shows.
    static func mapPrompt(kind: DiagramKind, instruction: String, node: MapNode, root: URL) -> String {
        var text = """
        Draw a "\(kind.title)" diagram of what one node of a research map describes. The project is at \(root.path); your tools read that folder.

        What this kind of diagram shows: \(kind.guidance)
        \(instruction.isEmpty ? "" : "\nThe user's instruction (it decides the question): \(instruction)\n")
        The research question of the map: \(node.question)
        The node sits at: \(node.path.joined(separator: " > "))

        THE NODE: \(node.title)
        """
        if !node.text.isEmpty { text += "\n\nDescription:\n\(String(node.text.prefix(8_000)))" }
        text += evidenceSection(node.evidence)
        text += "\n\nThe diagram title is a short name for what is drawn (at most 6 words), not the node's title repeated."
        if let language = mapLanguage(title: node.title, nodeText: node.text, evidence: node.evidence) {
            text += "\nWrite every label, note and the title in \(language.name), the language of the node. Names of files, code and products stay as they are."
        } else {
            text += "\nWrite every label, note and the title in the language of the node's title and description."
        }
        return text
    }

    private static func evidenceSection(_ evidence: [(label: String, text: String, source: String)]) -> String {
        guard !evidence.isEmpty else { return "" }
        var text = "\n\nEvidence:\n"
        for item in evidence.prefix(40) {
            text += "- \(item.label): \(String(item.text.prefix(600)))\(item.source.isEmpty ? "" : " (\(item.source))")\n"
        }
        return text
    }

    // MARK: - Language of a map diagram

    /// The language of one node of a research map: its title, description and evidence together.
    static func mapLanguage(title: String, nodeText: String, evidence: [(label: String, text: String, source: String)]) -> (code: String, name: String)? {
        language(of: ([title, nodeText] + evidence.map(\.text)).joined(separator: "\n"))
    }

    /// The dominant language of a text when the system is sure of it (a map diagram is drawn in the language of its node).
    static func language(of text: String) -> (code: String, name: String)? {
        let sample = String(text.prefix(4_000))
        guard sample.count >= 40 else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample)
        guard let top = recognizer.languageHypotheses(withMaximum: 1).first, top.value >= 0.6 else { return nil }
        let code = top.key.rawValue
        let name = Locale(identifier: "en").localizedString(forLanguageCode: code) ?? code
        return (code, name)
    }

    /// The language the labels, notes and title of a drawn diagram are written in, when it is not the expected one.
    static func languageProblem(_ spec: DiagramSpec, expected code: String?) -> String? {
        guard let code else { return nil }
        let words = ([spec.title, spec.question, spec.takeaway] + spec.nodes.flatMap { [$0.label, $0.note ?? ""] } + spec.edges.map(\.label))
            .filter { !$0.isEmpty }.joined(separator: ". ")
        guard let found = language(of: words), found.code != code else { return nil }
        let wanted = Locale(identifier: "en").localizedString(forLanguageCode: code) ?? code
        return "the title, labels and notes are written in \(found.name) but must be written in \(wanted); rewrite every one of them in \(wanted) and keep the names of files and code"
    }

    // MARK: - Editing

    static func editPrompt(instruction: String, currentMermaid: String) -> String {
        """
        Change this diagram as the instruction says and answer with the COMPLETE updated diagram.

        INSTRUCTION: \(instruction)

        CURRENT DIAGRAM (Mermaid; lines starting with '%% src' and '%% note' carry each node's source file and note, \
        keep them for nodes that stay):
        ```
        \(currentMermaid)
        ```

        Keep every node and edge the instruction does not mention, with its group, source and evidence. \
        Apply the rules of the system prompt to what you add: new nodes and edges are checked in the \
        code, so read the files before you add them.
        """
    }
}
