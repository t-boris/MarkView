import Combine
import Darwin
import Foundation
import XCTest
@testable import MarkView

@MainActor private final class TerminalCloseTestObserver: TerminalCloseObserver {
    var calls = 0
    func terminalWillClose() { calls += 1 }
}

@MainActor private final class CockpitTestAssistants: AssistantProviding {
    var currentAssistant: CLICompletion.Assistant? { nil }
    var sessions: [TerminalSession] = []
    var shownID: UUID?
    var consoleShows = 0
    var terminalShows: [UUID] = []
    var closedIDs: [UUID] = []
    var terminalFactory: ((TerminalProfile, Bool, String?) -> TerminalSession?)?
    func liveModelReported(_ model: String, terminalID: UUID) {}
    func openAITerminal(_ profile: TerminalProfile, resuming: Bool, model: String?) -> TerminalSession? {
        guard let session = terminalFactory?(profile, resuming, model) else { return nil }
        sessions.append(session)
        shownID = session.id
        return session
    }
    func showAIConsole() { consoleShows += 1 }
    func showAITerminal(_ id: UUID) {
        shownID = id
        terminalShows.append(id)
        consoleShows += 1
    }
    func closeAITerminal(_ id: UUID) {
        closedIDs.append(id)
        sessions.removeAll { $0.id == id }
    }
}

@MainActor private final class TerminalTestConnection: TerminalConnection {
    weak var observer: (any TerminalConnectionObserver)?
    var started = false
    func start() { started = true }
    func write(_ text: String) {}
    func resize(cols: Int, rows: Int) {}
    func stop() {}
}

extension EditorHostTests {
    @MainActor
    func testTerminalEventsFromRealProcess() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("markview-terminal-events-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let terminal = TerminalSession(directory: root, launch: TerminalLaunch(operationCommand: "printf MV_EVENT_OUTPUT; exit 7"))
        defer { terminal.terminate() }
        var first = Data(), second = Data()
        var code: Int32?
        let finished = expectation(description: "PTY process exited")
        let subscriptions = [
            terminal.outputEvents.sink { first.append($0) },
            terminal.outputEvents.sink { second.append($0) },
            terminal.exitEvents.sink { code = $0; finished.fulfill() },
        ]
        terminal.start()
        await fulfillment(of: [finished], timeout: 30)
        XCTAssertEqual(code, 7)
        XCTAssertEqual(first, second)
        XCTAssertTrue(String(decoding: first, as: UTF8.self).contains("MV_EVENT_OUTPUT"))
        withExtendedLifetime(subscriptions) {}
    }

