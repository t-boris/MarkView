import Foundation
import MarkViewCore

extension CodeAndXRayCoordinator {
    /// The project's operations strip: Run, Open, Edit, discovery and its proposals.
    func perform(_ operation: XRayCommand.Operation, deploymentNodes: () -> [ArchNode]) {
        switch operation {
        case .run(let id): host?.projectOperations?.run(id: id, presenter: host?.operationsPresenter)
        case .open(let id): host?.projectOperations?.openPanel(id: id, presenter: host?.operationsPresenter)
        case .edit(let id): host?.projectOperations?.edit(id: id, presenter: host?.operationsPresenter)
        case .add: host?.projectOperations?.edit(id: nil, presenter: host?.operationsPresenter)
        case .adopt(let id): host?.projectOperations?.adoptDiscovered(id: id)
        default: performDiscovery(operation, deploymentNodes: deploymentNodes)
        }
    }

    private func performDiscovery(_ operation: XRayCommand.Operation, deploymentNodes: () -> [ArchNode]) {
        switch operation {
        case .discover:
            let nodes = deploymentNodes()
                .filter { $0.kind != "root" && $0.kind != "moduleRef" }
                .map { ProjectOperation.Node(id: $0.id, name: $0.name) }
            host?.projectOperations?.discover(nodes: nodes)
        case .cancelDiscovery: host?.projectOperations?.cancelDiscovery()
        case .dismissReport: host?.projectOperations?.dismissDiscoveryReport()
        case .acceptProposal(let index): host?.projectOperations?.acceptProposal(index: index)
        case .rejectProposal(let index): host?.projectOperations?.rejectProposal(index: index)
        case .addUnknown(let index): host?.projectOperations?.addUnknown(index: index, presenter: host?.operationsPresenter)
        default: break
        }
    }
}
