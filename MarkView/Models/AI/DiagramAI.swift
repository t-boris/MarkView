import Foundation
import os
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// AI diagram generation that runs inside a headless agent (`CLICompletion`) instead of pasting a
/// prompt into the interactive terminal. The agent reads the project with its own tools and answers
/// with a graph as JSON; this file validates that graph against the project, repairs it when it is
/// not usable, and writes it as a strict Mermaid subset that the editor lays out with ELK.
///
/// What makes a diagram useful, and so what the prompt and the validator enforce:
/// - it answers ONE question, stated in `question` and `takeaway`;
/// - it is small enough to read (a node budget); what was left out is said in `omitted`;
/// - every edge says what happens (a verb) and where it can be seen (`evidence`);
/// - every node points at the file that defines it, and a path that does not exist is rejected.
enum DiagramKind: String, CaseIterable {
    case architecture, dataflow, pipeline, sequence, er, deployment, flowchart, codemap, custom

    var title: String {
        switch self {
        case .architecture: return "System Architecture"
        case .dataflow: return "Data Flow"
        case .pipeline: return "Data Pipeline"
        case .sequence: return "Sequence Diagram"
        case .er: return "Entity-Relationship"
        case .deployment: return "Deployment"
        case .flowchart: return "Flowchart"
        case .codemap: return "Code Structure Map"
        case .custom: return "Custom"
        }
    }

    /// What the diagram of this kind must show; part of the agent's prompt.
    var guidance: String {
        switch self {
        case .architecture:
            return "A component diagram: the main parts of the system (services, modules, stores, external systems) and how they depend on or call each other. Group nodes by layer or domain; keep external systems in their own group. Direction: top to bottom, entry points first."
        case .dataflow:
            return "Where data comes from, how it is transformed and where it ends up. Nodes are sources, processing steps and stores; every edge names the data that moves (for example 'orders', 'auth token'). Direction: left to right."
        case .pipeline:
            return "The ordered stages data or work passes through. Nodes are stages in order; every edge names what is handed to the next stage. Branches only where the code really branches. Direction: left to right."
        case .sequence:
            return "The interactions of one scenario between components, in time order. Nodes are the participants (kind 'actor' for people or external callers); edges are the calls, and every edge label starts with its step number ('1. validate token', '2. load user'). Direction: left to right."
        case .er:
            return "The data model: entities (kind 'data') and their relationships. Edge labels state the relationship and cardinality ('has many', 'belongs to 1'). Include the key fields of an entity in its note. Direction: left to right."
        case .deployment:
            return "The runtime infrastructure: processes, servers, containers, databases and the services running on them, with the protocol or purpose on each link. Group by environment or host. Direction: top to bottom."
        case .flowchart:
            return "A process: actions and decisions (kind 'decision' for a branch). Edge labels on a branch state the condition ('yes', 'token expired'). Direction: top to bottom."
        case .codemap:
            return "The structure of the code base: its main modules or folders grouped by layer (entry points, application, domain, data, infrastructure), connected by the real import or call dependencies found in the code. One node per module or folder, never per file."
        case .custom:
            return "Whatever the instruction below asks for. Choose the direction that reads best."
        }
    }

    var defaultName: String { rawValue == "codemap" ? "code-structure-map" : "graph-\(rawValue)" }
}

/// A diagram as the agent describes it.
struct DiagramSpec: Codable, Equatable {
    struct Node: Codable, Equatable {
        var id: String
        var label: String
        var kind: String
        var group: String?
        /// Project-relative file that defines this node, optionally with ":line".
        var source: String?
        var note: String?
    }
    struct Edge: Codable, Equatable {
        var from: String
        var to: String
        var label: String
        /// Where the relation can be seen: "path/File.swift:42".
        var evidence: String?
    }
    var title: String
    /// The single question this diagram answers.
    var question: String
    /// What the reader should take away, one sentence.
    var takeaway: String
    /// "LR" or "TB".
    var direction: String
    var nodes: [Node]
    var edges: [Edge]
    /// What was left out to stay readable, and why. Empty when nothing was.
    var omitted: String?