    @MainActor
    func testCockpitSupervisorUsesCurrentStepChoiceAndLiveCut() async throws {
        let assistants = CockpitTestAssistants()
        var choices: [(String?, String?)] = [], exchanges: [CockpitSupervisorExchange] = []
        var cuts = CockpitLiveSwitches()
        let attempt = CockpitAgentAttempt(assistants: assistants, root: FileManager.default.temporaryDirectory,
            inputs: CockpitAttemptInputs(askSupervisor: { _, tool, model in
                choices.append((tool?.rawValue, model))
                return CockpitSupervisor.Answer(text: "Proceed carefully", outOfScope: false)
            }, liveCuts: { cuts }), events: CockpitAttemptEvents(onExchange: { exchanges.append($0) }))
        let firstTool = CLITool.allCases.first!, secondTool = CLITool.allCases.last!
        let step = CockpitHostStep(id: UUID().uuidString, agent: "fixture", assignment: "Check", prerequisite: false)
        let task = CockpitHostTask(step: step, planFingerprint: "fixture", goal: "Check", controls: "{}", successCriteria: [], priorResults: [])
        attempt.supervisorTool = firstTool; attempt.supervisorModel = "first"
        let first = await attempt.supervise(.init(text: "First question"), task: task)
        attempt.supervisorTool = secondTool; attempt.supervisorModel = "second"
        let second = await attempt.supervise(.init(text: "Second question"), task: task)
        cuts.supervisorCut = true
        // Without the supervisor the question is the person's, and the step waits for them (feature assistant questions, REQ-003).
        attempt.stepNumber = 4
        let asking = Task { await attempt.supervise(.init(text: "Third question", options: ["a", "b"], proposed: "a"), task: task) }
        let stepID = try XCTUnwrap(UUID(uuidString: step.id))
        while AssistantQuestions.shared.pending(of: stepID) == nil { await Task.yield() }
        let question = try XCTUnwrap(AssistantQuestions.shared.pending(of: stepID))
        XCTAssertEqual(question.asker.kind, .cockpitStep)
        XCTAssertTrue(question.asker.name.hasPrefix("Cockpit \u{00B7} step 4"))
        XCTAssertNil(question.deadline)
        XCTAssertTrue(AssistantQuestions.shared.answer(question.id, with: "b", in: .conversation))
        XCTAssertFalse(AssistantQuestions.shared.answer(question.id, with: "a"))
        let answered = await asking.value
        XCTAssertEqual(choices.map { $0.0 }, [firstTool.rawValue, secondTool.rawValue])
        XCTAssertEqual(choices.map { $0.1 }, ["first", "second"])
        XCTAssertTrue(first.contains("Proceed carefully"))
        XCTAssertTrue(second.contains("Proceed carefully"))
        XCTAssertTrue(answered.contains("b"))
        XCTAssertEqual(choices.count, 2)
        XCTAssertEqual(exchanges.map(\.person), [nil, nil, .conversation])
    }

    /// BUG-198: what a step's agent asks and what it is answered go whole, to the supervisor and back and into the run's log; a
    /// question too long to pass on is refused with the rule and is not asked.
    @MainActor
    func testAStepsQuestionAndItsAnswerAreNeverCutSilently() async throws {
        let assistants = CockpitTestAssistants()
        var prompts: [String] = [], exchanges: [CockpitSupervisorExchange] = []
        var cuts = CockpitLiveSwitches()
        let answer = "Decide each point as follows. " + String(repeating: "a", count: 5_000) + " END"
        let attempt = CockpitAgentAttempt(assistants: assistants, root: FileManager.default.temporaryDirectory,
            inputs: CockpitAttemptInputs(askSupervisor: { prompt, _, _ in
                prompts.append(prompt)
                return try XCTUnwrap(CockpitSupervisor.parse(["answer": answer, "outOfScope": false]))
            }, liveCuts: { cuts }), events: CockpitAttemptEvents(onExchange: { exchanges.append($0) }))
        let step = CockpitHostStep(id: UUID().uuidString, agent: "fixture", assignment: "Check", prerequisite: false)
        let task = CockpitHostTask(step: step, planFingerprint: "fixture", goal: "Check", controls: "{}", successCriteria: [], priorResults: [])
        let question = CockpitSupervisor.Question(text: "Six points to decide. " + String(repeating: "q", count: 6_000) + " LAST POINT",
                                                  options: ["Keep. " + String(repeating: "o", count: 500) + " OPTION END"],
                                                  proposed: "I would keep it. " + String(repeating: "p", count: 2_000) + " PROPOSAL END")

        let reply = await attempt.supervise(question, task: task)
        XCTAssertEqual(reply, "Supervisor: " + answer, "the agent receives the whole answer")
        XCTAssertEqual(prompts.count, 1)
        XCTAssertTrue(prompts[0].contains(question.text) && prompts[0].contains(question.options[0]) && prompts[0].contains(question.proposed),
                      "the supervisor reads the whole question, its options and its proposed answer")
        XCTAssertEqual(exchanges.map(\.question), [question.text], "the log keeps the question as it was asked")
        XCTAssertEqual(exchanges.map(\.answer), [answer], "and the answer as it was given")

        // Too long to pass on whole: the supervisor is not asked, and the agent is told the size and the bound.
        let huge = CockpitSupervisor.Question(text: String(repeating: "h", count: CockpitSupervisor.exchangeLimit), proposed: "x")
        let refused = await attempt.supervise(huge, task: task)
        XCTAssertEqual(refused, CockpitSupervisor.tooLongReply(CockpitSupervisor.exchangeLimit + 1))
        XCTAssertEqual(prompts.count, 1, "a question that is not passed on is not asked")
        XCTAssertEqual(exchanges.count, 1)

        // Without a supervisor the person answers, on a card with limits of its own: a longer question is refused with that rule.
        // It used to be shortened to one character over the limit, never shown, and answered "the question was taken back".
        cuts.supervisorCut = true
        let toPerson = await attempt.supervise(question, task: task)
        XCTAssertEqual(toPerson, "The person was not asked. The question, each option and the recommendation may have at most 2000 characters.")
        XCTAssertNil(AssistantQuestions.shared.pending(of: try XCTUnwrap(UUID(uuidString: step.id))))
        XCTAssertEqual(exchanges.count, 1)
    }

