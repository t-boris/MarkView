import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

enum ProcessGraphWebFixture {
    private static let names = ["Intake", "Identity", "Context", "Input", "Access", "Plan", "Admission", "Dispatch",
                                "Quarantine", "Reject", "Code task", "Data task", "Assemble", "Response"]
    private static let childCounts = [4, 4, 4, 5, 5, 5, 4, 5, 3, 2, 4, 4, 4, 3]
    private static let first = ProcessGraph.Source(path: "flow.py", line: 2, endLine: 4, note: "The operation performed by this excerpt.")
    private static let second = ProcessGraph.Source(path: "rules.py", line: 10, endLine: 12, note: "The rule that guards this operation.")

    /// The fixture's nodes and edges; an edge's id is its place in the order they were connected.
    private struct Process {
        var nodes: [ProcessGraph.Node]
        var edges: [ProcessGraph.Edge] = []

        mutating func connect(_ from: String, _ to: String, _ kind: ProcessGraph.Edge.Kind = .next, _ label: String = "Pass result") {
            edges.append(.init(id: "e" + String(edges.count), ends: .init(from: from, to: to), kind: kind, label: label, sources: [first]))
        }
    }

    static func json() throws -> String {
        let process = makeProcess()
        let graph = ProcessGraph(summary: .init(title: "Complex request process", question: "How does this process branch, join and recover?",
                                 takeaway: "Parallel checks join before a conditional decision; recovery returns to earlier stages."),
                                 nodes: process.nodes, edges: process.edges)
        try graph.validate(lineCounts: ["flow.py": 200, "rules.py": 200])
        let scenario = ProcessScenario(id: "process-fixture", graph: graph, createdAt: Date(timeIntervalSince1970: 0),
                                       signatures: ["flow.py": "v1", "rules.py": "v1"], sourceHashes: [:])
        let levels = try levels(of: graph, scenario: scenario.id)
        let snippets = snippets(for: process.nodes, scenario: scenario.id)
        let payload: [String: Any] = ["root": "/process-fixture", "snapshot": snapshot(scenario: try encoded(scenario)), "busy": false, "filters": [], "prSources": [],
            "processState": ["tracing": false, "snippets": [:], "errors": [:], "levels": [:]]]
        return String(decoding: try JSONSerialization.data(withJSONObject: ["payload": payload, "levels": levels, "snippets": snippets]), as: UTF8.self)
    }

    private static func node(_ id: String, title: String, parent: String? = nil, kind: ProcessGraph.Node.Kind = .action) -> ProcessGraph.Node {
        ProcessGraph.Node(id: id, parent: parent, kind: kind, details: .init(title: title, symbol: "stage_" + id.replacingOccurrences(of: ".", with: "_"),
                          explanation: "Performs the work of " + title + ".", input: "Input for " + id,
                          output: "Result of " + id), sources: [first, second])
    }

    private static func makeProcess() -> Process {
        var process = Process(nodes: names.enumerated().map { node(String($0.offset + 1), title: $0.element, kind: $0.offset == 0 ? .entry : .group) })
        connectStages(&process)
        addSteps(&process)
        addNestedChecks(&process)
        return process
    }

    /// The top level: parallel checks, a join, a decision, two parallel tasks and the returns that recover.
    private static func connectStages(_ process: inout Process) {
        for target in ["2", "3", "4"] { process.connect("1", target, .parallel, "Start independent checks") }
        for pair in [("2", "5"), ("3", "5"), ("3", "6"), ("4", "6"), ("5", "7"), ("6", "7")] { process.connect(pair.0, pair.1) }
        process.connect("7", "8", .branch, "Allowed")
        process.connect("7", "9", .branch, "Needs review")
        process.connect("7", "10", .branch, "Denied")
        process.connect("8", "11", .parallel, "Analyze code")
        process.connect("8", "12", .parallel, "Analyze data")
        process.connect("11", "13"); process.connect("12", "13"); process.connect("13", "14")
        process.connect("13", "8", .return, "Temporary failure, retry at most twice")
        process.connect("13", "6", .return, "Plan must be recalculated")
    }

    private static func addSteps(_ process: inout Process) {
        for (i, count) in childCounts.enumerated() {
            let parent = String(i + 1)
            for child in 1...count {
                let id = parent + "." + String(child)
                process.nodes.append(node(id, title: id == "11.2" ? "Imports" : names[i] + " part " + String(child), parent: parent))
                if child > 1 { process.connect(parent + "." + String(child - 1), id) }
            }
        }
    }

    private static func addNestedChecks(_ process: inout Process) {
        for i in 1...4 { process.nodes.append(node("11.2." + String(i), title: "Nested check " + String(i), parent: "11.2")) }
        process.connect("11.2.1", "11.2.2", .parallel, "Direct dependencies")
        process.connect("11.2.1", "11.2.3", .parallel, "Transitive dependencies")
        process.connect("11.2.2", "11.2.4"); process.connect("11.2.3", "11.2.4")
    }

    private static func encoded<T: Encodable>(_ value: T) throws -> Any {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        return try JSONSerialization.jsonObject(with: encoder.encode(value))
    }

    /// The top level and the level under every parent, keyed as the page asks for them.
    private static func levels(of graph: ProcessGraph, scenario: String) throws -> [String: Any] {
        var levels: [String: Any] = [scenario + "|": try encoded(graph.level())]
        for parent in Set(graph.nodes.compactMap(\.parent)) { levels[scenario + "|" + parent] = try encoded(graph.level(parent: parent)) }
        return levels
    }

    private static func snippets(for nodes: [ProcessGraph.Node], scenario: String) -> [String: Any] {
        var snippets: [String: Any] = [:]
        for node in nodes {
            for (index, source) in node.sources.enumerated() {
                let key = scenario + "|" + node.id + "|" + String(index)
                snippets[key] = ["key": key, "path": source.path, "line": source.line, "endLine": source.endLine,
                    "requestedEndLine": source.endLine, "language": "python", "stale": false, "truncated": false,
                    "code": "def " + (index == 0 ? node.symbol : "guard_" + node.symbol) + "():\n    value = \"" + node.id + "\"\n    return value"]
            }
        }
        return snippets
    }

    private static func snapshot(scenario: Any) -> [String: Any] {
        let modules: [String: Any] = ["id": "modules", "nodes": [
            ["id": "m:", "kind": "root", "name": "Fixture", "signature": "root-v1"],
            ["id": "m:flow.py", "parent": "m:", "kind": "file", "name": "flow.py", "path": "flow.py", "language": "python", "signature": "v1"],
            ["id": "m:rules.py", "parent": "m:", "kind": "file", "name": "rules.py", "path": "rules.py", "language": "python", "signature": "v1"]], "edges": []]
        return ["views": [modules], "coverage": [:], "metrics": [:], "components": [], "assignments": [:],
            "overrides": [:], "ratings": [:], "deploymentHints": [], "scannedAt": "1970-01-01T00:00:00Z", "processGraphs": [scenario]]
    }
}
