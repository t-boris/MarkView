import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// What every stage of the packaged-runtime test shares: the runtime it started and the one-step plan it sends it.
struct CockpitPackagedRun {
    let root: URL
    let service: CockpitService
    let endpoint: CockpitEndpoint
    let queue: String
    let step: CockpitStep
    let original: CockpitPlan
    let plan: CockpitTemporalPlan

    init(root: URL, service: CockpitService, endpoint: CockpitEndpoint, queue: String, step: CockpitStep) throws {
        self.root = root
        self.service = service
        self.endpoint = endpoint
        self.queue = queue
        self.step = step
        let original = CockpitPlan(goal: "Review", controls: CockpitControls(), scenarios: [], steps: [step], successCriteria: ["Done"], unavailableOutcomes: [], alternatives: [], productionQA: nil)
        let plan = try CockpitTemporalPlan(original)
        self.original = original
        self.plan = plan
    }
}

/// An execution whose step is still running when the project closes.
struct CockpitClosingRun {
    let execution: CockpitExecution
    let events: CockpitHostEvents
    let exit: CockpitLatch
}

/// A workflow left waiting for approval across a restart of the runtime.
struct CockpitWaitingWorkflow {
    let run: CockpitPackagedRun
    let id: String

    func request(_ action: String, endpoint: CockpitEndpoint, approval: CockpitTemporalApproval? = nil) -> CockpitTemporalRequest {
        CockpitTemporalRequest(address: endpoint.address, queue: run.queue, workflowID: id, action: action,
                               plan: action == "start" ? run.plan : nil, approval: approval, command: nil, tls: endpoint.tls)
    }
}

struct CockpitManagedFixture {
    let plan: CockpitPlan
    let approval: CockpitApproval
    let workStep: CockpitStep
    let mergeStep: CockpitStep
}

struct CockpitPrerequisiteFixture {
    let prereqStep: CockpitStep
    let dependentStep: CockpitStep
    let plan: CockpitPlan
    let approval: CockpitApproval
}