    @MainActor
    func testCockpitAttemptSurfacesSpecificFailureReasonsAndCleansUpMismatchedTerminal() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cockpit-attempt-" + UUID().uuidString)
        let other = FileManager.default.temporaryDirectory.appendingPathComponent("cockpit-other-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: other)
        }
        let assistants = CockpitTestAssistants()
        let attempt = CockpitAgentAttempt(assistants: assistants, root: root)

        // Unknown agent reports the unrecognized agent name explicitly.
        let unknownTask = CockpitHostTask(
            step: CockpitHostStep(id: UUID().uuidString, agent: "NoSuchAgent", assignment: "Run", prerequisite: false),
            planFingerprint: "fp", goal: "Goal", controls: "{}", successCriteria: [], priorResults: [])
        let unknownReply = await attempt.run(unknownTask)
        XCTAssertTrue(unknownReply.error.contains("NoSuchAgent"))
        XCTAssertTrue(assistants.sessions.isEmpty)

        // Mismatched terminal directory closes and removes the ghost terminal.
        let tool = try XCTUnwrap(CLITool.allCases.first { $0.isMCPServiceEnabled(AgentMCPServer.markviewName) })
        assistants.terminalFactory = { profile, _, _ in TerminalSession(directory: other, profile: profile) }
        let mismatchTask = CockpitHostTask(
            step: CockpitHostStep(id: UUID().uuidString, agent: tool.displayName, assignment: "Run", prerequisite: false),
            planFingerprint: "fp", goal: "Goal", controls: "{}", successCriteria: [], priorResults: [])
        let mismatchReply = await attempt.run(mismatchTask)
        XCTAssertEqual(mismatchReply.error, "The agent terminal is not in the cockpit's project.")
        XCTAssertEqual(assistants.closedIDs.count, 1)
        XCTAssertTrue(assistants.sessions.isEmpty)

