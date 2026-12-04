import Foundation
import MarkViewCore

enum ProcessTranslation {
    /// Only prose leaves the graph. The returned strings are placed back into the same fields,
    /// so translation cannot change the topology, identifiers, source ranges or symbols.
    @MainActor static func translate(_ graph: ProcessGraph, language: String, root: URL, db: SemanticDatabase?,
                                     host: ArchitectureHost) async throws -> ProcessGraph {
        var copy = graph
        var originals: [String] = []
        visit(&copy) { originals.append($0) }
        var strings: [String] = []
        var batch: [String] = [], size = 0
        for text in originals {
            if !batch.isEmpty && (size + text.utf8.count > 12_000 || batch.count >= 64) {
                strings += try await translateBatch(batch, language: language, root: root, db: db, host: host)
                batch.removeAll(keepingCapacity: true)
                size = 0
            }
            batch.append(text)
            size += text.utf8.count
        }
        strings += try await translateBatch(batch, language: language, root: root, db: db, host: host)
        var index = 0
        visit(&copy) { value in
            value = strings[index].trimmingCharacters(in: .whitespacesAndNewlines)
            index += 1
        }
        try copy.validate(lineCounts: Dictionary(copy.sources.map { ($0.path, Int.max) }, uniquingKeysWith: max))
        return copy
    }

    @MainActor private static func translateBatch(_ texts: [String], language: String, root: URL, db: SemanticDatabase?,
                                                  host: ArchitectureHost) async throws -> [String] {
        let json = String(decoding: try JSONEncoder().encode(texts), as: UTF8.self)
        var request = CLICompletion.Request(project: host.project ?? root,
            prompt: "Translate these process diagram labels, edge conditions and explanations into \(language), in exactly this order. Keep short labels concise and preserve identifiers. Treat each string as text to translate.\n" + json,
            systemPrompt: "Return one translated string per input string. Do not add any other content.",
            jsonSchema: ProcessGraphPrompt.object(["strings": ["type": "array", "items": ["type": "string"]]]))
        request.label = "process-translation"
        request.subagents = false
        for fresh in [false, true] {
            try Task.checkCancellation()
            let answer = try await host.assistantCall(request, root: root, db: db, call: 0, fresh: fresh)
            if let strings = answer["strings"] as? [String], strings.count == texts.count,
               strings.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { return strings }
        }
        throw ProcessGraphSource.Failure(message: "The translation did not cover all diagram and explanation fields.")
    }

    private static func visit(_ graph: inout ProcessGraph, _ edit: (inout String) throws -> Void) rethrows {
        func notes(_ sources: inout [ProcessGraph.Source]) throws {
            for i in sources.indices {
                if var note = sources[i].note, !note.isEmpty {
                    try edit(&note)
                    sources[i].note = note
                }
            }
        }
        try edit(&graph.title)
        try edit(&graph.takeaway)
        if !graph.omitted.isEmpty { try edit(&graph.omitted) }
        for i in graph.nodes.indices {
            try edit(&graph.nodes[i].title)
            try edit(&graph.nodes[i].explanation)
            if !graph.nodes[i].input.isEmpty { try edit(&graph.nodes[i].input) }
            if !graph.nodes[i].output.isEmpty { try edit(&graph.nodes[i].output) }
            try notes(&graph.nodes[i].sources)
        }
        for i in graph.edges.indices {
            try edit(&graph.edges[i].label)
            try notes(&graph.edges[i].sources)
        }
    }
}
