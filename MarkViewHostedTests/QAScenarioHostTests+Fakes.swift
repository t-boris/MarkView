import Foundation
import os
import XCTest
@testable import MarkView

extension QAScenarioHostTests {
    enum RunTestError: Error, LocalizedError {
        case refused
        var errorDescription: String? { "refused" }
    }

    // unchecked Sendable: a test double; the run reads and writes it from one task at a time and the test reads it after the run.
    final class FakeDriver: QAActorDriver, @unchecked Sendable {
        let request: QADriverRequest
        var opened: [String] = []
        var performed: [QAAction] = []
        var failing: Set<String> = []
        var armed: [QAFault] = []
        var hits = 0
        var closed = false
        var evidence: QAPageEvidence?
        var measured = 0
        var viewportOnly = false
        var scrollLimit: Int?
        var scopeMarker = ""
        private var changes = 0
        init(_ request: QADriverRequest) { self.request = request }
        func open(_ address: String) async throws { opened.append(address) }
        func observe() async throws -> QAObservation {
            QAObservation(address: request.address + "/page", title: "Page", snapshot: "view " + String(repeating: "x", count: viewportOnly ? 1 : changes + 1) + "\n[e1] button \"Go\"" + scopeMarker, positionSignature: viewportOnly ? String(changes) : "")
        }
        func perform(_ action: QAAction) async throws -> String {
            if failing.contains(action.summary) { throw RunTestError.refused }
            performed.append(action)
            if action.kind != .http && action.kind != .wait { changes = min(changes + 1, scrollLimit ?? Int.max) }
            return "ok"
        }
        func screenshot() async -> Data? { Data([1, 2, 3]) }
        func arm(_ fault: QAFault) async throws { armed.append(fault) }
        func faultHits() async -> Int { hits }
        func measure() async -> QAPageEvidence? { measured += 1; return evidence }
        func close() async { closed = true }
    }

    // unchecked Sendable: the fixture is configured before one run and inspected only after that run finishes; `lock` guards the
    // drivers, which branches running side by side make at the same time.
    final class FakeFactory: QADriverFactory, @unchecked Sendable {
        private let lock = NSLock()
        private var made: [FakeDriver] = []
        var drivers: [FakeDriver] { lock.withLock { made } }
        var tagScopes = false
        var failFor: Set<String> = []
        var failing: Set<String> = []
        var hits = 0
        var evidence: QAPageEvidence?
        var viewportOnly = false
        var scrollLimit: Int?
        func makeDriver(_ request: QADriverRequest) async throws -> QAActorDriver {
            if failFor.contains(request.actor?.id ?? "setup") { throw RunTestError.refused }
            let driver = FakeDriver(request)
            driver.viewportOnly = viewportOnly
            driver.scrollLimit = scrollLimit
            driver.failing = failing
            driver.evidence = evidence
            driver.hits = hits
            lock.withLock {
                if tagScopes { driver.scopeMarker = "\nscope-\(made.count)" }
                made.append(driver)
            }
            return driver
        }
        func driver(_ actor: String?) -> FakeDriver? { drivers.first { $0.request.actor?.id == actor } }
    }