        // WorkspaceManager.showAIConsole restores a minimized Agents panel.
        let workspace = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { workspace.composition.close() }
        workspace.chrome.agentsVisible = true
        workspace.chrome.agentsMinimized = true
        workspace.showAIConsole()
        XCTAssertTrue(workspace.chrome.agentsVisible)
        XCTAssertFalse(workspace.chrome.agentsMinimized)
    }

    @MainActor
    func testTerminalConnectionForwardsStateOutputAndExit() {
        let terminal = TerminalSession(directory: FileManager.default.temporaryDirectory)
        let first = TerminalTestConnection(), next = TerminalTestConnection()
        var output = Data(), secondOutput = Data(), exits: [Int32] = []
        let outputObservation = terminal.outputEvents.sink { output.append($0) }
        let secondObservation = terminal.outputEvents.sink { secondOutput.append($0) }
        let exitObservation = terminal.exitEvents.sink { exits.append($0) }
        terminal.connection = first
        first.observer?.connectionDidReceive(Data("early".utf8))
        first.observer?.connectionDidExit(99)
        XCTAssertTrue(output.isEmpty)
        XCTAssertTrue(exits.isEmpty)
        first.observer?.connectionDidChangeState(.online, detail: "Connected")
        if case .online? = terminal.remoteConnectionState?.phase {} else { XCTFail("Expected online state") }
        XCTAssertEqual(terminal.remoteConnectionState?.detail, "Connected")
        XCTAssertNotNil(terminal.remoteConnectionState?.lastSeen)
        terminal.start()
        XCTAssertTrue(first.started)
        first.observer?.connectionDidReceive(Data("hello".utf8))
        XCTAssertEqual(secondOutput, Data("hello".utf8))
        secondObservation.cancel()
        first.observer?.connectionDidReceive(Data(" again".utf8))
        first.observer?.connectionDidExit(7)
        XCTAssertEqual(output, Data("hello again".utf8))
        XCTAssertEqual(secondOutput, Data("hello".utf8))
        XCTAssertEqual(exits, [7])
        XCTAssertFalse(terminal.isRunning)
        terminal.connection = next
        XCTAssertNil(first.observer)
        XCTAssertNotNil(next.observer)
        terminal.terminate()
        withExtendedLifetime((outputObservation, exitObservation)) {}
    }

    /// A closed terminal keeps its PTY master open while a dispatch source still watches it and closes it afterwards.
    /// Closing it in the same call as the cancellation is an error in libdispatch that ended the app (BUG-147).
    @MainActor
    func testAClosedTerminalClosesItsPTYOnlyAfterItsSourcesLetGo() async throws {
        func masters() -> Set<Int32> { Set((0..<getdtablesize()).filter { ptsname($0) != nil }) }
        let before = masters()
        // A raw terminal whose program never reads: the input stays queued, so the write source of every terminal is
        // waiting for its PTY (a terminal in line mode would drop the excess instead).
        let terminals = (0..<6).map { _ in
            TerminalSession(directory: FileManager.default.temporaryDirectory,
                            launch: TerminalLaunch(operationCommand: "stty raw -echo && printf MV_RAW_READY && sleep 30"))
        }
        var buffers = Array(repeating: "", count: terminals.count)
        let subscriptions = terminals.enumerated().map { index, terminal in
            terminal.outputEvents.sink { buffers[index] += String(decoding: $0, as: UTF8.self) }
        }
        terminals.forEach { $0.start() }
        let opened = masters().subtracting(before)
        XCTAssertEqual(opened.count, terminals.count, "one PTY master per terminal")
        // Wait until every shell has actually switched its line discipline to raw mode before queuing the write.
        let readyDeadline = Date().addingTimeInterval(15)
        while buffers.contains(where: { !$0.contains("MV_RAW_READY") }), Date() < readyDeadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(buffers.allSatisfy { $0.contains("MV_RAW_READY") }, "every terminal switched to raw mode")
        terminals.forEach { $0.write(String(repeating: "x", count: 200_000)) }
        XCTAssertTrue(terminals.allSatisfy { ($0.input?.pendingCount ?? 0) > 0 }, "every terminal has queued bytes waiting on its write source")
        terminals.forEach { $0.terminate() }
        // The write sources cancel on the main queue, which has not run since: no master may be closed yet.
        XCTAssertEqual(masters().intersection(opened), opened, "no master is closed while a source still watches it")
        let deadline = Date().addingTimeInterval(10)
        while !masters().isDisjoint(with: opened), Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertTrue(masters().isDisjoint(with: opened), "every master is closed once its sources have let go")
        XCTAssertTrue(terminals.allSatisfy { !$0.isRunning })
        withExtendedLifetime(subscriptions) {}
    }

    @MainActor
    func testTerminalCloseObserverIsCalledOnceAndCanBeCleared() {
        let terminal = TerminalSession(directory: FileManager.default.temporaryDirectory)
        let observer = TerminalCloseTestObserver()
        terminal.closeObserver = observer
        terminal.terminate()
        terminal.terminate()
        XCTAssertEqual(observer.calls, 1)
        terminal.closeObserver = observer
        terminal.closeObserver = nil
        terminal.terminate()
        XCTAssertEqual(observer.calls, 1)
    }
}
