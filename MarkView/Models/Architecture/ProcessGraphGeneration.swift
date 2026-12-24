import Foundation
import MarkViewCore

/// One request to the assistant for the process graph behind a question, with one repair round when the answer
/// cannot be read or has no source evidence.
@MainActor
struct ProcessGraphGeneration {
    let question: String
    let domain: ProcessDomain
    let language: String
    let root: URL
    let db: SemanticDatabase?
    let host: ArchitectureHost

    func produce() async throws -> (ProcessGraph, ProcessGraphSource.Inspection) {
        let base = ProcessGraphPrompt.prompt(question: question, inventory: domain.fileInventory, language: ProcessDomain.languageLine(language))
            + "\n" + domain.instructions
        var prompt = base
        for attempt in 0...1 {
            let object = try await answer(to: prompt)
            try Task.checkCancellation()
            do {
                return try await checked(object)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                guard attempt == 0 else { throw error }
                let previous = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
                prompt = base + "\nRepair the previous answer. Keep supported node ids and relations.\n"
                    + error.localizedDescription + "\nPrevious JSON:\n" + String(String(decoding: previous, as: UTF8.self).prefix(120_000))
            }
        }
        throw ProcessGraphSource.Failure(message: "No usable process graph was returned.")
    }

    private func answer(to prompt: String) async throws -> [String: Any] {
        var request = CLICompletion.Request(project: host.project ?? root, prompt: prompt,
            systemPrompt: "Read the source without modifying it. Return only the requested process graph JSON.",
            jsonSchema: ProcessGraphPrompt.schema, readableFolder: root)
        request.label = "process-graph"
        request.subagents = false
        request.timeout = 900
        return try await host.assistantCall(request, root: root, db: db, call: 0, fresh: true)
    }

    /// The answer as a graph whose evidence is inside the scope and readable.
    private func checked(_ object: [String: Any]) async throws -> (ProcessGraph, ProcessGraphSource.Inspection) {
        let data = try JSONSerialization.data(withJSONObject: object)
        var graph = try JSONDecoder().decode(ProcessGraph.self, from: data)
        graph.question = question
        let candidate = graph, domain = self.domain, root = self.root
        let inspection = try await ProcessGraphSource.offMain {
            guard candidate.nodes.flatMap(\.sources).contains(where: domain.containsEntry) else {
                throw ProcessGraphSource.Failure(message: "The process has no source evidence inside this block.")
            }
            return try ProcessGraphSource.inspect(candidate, root: root, allowedPaths: domain.paths)
        }
        return (graph, inspection)
    }
}
