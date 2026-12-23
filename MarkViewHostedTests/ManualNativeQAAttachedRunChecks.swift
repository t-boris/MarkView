import AppKit
import Foundation
import XCTest
@testable import MarkView

/// The approved plan of the attach scenario and what every run of it is started with.
struct NativeAttachRun {
    let scenario: QAScenario
    let plan: QAExecutionPlan
    let gate: QAGate
    let approved: Bool
    let factory: QANativeDriverFactory
    var options: QARunner.Config
    let sessions: QARunSessions
}

/// Runs of the runner against the attached process of a single-instance application.
extension ManualNativeQAHostTests {
    private func attachScenario(identifier: String) -> QAScenario {
        let now = Date()
        var scenario = QAScenario(id: "native-attach-test", title: "Native fixture", goal: "Observe the fixture", appKind: .nativeMacOS,
            apps: [QAApp(id: "demo", name: "Demo")],
            targets: [QATarget(id: "local", kind: .local, name: "Local", locations: ["demo": QALocation(application: QAApplication(bundleIdentifier: identifier, name: "Demo", startupPolicy: .attach))])],
            actors: [QAActor(id: "player", name: "Player")],
            nodes: [QANode(id: "s", kind: .check, title: "Observe", detail: "The fixture is visible"), QANode(id: "a", kind: .check, title: "First", detail: "The fixture is visible"), QANode(id: "b", kind: .check, title: "Second", detail: "The fixture is visible")],
            edges: [QAEdge(from: "s", to: "a"), QAEdge(from: "s", to: "b")], start: "s", created: now, updated: now)
        scenario.baseline = QACondition(kind: .state, establish: "Observe the fixture", verify: "The fixture is visible")
        scenario.selectAllBranches()
        return scenario
    }

    func checkRunnerOnTheAttachedProcess(_ userApp: NSRunningApplication, request: QADriverRequest, factory: QANativeDriverFactory,
        identifier: String) async {
            let scenario = attachScenario(identifier: identifier)
            let plan = QAPlanner.make(scenario, targetID: "local", savedLogins: [])
            var gate = QAGate(plan: plan)
            let approved = gate.approve(acknowledgedProduction: false)
            let runSessions = QARunSessions()
            var options = QARunner.Config(); options.keepSessions = true; options.captureFrames = false; options.captureInputs = false; options.measureScreens = false
            let run = NativeAttachRun(scenario: scenario, plan: plan, gate: gate, approved: approved, factory: factory, options: options, sessions: runSessions)
            await checkRunnerUsesOneProcess(run, userApp: userApp, request: request, identifier: identifier)
            await checkStopAndErrorReleaseTheProcess(run, request: request, identifier: identifier)
            await checkRetryReattaches(run, userApp: userApp, identifier: identifier)
            await runSessions.close()
            check("attached runner: releasing retained sessions preserves the fixture", !userApp.isTerminated)
        }

    private func checkRunnerUsesOneProcess(_ run: NativeAttachRun, userApp: NSRunningApplication, request: QADriverRequest, identifier: String) async {
        let scenario = run.scenario, plan = run.plan, gate = run.gate, factory = run.factory
        let approved = run.approved, options = run.options, runSessions = run.sessions
        let runner = QARunner(job: QARunJob(id: "attach-fixture", scenario: scenario, plan: plan, gate: gate), services: QARunServices(factory: factory, assistant: NativeFixtureAssistant(), confirm: { _ in false }), config: options, sessions: runSessions)
        let record = await runner.run()
        if !approved || record.results.count != 2 || record.results.contains(where: { $0.verdict.outcome != .passed }) {
            print("attached runner diagnostics: approved=\(approved), problems=\(plan.problems.map(\.message)), results=\(record.results.map { "\($0.verdict.outcome.rawValue): \($0.verdict.reason)" })")
        }
        let identities = record.timeline.filter { $0.text.contains("Attached to") }
        check("attached runner: baseline and steps use the same PID across branches", approved && record.results.count == 2 && record.results.allSatisfy { $0.verdict.outcome == .passed } && identities.count == 2 && identities.allSatisfy { $0.text.contains("PID \(userApp.processIdentifier)") } && !userApp.isTerminated)
        let afterRun = QANativeActor(request: request, credentials: QACredentials(username: nil, password: nil), config: .init(bringToFront: false))
        do { try await afterRun.open(identifier); check("attached runner: completion releases the PID", true) }
        catch { check("attached runner: completion releases the PID (\(error.localizedDescription))", false) }
        await afterRun.close()
    }

    private func checkStopAndErrorReleaseTheProcess(_ run: NativeAttachRun, request: QADriverRequest, identifier: String) async {
        let scenario = run.scenario, plan = run.plan, gate = run.gate, factory = run.factory
        let options = run.options
        for (label, assistant, control) in [
            ("Stop", NativeStopAssistant(QARunControl()) as QAAssistant, true),
            ("error", NativeFailAssistant() as QAAssistant, false)
        ] {
            let runControl = (assistant as? NativeStopAssistant)?.control ?? QARunControl()
            let stoppedRunner = QARunner(job: QARunJob(id: "attach-\(label)", scenario: scenario, plan: plan, gate: gate), services: QARunServices(factory: factory, assistant: assistant, confirm: { _ in false }), config: options, control: runControl)
            let stoppedRecord = await stoppedRunner.run()
            let expected = control ? stoppedRecord.results.contains { $0.verdict.interruption == .stoppedByUser } : stoppedRecord.results.contains { $0.verdict.outcome == .blocked }
            let next = QANativeActor(request: request, credentials: QACredentials(username: nil, password: nil), config: .init(bringToFront: false))
            do { try await next.open(identifier); check("attached runner: \(label) releases the PID", expected) }
            catch { check("attached runner: \(label) releases the PID (\(error.localizedDescription))", false) }
            await next.close()
        }
    }

    private func checkRetryReattaches(_ run: NativeAttachRun, userApp: NSRunningApplication, identifier: String) async {
        let scenario = run.scenario, plan = run.plan, gate = run.gate, factory = run.factory
        var options = run.options
        let runSessions = run.sessions
        if let firstBranch = plan.branches.first, let firstNode = firstBranch.nodes.first {
            options.startPoint = QAStartPoint(branch: firstBranch.id, node: firstNode)
            let retry = QARunner(job: QARunJob(id: "attach-retry", scenario: scenario, plan: plan, gate: gate), services: QARunServices(factory: factory, assistant: NativeFixtureAssistant(), confirm: { _ in false }), config: options, sessions: runSessions)
            let retried = await retry.run()
            check("attached runner: retry reattaches to the user's process", retried.results.contains { $0.branch == firstBranch.id && $0.nodesMet.contains(firstNode) && $0.verdict.outcome == .uncovered } && NSRunningApplication.runningApplications(withBundleIdentifier: identifier).count == 1 && !userApp.isTerminated)
        }
    }
}
