import Foundation
import MarkViewCore

extension CodeAndXRayCoordinator {
    /// Process traces and their links to QA scenarios.
    func performProcess(_ command: XRayCommand, on target: XRayTarget) {
        let architecture = target.store
        let root = target.root
        let db = target.db
        switch command {
        case .traceProcess(let question, let target, let language):
            architecture.processes.trace(question: question, target: target, language: language, root: root, db: db)
        case .discoverProcesses(let target, let language):
            architecture.processes.run(.discover, target: target, language: language, root: root, db: db)
        case .translateProcess(let id, let target, let language):
            architecture.processes.run(.translate(id), target: target, language: language, root: root, db: db)
        case .processLevel(let scenario, let parent):
            architecture.processes.loadLevel(scenario: scenario, parent: parent)
        case .processSource(let scenario, let node, let index):
            architecture.processes.loadSource(scenario: scenario, node: node, index: index, root: root)
        case .setProcessStepQALink(let workflowID, let stepID, let scenarioID):
            let qaRoot = project.root ?? root
            let task = architecture.processes.setStepQALink(
                workflowID: workflowID,
                stepID: stepID,
                scenarioID: scenarioID,
                root: qaRoot
            )
            refreshQALinks(after: task, of: architecture, root: qaRoot)
        case .removeProcessStepQALink(let workflowID, let stepID):
            let qaRoot = project.root ?? root
            let task = architecture.processes.removeStepQALink(workflowID: workflowID, stepID: stepID, root: qaRoot)
            refreshQALinks(after: task, of: architecture, root: qaRoot)
        case .openQAScenario(let id):
            host?.openQAScenario(id)
        default:
            break
        }
    }

    /// Once a step's QA link is written, the review shows it, in this X-Ray and in the project's.
    private func refreshQALinks<Success>(after task: Task<Success, Never>, of store: ArchitectureStore, root: URL) {
        tasks.store(Task { [weak self] in
            _ = await task.value
            guard let self, !Task.isCancelled else { return }
            self.architecture.review.refreshWorkflowImpactQALinks(root: root)
            if store !== self.architecture {
                store.review.refreshWorkflowImpactQALinks(root: root)
            }
        }, for: "workflow-qa-sync")
    }
}