    static let nodeKinds = ["service", "database", "api", "queue", "cache", "gateway", "worker", "ui",
                            "library", "external", "process", "data", "decision", "actor", "config"]
    static let maxNodes = 25
    static let maxGroups = 6
}

enum DiagramAI {
    // MARK: - Schema

    static var schema: [String: Any] {
        func str(_ description: String) -> [String: Any] { ["type": "string", "description": description] }
        return [
            "type": "object",
            "additionalProperties": false,
            "required": ["title", "question", "takeaway", "direction", "nodes", "edges", "omitted"],
            "properties": [
                "title": str("Short title of the diagram."),
                "question": str("The one question this diagram answers."),
                "takeaway": str("What the reader should take away, one sentence."),
                "direction": ["type": "string", "enum": ["LR", "TB"]],
                "nodes": [
                    "type": "array",
                    "items": [
                        "type": "object",
                        "additionalProperties": false,
                        "required": ["id", "label", "kind", "group", "source", "note"],
                        "properties": [
                            "id": str("Unique, letters, digits and underscore only."),
                            "label": str("Name as it appears in the code or documents, 1-4 words."),
                            "kind": ["type": "string", "enum": DiagramSpec.nodeKinds],
                            "group": str("Layer or domain this node belongs to; empty when ungrouped."),
                            "source": str("Project-relative path of the file that defines this node, optionally ':line'; empty only for people and external systems."),
                            "note": str("One sentence: what it is responsible for."),
                        ],
                    ],
                ],
                "edges": [
                    "type": "array",
                    "items": [
                        "type": "object",
                        "additionalProperties": false,
                        "required": ["from", "to", "label", "evidence"],
                        "properties": [
                            "from": str("Id of the calling, producing or depending node."),
                            "to": str("Id of the called, consuming or depended-on node."),
                            "label": str("A verb phrase of at most 4 words: what happens on this link."),
                            "evidence": str("'path/File.ext:line' where this relation is visible; empty only when the source is a document."),
                        ],
                    ],
                ],
                "omitted": str("What was left out to stay readable and why; empty when nothing was."),
            ],
        ]
    }

    // MARK: - Run

    enum Failure: LocalizedError {
        case unusable([String])
        var errorDescription: String? {
            switch self {
            case .unusable(let problems):
                return "The assistant's diagram was not usable: " + problems.prefix(3).joined(separator: "; ")
            }
        }
    }

    /// What is to be drawn and what the drawing must satisfy.
    struct Order {
        var prompt: String
        var root: URL
        /// The label of the call in the AI call log.
        var label: String
        var system: String = DiagramAI.system
        var expectedLanguage: String? = nil
        var maxNodes: Int? = nil
    }

    /// Which assistant draws.
    struct Agent {
        /// nil: the project of the order's root.
        var project: URL? = nil
        var model: String? = nil
        /// false: the agent reads the project itself (`CLICompletion.Request.subagents`).
        var subagents = true
    }

    /// Who hears about the run.
    struct Observers {
        let onStage: @Sendable (String) -> Void
        /// Every completed run, rejected ones included.
        let record: @Sendable (CLICompletion.Result) -> Void
    }

    /// Asks the agent for a diagram, validates it against the project and, when it has problems,
    /// asks again with the problems listed (twice at most). Returns the checked diagram.
    static func generate(_ order: Order, agent: Agent = Agent(), observers: Observers,
                         runner: @escaping AIOperation<String, DiagramSpec>.Runner = AIAssistantRunner.run) async throws -> DiagramSpec {
        let operation = AIOperation<String, DiagramSpec>(
            name: order.label,
            maxRepairAttempts: 2,
            buildRequest: { request($0, label: order.label, order: order, agent: agent) },
            parse: { _, result, attempt in try accept(result, order: order, attempt: attempt) },
            onResult: { observers.record($0) })
            .repairing { context in
                observers.onStage("Fixing the diagram (attempt \(context.attempt.number + 1))")
                return request(repairPrompt(order.prompt, result: context.result, error: context.error),
                               label: "\(order.label):repair\(context.attempt.number)", order: order, agent: agent)
            }
            .running(on: runner)
        observers.onStage("Starting")
        return try await operation.execute(order.prompt, onDelta: { _ in observers.onStage("Writing the diagram") }, onActivity: { activity in
            if let stage = stage(for: activity) { observers.onStage(stage) }
        }).output
    }

