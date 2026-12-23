import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

private struct CockpitFixtureFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

private struct TemporalEntry: Decodable { let stepID: String }
private struct TemporalState: Decodable { let status: String; let results: [TemporalEntry] }
private actor Events {
    private(set) var tasks: [CockpitHostTask] = []
    private(set) var cancellations = 0
    func add(_ task: CockpitHostTask) { tasks.append(task) }
    func cancelled() { cancellations += 1 }
}
private actor Latch {
    private var open = false
    private var continuation: CheckedContinuation<Void, Never>?
    func wait() async {
        if open { return }
        await withCheckedContinuation { continuation = $0 }
    }
    func release() { open = true; continuation?.resume(); continuation = nil }
}

final class CockpitRuntimeIntegrationHostTests: XCTestCase {
    @MainActor func testPackagedCockpitRuntime() async throws {
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "amd64"
        #endif
        let suppliedRuntime = ProcessInfo.processInfo.environment["MARKVIEW_TEST_RUNTIME"]
        let path = suppliedRuntime
            ?? Bundle.main.resourceURL?.appendingPathComponent("Cockpit/" + architecture).path
        let runtime = try XCTUnwrap(path, "The packaged runtime path is unavailable")
        print("Cockpit runtime uses supplied override: \(suppliedRuntime != nil)")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cockpit-test-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { if AgentProcesses.count == 0 { try? FileManager.default.removeItem(at: root) } }
        let service = CockpitService(root: root, bundled: URL(fileURLWithPath: runtime))
        let events = Events()
        let bridge = try CockpitHostBridge { task in
            await events.add(task)
            if task.step.title == "Interrupt" {
                do { try await Task.sleep(nanoseconds: 120_000_000_000) }
                catch { await events.cancelled() }
                return CockpitHostReply(result: CockpitHostResult(passed: false, detail: "Interrupted", build: ""), error: "interrupted")
            }
            return CockpitHostReply(result: CockpitHostResult(passed: true, detail: "Done", build: "build-1"), error: "")
        }
        defer { bridge.stop(); service.stop() }
        // A directory left by a server that was killed: its lock file stays, nobody holds the lock (BUG-142).
        let runtimeRoot = CockpitService.runtimeRoot
        let abandoned = runtimeRoot.appendingPathComponent("mvt-abandoned-" + UUID().uuidString.lowercased(), isDirectory: true)
        try FileManager.default.createDirectory(at: abandoned, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Data("pem".utf8).write(to: abandoned.appendingPathComponent("identity-key.pem"))
        try Data().write(to: abandoned.appendingPathComponent("server.lock"))
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3_600)], ofItemAtPath: abandoned.path)
        defer { try? FileManager.default.removeItem(at: abandoned) }
        let endpoint = try await service.start()
        let runtimeDirectory = URL(fileURLWithPath: endpoint.tls.key).deletingLastPathComponent()
        // The TLS identity every request needs lives where macOS's temporary-file cleaner does not reach, and the server
        // that starts removes the directories of servers that are gone.
        guard runtimeDirectory.deletingLastPathComponent().standardizedFileURL.path == runtimeRoot.standardizedFileURL.path,
              !runtimeDirectory.resolvingSymlinksInPath().path.hasPrefix("/private/tmp/"),
              FileManager.default.fileExists(atPath: endpoint.tls.key),
              FileManager.default.fileExists(atPath: runtimeDirectory.appendingPathComponent("server.lock").path) else {
            throw CockpitFixtureFailure("the runtime directory is not a locked directory under \(runtimeRoot.path): \(runtimeDirectory.path)")
        }
        for _ in 0..<50 where FileManager.default.fileExists(atPath: abandoned.path) { try await Task.sleep(nanoseconds: 100_000_000) }
        guard !FileManager.default.fileExists(atPath: abandoned.path) else { throw CockpitFixtureFailure("an abandoned runtime directory was not removed") }
        let queue = "test-" + UUID().uuidString
        let worker = try await service.worker(socket: bridge.path, queue: queue)
        defer { worker.stop() }
        let step = CockpitStep(title: "One", agent: "Codex", assignment: "Inspect", completionCondition: "Done")
        let original = CockpitPlan(goal: "Review", controls: CockpitControls(), scenarios: [], steps: [step], successCriteria: ["Done"], unavailableOutcomes: [], alternatives: [], productionQA: nil)
        let plan = try CockpitTemporalPlan(original)
        let id = "test-" + UUID().uuidString
        func request(_ action: String, approval: CockpitTemporalApproval? = nil) -> CockpitTemporalRequest {
            CockpitTemporalRequest(address: endpoint.address, queue: queue, workflowID: id, action: action, plan: action == "start" ? plan : nil,
                                   approval: approval, command: nil, tls: endpoint.tls)
        }
        _ = try await service.request(request("start"))
        try await Task.sleep(nanoseconds: 1_000_000_000)
        guard await events.tasks.isEmpty else { throw CockpitFixtureFailure("agent was called before approval") }
        _ = try await service.request(request("approve", approval: CockpitTemporalApproval(fingerprint: plan.fingerprint, step: 0)))
        var final: TemporalState?
        for _ in 0..<60 {
            if let data = try? await service.request(request("state")), let value = try? JSONDecoder().decode(TemporalState.self, from: data), value.status == "finished" { final = value; break }
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        guard final?.results.first?.stepID == step.id.uuidString, await events.tasks.count == 1 else { throw CockpitFixtureFailure("workflow did not execute one host task") }
        let received = await events.tasks[0]
        guard received.planFingerprint == plan.fingerprint, received.goal == "Review", received.controls == plan.controls else { throw CockpitFixtureFailure("host did not receive approved context") }
        let interruptedStep = CockpitStep(title: "Interrupt", agent: "Codex", assignment: "Wait", completionCondition: "Done", qaScenarioID: "scenario-1")
        let interruptedPlan = try CockpitTemporalPlan(CockpitPlan(goal: "Interrupt", controls: CockpitControls(), scenarios: [], steps: [interruptedStep], successCriteria: ["Done"], unavailableOutcomes: [], alternatives: [], productionQA: nil))
        let interruptedID = "test-" + UUID().uuidString
        func interruptedRequest(_ action: String, command: String? = nil) -> CockpitTemporalRequest {
            CockpitTemporalRequest(address: endpoint.address, queue: queue, workflowID: interruptedID, action: action,
                plan: action == "start" ? interruptedPlan : nil,
                approval: action == "approve" ? CockpitTemporalApproval(fingerprint: interruptedPlan.fingerprint, step: 0) : nil,
                command: command, tls: endpoint.tls)
        }
        _ = try await service.request(interruptedRequest("start"))
        _ = try await service.request(interruptedRequest("approve"))
        for _ in 0..<60 where await events.tasks.count < 2 { try await Task.sleep(nanoseconds: 100_000_000) }
        guard await events.tasks.count == 2 else { throw CockpitFixtureFailure("interruptible step did not start") }
        guard await events.tasks[1].step.qaScenarioID == "scenario-1" else { throw CockpitFixtureFailure("the selected QA scenario did not reach the host") }
        _ = try await service.request(interruptedRequest("control", command: "pause"))
        for _ in 0..<150 where await events.cancellations == 0 { try await Task.sleep(nanoseconds: 100_000_000) }
        guard await events.cancellations == 1 else { throw CockpitFixtureFailure("pausing did not cancel the active host task") }
        _ = try await service.request(interruptedRequest("control", command: "stop"))
        let executionEvents = Events()
        let execution = CockpitExecution(root: root, service: service) { task in
            await executionEvents.add(task)
            let progress = CockpitProgress(passNumber: 2, activity: "Checking", scenarioCoverage: ["s"], bugs: ["BUG-1"], fixes: [], latestChange: "Updated", blockers: [], buildLogPath: "build/log.txt", criteriaResults: [CockpitCriterionResult(criterion: "Done", met: true, evidence: "Verified")])
            return CockpitHostReply(result: CockpitHostResult(passed: true, detail: "Done", build: "build-2", progress: progress), error: "")
        }
        guard let approval = CockpitApproval(plan: original, productionConfirmed: false) else { throw CockpitFixtureFailure("valid approval rejected") }
        try await execution.start(plan: original, approval: approval, step: 0)
        for _ in 0..<150 where execution.state?.status != "finished" { try await Task.sleep(nanoseconds: 100_000_000) }
        guard execution.state?.status == "finished", await executionEvents.tasks.count == 1 else { throw CockpitFixtureFailure("execution coordinator did not complete the approved step") }
        let saved = try CockpitRunStore.loadAll(root: root)
        guard saved.count == 1, saved[0].status == .finished, saved[0].results.first?.build == "build-2",
              saved[0].results.first?.progress?.passNumber == 2, saved[0].results.first?.progress?.bugs == ["BUG-1"],
              CockpitOutcome.evaluate(criteria: ["Done"], progress: saved[0].results.first?.progress) == .success else { throw CockpitFixtureFailure("execution history or progress was not persisted") }
        let closingEvents = Events()
        let closingExit = Latch()
        let closing = CockpitExecution(root: root, service: service) { task in
            await closingEvents.add(task)
            do { try await Task.sleep(nanoseconds: 120_000_000_000) }
            catch { await closingEvents.cancelled(); await closingExit.wait() }
            return CockpitHostReply(result: CockpitHostResult(passed: false, detail: "Interrupted", build: ""), error: "closed")
        }
        try await closing.start(plan: original, approval: approval, step: 0)
        for _ in 0..<100 where await closingEvents.tasks.isEmpty { try await Task.sleep(nanoseconds: 100_000_000) }
        guard await !closingEvents.tasks.isEmpty else { throw CockpitFixtureFailure("project-close step did not start") }
        let partial = CockpitProgress(passNumber: 1, activity: "Partial work", scenarioCoverage: [], bugs: [], fixes: [], latestChange: "Changed file", blockers: [], buildLogPath: nil)
        try await closing.saveProgress(partial, stepID: step.id, planFingerprint: plan.fingerprint)
        // A refusal the gate reports, a lever and a note are saved by tasks the execution keeps (none makes its caller wait).
        func refusals(_ runs: [CockpitRun]) -> Int { runs.flatMap { $0.events ?? [] }.filter { $0.kind == .refusal }.count }
        var cutDeployment = CockpitLiveSwitches()
        cutDeployment.deploymentCut = true
        closing.noteGate(tool: "markview_deployments_run", refusal: "deployment is switched off")
        closing.setLiveCuts(cutDeployment)
        closing.sendNote("check the build log first")
        for _ in 0..<50 {
            let runs = try CockpitRunStore.loadAll(root: root)
            if refusals(runs) == 1, runs.contains(where: { $0.switches == cutDeployment && $0.notes?.count == 1 }) { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let saving = try CockpitRunStore.loadAll(root: root)
        guard refusals(saving) == 1, saving.contains(where: { $0.switches == cutDeployment && $0.notes?.first?.text == "check the build log first" }) else {
            throw CockpitFixtureFailure("a refusal, a lever and a note of a running step were not saved on the run")
        }
        closing.shutdown()
        for _ in 0..<100 where await closingEvents.cancellations == 0 { try await Task.sleep(nanoseconds: 100_000_000) }
        guard await closingEvents.cancellations == 1 else { throw CockpitFixtureFailure("closing the project left its host task running") }
        // Cancellation reaches the host before its step-end accounting finishes. Let the host
        // return and wait for that already-started accounting before comparing the late call.
        await closingExit.release()
        var accounted = false
        for _ in 0..<100 {
            let runs = try CockpitRunStore.loadAll(root: root)
            if runs.contains(where: { $0.notes?.first?.text == "check the build log first" && $0.activeSeconds != nil }) {
                accounted = true; break
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        guard accounted else { throw CockpitFixtureFailure("closing execution did not persist step usage") }
        // Nothing is written for a closed execution: a gate call that arrives late saves no refusal.
        let beforeLate = try CockpitRunStore.loadAll(root: root)
        closing.noteGate(tool: "markview_deployments_run", refusal: "arrived after the project closed")
        try await Task.sleep(nanoseconds: 800_000_000)
        guard try CockpitRunStore.loadAll(root: root) == beforeLate else { throw CockpitFixtureFailure("a closed execution wrote to the run it had") }
        let afterClose = try CockpitRunStore.loadAll(root: root)
        guard let recovered = afterClose.first(where: { $0.status == .paused && $0.steps.contains(where: { $0.status == .interrupted && $0.progress == partial }) }) else { throw CockpitFixtureFailure("closed execution did not retain interrupted evidence") }
        let recoveryEvents = Events()
        let recovery = CockpitExecution(root: root, service: service) { task in
            await recoveryEvents.add(task)
            return CockpitHostReply(result: CockpitHostResult(passed: true, detail: "Continued", build: "b5"), error: "")
        }
        try await recovery.start(plan: original, approval: approval, step: 0, recovering: recovered)
        for _ in 0..<150 where recovery.state?.status != "finished" { try await Task.sleep(nanoseconds: 100_000_000) }
        guard recovery.state?.status == "finished", let resumedTask = await recoveryEvents.tasks.first,
              resumedTask.priorResults.last?.result.interrupted == true, resumedTask.priorResults.last?.result.progress == partial else {
            throw CockpitFixtureFailure("user-selected continuation lost interrupted evidence")
        }
        let continued = try CockpitRunStore.load(recovered.id, root: root)
        guard continued.results.count == 2, continued.results[0].interrupted == true, continued.results[1].passed else {
            throw CockpitFixtureFailure("continued run did not preserve its history")
        }
        let latch = Latch(), revisionEvents = Events()
        let oldStep = CockpitStep(title: "Old", agent: "Codex", assignment: "Work", completionCondition: "Done")
        let obsolete = CockpitStep(title: "Obsolete", agent: "Codex", assignment: "Work", completionCondition: "Done")
        let oldPlan = CockpitPlan(goal: "Old goal", controls: CockpitControls(), scenarios: [], steps: [oldStep, obsolete], successCriteria: ["Done"], unavailableOutcomes: [], alternatives: [], productionQA: nil)
        let newStep = CockpitStep(title: "New", agent: "Codex", assignment: "New work", completionCondition: "Done")
        let newPlan = CockpitPlan(goal: "New goal", controls: CockpitControls(), scenarios: [], steps: [newStep], successCriteria: ["Done"], unavailableOutcomes: [], alternatives: [], productionQA: nil)
        let revised = CockpitExecution(root: root, service: service) { task in
            await revisionEvents.add(task)
            if task.step.id == oldStep.id.uuidString { await latch.wait() }
            if task.step.id == newStep.id.uuidString {
                let durable = await Task.detached { (try? CockpitRunStore.loadAll(root: root))?.contains(where: { $0.results.contains(where: { $0.stepID == oldStep.id }) }) == true }.value
                guard durable else { return CockpitHostReply(result: CockpitHostResult(passed: false, detail: "", build: ""), error: "Previous result was not durable before the next step") }
            }
            return CockpitHostReply(result: CockpitHostResult(passed: true, detail: "Done", build: "b4"), error: "")
        }
        try await revised.start(plan: oldPlan, approval: try XCTUnwrap(CockpitApproval(plan: oldPlan, productionConfirmed: false)), step: 0)
        for _ in 0..<100 {
            if revised.state?.status == "running", await !revisionEvents.tasks.isEmpty { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        guard revised.state?.status == "running", await revisionEvents.tasks.count == 1 else { throw CockpitFixtureFailure("revision test did not start") }
        try await revised.replan(newPlan, approval: try XCTUnwrap(CockpitApproval(plan: newPlan, productionConfirmed: false)), step: 0)
        try await Task.sleep(nanoseconds: 500_000_000)
        guard await revisionEvents.tasks.count == 1 else { throw CockpitFixtureFailure("revision ran before the current step finished") }
        await latch.release()
        for _ in 0..<150 where revised.state?.status != "finished" { try await Task.sleep(nanoseconds: 100_000_000) }
        guard revised.state?.status == "finished", await revisionEvents.tasks.count == 2 else { throw CockpitFixtureFailure("approved revision did not finish") }
        let revisions = try CockpitRunStore.loadAll(root: root)
        guard let history = revisions.first(where: { $0.plan.id == newPlan.id }), history.results.count == 2,
              history.results[0].plan.id == oldPlan.id, history.results[1].plan.id == newPlan.id else { throw CockpitFixtureFailure("revision lost plan history") }
        let waitingID = "test-" + UUID().uuidString
        func waitingRequest(_ action: String, endpoint: CockpitEndpoint, approval: CockpitTemporalApproval? = nil) -> CockpitTemporalRequest {
            CockpitTemporalRequest(address: endpoint.address, queue: queue, workflowID: waitingID, action: action,
                                   plan: action == "start" ? plan : nil, approval: approval, command: nil, tls: endpoint.tls)
        }
        _ = try await service.request(waitingRequest("start", endpoint: endpoint))
        var readyToRestart = false
        for _ in 0..<90 {
            if let data = try? await service.request(waitingRequest("state", endpoint: endpoint)),
               let value = try? JSONDecoder().decode(TemporalState.self, from: data), value.status == "awaiting-approval" {
                readyToRestart = true; break
            }
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        guard readyToRestart else { throw CockpitFixtureFailure("workflow did not reach approval before restart") }
        // A managed implementation run (agent-aware-implementation-runs): an Ask me step waits for the person's answer and runs again on
        // Retry; a continuation of the same run keeps its passed steps and runs only from the step evidence selected.
        let feature = CockpitFeatureContext(slug: "fixture", title: "Fixture", folder: "docs/features/fixture", branch: "feat/fixture",
                                            done: DefinitionOfDone(items: []), mandatory: ["merge"])
        let workStep = CockpitStep(title: "Work", agent: "Codex", assignment: "Work", completionCondition: "Done", isPrerequisite: true, kind: .work)
        let mergeStep = CockpitStep(title: "Merge", agent: "Codex", assignment: "Merge", completionCondition: "Merged", isPrerequisite: true,
                                    kind: .merge, doneItem: "merge", asksFirst: true)
        var managedPlan = CockpitPlan(goal: "Implement", controls: CockpitControls(), scenarios: [], steps: [workStep, mergeStep],
                                      successCriteria: ["Done"], unavailableOutcomes: [], alternatives: [], productionQA: nil)
        managedPlan.feature = feature
        let managedApproval = try XCTUnwrap(CockpitApproval(plan: managedPlan, productionConfirmed: false))
        let holder = ManagedHolder()
        let managedEvents = Events()
        let managed = CockpitExecution(root: root, service: service) { task in
            await managedEvents.add(task)
            if task.step.id == mergeStep.id.uuidString {
                let approved = await MainActor.run { holder.execution?.record?.managed?.decision(for: mergeStep.id)?.approved == true }
                if !approved { return CockpitHostReply(result: CockpitHostResult(passed: false, detail: "Waiting for your approval: Merge.", build: ""), error: "") }
            }
            return CockpitHostReply(result: CockpitHostResult(passed: true, detail: "Done", build: "m1"), error: "")
        }
        holder.execution = managed
        try await managed.start(plan: managedPlan, approval: managedApproval, step: 0)
        for _ in 0..<150 where !(managed.state?.status == "paused" && managed.record?.steps[1].status == .failed) { try await Task.sleep(nanoseconds: 100_000_000) }
        guard managed.state?.status == "paused", managed.record?.steps[1].status == .failed, await managedEvents.tasks.count == 2 else {
            throw CockpitFixtureFailure("an Ask me step did not wait for the person")
        }
        await managed.updateManaged({ $0.decide(mergeStep.id, approved: true) }, event: "You approved Merge.")
        try await managed.control("retry")
        for _ in 0..<150 where managed.state?.status != "finished" { try await Task.sleep(nanoseconds: 100_000_000) }
        guard managed.state?.status == "finished", await managedEvents.tasks.count == 3,
              managed.record?.managed?.decision(for: mergeStep.id)?.approved == true,
              managed.record?.events?.contains(where: { $0.kind == .managed && $0.text == "You approved Merge." }) == true else {
            throw CockpitFixtureFailure("the person's approval did not let the Ask me step run: status \(managed.state?.status ?? "none")")
        }
        let pausedEvents = Events()
        let pausing = CockpitExecution(root: root, service: service) { task in
            await pausedEvents.add(task)
            let passed = task.step.id == workStep.id.uuidString
            return CockpitHostReply(result: CockpitHostResult(passed: passed, detail: passed ? "Done" : "Blocked", build: ""), error: "")
        }
        try await pausing.start(plan: managedPlan, approval: managedApproval, step: 0)
        for _ in 0..<150 where pausing.state?.status != "paused" { try await Task.sleep(nanoseconds: 100_000_000) }
        try await pausing.control("stop")
        for _ in 0..<150 where pausing.isActive { try await Task.sleep(nanoseconds: 100_000_000) }
        let pausedRun = try CockpitRunStore.load(try XCTUnwrap(pausing.runID), root: root)
        guard pausedRun.status == .stopped, pausedRun.steps[0].status == .passed, pausedRun.steps[1].status == .failed else {
            throw CockpitFixtureFailure("the managed run did not stop on its failed step")
        }
        let continuedEvents = Events()
        let continuing = CockpitExecution(root: root, service: service) { task in
            await continuedEvents.add(task)
            return CockpitHostReply(result: CockpitHostResult(passed: true, detail: "Merged", build: ""), error: "")
        }
        try await continuing.start(plan: managedPlan, approval: managedApproval, step: 1, recovering: pausedRun)
        for _ in 0..<150 where continuing.state?.status != "finished" { try await Task.sleep(nanoseconds: 100_000_000) }
        let continuedRun = try CockpitRunStore.load(pausedRun.id, root: root)
        guard continuing.state?.status == "finished", await continuedEvents.tasks.map(\.step.id) == [mergeStep.id.uuidString],
              continuedRun.steps[0].status == .passed, continuedRun.steps[1].status == .passed, continuedRun.status == .finished else {
            throw CockpitFixtureFailure("a managed continuation did not keep its passed step and run only from the selected one")
        }
        // BUG-128: bounded prerequisite recovery runs automatically, pauses with neededInput if the blocker persists,
        // refuses a same-run revision that skips the failed prerequisite, and succeeds after the person responds and retries.
        let prereqStep = CockpitStep(title: "Check chat", agent: "Codex", assignment: "Send test message", completionCondition: "AI replies",
                                     isPrerequisite: true, recovery: CockpitStepRecovery(assignment: "Attempt automatic sign-in", maxAttempts: 1))
        let dependentStep = CockpitStep(title: "Run QA", agent: "Codex", assignment: "Run QA", completionCondition: "Done")
        let prereqPlan = CockpitPlan(goal: "Verify chat", controls: CockpitControls(), scenarios: [], steps: [prereqStep, dependentStep],
                                     successCriteria: ["Done"], unavailableOutcomes: [], alternatives: [], productionQA: nil)
        let prereqApproval = try XCTUnwrap(CockpitApproval(plan: prereqPlan, productionConfirmed: false))
        let prereqEvents = Events()
        let prereqHolder = ManagedHolder()
        let prereqExec = CockpitExecution(root: root, service: service) { task in
            await prereqEvents.add(task)
            if task.recoveryAttempt != nil {
                return CockpitHostReply(result: CockpitHostResult(passed: true, detail: "Tried automatic sign-in", build: ""), error: "")
            }
            if task.step.id == prereqStep.id.uuidString {
                let hasResponse = await MainActor.run { prereqHolder.execution?.liveNotes.contains(where: { $0.kind == .stepResponse }) == true }
                if !hasResponse {
                    return CockpitHostReply(result: CockpitHostResult(passed: false, detail: "Sign-in still required", build: "", neededInput: "Supply a prod test account"), error: "")
                }
            }
            return CockpitHostReply(result: CockpitHostResult(passed: true, detail: "Passed", build: "p1"), error: "")
        }
        prereqHolder.execution = prereqExec
        try await prereqExec.start(plan: prereqPlan, approval: prereqApproval, step: 0)
        for _ in 0..<150 where !(prereqExec.state?.status == "paused" && prereqExec.record?.steps[0].status == .failed) {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let tasksBeforeRetry = await prereqEvents.tasks
        guard prereqExec.state?.status == "paused",
              prereqExec.record?.failedStepNeededInput == "Supply a prod test account",
              tasksBeforeRetry.count == 3,
              tasksBeforeRetry[0].step.id == prereqStep.id.uuidString && tasksBeforeRetry[0].recoveryAttempt == nil,
              tasksBeforeRetry[1].recoveryAttempt == 1,
              tasksBeforeRetry[2].step.id == prereqStep.id.uuidString && tasksBeforeRetry[2].recoveryAttempt == nil else {
            throw CockpitFixtureFailure("bounded prerequisite recovery did not attempt recovery once, re-check, and pause with neededInput: count=\(tasksBeforeRetry.count), status=\(prereqExec.state?.status ?? "nil")")
        }
        var bypassCandidate = prereqPlan; bypassCandidate.steps[0].assignment = "Revised check"
        let bypassCandidateApproval = try XCTUnwrap(CockpitApproval(plan: bypassCandidate, productionConfirmed: false))
        var refusedBypass = false
        do {
            try await prereqExec.replan(bypassCandidate, approval: bypassCandidateApproval, step: 1)
        } catch CockpitExecution.Failure.prerequisiteRequired {
            refusedBypass = true
        }
        guard refusedBypass else { throw CockpitFixtureFailure("replan allowed bypassing an unpassed failed prerequisite") }
        // The decisions of the conversation with the supervisor reach the retried step as the person's direct responses.
        var conversation = CockpitConversation()
        conversation.decided = ["Use disposable prod account"]
        let decided = conversation.decided
        await prereqExec.changeConversation({ $0.decided = decided; $0.delivered = decided }, responses: conversation.decisionNotes(at: Date()))
        try await prereqExec.control("retry")
        for _ in 0..<150 where prereqExec.state?.status != "finished" { try await Task.sleep(nanoseconds: 100_000_000) }
        let finalPrereqTasks = await prereqEvents.tasks
        let savedPrereqRun = try CockpitRunStore.load(try XCTUnwrap(prereqExec.runID), root: root)
        guard prereqExec.state?.status == "finished",
              finalPrereqTasks.count == 5,
              finalPrereqTasks[3].step.id == prereqStep.id.uuidString,
              finalPrereqTasks[4].step.id == dependentStep.id.uuidString,
              savedPrereqRun.notes?.contains(where: { $0.kind == .stepResponse && $0.text == "Decision: Use disposable prod account" }) == true,
              savedPrereqRun.conversation?.delivered == decided else {
            throw CockpitFixtureFailure("a retry with the decisions did not unblock prerequisite and run dependent step: status=\(prereqExec.state?.status ?? "nil"), tasks=\(finalPrereqTasks.count)")
        }
        // BUG-130: through the packaged workflow, a failed step that is not a prerequisite is recorded and the next step runs and sees
        // it; the host's answer never decides it (the workflow tells the host before the step and overwrites the flag after it).
        let discoveryStep = CockpitStep(title: "Discovery QA", agent: "Codex", assignment: "Run QA", completionCondition: "QA passes")
        let fixStep = CockpitStep(title: "Fix what QA found", agent: "Codex", assignment: "Fix", completionCondition: "Fixed")
        let discoveryPlan = CockpitPlan(goal: "Discover and fix", controls: CockpitControls(), scenarios: [], steps: [discoveryStep, fixStep],
                                        successCriteria: ["Done"], unavailableOutcomes: [], alternatives: [], productionQA: nil)
        let discoveryEvents = Events()
        let discovery = CockpitExecution(root: root, service: service) { task in
            await discoveryEvents.add(task)
            if task.step.id == discoveryStep.id.uuidString {
                return CockpitHostReply(result: CockpitHostResult(passed: false, detail: "QA scenario, run r1: Main line: blocked", build: "",
                                                                 progress: CockpitProgress(passNumber: 1, activity: "QA finished", scenarioCoverage: [], bugs: ["BUG-717"],
                                                                                           fixes: [], latestChange: "", blockers: [], buildLogPath: nil), neededInput: "QA did not pass."), error: "")
            }
            return CockpitHostReply(result: CockpitHostResult(passed: true, detail: "Fixed", build: "d1"), error: "")
        }
        try await discovery.start(plan: discoveryPlan, approval: try XCTUnwrap(CockpitApproval(plan: discoveryPlan, productionConfirmed: false)), step: 0)
        for _ in 0..<150 where !(discovery.state?.status == "finished" || discovery.state?.status == "paused") { try await Task.sleep(nanoseconds: 100_000_000) }
        let discoveryTasks = await discoveryEvents.tasks
        let discoveryRun = try CockpitRunStore.load(try XCTUnwrap(discovery.runID), root: root)
        guard discovery.state?.status == "finished", discoveryTasks.count == 2,
              discoveryTasks[0].continuesAfterFailure == true, discoveryTasks[1].continuesAfterFailure == true,
              discoveryTasks[1].priorResults.last?.result.passed == false, discoveryTasks[1].priorResults.last?.result.continuedAfterFailure == true,
              discoveryTasks[1].priorResults.last?.result.progress?.bugs == ["BUG-717"],
              discoveryRun.status == .finished, discoveryRun.steps.map(\.status) == [.failed, .passed],
              discoveryRun.results.first?.continuedAfterFailure == true, discoveryRun.failedStepTitles == ["Step 1: Discovery QA"] else {
            throw CockpitFixtureFailure("a failed regular step did not let the run go on: status=\(discovery.state?.status ?? "nil"), tasks=\(discoveryTasks.count)")
        }
        worker.stop(); bridge.stop(); service.stop()
        for _ in 0..<300 where AgentProcesses.count != 0 { try await Task.sleep(nanoseconds: 100_000_000) }
        guard AgentProcesses.count == 0 else { throw CockpitFixtureFailure("local helper processes did not stop") }
        guard !FileManager.default.fileExists(atPath: runtimeDirectory.path) else { throw CockpitFixtureFailure("per-launch runtime directory remained after shutdown") }
        let restarted = try await service.start()
        let afterRestart = Events()
        let newBridge = try CockpitHostBridge { task in
            await afterRestart.add(task)
            return CockpitHostReply(result: CockpitHostResult(passed: true, detail: "Done", build: "b3"), error: "")
        }
        defer { newBridge.stop() }
        let newWorker = try await service.worker(socket: newBridge.path, queue: queue)
        defer { newWorker.stop() }
        var restored: TemporalState?
        var lastRestoreStatus = "no response"
        var lastRestoreError = "none"
        let restoreDeadline = Date().addingTimeInterval(90)
        while Date() < restoreDeadline {
            do {
                let data = try await service.request(waitingRequest("state", endpoint: restarted))
                let value = try JSONDecoder().decode(TemporalState.self, from: data)
                lastRestoreStatus = value.status
                if value.status == "awaiting-approval" { restored = value; break }
            } catch {
                lastRestoreError = error.localizedDescription
            }
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        guard restored?.status == "awaiting-approval" else {
            throw CockpitFixtureFailure("persisted workflow was not restored: last status \(lastRestoreStatus), last error \(lastRestoreError)")
        }
        guard await afterRestart.tasks.isEmpty else { throw CockpitFixtureFailure("restart resumed work without approval") }
        _ = try await service.request(waitingRequest("approve", endpoint: restarted, approval: CockpitTemporalApproval(fingerprint: plan.fingerprint, step: 0)))
        var resumed: TemporalState?
        let resumeDeadline = Date().addingTimeInterval(90)
        while Date() < resumeDeadline {
            if let data = try? await service.request(waitingRequest("state", endpoint: restarted)),
               let value = try? JSONDecoder().decode(TemporalState.self, from: data), value.status == "finished" { resumed = value; break }
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        guard resumed?.results.first?.stepID == step.id.uuidString, await afterRestart.tasks.count == 1 else { throw CockpitFixtureFailure("persisted workflow did not continue after approval") }
        newWorker.stop(); newBridge.stop(); service.stop()
        for _ in 0..<300 where AgentProcesses.count != 0 { try await Task.sleep(nanoseconds: 100_000_000) }
        guard AgentProcesses.count == 0 else { throw CockpitFixtureFailure("restarted helper processes did not stop") }
        print("Cockpit packaged runtime integration checks passed")
    }

    /// A request the runtime cannot perform says why, in the control tool's words (BUG-142). macOS had removed the runtime's TLS
    /// identity, and every request then failed with a message that did not say so.
    @MainActor func testARuntimeRequestSaysWhyItFailed() async throws {
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "amd64"
        #endif
        let path = ProcessInfo.processInfo.environment["MARKVIEW_TEST_RUNTIME"]
            ?? Bundle.main.resourceURL?.appendingPathComponent("Cockpit/" + architecture).path
        let runtime = try XCTUnwrap(path, "The packaged runtime path is unavailable")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cockpit-request-" + UUID().uuidString, isDirectory: true)
        let service = CockpitService(root: root, bundled: URL(fileURLWithPath: runtime))
        let removed = root.appendingPathComponent("removed-runtime", isDirectory: true).path
        let tls = CockpitTLSFiles(ca: removed + "/ca.pem", cert: removed + "/identity.pem", key: removed + "/identity-key.pem")
        let request = CockpitTemporalRequest(address: "127.0.0.1:7233", queue: "test", workflowID: "test-" + UUID().uuidString,
                                             action: "state", plan: nil, approval: nil, command: nil, tls: tls)
        do {
            _ = try await service.request(request)
            XCTFail("a request without the runtime's credentials succeeded")
        } catch {
            XCTAssertEqual(error.localizedDescription,
                           "The local cockpit runtime could not perform the request: local Temporal credentials unavailable.")
        }
    }

    /// Steps that run at the same time (cockpit-runs-independent-plan-steps-side-by-side REQ-003, REQ-004, DEC-003), through the packaged
    /// runtime and the app's execution: the members of a group start before either ends, their results are saved in plan order whatever
    /// order they end in, and the run's time grows by the group's wall-clock time, not by the sum of its members.
    @MainActor func testGroupMembersRunTogetherThroughThePackagedRuntime() async throws {
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "amd64"
        #endif
        let path = ProcessInfo.processInfo.environment["MARKVIEW_TEST_RUNTIME"]
            ?? Bundle.main.resourceURL?.appendingPathComponent("Cockpit/" + architecture).path
        let runtime = try XCTUnwrap(path, "The packaged runtime path is unavailable")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cockpit-group-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { if AgentProcesses.count == 0 { try? FileManager.default.removeItem(at: root) } }
        let service = CockpitService(root: root, bundled: URL(fileURLWithPath: runtime))
        func step(_ title: String, group: String? = nil) -> CockpitStep {
            var step = CockpitStep(title: title, agent: "Codex", assignment: "Inspect \(title)", completionCondition: "\(title) inspected")
            step.parallelGroup = group
            return step
        }
        let (first, slow, quick, last) = (step("First"), step("Slow", group: "checks"), step("Quick", group: "checks"), step("Last"))
        var controls = CockpitControls()
        controls.parallelSteps = true
        let plan = CockpitPlan(goal: "Inspect", controls: controls, scenarios: [], steps: [first, slow, quick, last], successCriteria: ["Inspected"],
                               unavailableOutcomes: [], alternatives: [], productionQA: nil)
        XCTAssertEqual(plan.parallelGroups, [1..<3])
        let spans = Spans()
        let slowID = slow.id.uuidString, quickID = quick.id.uuidString
        let execution = CockpitExecution(root: root, service: service) { task in
            await spans.began(task)
            if task.step.id == slowID { try? await Task.sleep(nanoseconds: 2_000_000_000) }
            if task.step.id == quickID { try? await Task.sleep(nanoseconds: 1_200_000_000) }
            await spans.ended(task.step.id)
            return CockpitHostReply(result: CockpitHostResult(passed: true, detail: "Inspected \(task.step.title)", build: ""), error: "")
        }
        defer { execution.shutdown(); service.stop() }
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
        try await execution.start(plan: plan, approval: approval, step: 0)
        for _ in 0..<300 where execution.state?.status != "finished" { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertEqual(execution.state?.status, "finished")
        let runID = try XCTUnwrap(execution.runID)
        let saved = try CockpitRunStore.load(runID, root: root)
        XCTAssertEqual(saved.status, .finished)
        XCTAssertEqual(saved.results.map(\.stepID), [first.id, slow.id, quick.id, last.id], "the group's results are saved in plan order")
        XCTAssertTrue(saved.steps.allSatisfy { $0.status == .passed })

        let began = await spans.begins, ended = await spans.ends, tasks = await spans.tasks
        let slowBegan = try XCTUnwrap(began[slowID]), quickBegan = try XCTUnwrap(began[quickID])
        let slowEnded = try XCTUnwrap(ended[slowID]), quickEnded = try XCTUnwrap(ended[quickID])
        XCTAssertTrue(slowBegan < quickEnded && quickBegan < slowEnded, "both members ran at the same time")
        XCTAssertTrue(quickEnded < slowEnded, "the quick member ended first, yet its result comes second")
        XCTAssertTrue(try XCTUnwrap(began[last.id.uuidString]) >= slowEnded, "the next step starts after every member has ended")
        let memberTasks = tasks.filter { $0.step.id == slowID || $0.step.id == quickID }
        XCTAssertEqual(memberTasks.count, 2)
        XCTAssertTrue(memberTasks.allSatisfy { $0.groupMembers == [slowID, quickID] && $0.step.group == "checks" })
        XCTAssertTrue(memberTasks.allSatisfy { $0.priorResults.map(\.stepID) == [first.id.uuidString] },
                      "each member receives the results recorded before the group")
        let seconds = try XCTUnwrap(saved.activeSeconds)
        XCTAssertGreaterThanOrEqual(seconds, 2.0, "the slow member's time counts")
        XCTAssertLessThan(seconds, 3.0, "the group counts by the clock, not as 2 s + 1.2 s")
    }

    /// Exercises the packaged Go Temporal runtime with `CockpitExecution`, `CockpitRunStore`, `CockpitRecoveryPlanner`,
    /// and `CockpitCompletionVerifier` across four end-to-end unattended continuation scenarios:
    /// 1) 3-attempt fallback B with fresh evidence vs. skipped B without new evidence (AC 1 & AC 2, DEC-039),
    /// 2) negated-auth lint repair vs. immediate pause on real auth challenge (AC 3 & AC 4),
    /// 3) post-final-verification read-only evidence gathering and recheck in the same run (AC 5 & AC 6, DEC-038),
    /// 4) post-final-verification owner-gated write approval and same-run replan preserving history (AC 7 & AC 8, DEC-038).
    @MainActor func testUnattendedRecoveryAuthRoutingAndFinalVerificationContinuation() async throws {
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "amd64"
        #endif
        let path = ProcessInfo.processInfo.environment["MARKVIEW_TEST_RUNTIME"]
            ?? Bundle.main.resourceURL?.appendingPathComponent("Cockpit/" + architecture).path
        let runtime = try XCTUnwrap(path, "The packaged runtime path is unavailable")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cockpit-unattended-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { if AgentProcesses.count == 0 { try? FileManager.default.removeItem(at: root) } }

        let service = CockpitService(root: root, bundled: URL(fileURLWithPath: runtime))
        var activeExecutions: [CockpitExecution] = []
        defer {
            for execution in activeExecutions { execution.shutdown(appClosing: false) }
            service.stop()
        }

        // MARK: Scenario 1 — Three-attempt fallback B with fresh evidence vs. skipped B without new evidence (AC 1 & AC 2, DEC-039)
        do {
            let primary = "Restart local proxy on port 8080"
            let altA = "Switch to fallback staging port 9090"
            let altB = "Clear stale build cache and rebuild artifacts"
            let prereq = CockpitStep(
                title: "Start local proxy",
                agent: "Codex",
                assignment: "Verify local proxy on port 8080",
                completionCondition: "Proxy responds",
                isPrerequisite: true,
                recovery: CockpitStepRecovery(assignment: primary, maxAttempts: 3, alternateAssignments: [altA, altB])
            )
            let verify = CockpitStep(
                title: "Verify",
                agent: "Codex",
                assignment: "Verify service health",
                completionCondition: "Service healthy"
            )
            let plan = CockpitPlan(
                goal: "Verify service health",
                controls: CockpitControls(),
                scenarios: [],
                steps: [prereq, verify],
                successCriteria: ["Service healthy"],
                unavailableOutcomes: [],
                alternatives: [],
                productionQA: nil
            )
            let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
            let prereqID = prereq.id.uuidString
            let verifyID = verify.id.uuidString

            // Run 1: new evidence supports A and then B -> 3 recovery attempts -> recheck passes -> verified unattended completion.
            let run1Events = Events()
            let run1Holder = ManagedHolder()
            let run1 = CockpitExecution(root: root, service: service) { task in
                await run1Events.add(task)
                if let attempt = task.recoveryAttempt {
                    await MainActor.run {
                        run1Holder.execution?.recordTriedRemedy(task.step.assignment, forStep: task.step.id)
                    }
                    switch attempt {
                    case 1:
                        let reply = CockpitHostReply(
                            result: CockpitHostResult(passed: false, detail: "Proxy restart failed; staging port 9090 ready", build: ""),
                            error: ""
                        )
                        return await MainActor.run {
                            guard let exec = run1Holder.execution else { return reply }
                            return UnattendedRuntimeFixture.routePrerequisiteFailure(reply: reply, task: task, execution: exec).reply
                        }
                    case 2:
                        let reply = CockpitHostReply(
                            result: CockpitHostResult(passed: false, detail: "Staging port 9090 returned stale build cache checksum mismatch", build: ""),
                            error: ""
                        )
                        return await MainActor.run {
                            guard let exec = run1Holder.execution else { return reply }
                            return UnattendedRuntimeFixture.routePrerequisiteFailure(reply: reply, task: task, execution: exec).reply
                        }
                    default:
                        return CockpitHostReply(
                            result: CockpitHostResult(passed: true, detail: "Cleared stale build cache and rebuilt artifacts", build: ""),
                            error: ""
                        )
                    }
                }
                if task.step.id == prereqID {
                    let recoveredByB = task.priorResults.contains {
                        $0.stepID == prereqID && $0.result.recoveryAttempt == 3 && $0.result.passed
                    }
                    if !recoveredByB {
                        let reply = CockpitHostReply(
                            result: CockpitHostResult(passed: false, detail: "Port 8080 connection refused", build: ""),
                            error: ""
                        )
                        return await MainActor.run {
                            guard let exec = run1Holder.execution else { return reply }
                            return UnattendedRuntimeFixture.routePrerequisiteFailure(reply: reply, task: task, execution: exec).reply
                        }
                    }
                    return CockpitHostReply(
                        result: CockpitHostResult(passed: true, detail: "Proxy healthy on port 8080", build: "p-ok"),
                        error: ""
                    )
                }
                return CockpitHostReply(
                    result: CockpitHostResult(
                        passed: true,
                        detail: "Service healthy",
                        build: "v-ok",
                        progress: UnattendedRuntimeFixture.criterionProgress(criterion: "Service healthy", evidence: "Health check returned 200 OK")
                    ),
                    error: ""
                )
            }
            run1Holder.execution = run1
            activeExecutions.append(run1)
            try await run1.start(plan: plan, approval: approval, step: 0)
            try await UnattendedRuntimeFixture.waitUntil { run1.state?.status == "finished" && !run1.isActive }

            let tasks1 = await run1Events.tasks
            XCTAssertEqual(run1.state?.status, "finished")
            XCTAssertEqual(tasks1.count, 6, "expected [prereq, recover:1:Primary, recover:2:A, recover:3:B, prereq, final]")
            if tasks1.count == 6 {
                XCTAssertEqual(tasks1[0].step.id, prereqID)
                XCTAssertNil(tasks1[0].recoveryAttempt)
                XCTAssertEqual(tasks1[1].step.id, prereqID)
                XCTAssertEqual(tasks1[1].recoveryAttempt, 1)
                XCTAssertEqual(tasks1[1].step.assignment, primary)
                XCTAssertEqual(tasks1[2].step.id, prereqID)
                XCTAssertEqual(tasks1[2].recoveryAttempt, 2)
                XCTAssertEqual(tasks1[2].step.assignment, altA)
                XCTAssertEqual(tasks1[3].step.id, prereqID)
                XCTAssertEqual(tasks1[3].recoveryAttempt, 3)
                XCTAssertEqual(tasks1[3].step.assignment, altB)
                XCTAssertEqual(tasks1[4].step.id, prereqID)
                XCTAssertNil(tasks1[4].recoveryAttempt)
                XCTAssertEqual(tasks1[5].step.id, verifyID)
                XCTAssertNil(tasks1[5].recoveryAttempt)
                XCTAssertEqual(tasks1[5].isFinalStep, true)
            }
            XCTAssertEqual(tasks1.filter { $0.step.assignment == altB }.count, 1, "fallback B must run exactly once")
            let saved1 = try CockpitRunStore.load(try XCTUnwrap(run1.runID), root: root)
            XCTAssertEqual(saved1.status, .finished)
            XCTAssertEqual(saved1.completionVerdict.status, .succeeded)
            XCTAssertTrue(CockpitReliabilityMetrics.summarize(saved1).isVerifiedUnattendedCompletion)

            // Run 2: no new evidence supports B after A fails -> diagnose pauses for owner without attempting B.
            let run2Events = Events()
            let run2Decisions = DecisionLog()
            let run2Holder = ManagedHolder()
            let run2 = CockpitExecution(root: root, service: service) { task in
                await run2Events.add(task)
                if let attempt = task.recoveryAttempt {
                    await MainActor.run {
                        run2Holder.execution?.recordTriedRemedy(task.step.assignment, forStep: task.step.id)
                    }
                    let detail = attempt == 1
                        ? "Proxy restart failed; staging port 9090 ready"
                        : "Staging port 9090 timed out with no new diagnostics"
                    let reply = CockpitHostReply(result: CockpitHostResult(passed: false, detail: detail, build: ""), error: "")
                    let routed = await MainActor.run {
                        guard let exec = run2Holder.execution else { return RoutedPrerequisiteResult(reply: reply, decision: nil) }
                        return UnattendedRuntimeFixture.routePrerequisiteFailure(reply: reply, task: task, execution: exec)
                    }
                    if let decision = routed.decision { await run2Decisions.addRecovery(decision) }
                    return routed.reply
                }
                let reply = CockpitHostReply(
                    result: CockpitHostResult(passed: false, detail: "Port 8080 connection refused", build: ""),
                    error: ""
                )
                let routed = await MainActor.run {
                    guard let exec = run2Holder.execution else { return RoutedPrerequisiteResult(reply: reply, decision: nil) }
                    return UnattendedRuntimeFixture.routePrerequisiteFailure(reply: reply, task: task, execution: exec)
                }
                if let decision = routed.decision { await run2Decisions.addRecovery(decision) }
                return routed.reply
            }
            run2Holder.execution = run2
            activeExecutions.append(run2)
            try await run2.start(plan: plan, approval: approval, step: 0)
            try await UnattendedRuntimeFixture.waitUntil { run2.state?.status == "paused" && run2.record?.status == .paused }

            let tasks2 = await run2Events.tasks
            let decisions2 = await run2Decisions.recoveries
            XCTAssertEqual(run2.state?.status, "paused")
            XCTAssertEqual(tasks2.count, 3, "expected [prereq, recover:1:Primary, recover:2:A] without attempting B")
            if tasks2.count == 3 {
                XCTAssertEqual(tasks2[0].step.id, prereqID)
                XCTAssertNil(tasks2[0].recoveryAttempt)
                XCTAssertEqual(tasks2[1].recoveryAttempt, 1)
                XCTAssertEqual(tasks2[1].step.assignment, primary)
                XCTAssertEqual(tasks2[2].recoveryAttempt, 2)
                XCTAssertEqual(tasks2[2].step.assignment, altA)
            }
            XCTAssertFalse(tasks2.contains { $0.step.assignment == altB }, "fallback B must not run without fresh supporting evidence")
            if case .pauseForOwner = decisions2.last {
                // Expected pauseForOwner when no fresh evidence supports B.
            } else {
                XCTFail("expected diagnose to return .pauseForOwner after A failed without fresh evidence, got \(String(describing: decisions2.last))")
            }
            try await UnattendedRuntimeFixture.stopPaused(run2)
        }

        // MARK: Scenario 2 — Negated-auth lint failure stays on repair path vs. real auth challenge pauses immediately (AC 3 & AC 4)
        do {
            var ciControls = CockpitControls()
            ciControls.fixBugs = true
            let ciStep = CockpitStep(
                title: "Check PR CI",
                agent: "Codex",
                assignment: "Verify pull request CI checks",
                completionCondition: "All CI checks green",
                isPrerequisite: true,
                kind: .checks,
                recovery: .ciRepair(branch: "feat/demo")
            )
            let finalStep = CockpitStep(
                title: "Verify CI",
                agent: "Codex",
                assignment: "Confirm CI checks are green",
                completionCondition: "CI green"
            )
            let ciPlan = CockpitPlan(
                goal: "Keep PR CI green",
                controls: ciControls,
                scenarios: [],
                steps: [ciStep, finalStep],
                successCriteria: ["CI green"],
                unavailableOutcomes: [],
                alternatives: [],
                productionQA: nil
            )
            let ciApproval = try XCTUnwrap(CockpitApproval(plan: ciPlan, productionConfirmed: false))
            let ciStepID = ciStep.id.uuidString
            let finalStepID = finalStep.id.uuidString

            // Run A: "No credentials are required. The lint check failed." stays on repair path and finishes verified unattended.
            let runAEvents = Events()
            let runADecisions = DecisionLog()
            let runAHolder = ManagedHolder()
            let runA = CockpitExecution(root: root, service: service) { task in
                await runAEvents.add(task)
                if task.recoveryAttempt != nil {
                    await MainActor.run {
                        runAHolder.execution?.recordTriedRemedy(task.step.assignment, forStep: task.step.id)
                    }
                    return CockpitHostReply(
                        result: CockpitHostResult(passed: true, detail: "Fixed lint violations on feat/demo and pushed", build: "ci-fix"),
                        error: ""
                    )
                }
                if task.step.id == ciStepID {
                    let repaired = task.priorResults.contains {
                        $0.stepID == ciStepID && $0.result.recoveryAttempt == 1 && $0.result.passed
                    }
                    if !repaired {
                        let reply = CockpitHostReply(
                            result: CockpitHostResult(
                                passed: false,
                                detail: "No credentials are required. The lint check failed.",
                                build: "",
                                failureCause: .lintFailure
                            ),
                            error: ""
                        )
                        let routed = await MainActor.run {
                            guard let exec = runAHolder.execution else { return RoutedPrerequisiteResult(reply: reply, decision: nil) }
                            return UnattendedRuntimeFixture.routePrerequisiteFailure(reply: reply, task: task, execution: exec)
                        }
                        if let decision = routed.decision { await runADecisions.addRecovery(decision) }
                        return routed.reply
                    }
                    return CockpitHostReply(
                        result: CockpitHostResult(passed: true, detail: "All CI checks passed", build: "ci-green"),
                        error: ""
                    )
                }
                return CockpitHostReply(
                    result: CockpitHostResult(
                        passed: true,
                        detail: "CI green",
                        build: "ci-verified",
                        progress: UnattendedRuntimeFixture.criterionProgress(criterion: "CI green", evidence: "All GitHub Actions checks green")
                    ),
                    error: ""
                )
            }
            runAHolder.execution = runA
            activeExecutions.append(runA)
            try await runA.start(plan: ciPlan, approval: ciApproval, step: 0)
            try await UnattendedRuntimeFixture.waitUntil { runA.state?.status == "finished" && !runA.isActive }

            let tasksA = await runAEvents.tasks
            let decisionsA = await runADecisions.recoveries
            XCTAssertEqual(runA.state?.status, "finished")
            XCTAssertEqual(tasksA.count, 4, "expected [ciStep, recover:1, ciStep, final]")
            if tasksA.count == 4 {
                XCTAssertEqual(tasksA[0].step.id, ciStepID)
                XCTAssertNil(tasksA[0].recoveryAttempt)
                XCTAssertEqual(tasksA[1].step.id, ciStepID)
                XCTAssertEqual(tasksA[1].recoveryAttempt, 1)
                XCTAssertEqual(tasksA[2].step.id, ciStepID)
                XCTAssertNil(tasksA[2].recoveryAttempt)
                XCTAssertEqual(tasksA[3].step.id, finalStepID)
                XCTAssertNil(tasksA[3].recoveryAttempt)
            }
            if case .tryRemedy = decisionsA.first {
                // Expected repair path, not external authorization pause.
            } else {
                XCTFail("expected lint failure with negated credentials text to stay on repair path, got \(String(describing: decisionsA.first))")
            }
            let savedA = try CockpitRunStore.load(try XCTUnwrap(runA.runID), root: root)
            XCTAssertEqual(savedA.status, .finished)
            XCTAssertEqual(savedA.completionVerdict.status, .succeeded)
            XCTAssertTrue(CockpitReliabilityMetrics.summarize(savedA).isVerifiedUnattendedCompletion)

            // Run B: real authentication challenge pauses immediately without running static ciRepair.
            let runBEvents = Events()
            let runBDecisions = DecisionLog()
            let runBHolder = ManagedHolder()
            let runB = CockpitExecution(root: root, service: service) { task in
                await runBEvents.add(task)
                let reply = CockpitHostReply(
                    result: CockpitHostResult(
                        passed: false,
                        detail: "401 Unauthorized: sign-in required",
                        build: "",
                        neededInput: "Run gh auth login and retry",
                        failureCause: .authenticationRequired
                    ),
                    error: ""
                )
                let routed = await MainActor.run {
                    guard let exec = runBHolder.execution else { return RoutedPrerequisiteResult(reply: reply, decision: nil) }
                    return UnattendedRuntimeFixture.routePrerequisiteFailure(reply: reply, task: task, execution: exec)
                }
                if let decision = routed.decision { await runBDecisions.addRecovery(decision) }
                return routed.reply
            }
            runBHolder.execution = runB
            activeExecutions.append(runB)
            try await runB.start(plan: ciPlan, approval: ciApproval, step: 0)
            try await UnattendedRuntimeFixture.waitUntil { runB.state?.status == "paused" && runB.record?.status == .paused }

            let tasksB = await runBEvents.tasks
            let decisionsB = await runBDecisions.recoveries
            XCTAssertEqual(runB.state?.status, "paused")
            XCTAssertEqual(tasksB.count, 1, "authentication challenge must pause immediately without running static ciRepair")
            XCTAssertNil(tasksB.first?.recoveryAttempt)
            XCTAssertEqual(runB.record?.effectivePauseHandoff.cause, .externalAuthorization)
            XCTAssertEqual(runB.record?.effectivePauseHandoff.externalAuthorizationRequired, true)
            XCTAssertEqual(runB.record?.effectivePauseHandoff.neededAction, "Run gh auth login and retry")
            if case .pauseForOwner(let cause, _, let externalAuth) = decisionsB.first {
                XCTAssertEqual(cause, .externalAuthorization)
                XCTAssertTrue(externalAuth)
            } else {
                XCTFail("expected diagnose to return .pauseForOwner(.externalAuthorization), got \(String(describing: decisionsB.first))")
            }
            try await UnattendedRuntimeFixture.stopPaused(runB)
        }

        // MARK: Scenario 3 — Post-final-verification read-only evidence gathering + recheck in same run (AC 5 & AC 6, DEC-038)
        do {
            let implStep = CockpitStep(
                title: "Implement",
                agent: "Codex",
                assignment: "Implement feature",
                completionCondition: "Feature implemented"
            )
            let verifyStep = CockpitStep(
                title: "Final verification",
                agent: "Codex",
                assignment: "Verify feature criteria",
                completionCondition: "Feature verified",
                isPrerequisite: false
            )
            let plan = CockpitPlan(
                goal: "Deliver verified feature",
                controls: CockpitControls(),
                scenarios: [],
                steps: [implStep, verifyStep],
                successCriteria: ["Feature verified"],
                unavailableOutcomes: [],
                alternatives: [],
                productionQA: nil
            )
            let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
            let implID = implStep.id.uuidString
            let verifyID = verifyStep.id.uuidString

            let events = Events()
            let decisions = DecisionLog()
            let holder = ManagedHolder()
            let execution = CockpitExecution(root: root, service: service) { task in
                await events.add(task)
                if task.step.id == implID {
                    return CockpitHostReply(
                        result: CockpitHostResult(passed: true, detail: "Feature implemented", build: "b1"),
                        error: ""
                    )
                }
                if task.recoveryAttempt != nil {
                    await MainActor.run {
                        holder.execution?.recordTriedRemedy(task.step.assignment, forStep: task.step.id)
                    }
                    return CockpitHostReply(
                        result: CockpitHostResult(passed: true, detail: "Gathered fresh test log evidence", build: ""),
                        error: ""
                    )
                }
                let hasFreshEvidence = task.priorResults.contains {
                    $0.stepID == verifyID && $0.result.recoveryAttempt == 1 && $0.result.passed
                }
                let rawReply: CockpitHostReply
                if !hasFreshEvidence {
                    rawReply = CockpitHostReply(
                        result: CockpitHostResult(passed: true, detail: "Verification ran without structured criteriaResults", build: "", progress: nil),
                        error: ""
                    )
                } else {
                    rawReply = CockpitHostReply(
                        result: CockpitHostResult(
                            passed: true,
                            detail: "Feature verified with fresh test logs",
                            build: "",
                            progress: UnattendedRuntimeFixture.criterionProgress(criterion: "Feature verified", evidence: "Fresh test log confirmed feature passes", passNumber: 2)
                        ),
                        error: ""
                    )
                }
                let routed = await MainActor.run {
                    guard let exec = holder.execution else {
                        return RoutedFinalResult(reply: rawReply, verdict: nil, decision: nil)
                    }
                    return UnattendedRuntimeFixture.routeFinalVerification(reply: rawReply, task: task, execution: exec)
                }
                if let verdict = routed.verdict { await decisions.addVerdict(verdict) }
                if let decision = routed.decision { await decisions.addPostVerification(decision) }
                return routed.reply
            }
            holder.execution = execution
            activeExecutions.append(execution)
            try await execution.start(plan: plan, approval: approval, step: 0)
            try await UnattendedRuntimeFixture.waitUntil { execution.state?.status == "finished" && !execution.isActive }

            let tasks = await events.tasks
            let verdicts = await decisions.verdicts
            let postDecisions = await decisions.postVerifications
            XCTAssertEqual(execution.state?.status, "finished")
            XCTAssertEqual(tasks.count, 4, "expected [impl, final(missing evidence), recover:1(readOnly), final(verified)]")
            if tasks.count == 4 {
                XCTAssertEqual(tasks[0].step.id, implID)
                XCTAssertNil(tasks[0].recoveryAttempt)
                XCTAssertEqual(tasks[1].step.id, verifyID)
                XCTAssertEqual(tasks[1].isFinalStep, true)
                XCTAssertNil(tasks[1].recoveryAttempt)
                XCTAssertEqual(tasks[2].step.id, verifyID)
                XCTAssertEqual(tasks[2].recoveryAttempt, 1)
                XCTAssertEqual(tasks[2].recoveryReadOnly, true, "evidence gathering after final verification must run read-only")
                XCTAssertEqual(tasks[3].step.id, verifyID)
                XCTAssertEqual(tasks[3].isFinalStep, true)
                XCTAssertNil(tasks[3].recoveryAttempt)
            }
            XCTAssertEqual(verdicts.first?.status, .incomplete)
            if case .gatherFreshEvidence = postDecisions.first {
                // Expected read-only evidence gathering decision.
            } else {
                XCTFail("expected .gatherFreshEvidence after missing criteriaResults, got \(String(describing: postDecisions.first))")
            }
            XCTAssertEqual(verdicts.last?.status, .succeeded)

            let saved = try CockpitRunStore.load(try XCTUnwrap(execution.runID), root: root)
            XCTAssertEqual(saved.status, .finished)
            XCTAssertEqual(saved.completionVerdict.status, .succeeded)
            XCTAssertEqual(saved.steps.first?.status, .passed)
            XCTAssertEqual(saved.results.first?.build, "b1")
            XCTAssertTrue(CockpitReliabilityMetrics.summarize(saved).isVerifiedUnattendedCompletion)
        }

        // MARK: Scenario 4 — Post-final-verification new write gated by owner approval + same-run replan (AC 7 & AC 8, DEC-038)
        do {
            let implStep = CockpitStep(
                title: "Implement",
                agent: "Codex",
                assignment: "Implement JSON export",
                completionCondition: "JSON export implemented"
            )
            let verifyStep = CockpitStep(
                title: "Final verification",
                agent: "Codex",
                assignment: "Verify JSON export persists",
                completionCondition: "Export persists JSON",
                isPrerequisite: false
            )
            let plan = CockpitPlan(
                goal: "Persist JSON export",
                controls: CockpitControls(),
                scenarios: [],
                steps: [implStep, verifyStep],
                successCriteria: ["Export persists JSON"],
                unavailableOutcomes: [],
                alternatives: [],
                productionQA: nil
            )
            let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
            let implID = implStep.id.uuidString
            let verifyID = verifyStep.id.uuidString

            let events = Events()
            let decisions = DecisionLog()
            let holder = ManagedHolder()
            let execution = CockpitExecution(root: root, service: service) { task in
                await events.add(task)
                if task.step.id == implID {
                    return CockpitHostReply(
                        result: CockpitHostResult(passed: true, detail: "Implemented initial export module", build: "b10"),
                        error: ""
                    )
                }
                if task.step.id == verifyID {
                    let hasApprovedWrite = task.priorResults.contains {
                        $0.stepID != implID && $0.stepID != verifyID && $0.result.passed
                    }
                    let rawReply: CockpitHostReply
                    if !hasApprovedWrite {
                        rawReply = CockpitHostReply(
                            result: CockpitHostResult(
                                passed: false,
                                detail: "Export persists JSON criterion is unmet",
                                build: "",
                                progress: UnattendedRuntimeFixture.criterionProgress(
                                    criterion: "Export persists JSON",
                                    evidence: "JSON output file was not written to disk",
                                    passNumber: 1,
                                    met: false
                                )
                            ),
                            error: ""
                        )
                    } else {
                        rawReply = CockpitHostReply(
                            result: CockpitHostResult(
                                passed: true,
                                detail: "Export persists JSON verified",
                                build: "",
                                progress: UnattendedRuntimeFixture.criterionProgress(
                                    criterion: "Export persists JSON",
                                    evidence: "Verified JSON file persisted and decoded cleanly",
                                    passNumber: 2,
                                    met: true
                                )
                            ),
                            error: ""
                        )
                    }
                    let routed = await MainActor.run {
                        guard let exec = holder.execution else {
                            return RoutedFinalResult(reply: rawReply, verdict: nil, decision: nil)
                        }
                        return UnattendedRuntimeFixture.routeFinalVerification(reply: rawReply, task: task, execution: exec)
                    }
                    if let verdict = routed.verdict { await decisions.addVerdict(verdict) }
                    if let decision = routed.decision { await decisions.addPostVerification(decision) }
                    return routed.reply
                }
                // Inserted owner-approved write step (index 1 in the revised plan).
                return CockpitHostReply(
                    result: CockpitHostResult(passed: true, detail: "Persisted JSON export writer and verified locally", build: "b11"),
                    error: ""
                )
            }
            holder.execution = execution
            activeExecutions.append(execution)
            try await execution.start(plan: plan, approval: approval, step: 0)
            try await UnattendedRuntimeFixture.waitUntil {
                execution.state?.status == "paused"
                    && execution.record?.status == .paused
                    && execution.record?.pendingWriteApproval != nil
            }

            let originalRunID = try XCTUnwrap(execution.runID)
            let pendingWrite = try XCTUnwrap(execution.record?.pendingWriteApproval)
            XCTAssertEqual(execution.state?.status, "paused", "unmet final criterion requiring a new write must pause, not finish")
            XCTAssertNotEqual(execution.state?.status, "finished")
            XCTAssertEqual(execution.record?.steps.first?.status, .passed)
            XCTAssertNil(pendingWrite.approved)
            XCTAssertEqual(pendingWrite.missingCriteria, ["Export persists JSON"])
            XCTAssertEqual(execution.record?.effectivePauseHandoff.cause, .needsApproval)
            let initialPostDecisions = await decisions.postVerifications
            if case .requestOwnerWriteApproval = initialPostDecisions.first {
                // Expected owner write approval gate.
            } else {
                XCTFail("expected .requestOwnerWriteApproval for unmet criterion without authorized repair, got \(String(describing: initialPostDecisions.first))")
            }

            let revised = CockpitCompletionVerifier.revisedPlanForApprovedWrite(
                plan: plan,
                approvedWrite: pendingWrite,
                finalStepIndex: 1
            )
            XCTAssertEqual(revised.steps.count, 3)
            XCTAssertEqual(revised.steps[1].ownerApprovedWrite, true)
            let insertedWriteStepID = revised.steps[1].id
            let revisedApproval = try XCTUnwrap(CockpitApproval(plan: revised, productionConfirmed: false, review: CockpitLaunchReview(startingStep: 1)))

            await execution.decidePendingWriteApproval(approved: true)
            XCTAssertEqual(execution.record?.pendingWriteApproval?.approved, true)
            try await execution.replan(revised, approval: revisedApproval, step: 1)
            try await UnattendedRuntimeFixture.waitUntil { execution.state?.status == "finished" && !execution.isActive }

            let tasks = await events.tasks
            XCTAssertEqual(execution.state?.status, "finished")
            XCTAssertEqual(tasks.count, 4, "expected [impl, final(unmet), ownerApprovedWrite, final(verified)]")
            if tasks.count == 4 {
                XCTAssertEqual(tasks[0].step.id, implID)
                XCTAssertEqual(tasks[1].step.id, verifyID)
                XCTAssertEqual(tasks[2].step.id, insertedWriteStepID.uuidString)
                XCTAssertEqual(tasks[3].step.id, verifyID)
                XCTAssertEqual(tasks[3].isFinalStep, true)
            }

            let saved = try CockpitRunStore.load(originalRunID, root: root)
            XCTAssertEqual(saved.id, originalRunID, "owner-approved write replan must resume the same run ID")
            XCTAssertEqual(saved.status, .finished)
            XCTAssertEqual(saved.completionVerdict.status, .succeeded)
            XCTAssertEqual(saved.steps.count, 3)
            if saved.steps.count == 3, saved.plan.steps.count == 3 {
                XCTAssertEqual(saved.steps[0].stepID, implStep.id)
                XCTAssertEqual(saved.steps[0].status, .passed)
                XCTAssertEqual(saved.steps[1].stepID, insertedWriteStepID)
                XCTAssertEqual(saved.steps[1].status, .passed)
                XCTAssertEqual(saved.plan.steps[1].ownerApprovedWrite, true)
                XCTAssertEqual(saved.steps[2].stepID, verifyStep.id)
                XCTAssertEqual(saved.steps[2].status, .passed)
            }
            XCTAssertEqual(saved.results.count, 4)
            XCTAssertEqual(saved.results.first?.build, "b10")
            if saved.results.count == 4 {
                XCTAssertEqual(saved.results[0].stepID, implStep.id)
                XCTAssertTrue(saved.results[0].passed)
                XCTAssertEqual(saved.results[1].stepID, verifyStep.id)
                XCTAssertFalse(saved.results[1].passed)
                XCTAssertEqual(saved.results[1].progress?.criteriaResults?.first?.met, false)
                XCTAssertEqual(saved.results[2].stepID, insertedWriteStepID)
                XCTAssertTrue(saved.results[2].passed)
                XCTAssertEqual(saved.results[2].build, "b11")
                XCTAssertEqual(saved.results[3].stepID, verifyStep.id)
                XCTAssertTrue(saved.results[3].passed)
                XCTAssertEqual(saved.results[3].progress?.criteriaResults?.first?.met, true)
            }
            XCTAssertEqual(saved.completionVerdict.resolvedFailures.count, 1)
            XCTAssertEqual(saved.completionVerdict.resolvedFailures.first?.stepID, verifyStep.id)
            XCTAssertTrue(saved.events?.contains(where: { $0.kind == .managed && $0.text.hasPrefix("Owner approved new write action:") }) == true)
            XCTAssertTrue(saved.events?.contains(where: { $0.kind == .revised }) == true)
        }

        for execution in activeExecutions where execution.isActive {
            execution.shutdown(appClosing: false)
        }
        service.stop()
        for _ in 0..<300 where AgentProcesses.count != 0 { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertEqual(AgentProcesses.count, 0, "local helper processes did not stop")
    }

    /// A revision the coordinator never got does not stay pending (BUG-142). macOS had removed the runtime's TLS identity, the replan
    /// request failed, and the revision kept in the run held back every later revision. The run stays paused as it was.
    @MainActor func testAnUndeliveredRevisionIsWithdrawn() async throws {
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "amd64"
        #endif
        let path = ProcessInfo.processInfo.environment["MARKVIEW_TEST_RUNTIME"]
            ?? Bundle.main.resourceURL?.appendingPathComponent("Cockpit/" + architecture).path
        let runtime = try XCTUnwrap(path, "The packaged runtime path is unavailable")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cockpit-undelivered-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { if AgentProcesses.count == 0 { try? FileManager.default.removeItem(at: root) } }
        let service = CockpitService(root: root, bundled: URL(fileURLWithPath: runtime))
        defer { service.stop() }
        let check = CockpitStep(title: "Check access", agent: "Codex", assignment: "Check access", completionCondition: "Access works",
                                isPrerequisite: true)
        let plan = CockpitPlan(goal: "Check", controls: CockpitControls(), scenarios: [], steps: [check], successCriteria: ["Done"],
                               unavailableOutcomes: [], alternatives: [], productionQA: nil)
        let execution = CockpitExecution(root: root, service: service) { _ in
            CockpitHostReply(result: CockpitHostResult(passed: false, detail: "Access denied", build: "", neededInput: "A permission"), error: "")
        }
        defer { execution.shutdown(appClosing: false) }
        try await execution.start(plan: plan, approval: try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false)), step: 0)
        for _ in 0..<150 where !(execution.state?.status == "paused" && execution.record?.steps[0].status == .failed) {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        guard execution.state?.status == "paused", execution.record?.steps[0].status == .failed else {
            throw CockpitFixtureFailure("the failed prerequisite did not pause the run: \(execution.state?.status ?? "nil")")
        }
        let endpoint = try await service.start()
        for file in [endpoint.tls.ca, endpoint.tls.cert, endpoint.tls.key] { try FileManager.default.removeItem(atPath: file) }
        var revised = plan
        revised.steps[0].assignment = "Check access with the new account"
        var refused: Error?
        do {
            try await execution.replan(revised, approval: try XCTUnwrap(CockpitApproval(plan: revised, productionConfirmed: false)), step: 0)
        } catch {
            refused = error
        }
        let saved = try CockpitRunStore.load(try XCTUnwrap(execution.runID), root: root)
        guard refused != nil, execution.record?.pendingRevision == nil, saved.pendingRevision == nil,
              saved.status == .paused, saved.plan == plan else {
            throw CockpitFixtureFailure("an undelivered revision stayed pending or changed the run: error=\(String(describing: refused)), "
                                        + "pending=\(saved.pendingRevision != nil), status=\(saved.status)")
        }
    }

    /// A change accepted while a step ran, and starting after it, is withdrawn when that step stops for the owner: the failed step is
    /// never skipped by it, the record drops it and marks the accepted proposal withdrawn (cockpit-runs-to-the-end-the-supervisor-decides).
    @MainActor func testALaterRevisionIsWithdrawnWhenTheRunningStepStopsForTheOwner() async throws {
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "amd64"
        #endif
        let path = ProcessInfo.processInfo.environment["MARKVIEW_TEST_RUNTIME"]
            ?? Bundle.main.resourceURL?.appendingPathComponent("Cockpit/" + architecture).path
        let runtime = try XCTUnwrap(path, "The packaged runtime path is unavailable")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cockpit-later-revision-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { if AgentProcesses.count == 0 { try? FileManager.default.removeItem(at: root) } }
        let service = CockpitService(root: root, bundled: URL(fileURLWithPath: runtime))
        defer { service.stop() }
        let build = CockpitStep(title: "Build", agent: "Codex", assignment: "Build", completionCondition: "Built")
        let decide = CockpitStep(title: "Prepare hosting", agent: "Codex", assignment: "Prepare the hosting project", completionCondition: "Prepared",
                                 isPrerequisite: true)
        let publish = CockpitStep(title: "Publish", agent: "Codex", assignment: "Publish", completionCondition: "Published")
        let plan = CockpitPlan(goal: "Launch", controls: CockpitControls(), scenarios: [], steps: [build, decide, publish],
                               successCriteria: ["Live"], unavailableOutcomes: [], alternatives: [], productionQA: nil)
        let latch = Latch(), events = Events()
        let execution = CockpitExecution(root: root, service: service) { task in
            await events.add(task)
            guard task.step.id == decide.id.uuidString else {
                return CockpitHostReply(result: CockpitHostResult(passed: true, detail: "Done", build: ""), error: "")
            }
            await latch.wait()
            return CockpitHostReply(result: CockpitHostResult(passed: false, detail: "The owner must approve the plan", build: "",
                                                              neededInput: "Approve the paid plan"), error: "")
        }
        defer { execution.shutdown(appClosing: false) }
        try await execution.start(plan: plan, approval: try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false)), step: 0)
        for _ in 0..<150 where execution.record?.steps[1].status != .running { try await Task.sleep(nanoseconds: 100_000_000) }
        guard execution.record?.steps[1].status == .running, let running = execution.record else {
            throw CockpitFixtureFailure("the second step did not start: \(execution.record?.steps.map(\.status) ?? [])")
        }

        // While step 2 runs: a privacy step before Publish, accepted in the conversation, waits for the step boundary.
        let draft = CockpitConversation.Draft(summary: "Add the privacy page", steps: [
            .init(from: 0, title: "Privacy page", assignment: "Write the privacy page", completionCondition: "Written", isPrerequisite: false),
            .init(from: 3, title: "", assignment: "", completionCondition: "", isPrerequisite: false)])
        let proposal = try XCTUnwrap(CockpitConversation.proposal(draft, for: running))
        let revised = try XCTUnwrap(CockpitConversation.revisedPlan(proposal, run: running))
        let message = CockpitConversation.Message(at: Date(), author: .supervisor, text: "Added the privacy page.", proposal: proposal)
        await execution.changeConversation { $0.add(message); $0.decide(message.id, accepted: true, at: Date()) }
        try await execution.replan(revised, approval: try XCTUnwrap(CockpitApproval(plan: revised, productionConfirmed: false, review: CockpitLaunchReview(startingStep: proposal.from))),
                                   step: proposal.from)
        for _ in 0..<50 where execution.state?.pendingFingerprint.isEmpty != false { try await Task.sleep(nanoseconds: 100_000_000) }
        guard execution.record?.pendingRevision != nil, execution.state?.pendingFingerprint.isEmpty == false else {
            throw CockpitFixtureFailure("the change did not wait for the step boundary")
        }

        await latch.release()
        for _ in 0..<150 where !(execution.state?.status == "paused" && execution.record?.pendingRevision == nil) {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let saved = try CockpitRunStore.load(try XCTUnwrap(execution.runID), root: root)
        let ran = await events.tasks.map(\.step.title)
        guard execution.state?.status == "paused", saved.status == .paused, saved.plan == plan, saved.pendingRevision == nil,
              saved.steps.map(\.status) == [.passed, .failed, .waiting], ran == ["Build", "Prepare hosting"],
              saved.conversation?.messages.last?.proposal?.withdrawn == true else {
            throw CockpitFixtureFailure("the later revision was not withdrawn: status=\(saved.status), steps=\(saved.steps.map(\.status)), ran=\(ran), "
                                        + "pending=\(saved.pendingRevision != nil), withdrawn=\(String(describing: saved.conversation?.messages.last?.proposal?.withdrawn))")
        }
        XCTAssertTrue(CockpitAutopilot.decides(saved), "the stop goes to the supervisor")
    }

    /// Stop interrupts the step that was running, and the stopped run goes on from that step with the steps that passed kept (BUG-143).
    /// The step's agent hangs until the stop cancels it, as the pickup-sim agent stayed silent for 72 minutes.
    @MainActor func testAStoppedRunContinuesFromTheStepItStoppedOn() async throws {
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "amd64"
        #endif
        let path = ProcessInfo.processInfo.environment["MARKVIEW_TEST_RUNTIME"]
            ?? Bundle.main.resourceURL?.appendingPathComponent("Cockpit/" + architecture).path
        let runtime = try XCTUnwrap(path, "The packaged runtime path is unavailable")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cockpit-stopped-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { if AgentProcesses.count == 0 { try? FileManager.default.removeItem(at: root) } }
        let service = CockpitService(root: root, bundled: URL(fileURLWithPath: runtime))
        defer { service.stop() }
        let prepare = CockpitStep(title: "Prepare", agent: "Codex", assignment: "Prepare", completionCondition: "Prepared")
        let build = CockpitStep(title: "Build", agent: "Codex", assignment: "Build", completionCondition: "Built")
        let verify = CockpitStep(title: "Verify", agent: "Codex", assignment: "Verify", completionCondition: "Verified")
        let plan = CockpitPlan(goal: "Deliver", controls: CockpitControls(), scenarios: [], steps: [prepare, build, verify],
                               successCriteria: ["Done"], unavailableOutcomes: [], alternatives: [], productionQA: nil)
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
        let hanging = CockpitExecution(root: root, service: service) { task in
            if task.step.id == build.id.uuidString {
                try? await Task.sleep(nanoseconds: 300_000_000_000)
                return CockpitHostReply(result: CockpitHostResult(passed: false, detail: "", build: ""), error: "The step was cancelled.")
            }
            return CockpitHostReply(result: CockpitHostResult(passed: true, detail: "Done", build: ""), error: "")
        }
        defer { hanging.shutdown(appClosing: false) }
        try await hanging.start(plan: plan, approval: approval, step: 0)
        for _ in 0..<150 where hanging.record?.steps[1].status != .running { try await Task.sleep(nanoseconds: 100_000_000) }
        guard hanging.record?.steps[1].status == .running else { throw CockpitFixtureFailure("the second step did not start") }
        try await hanging.control("stop")
        for _ in 0..<300 where hanging.isActive { try await Task.sleep(nanoseconds: 100_000_000) }
        let stopped = try CockpitRunStore.load(try XCTUnwrap(hanging.runID), root: root)
        // The live record is what the run screen shows; the saved one is what a later launch continues.
        guard !hanging.isActive, hanging.record?.steps.map(\.status) == [.passed, .interrupted, .waiting],
              stopped.status == .stopped, stopped.steps.map(\.status) == [.passed, .interrupted, .waiting],
              CockpitRunPhase(run: stopped, coordinator: nil) == .interrupted else {
            throw CockpitFixtureFailure("a stop did not interrupt the running step: active=\(hanging.isActive), status=\(stopped.status), "
                                        + "steps=\(stopped.steps.map(\.status))")
        }
        let events = Events()
        let continuing = CockpitExecution(root: root, service: service) { task in
            await events.add(task)
            return CockpitHostReply(result: CockpitHostResult(passed: true, detail: "Done", build: ""), error: "")
        }
        defer { continuing.shutdown(appClosing: false) }
        try await continuing.start(plan: plan, approval: approval, step: 1, recovering: stopped)
        for _ in 0..<150 where continuing.state?.status != "finished" { try await Task.sleep(nanoseconds: 100_000_000) }
        let finished = try CockpitRunStore.load(stopped.id, root: root)
        let ran = await events.tasks.map(\.step.id)
        guard continuing.state?.status == "finished", finished.status == .finished, ran == [build.id.uuidString, verify.id.uuidString],
              finished.steps.map(\.status) == [.passed, .passed, .passed],
              finished.results.contains(where: { $0.stepID == build.id && $0.interrupted == true }) else {
            throw CockpitFixtureFailure("the stopped run did not go on from its interrupted step: status=\(finished.status), "
                                        + "ran=\(ran.count) steps, steps=\(finished.steps.map(\.status))")
        }
    }

    /// talk-to-the-supervisor-of-a-paused-cockpit: a run paused on a failed prerequisite when MarkView closed is no window's run any
    /// more. The person's decisions and the change of the remaining plan they accepted reach a new workflow, which goes on from the
    /// failed step with the revised plan and keeps the passed step and every earlier result.
    @MainActor func testAPausedRunNoWindowRunsGoesOnWithTheAcceptedPlan() async throws {
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "amd64"
        #endif
        let path = ProcessInfo.processInfo.environment["MARKVIEW_TEST_RUNTIME"]
            ?? Bundle.main.resourceURL?.appendingPathComponent("Cockpit/" + architecture).path
        let runtime = try XCTUnwrap(path, "The packaged runtime path is unavailable")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cockpit-conversation-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { if AgentProcesses.count == 0 { try? FileManager.default.removeItem(at: root) } }
        let service = CockpitService(root: root, bundled: URL(fileURLWithPath: runtime))
        defer { service.stop() }
        let write = CockpitStep(title: "Write", agent: "Codex", assignment: "Write the app", completionCondition: "Written")
        let host = CockpitStep(title: "Prepare hosting", agent: "Codex", assignment: "Prepare the hosting project", completionCondition: "Prepared",
                               isPrerequisite: true)
        let publish = CockpitStep(title: "Publish", agent: "Codex", assignment: "Publish", completionCondition: "Published")
        let verify = CockpitStep(title: "Verify", agent: "Codex", assignment: "Verify", completionCondition: "Verified")
        let plan = CockpitPlan(goal: "Launch", controls: CockpitControls(), scenarios: [], steps: [write, host, publish, verify],
                               successCriteria: ["Live"], unavailableOutcomes: [], alternatives: [], productionQA: nil)
        let approval = try XCTUnwrap(CockpitApproval(plan: plan, productionConfirmed: false))
        let first = CockpitExecution(root: root, service: service) { task in
            let passed = task.step.id != host.id.uuidString
            return CockpitHostReply(result: CockpitHostResult(passed: passed, detail: passed ? "Done" : "The owner must choose the region",
                                                              build: "", neededInput: passed ? nil : "Choose the region"), error: "")
        }
        try await first.start(plan: plan, approval: approval, step: 0)
        for _ in 0..<150 where !(first.state?.status == "paused" && first.record?.steps[1].status == .failed) {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        guard first.record?.steps.map(\.status) == [.passed, .failed, .waiting, .waiting] else {
            throw CockpitFixtureFailure("the prerequisite did not pause the run: \(first.record?.steps.map(\.status) ?? [])")
        }
        first.shutdown()
        var paused = try CockpitRunStore.load(try XCTUnwrap(first.runID), root: root)
        guard paused.status == .paused, CockpitConversation.isOffered(for: paused) else {
            throw CockpitFixtureFailure("the closed run does not wait for the person: status=\(paused.status)")
        }
        // What the conversation leaves in the record before the run goes on: the decision as the person's direct response, and the
        // accepted proposal that publishes in the hosting step.
        let draft = CockpitConversation.Draft(summary: "Publish as part of hosting", steps: [
            .init(from: 2, title: "Prepare hosting and publish", assignment: "Prepare the hosting project in Frankfurt and publish",
                  completionCondition: "Published", isPrerequisite: true),
            .init(from: 4, title: "", assignment: "", completionCondition: "", isPrerequisite: false),
        ])
        let proposal = try XCTUnwrap(CockpitConversation.proposal(draft, for: paused))
        let revised = try XCTUnwrap(CockpitConversation.revisedPlan(proposal, run: paused))
        let revisedApproval = try XCTUnwrap(CockpitApproval(plan: revised, productionConfirmed: false, review: CockpitLaunchReview(startingStep: proposal.from)))
        var conversation = CockpitConversation()
        conversation.decided = ["Region: Frankfurt"]
        paused.changeConversation { $0.decided = ["Region: Frankfurt"]; $0.delivered = ["Region: Frankfurt"] }
        for note in conversation.decisionNotes(at: Date()) { paused.addNote(note) }
        try CockpitRunStore.save(paused, root: root)

        let events = Events()
        let holder = ManagedHolder()
        let continuing = CockpitExecution(root: root, service: service) { task in
            await events.add(task)
            let heard = await MainActor.run { holder.execution?.liveNotes.contains { $0.text == "Decision: Region: Frankfurt" } == true }
            return CockpitHostReply(result: CockpitHostResult(passed: heard, detail: heard ? "Done" : "No decision heard", build: ""), error: "")
        }
        holder.execution = continuing
        defer { continuing.shutdown(appClosing: false) }
        try await continuing.start(plan: revised, approval: revisedApproval, step: proposal.from, recovering: paused)
        for _ in 0..<150 where continuing.state?.status != "finished" { try await Task.sleep(nanoseconds: 100_000_000) }
        let finished = try CockpitRunStore.load(paused.id, root: root)
        let ran = await events.tasks.map(\.step.title)
        guard continuing.state?.status == "finished", finished.status == .finished, ran == ["Prepare hosting and publish", "Verify"],
              finished.plan.steps.map(\.title) == ["Write", "Prepare hosting and publish", "Verify"],
              finished.steps.map(\.status) == [.passed, .passed, .passed],
              finished.steps[0].detail == "Done",
              finished.results.contains(where: { $0.stepID == host.id && !$0.passed }),
              finished.conversation?.decided == ["Region: Frankfurt"] else {
            throw CockpitFixtureFailure("the paused run did not go on with the accepted plan: status=\(finished.status), ran=\(ran), "
                                        + "steps=\(finished.steps.map(\.status))")
        }
    }
}

private struct RoutedPrerequisiteResult: Sendable {
    var reply: CockpitHostReply
    var decision: CockpitRecoveryDecision?
}

private struct RoutedFinalResult: Sendable {
    var reply: CockpitHostReply
    var verdict: CockpitCompletionVerdict?
    var decision: CockpitPostVerificationDecision?
}

/// Shared strict-concurrency-safe helpers for the unattended continuation packaged-runtime integration test.
private enum UnattendedRuntimeFixture {
    @MainActor
    static func waitUntil(timeoutSeconds: Double = 20, _ condition: @MainActor () -> Bool) async throws {
        let iterations = Int(timeoutSeconds * 10)
        for _ in 0..<iterations where !condition() {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    @MainActor
    static func stopPaused(_ execution: CockpitExecution) async throws {
        try await execution.control("stop")
        try await waitUntil { !execution.isActive }
        XCTAssertFalse(execution.isActive, "paused execution did not stop cleanly")
    }

    static func criterionProgress(
        criterion: String,
        evidence: String,
        passNumber: Int = 1,
        met: Bool = true
    ) -> CockpitProgress {
        CockpitProgress(
            passNumber: passNumber,
            activity: "Final verification",
            scenarioCoverage: [],
            bugs: [],
            fixes: [],
            latestChange: evidence,
            blockers: [],
            buildLogPath: nil,
            criteriaResults: [CockpitCriterionResult(criterion: criterion, met: met, evidence: evidence)]
        )
    }

    @MainActor
    static func routePrerequisiteFailure(
        reply initialReply: CockpitHostReply,
        task: CockpitHostTask,
        execution: CockpitExecution
    ) -> RoutedPrerequisiteResult {
        var reply = initialReply
        guard let run = execution.record,
              let stepID = UUID(uuidString: task.step.id),
              let stepIndex = run.plan.steps.firstIndex(where: { $0.id == stepID }) else {
            return RoutedPrerequisiteResult(reply: reply, decision: nil)
        }
        let step = run.plan.steps[stepIndex]
        let tried = execution.triedRemedies(forStep: task.step.id)
        let priorFailureDetails = run.allResults
            .filter { $0.stepID == stepID && !$0.passed }
            .map(\.detail)
        let attemptsUsed = task.recoveryAttempt ?? (run.recoveryAttempts ?? 0)
        let maxAttempts = step.recovery?.boundedAttempts ?? CockpitStepRecovery.maxAllowedAttempts
        let decision = CockpitRecoveryPlanner.diagnose(CockpitRecoveryRequest(
            step: step,
            plan: run.plan,
            failure: CockpitFailureReport(
                detail: reply.result.detail,
                neededInput: reply.result.neededInput,
                cause: reply.result.failureCause,
                priorDetails: priorFailureDetails
            ),
            attempts: CockpitAttemptBudget(used: attemptsUsed, max: maxAttempts, tried: tried),
            conditions: CockpitRecoveryConditions(
                liveSwitches: execution.liveCuts,
                limits: CockpitRunLimits(remainingTimeSeconds: execution.remainingTimeSeconds(), remainingFixCycles: execution.remainingFixCycles())
            )
        ))
        switch decision {
        case .tryRemedy(let assignment, _):
            if task.recoveryAttempt == nil,
               let primary = step.recovery?.trimmedAssignment,
               !primary.isEmpty,
               !tried.contains(primary) {
                reply.result.nextRecoveryAssignment = primary
                reply.result.pauseForOwner = nil
                return RoutedPrerequisiteResult(reply: reply, decision: decision)
            }
            reply.result.nextRecoveryAssignment = assignment
            reply.result.pauseForOwner = nil
        case .proposeSubstitution:
            reply.result.pauseForOwner = true
            reply.result.nextRecoveryAssignment = nil
            reply.result.nextRecoveryReadOnly = nil
        case .pauseForOwner(let cause, let neededAction, let externalAuth):
            reply.result.pauseForOwner = true
            reply.result.nextRecoveryAssignment = nil
            reply.result.nextRecoveryReadOnly = nil
            if reply.result.neededInput?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
                reply.result.neededInput = neededAction
            }
            let passedCount = run.steps.filter { $0.status == .passed }.count
            let summary = CockpitText.firstLine(reply.result.detail)
            execution.setPauseHandoff(CockpitPauseHandoff(
                stepID: stepID,
                stepNumber: stepIndex + 1,
                stepTitle: step.title,
                cause: cause,
                causeSummary: summary.isEmpty ? "\(step.title) could not proceed." : summary,
                triedActions: [],
                neededAction: neededAction,
                externalAuthorizationRequired: externalAuth,
                recommendedActions: [.retryStep, .openPlanForReview],
                preservedPassedSteps: passedCount
            ))
        }
        return RoutedPrerequisiteResult(reply: reply, decision: decision)
    }

    @MainActor
    static func routeFinalVerification(
        reply initialReply: CockpitHostReply,
        task: CockpitHostTask,
        execution: CockpitExecution
    ) -> RoutedFinalResult {
        var reply = initialReply
        guard let run = execution.record,
              let stepID = UUID(uuidString: task.step.id),
              let stepIndex = run.plan.steps.firstIndex(where: { $0.id == stepID }) else {
            return RoutedFinalResult(reply: reply, verdict: nil, decision: nil)
        }
        let finalStep = run.plan.steps[stepIndex]
        let preview = run.previewingStepResult(
            stepID: stepID,
            .init(passed: reply.result.passed,
            detail: reply.result.detail,
            build: reply.result.build,
            scenarioID: reply.result.scenarioID,
            qaRunID: reply.result.qaRunID,
            progress: reply.result.progress,
            neededInput: reply.result.neededInput,
            recoveryAttempt: nil,
            failureCause: reply.result.failureCause)
        )
        let verdict = CockpitCompletionVerifier.evaluate(preview)
        if verdict.status == .succeeded && reply.result.passed {
            if run.pendingWriteApproval != nil {
                execution.setPendingWriteApproval(nil)
            }
            return RoutedFinalResult(reply: reply, verdict: verdict, decision: .verified)
        }
        let decision = CockpitCompletionVerifier.planPostVerification(CockpitPostVerificationRequest(
            run: preview,
            finalStep: finalStep,
            verdict: verdict,
            failure: CockpitFailureReport(detail: reply.result.detail, neededInput: reply.result.neededInput, cause: reply.result.failureCause),
            attempts: CockpitAttemptBudget(
                used: run.recoveryAttempts ?? 0,
                max: CockpitStepRecovery.maxAllowedAttempts,
                tried: execution.triedRemedies(forStep: task.step.id)
            ),
            conditions: CockpitRecoveryConditions(
                liveSwitches: execution.liveCuts,
                limits: CockpitRunLimits(remainingTimeSeconds: execution.remainingTimeSeconds(), remainingFixCycles: execution.remainingFixCycles())
            )
        ))
        let passedCount = preview.steps.prefix(stepIndex).filter { $0.status == .passed }.count
        switch decision {
        case .verified:
            break
        case .gatherFreshEvidence(let assignment, _, _):
            reply.result.passed = false
            reply.result.nextRecoveryAssignment = assignment
            reply.result.nextRecoveryReadOnly = true
            reply.result.pauseForOwner = nil
        case .invokeAuthorizedRepair(let assignment, _, _):
            reply.result.passed = false
            reply.result.nextRecoveryAssignment = assignment
            reply.result.nextRecoveryReadOnly = false
            reply.result.pauseForOwner = nil
        case .requestOwnerWriteApproval(let proposedAction, let missingCriteria, let reason):
            reply.result.passed = false
            reply.result.nextRecoveryAssignment = nil
            reply.result.nextRecoveryReadOnly = nil
            reply.result.pauseForOwner = true
            reply.result.neededInput = proposedAction
            let request = CockpitPendingWriteApproval(
                stepID: finalStep.id,
                missingCriteria: missingCriteria,
                proposedAction: proposedAction,
                reason: reason
            )
            execution.setPendingWriteApproval(request)
            let handoff = CockpitPauseHandoff.makeForPendingWrite(
                step: CockpitPauseStep(id: finalStep.id, number: stepIndex + 1, title: finalStep.title),
                request: CockpitPendingWriteRequest(missingCriteria: missingCriteria, proposedAction: proposedAction, reason: reason),
                history: CockpitPausedWork(triedActions: [], preservedPassedSteps: passedCount)
            )
            execution.setPauseHandoff(handoff)
        case .pauseForOwner(let cause, let neededAction, let externalAuth):
            reply.result.passed = false
            reply.result.nextRecoveryAssignment = nil
            reply.result.nextRecoveryReadOnly = nil
            reply.result.pauseForOwner = true
            if reply.result.neededInput?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
                reply.result.neededInput = neededAction
            }
            execution.setPauseHandoff(CockpitPauseHandoff(
                stepID: finalStep.id,
                stepNumber: stepIndex + 1,
                stepTitle: finalStep.title,
                cause: cause,
                causeSummary: verdict.summary,
                triedActions: [],
                neededAction: neededAction,
                externalAuthorizationRequired: externalAuth,
                recommendedActions: [.retryStep, .openPlanForReview],
                preservedPassedSteps: passedCount
            ))
        }
        return RoutedFinalResult(reply: reply, verdict: verdict, decision: decision)
    }
}

/// Captures planner and completion-verifier decisions emitted inside host task handlers.
private actor DecisionLog {
    private(set) var recoveries: [CockpitRecoveryDecision] = []
    private(set) var verdicts: [CockpitCompletionVerdict] = []
    private(set) var postVerifications: [CockpitPostVerificationDecision] = []
    func addRecovery(_ decision: CockpitRecoveryDecision) { recoveries.append(decision) }
    func addVerdict(_ verdict: CockpitCompletionVerdict) { verdicts.append(verdict) }
    func addPostVerification(_ decision: CockpitPostVerificationDecision) { postVerifications.append(decision) }
}

/// When each host task of a run began and ended, by step id.
private actor Spans {
    private(set) var tasks: [CockpitHostTask] = []
    private(set) var begins: [String: Date] = [:]
    private(set) var ends: [String: Date] = [:]
    func began(_ task: CockpitHostTask) { tasks.append(task); begins[task.step.id] = Date() }
    func ended(_ id: String) { ends[id] = Date() }
}

/// The execution a managed fixture's host handler reads its run from.
@MainActor private final class ManagedHolder {
    var execution: CockpitExecution?
}
