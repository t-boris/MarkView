@testable import MarkViewCore

/// Workflows of several traced steps, for the tests that need more than one step.
enum PRGraphFixtures {
    static func baseVerifiedDirectHitOnEditedDeletedAndPurelyInsertedLines(path: String) -> ProcessGraph {
        ProcessGraph(
            summary: .init(title: "Order Pipeline",
                question: "How are orders processed?",
                takeaway: "Three sequential stages."),
            nodes: [
                ProcessGraph.Node(
                    id: "step-edit", kind: .entry, details: .init(title: "Validate", symbol: "validate",
                    explanation: "Validates order", input: "Order", output: "ValidOrder"),
                    sources: [.init(path: path, line: 5, endLine: 8)]
                ),
                ProcessGraph.Node(
                    id: "step-delete", kind: .action, details: .init(title: "Reserve", symbol: "reserve",
                    explanation: "Reserves stock", input: "ValidOrder", output: "Reserved"),
                    sources: [.init(path: path, line: 12, endLine: 16)]
                ),
                ProcessGraph.Node(
                    id: "step-insert", kind: .exit, details: .init(title: "Charge", symbol: "charge",
                    explanation: "Charges card", input: "Reserved", output: "Receipt"),
                    sources: [.init(path: path, line: 20, endLine: 25)]
                ),
            ],
            edges: [
                ProcessGraph.Edge(
                    id: "e1", ends: .init(from: "step-edit", to: "step-delete"), label: "Next",
                    sources: [.init(path: path, line: 5, endLine: 8)]
                ),
                ProcessGraph.Edge(
                    id: "e2", ends: .init(from: "step-delete", to: "step-insert"), label: "Next",
                    sources: [.init(path: path, line: 12, endLine: 16)]
                ),
            ]
        )
    }

    static func headVerifiedCitationsHitAdditionsAndInteriorDeletionsOnly(path: String) -> ProcessGraph {
        ProcessGraph(
            summary: .init(title: "Sync Workflow",
                question: "How does sync run?",
                takeaway: "Three stages traced on PR head."),
            nodes: [
                ProcessGraph.Node(
                    id: "step-added", kind: .entry, details: .init(title: "Upload", symbol: "upload",
                    explanation: "Uploads delta", input: "Delta", output: "Ack"),
                    sources: [.init(path: path, line: 6, endLine: 10)]
                ),
                ProcessGraph.Node(
                    id: "step-interior-del", kind: .action, details: .init(title: "Compact", symbol: "compact",
                    explanation: "Compacts log", input: "Ack", output: "Compacted"),
                    sources: [.init(path: path, line: 12, endLine: 17)]
                ),
                ProcessGraph.Node(
                    id: "step-untouched", kind: .exit, details: .init(title: "Finalize", symbol: "finalize",
                    explanation: "Finalizes sync", input: "Compacted", output: "Done"),
                    sources: [.init(path: path, line: 19, endLine: 21)]
                ),
            ],
            edges: [
                ProcessGraph.Edge(
                    id: "e1", ends: .init(from: "step-added", to: "step-interior-del"), label: "Next",
                    sources: [.init(path: path, line: 6, endLine: 10)]
                ),
                ProcessGraph.Edge(
                    id: "e2", ends: .init(from: "step-interior-del", to: "step-untouched"), label: "Next",
                    sources: [.init(path: path, line: 12, endLine: 17)]
                ),
            ]
        )
    }

    static func edgeCitationsProduceDirectHitsAndCoverageGapsAndDeduplicateWithNodes(nodePath: String, edgePath: String, missingHashPath: String) -> ProcessGraph {
        ProcessGraph(
            summary: .init(title: "Handoff Flow",
                question: "How does handoff work?",
                takeaway: "External calls internal."),
            nodes: [
                ProcessGraph.Node(
                    id: "ext", kind: .external, details: .init(title: "Webhook", symbol: "",
                    explanation: "External caller", input: "HTTP", output: "Event"),
                    sources: []
                ),
                ProcessGraph.Node(
                    id: "handler", kind: .action, details: .init(title: "Handle Event", symbol: "handleEvent",
                    explanation: "Handles event", input: "Event", output: "Result"),
                    sources: [.init(path: nodePath, line: 1, endLine: 3)]
                ),
            ],
            edges: [
                // External -> handler: attributed to edge.to ("handler")
                ProcessGraph.Edge(
                    id: "e-ext", ends: .init(from: "ext", to: "handler"), label: "Invoke",
                    sources: [.init(path: edgePath, line: 4, endLine: 6)]
                ),
                // Missing hash on edge source -> creates coverage gap
                ProcessGraph.Edge(
                    id: "e-gap", ends: .init(from: "handler", to: "ext"), kind: .return, label: "Respond",
                    sources: [.init(path: missingHashPath, line: 2, endLine: 3)]
                ),
            ]
        )
    }
}
