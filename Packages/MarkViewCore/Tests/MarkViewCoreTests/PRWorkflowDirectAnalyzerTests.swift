import XCTest
@testable import MarkViewCore

final class PRWorkflowDirectAnalyzerTests: XCTestCase {
    // MARK: - Helpers

    func makeLines(_ count: Int, prefix: String = "line") -> [String] {
        (1...count).map { "\(prefix)_\($0)()" }
    }

    func makeContent(path: String, lines: [String]) -> RevisionFileContent {
        RevisionFileContent(path: path, text: lines.joined(separator: "\n") + "\n")
    }

    /// The workflow a test scenario stands for, and its single traced step.
    struct Flow {
        var id: String = "wf-checkout"
        var originalID: String? = nil
        var title: String = "Checkout Flow"
        var createdAt: Date = Date(timeIntervalSince1970: 1_700_000_000)
        var stepID: String = "step-price"
        var stepTitle: String = "Calculate Price"
    }

    func makeScenario(
        _ flow: Flow, sources: [ProcessGraph.Source], sourceHashes: [String: String]
    ) -> ProcessScenario {
        var scenario = ProcessScenario(
            id: flow.id,
            graph: stepGraph(flow, sources: sources),
            createdAt: flow.createdAt,
            signatures: [:],
            sourceHashes: sourceHashes
        )
        scenario.originalID = flow.originalID
        return scenario
    }

    /// The traced step followed by the exit it hands over to, all citing the same sources.
    private func stepGraph(_ flow: Flow, sources: [ProcessGraph.Source]) -> ProcessGraph {
        let (title, stepID, stepTitle) = (flow.title, flow.stepID, flow.stepTitle)
        let entryNode = ProcessGraph.Node(
            id: stepID,
            kind: .entry,
            details: .init(title: stepTitle,
                symbol: "calculatePrice",
                explanation: "Runs \(stepTitle)",
                input: "Cart",
                output: "Total"),
            sources: sources
        )
        let exitNode = ProcessGraph.Node(
            id: "\(stepID)-done",
            kind: .exit,
            details: .init(title: "Finish",
                symbol: "finish",
                explanation: "Completes workflow",
                input: "Total",
                output: "Receipt"),
            sources: sources
        )
        let edge = ProcessGraph.Edge(
            id: "\(stepID)_to_done",
            ends: .init(from: stepID, to: "\(stepID)-done"),
            kind: .next,
            label: "Continue",
            sources: sources
        )
        return ProcessGraph(
            summary: .init(title: title,
                question: "How does \(title) work?",
                takeaway: "Calculates total and finishes."),
            nodes: [entryNode, exitNode],
            edges: [edge]
        )
    }

    func analyze(
        _ diff: String, _ scenarios: [ProcessScenario], _ revisions: PRRevisionFiles
    ) -> PRWorkflowDirectAnalyzer.Output {
        PRWorkflowDirectAnalyzer.analyze(
            PRWorkflowDirectAnalyzer.Input(diffText: diff, scenarios: scenarios, revisions: revisions)
        )
    }

    func makeReport(
        from output: PRWorkflowDirectAnalyzer.Output,
        revisionsAvailable: Bool = true
    ) -> PRWorkflowImpactReport {
        PRWorkflowImpactReport(
            coverage: .init(
                isComplete: revisionsAvailable && output.incompleteWorkflows.isEmpty,
                evaluatedWorkflowCount: output.evaluatedWorkflowCount
            ),
            hits: .init(direct: output.directHits),
            incompleteWorkflows: output.incompleteWorkflows,
            staleEvidence: output.staleEvidence
        )
    }
}