    private static func request(_ prompt: String, label: String, order: Order, agent: Agent) -> CLICompletion.Request {
        CLICompletion.Request(project: agent.project ?? order.root, prompt: prompt, systemPrompt: order.system,
                              jsonSchema: schema, readableFolder: order.root).with {
            $0.model = agent.model
            $0.subagents = agent.subagents
            $0.effort = "medium"
            $0.timeout = 600
            $0.label = label
        }
    }

    /// The checked diagram of an answer; throws what the agent has to fix.
    private static func accept(_ result: CLICompletion.Result, order: Order, attempt: AIAttempt) throws -> DiagramSpec {
        guard let spec = decode(result) else { throw Failure.unusable(["the answer was not a diagram in the required JSON format"]) }
        var (checked, structural) = validate(spec, root: order.root)
        // A diagram printed on a page next to its text: more nodes than fit shrink the text until it cannot be read.
        if let maxNodes = order.maxNodes, checked.nodes.count > maxNodes {
            structural.append("the diagram has \(checked.nodes.count) nodes but a page holds at most \(maxNodes): merge details into one representative node or leave them out, and say what you left out in `omitted`")
        }
        // A wrong language is asked to be fixed twice; the last round accepts it (a label made of code names can look foreign).
        let wrongLanguage = structural.isEmpty ? languageProblem(checked, expected: order.expectedLanguage) : nil
        if structural.isEmpty && (wrongLanguage == nil || attempt.isLast) { return checked }
        throw Failure.unusable(structural + (wrongLanguage.map { [$0] } ?? []))
    }

    private static func repairPrompt(_ prompt: String, result: CLICompletion.Result, error: Error) -> String {
        guard let spec = decode(result) else {
            return prompt + "\n\nYour previous answer was not the required JSON object. Answer with the JSON object only."
        }
        var problems: [String] = []
        if case Failure.unusable(let found)? = error as? Failure { problems = found }
        return prompt + """


        Your previous diagram had these problems; fix every one and answer with the complete corrected diagram:
        \(problems.prefix(20).map { "- \($0)" }.joined(separator: "\n"))

        Previous diagram:
        \(encoded(spec))
        """
    }

    /// The diagram as JSON for a repair prompt; empty when it cannot be written, and the prompt then lists the problems only.
    private static func encoded(_ spec: DiagramSpec) -> String {
        do {
            return String(decoding: try JSONEncoder().encode(spec), as: UTF8.self)
        } catch {
            AppLog.app.error("[DiagramAI] cannot encode the previous diagram: \(error.localizedDescription, privacy: .public)")
            return ""
        }
    }

    private static func stage(for activity: CLICompletion.Activity) -> String? {
        switch activity {
        case .read: return "Reading project files"
        case .search: return "Checking relations in the code"
        case .run: return "Inspecting the project"
        case .thinking: return "Thinking"
        case .writing, .answerDelta: return "Writing the diagram"
        default: return nil
        }
    }

    private static func decode(_ result: CLICompletion.Result) -> DiagramSpec? {
        let decoder = JSONDecoder()
        if let object = result.structured, JSONSerialization.isValidJSONObject(object),
           let data = try? JSONSerialization.data(withJSONObject: object),
           let spec = try? decoder.decode(DiagramSpec.self, from: data) { return spec }
        // Plain text answer: the outermost JSON object in it.
        let text = result.text
        if let open = text.firstIndex(of: "{"), let close = text.lastIndex(of: "}"), open < close,
           let spec = try? decoder.decode(DiagramSpec.self, from: Data(text[open...close].utf8)) { return spec }
        return nil
    }
}
