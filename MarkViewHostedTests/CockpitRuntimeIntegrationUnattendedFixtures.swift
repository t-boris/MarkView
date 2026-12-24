import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The executions the unattended scenarios started; the test shuts down those still alive when it ends.
@MainActor final class CockpitActiveExecutions {
    var all: [CockpitExecution] = []
}

struct CockpitUnattendedContext {
    let root: URL
    let service: CockpitService
    let active: CockpitActiveExecutions
}

/// A proxy prerequisite with a primary remedy and two fallbacks, followed by a health check.
struct CockpitProxyScenario {
    let primary: String
    let altA: String
    let altB: String
    let plan: CockpitPlan
    let approval: CockpitApproval
    let prereqID: String
    let verifyID: String
}

struct CockpitCIScenario {
    let plan: CockpitPlan
    let approval: CockpitApproval
    let stepID: String
    let finalStepID: String
}

struct CockpitExportScenario {
    let implStep: CockpitStep
    let verifyStep: CockpitStep
    let plan: CockpitPlan
    let approval: CockpitApproval
}

/// What a final-verification handler records into and routes through.
typealias CockpitFinalProbes = (events: CockpitHostEvents, decisions: CockpitDecisionLog, holder: CockpitExecutionHolder)
