import Combine
import Foundation
import MarkViewCore

/// The Living view's data: the map of the stored source index, and what a word or a question is connected with in it.
@MainActor
final class LivingMapStore: ObservableObject {
    /// What the page receives: `{"map": ...}` or `{"error": "..."}`.
    @Published private(set) var payload: String?
    /// What the page receives for a search: `{"query": ..., "found": ...}` or `{"query": ..., "error": "..."}`.
    @Published private(set) var found: String?
    private var task: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var map: (root: URL, scope: String, value: LivingMap)?

    func build(root: URL, scope: String) {
        task?.cancel()
        task = Task {
            let built = await Task.detached(priority: .userInitiated) { Self.make(root: root, scope: scope) }.value
            guard !Task.isCancelled else { return }
            if let value = built.map { map = (root, scope, value) }
            payload = Self.json(built)
        }
    }

    /// `ask`: the query is a question, and the assistant turns it into the words to look for.
    func search(_ query: String, ask: Bool, root: URL, scope: String) {
        searchTask?.cancel()
        searchTask = Task {
            let value: LivingMap
            if let map, map.root == root, map.scope == scope {
                value = map.value
            } else {
                let built = await Task.detached(priority: .userInitiated) { Self.make(root: root, scope: scope) }.value
                guard let made = built.map else { return answer(query, Answer(error: built.error)) }
                value = made
                map = (root, scope, made)
            }
            var terms = LivingSearch.terms(query)
            var note: String?
            if ask {
                do {
                    let asked = try await LivingQuestion.operation().execute(LivingQuestion.request(query, map: value, project: root)).output
                    terms = asked.terms
                    note = asked.explanation
                } catch {
                    if !Task.isCancelled { answer(query, Answer(error: error.localizedDescription)) }
                    return
                }
            }
            let words = terms
            let result = await Task.detached(priority: .userInitiated) {
                LivingSearch.find(words, in: value) { Self.lines(root, $0) }
            }.value
            if !Task.isCancelled { answer(query, Answer(found: result, note: note)) }
        }
    }

    private struct Answer: Encodable {
        var query = ""
        var found: LivingSearch?
        var note: String?
        var error: String?
    }

    private func answer(_ query: String, _ value: Answer) {
        var value = value
        value.query = query
        found = Self.json(value)
    }

    private struct Built: Encodable {
        var map: LivingMap?
        var error: String?
    }

    private nonisolated static func json(_ value: some Encodable) -> String {
        String(decoding: (try? JSONEncoder().encode(value)) ?? Data(), as: UTF8.self)
    }

    private nonisolated static func lines(_ root: URL, _ path: String) -> [String] {
        (try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8))?
            .split(separator: "\n", omittingEmptySubsequences: false).map(String.init) ?? []
    }

    private nonisolated static func make(root: URL, scope: String) -> Built {
        do {
            guard let index = try SourceCodeIndex.stored(root: root, scope: "xray") else {
                return Built(error: "The code is not indexed yet. Press Rescan in the Code view, then Rescan here.")
            }
            var map = LivingMap.make(index) { path in
                (scope.isEmpty || path.hasPrefix(scope + "/")) && !OrganismAnatomyAnalyzer.isNoisePath(path)
            }
            map.classify(index) { path in
                (try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)) ?? ""
            }
            return Built(map: map)
        } catch {
            return Built(error: error.localizedDescription)
        }
    }
}

/// A question about the program, turned into the words its code would use.
enum LivingQuestion {
    struct Terms: Sendable {
        let terms: [String]
        let explanation: String
    }

    struct Unreadable: LocalizedError {
        var errorDescription: String? { "The assistant gave no words to look for." }
    }

    static func request(_ question: String, map: LivingMap, project: URL) -> CLICompletion.Request {
        var names = ""
        for name in map.units.map(\.name) + map.files.map({ ($0 as NSString).lastPathComponent }) {
            if names.count + name.count > 14_000 { break }
            names += name + " "
        }
        let schema: [String: Any] = [
            "type": "object", "required": ["terms", "explanation"], "additionalProperties": false,
            "properties": ["terms": ["type": "array", "items": ["type": "string"]], "explanation": ["type": "string"]],
        ]
        var request = CLICompletion.Request(
            project: project,
            prompt: "Question about this program:\n\(question)\n\nNames found in its code:\n\(names)",
            systemPrompt: """
            You help find the code a question is about. Answer with `terms`: 3 to 15 substrings to search for, case \
            insensitive, in function names, class names, file names and source lines. Take them from the names listed \
            where possible, add the words the code would use for the same thing (including protocol, vendor and product \
            names), and never use a word so general that it matches most code. `explanation`: one or two sentences, in \
            the language of the question, on what the terms cover.
            """,
            jsonSchema: schema)
        request.model = request.xrayModel
        request.effort = "low"
        request.timeout = 180
        return request
    }

    static func operation() -> AIOperation<CLICompletion.Request, Terms> {
        AIOperation(name: "living-question", maxRepairAttempts: 1, buildRequest: { $0 }, parse: { _, result, _ in
            let object = result.structured as? [String: Any]
            let terms = LivingSearch.terms((object?["terms"] as? [String] ?? []).joined(separator: " "))
            guard !terms.isEmpty else { throw Unreadable() }
            return Terms(terms: terms, explanation: object?["explanation"] as? String ?? "")
        })
    }
}
