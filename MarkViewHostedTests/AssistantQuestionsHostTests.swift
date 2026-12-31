import XCTest
import MarkViewCore
@testable import MarkView

/// The questions of assistants from the app's side: who waits for an answer, what each asker receives, the MCP server of a one-shot
/// call as a real process, and what the person is told. The rules of the list itself are `AssistantInboxTests`.
@MainActor
final class AssistantQuestionsHostTests: XCTestCase {
    private let project = URL(fileURLWithPath: "/tmp/questions-project")

    private func asker(_ kind: AssistantAsker.Kind, name: String = "Audit") -> AssistantAsker {
        AssistantAsker(id: UUID(), kind: kind, name: name, project: AssistantQuestions.key(of: project))
    }

    private func settings(waitMinutes: Int) throws -> Settings {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "questions-\(UUID().uuidString)"))
        let settings = Settings(defaults)
        settings.set(waitMinutes, for: Setting.assistantQuestionWaitMinutes)
        return settings
    }

    private func pending(_ questions: AssistantQuestions, of asker: AssistantAsker) async throws -> AssistantQuestion {
        for _ in 0..<500 {
            if let question = questions.pending(of: asker.id) { return question }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        throw NoQuestion()
    }

    // MARK: Answers

    func testFirstAnswerIsDeliveredOnce() async throws {
        let questions = AssistantQuestions(), asker = asker(.terminal)
        let waiting = Task { try await questions.ask(.init(text: "Which name?", options: ["a", "b"]), by: asker) }
        let question = try await pending(questions, of: asker)
        XCTAssertNil(question.deadline)
        XCTAssertTrue(questions.answer(question.id, with: "c", in: .conversation))
        XCTAssertFalse(questions.answer(question.id, with: "a"))
        let answer = try await waiting.value
        XCTAssertEqual(answer, .person("c", .conversation))
        XCTAssertEqual(AssistantNoticeText.outcome(of: try XCTUnwrap(questions.inbox.question(question.id)))?.label, "\u{2713} Answered in the terminal")
    }

    func testDismissalContinuesABackgroundCallAndTellsOthersThereIsNoAnswer() async throws {
        let questions = AssistantQuestions(settings: try settings(waitMinutes: 7))
        let call = asker(.background), step = asker(.cockpitStep)
        let calling = Task { try await questions.ask(.init(text: "One module?", recommendation: "Yes"), by: call) }
        let stepping = Task { try await questions.ask(.init(text: "Both?", recommendation: "Yes"), by: step) }
        let first = try await pending(questions, of: call), second = try await pending(questions, of: step)
        XCTAssertEqual(try XCTUnwrap(first.deadline).timeIntervalSince(first.askedAt), 420, accuracy: 0.01)
        XCTAssertNil(second.deadline)
        questions.dismiss(first.id)
        questions.dismiss(second.id)
        let assumed = try await calling.value, none = try await stepping.value
        XCTAssertEqual(assumed, .recommendation("Yes", .dismissed))
        XCTAssertEqual(none, AssistantAnswer.none)
    }

    func testAnAskerThatEndsTakesItsQuestionWithIt() async throws {
        let questions = AssistantQuestions(), terminal = asker(.terminal), cancelled = asker(.background)
        let closing = Task { try await questions.ask(.init(text: "Which?"), by: terminal) }
        let cancelling = Task { try await questions.ask(.init(text: "Which?", recommendation: "a"), by: cancelled) }
        let first = try await pending(questions, of: terminal), second = try await pending(questions, of: cancelled)
        questions.askerEnded(terminal.id, reason: "The terminal was closed")
        cancelling.cancel()
        let closed = try await closing.value, stopped = try await cancelling.value
        XCTAssertNil(closed)
        XCTAssertNil(stopped)
        XCTAssertEqual(questions.inbox.question(first.id)?.state, .stale("The terminal was closed"))
        XCTAssertFalse(questions.answer(second.id, with: "a"))
    }

    func testABackgroundQuestionWithoutARecommendationIsRefused() async {
        let questions = AssistantQuestions()
        do {
            _ = try await questions.ask(.init(text: "Which?"), by: asker(.background))
            XCTFail("accepted")
        } catch { XCTAssertEqual(error as? AssistantQuestionDraft.Problem, .recommendationMissing) }
        XCTAssertTrue(questions.inbox.notices.isEmpty)
    }

    // MARK: A restart

    func testARestartShowsWaitingQuestionsAsNoLongerRelevant() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pending-\(UUID().uuidString)/pending.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let before = AssistantQuestions(), call = asker(.background, name: "Presentation"), step = asker(.cockpitStep)
        before.start(host: HostStandIn(), record: PendingQuestionsRecord(url: url))
        let calling = Task { try await before.ask(.init(text: "Which audience?", recommendation: "Engineers"), by: call) }
        let stepping = Task { try await before.ask(.init(text: "SECRET-STEP-QUESTION"), by: step) }
        _ = try await pending(before, of: call)
        _ = try await pending(before, of: step)
        XCTAssertFalse(try String(contentsOf: url, encoding: .utf8).contains("SECRET-STEP-QUESTION"))
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o600)
        // Quitting ends the askers; the record keeps what waited.
        before.freezeRecord()
        before.askerEnded(call.id, reason: "closing")
        before.askerEnded(step.id, reason: "closing")
        _ = try await calling.value
        _ = try await stepping.value

        let after = AssistantQuestions()
        after.start(host: HostStandIn(), record: PendingQuestionsRecord(url: url))
        let list = after.inbox.list(for: AssistantQuestions.key(of: project))
        XCTAssertEqual(Set(list.map(\.name)), ["Presentation", "Audit"])
        XCTAssertTrue(list.allSatisfy { $0.question?.state == .stale("MarkView was restarted") })
        XCTAssertFalse(after.answer(try XCTUnwrap(list.first?.id), with: "late"))
        let third = AssistantQuestions()
        third.start(host: HostStandIn(), record: PendingQuestionsRecord(url: url))
        XCTAssertTrue(third.inbox.notices.isEmpty, "said once")
    }

    // MARK: A one-shot call, through its real MCP server

    func testACallAsksThroughItsOwnServerWhileItsClockStandsStill() async throws {
        // The app's socket in a folder of this test: others stop it, or leave it in a folder that is gone.
        let sockets = try IsolatedSocketFolder("ask")
        AgentToolServer.shutdown()
        defer { AgentToolServer.shutdown(); sockets.restore() }
        // The app connects these when it launches, which the test host does not do.
        let questions = AssistantQuestions.shared
        questions.start(host: AssistantNotifier(), record: PendingQuestionsRecord(url: sockets.directory.appendingPathComponent("pending.json")))
        let work = AssistantWork(operation: .auditPlan, project: project)
        questions.begin(work)
        let clock = AssistantCallClock(), log = ClockLog()
        clock.attach(pause: { log.add("pause") }, resume: { log.add("resume") })
        let opened = try XCTUnwrap(questions.open(work, clock: clock))
        let arguments = opened.server.args
        let input = MarkViewProcess.rpc(1, "tools/list")
            + MarkViewProcess.rpc(2, "tools/call", ["name": "markview_note", "arguments": ["text": "Reading 41 of 126 files"]])
            + MarkViewProcess.rpc(3, "tools/call", ["name": "markview_ask", "arguments": ["question": "One <b>module</b>?", "recommendation": "Yes"]])
        let process = Task.detached { MarkViewProcess.run(arguments, input: input, replies: 3).out }
        let question = try await pending(questions, of: work.asker)
        XCTAssertEqual(question.asker.kind, .background)
        XCTAssertEqual(question.draft.text, "One <b>module</b>?")
        XCTAssertEqual(questions.inbox.statuses(for: AssistantQuestions.key(of: project)).last?.note, "Reading 41 of 126 files")
        XCTAssertEqual(log.lines, ["pause"])
        XCTAssertTrue(questions.answer(question.id, with: "No, two"))
        let out = await process.value
        XCTAssertTrue(out.contains("No, two"), out)
        XCTAssertEqual(log.lines, ["pause", "resume"])
        questions.close(opened.token)
        let late = await Task.detached {
            MarkViewProcess.run(arguments, input: MarkViewProcess.rpc(1, "tools/call", ["name": "markview_ask", "arguments": ["question": "Late?", "recommendation": "x"]]), replies: 1).out
        }.value
        XCTAssertFalse(late.contains("No, two"))
        XCTAssertNil(questions.pending(of: work.id), "a call that ended asks nobody")
        questions.end(work, .completed)
        XCTAssertTrue(questions.inbox.statuses(for: AssistantQuestions.key(of: project)).allSatisfy { $0.id != work.id })
    }

    func testAFeaturesOwnLimitStandsStillToo() async {
        let answer = await StudioPreparationQueue.withDeadline(Date().addingTimeInterval(0.3)) { () -> String in
            let clock = AssistantCallClock()
            clock.pause()
            try await Task.sleep(nanoseconds: 600_000_000)
            clock.resume()
            return "answered"
        }
        guard case .value("answered") = answer else { return XCTFail("the wait for the person was counted: \(answer)") }
        let late = await StudioPreparationQueue.withDeadline(Date().addingTimeInterval(0.1)) { try await Task.sleep(nanoseconds: 5_000_000_000) }
        guard case .timedOut = late else { return XCTFail("the limit still ends work: \(late)") }
    }

    // MARK: Answers in a terminal

    func testALineTypedInTheAskingTerminalIsTheAnswer() async throws {
        let session = TerminalSession(directory: project), questions = AssistantQuestions.shared
        let asker = AssistantAsker(id: session.askerID, kind: .terminal, name: "Claude Code", project: nil)
        let waiting = Task { try await questions.ask(.init(text: "Which name?"), by: asker) }
        let question = try await pending(questions, of: asker)
        session.answerQuestion(typing: "markview_")
        session.answerQuestion(typing: "ask")
        XCTAssertNotNil(questions.pending(of: session.askerID))
        session.answerQuestion(typing: "\r")
        let answer = try await waiting.value
        XCTAssertEqual(answer, .person("markview_ask", .conversation))
        XCTAssertEqual(questions.inbox.question(question.id)?.state, .answered("markview_ask", .conversation))
    }

    // MARK: What the person is told

    func testTheSystemNotificationNamesTheWorkAndNothingOfTheQuestion() async throws {
        let questions = AssistantQuestions(), asker = asker(.background)
        let host = HostStandIn()
        questions.start(host: host, record: PendingQuestionsRecord(url: FileManager.default.temporaryDirectory.appendingPathComponent("none-\(UUID().uuidString).json")))
        let waiting = Task { try await questions.ask(.init(text: "PRIVATE TEXT", options: ["PRIVATE OPTION"], recommendation: "PRIVATE ADVICE"), by: asker) }
        let question = try await pending(questions, of: asker)
        questions.dismiss(question.id)
        _ = try await waiting.value
        let content = AssistantNotifier.content(for: try XCTUnwrap(host.announced.first))
        XCTAssertEqual(content.title, "Audit")
        XCTAssertEqual(content.body, "A question is waiting for your answer.")
        XCTAssertFalse("\(content.title)\(content.subtitle)\(content.body)\(content.userInfo)".contains("PRIVATE"))
        XCTAssertEqual(ProjectOperationNotificationRouter.destination(for: content.userInfo), .assistantQuestions(project: AssistantQuestions.key(of: project)))
    }

    func testAssumptionsLeaveTheAnswerAsTheFeatureKnowsIt() throws {
        let structured = AssistantCallTools.separated(["files": 3, "assumptionsTaken": ["One module"]] as [String: Any])
        XCTAssertEqual((structured.answer as? [String: Any])?.keys.sorted(), ["files"])
        XCTAssertEqual(structured.assumptions, ["One module"])
        let text = AssistantCallTools.separated(text: "Body\n\n## Assumptions\n- One module\n")
        XCTAssertEqual(text.answer, "Body")
        XCTAssertEqual(text.assumptions, ["One module"])
        let document = "# Doc\n## Assumptions\n- ours\n## Next\ntext"
        XCTAssertEqual(AssistantCallTools.separated(text: document).answer, document)
    }

    func testAFeaturesOwnListOfAssumptionsTakesTheUnansweredQuestionToo() throws {
        var result = try CLICompletion.Result(text: "", structured: ["title": "Export", "assumptions": ["Desktop only"]], inputTokens: 0, outputTokens: 0, costUSD: nil)
        result.assumptions = ["Markdown only", "Desktop only"]
        XCTAssertEqual(FeatureAssistant.answer(result)?["assumptions"] as? [String], ["Desktop only", "Markdown only"])
        result = try CLICompletion.Result(text: "", structured: ["title": "Export"], inputTokens: 0, outputTokens: 0, costUSD: nil)
        result.assumptions = ["Markdown only"]
        XCTAssertEqual(FeatureAssistant.answer(result)?.keys.sorted(), ["title"], "an answer without the list is as it was")
    }

    func testTheStepClockStandsStillWhileItsQuestionWaits() {
        var clocks = CockpitStepClocks()
        let first = UUID(), second = UUID()
        clocks.begin(first, cycleLimit: nil, cyclesBefore: 0, at: 0)
        clocks.setWaiting(true, first, at: 10)
        XCTAssertEqual(clocks.busySeconds(at: 1_000), 10)
        clocks.setWaiting(false, first, at: 1_000)
        XCTAssertEqual(clocks.busySeconds(at: 1_005), 15)
        // Another member of the group works on: the run's time goes on.
        clocks.begin(second, cycleLimit: nil, cyclesBefore: 0, at: 1_005)
        clocks.setWaiting(true, first, at: 1_005)
        XCTAssertEqual(clocks.busySeconds(at: 1_010), 20)
        XCTAssertEqual(clocks.end(second, at: 1_010)?.seconds, 0)
        XCTAssertEqual(clocks.busySeconds(at: 2_000), 20, "only the waiting step is left")
        XCTAssertEqual(clocks.end(first, at: 2_000)?.seconds, 20)
    }
}

@MainActor
private final class HostStandIn: AssistantQuestionsHost {
    var announced: [AssistantQuestion] = []
    let endpoint: AssistantQuestions.Endpoint? = nil
    func isInFront(_ project: String?) -> Bool { false }
    func announce(_ question: AssistantQuestion) { announced.append(question) }
}

private final class ClockLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String] = []
    var lines: [String] { lock.withLock { entries } }
    func add(_ line: String) { lock.withLock { entries.append(line) } }
}

private struct NoQuestion: Error {}