    // unchecked Sendable: the lock guards every access to the recorded confirmation IDs.
    final class ConfirmationLog: @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [String] = []
        func append(_ id: String) { lock.withLock { recorded.append(id) } }
        var values: [String] { lock.withLock { recorded } }
    }

    // unchecked Sendable: the runner owns the fixture during a run; the waiting test reads it only after completion.
    final class ScriptedAssistant: QAAssistant, @unchecked Sendable {
        var script: [String: [[String: Any]]]
        var prompts: [String] = []
        var systems: [String] = []
        var failure: Error?
        var cancelOnCall: Int?
        var respond: ((String) -> [String: Any]?)?
        private var calls = 0
        init(_ script: [String: [[String: Any]]] = [:]) { self.script = script }
        func decide(system: String, prompt: String, schema: [String: Any], isolation: isolated (any Actor)?) async throws -> Any? {
            calls += 1
            prompts.append(prompt)
            systems.append(system)
            if let failure { throw failure }
            if calls == cancelOnCall { withUnsafeCurrentTask { $0?.cancel() } }
            if let response = respond?(prompt) { return response }
            for title in script.keys where prompt.contains("): \(title)\n") {
                if var queue = script[title], !queue.isEmpty { let next = queue.removeFirst(); script[title] = queue; return next }
            }
            return ["move": "done", "narration": "Done.", "action": ["kind": "none"], "reason": "", "blockReason": ""] as [String: Any]
        }
        func asked(_ title: String) -> Bool { prompts.contains { $0.contains("): \(title)\n") } }
    }

    func move(_ kind: String, _ ref: String = "e1", _ narration: String = "Doing it", with input: MoveInput = MoveInput()) -> [String: Any] {
        ["move": "act", "narration": narration, "action": ["kind": kind, "ref": ref, "text": input.text, "url": input.url, "method": input.method, "direction": "", "amount": 0], "reason": "", "blockReason": ""]
    }
    func finished(_ narration: String = "Done.") -> [String: Any] { ["move": "done", "narration": narration, "action": ["kind": "none"], "reason": "", "blockReason": ""] }
    func notMet(_ reason: String) -> [String: Any] { ["move": "notMet", "narration": "Looking", "action": ["kind": "none"], "reason": reason, "blockReason": ""] }
    func stuck(_ reason: String, _ block: String) -> [String: Any] { ["move": "blocked", "narration": "Stuck", "action": ["kind": "none"], "reason": reason, "blockReason": block] }

    /// What an action of a scripted answer carries besides the element it acts on.
    struct MoveInput {
        var text = ""
        var url = ""
        var method = ""
    }

    /// How one scripted run differs from the passing run of the main line.
    struct RunOptions {
        var scenario: QAScenario?
        var target = "local"
        var branches: [String]?
        var script: [String: [[String: Any]]] = [:]
        var saved: Set<QALoginReference>?
        var approve = true
        var confirm = true
        var config = QARunner.Config()
        var control = QARunControl()
        var sessions = QARunSessions()
        var observe: ((QARunEvent) -> Void)?
        var prepare: (FakeFactory, ScriptedAssistant) -> Void = { _, _ in }
    }

    struct RunSetup {
        var record: QARunRecord
        var factory: FakeFactory
        var assistant: ScriptedAssistant
        var recorder: QAEventRecorder
        var asked: [String]
        var gate: QAGate
        var result: QACheckResult? { record.results.first }
    }

    func runScenario(_ options: RunOptions) -> RunSetup {
        var scenario = options.scenario ?? localShop
        scenario.clearSelection()
        for branch in options.branches ?? [mainLine] { scenario.setSelected(branch, true) }
        let plan = QAPlanner.make(scenario, targetID: options.target, savedLogins: options.saved ?? [localBuyer])
        var gate = QAGate(plan: plan)
        if options.approve { gate.approve(acknowledgedProduction: true) }
        let factory = FakeFactory(), assistant = ScriptedAssistant(options.script), recorder = QAEventRecorder()
        options.prepare(factory, assistant)
        recorder.onEvent = options.observe
        let confirmations = ConfirmationLog()
        var tick = 0.0
        let confirm = options.confirm, now = self.now
        let runner = QARunner(job: QARunJob(id: "r1", scenario: scenario, plan: plan, gate: gate),
                              services: QARunServices(factory: factory, assistant: assistant,
                                                      confirm: { confirmation in confirmations.append(confirmation.id); return confirm }, observer: recorder,
                                                      now: { tick += 1; return now.addingTimeInterval(tick) }),
                              config: options.config, control: options.control, sessions: options.sessions)
        let result = try? runAsync { (await runner.run(), await runner.gate) }.get()
        let record = result?.0 ?? QARunRecord(id: "lost", scenarioID: "", targetID: "", targetKind: .local, selected: [], startedAt: now)
        return RunSetup(record: record, factory: factory, assistant: assistant, recorder: recorder, asked: confirmations.values, gate: result?.1 ?? gate)
    }
}
