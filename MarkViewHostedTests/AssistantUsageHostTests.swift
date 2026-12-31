import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The streams below are real runs of the three assistants (2026-12-30), cut down to what a parser reads. The Claude run
/// asked a subagent for one word and ended twice: once with its answer, and again when the subagent, left in the background,
/// had finished. One figure is changed by hand: the first output count of `claudeMessageStream` (4 in the run), so that the
/// message's later report raises it.
private enum RealStreams {
    static let claudeWithSubagent = [
        #"{"type":"system","subtype":"init","model":"claude-haiku-5-5"}"#,
        #"{"type":"assistant","message":{"id":"msg_011CiYtkLRLR5U9YZePsW8c5","model":"claude-haiku-5-5","usage":{"input_tokens":2,"cache_creation_input_tokens":2977,"cache_read_input_tokens":2715,"output_tokens":16},"content":[]}}"#,
        #"{"type":"assistant","message":{"id":"msg_011CiYtkQEXetWEz4iywoWWN","model":"claude-haiku-5-5","usage":{"input_tokens":2,"cache_creation_input_tokens":4944,"cache_read_input_tokens":0,"output_tokens":4},"content":[]},"parent_tool_use_id":"toolu_1"}"#,
        #"{"type":"assistant","message":{"id":"msg_011CiYtkQticzBhTKurZM6Cg","model":"claude-haiku-5-5","usage":{"input_tokens":2,"cache_creation_input_tokens":356,"cache_read_input_tokens":5692,"output_tokens":3},"content":[]}}"#,
        #"{"type":"assistant","message":{"id":"msg_011CiYtkQticzBhTKurZM6Cg","model":"claude-haiku-5-5","usage":{"input_tokens":2,"cache_creation_input_tokens":356,"cache_read_input_tokens":5692,"output_tokens":3},"content":[]}}"#,
        #"{"type":"result","result":"DONE","is_error":false,"num_turns":2,"usage":{"input_tokens":4,"cache_creation_input_tokens":3333,"cache_read_input_tokens":8407,"output_tokens":375},"modelUsage":{"claude-haiku-5-5":{"inputTokens":6,"outputTokens":379,"cacheReadInputTokens":8407,"cacheCreationInputTokens":8277}}}"#,
        #"{"type":"system","subtype":"init","model":"claude-haiku-5-5"}"#,
        #"{"type":"assistant","message":{"id":"msg_011CiYtkZ3rcqTuTQxgTgXpA","model":"claude-haiku-5-5","usage":{"input_tokens":4,"cache_creation_input_tokens":657,"cache_read_input_tokens":6048,"output_tokens":2},"content":[]}}"#,
        #"{"type":"result","result":"The background agent finished.","is_error":false,"num_turns":1,"usage":{"input_tokens":4,"cache_creation_input_tokens":657,"cache_read_input_tokens":6048,"output_tokens":28},"modelUsage":{"claude-haiku-5-5":{"inputTokens":10,"outputTokens":407,"cacheReadInputTokens":14455,"cacheCreationInputTokens":8934}}}"#,
    ]

    static let claudeMessageStream = [
        #"{"type":"system","subtype":"init","model":"claude-haiku-5-5"}"#,
        #"{"type":"stream_event","api_message_id":"msg_011CiYtpcFTEnt9iTijRqSji","event":{"type":"message_start","message":{"id":"msg_011CiYtpcFTEnt9iTijRqSji","model":"claude-haiku-5-5","usage":{"input_tokens":2,"cache_creation_input_tokens":0,"cache_read_input_tokens":3002,"output_tokens":1}}}}"#,
        #"{"type":"stream_event","api_message_id":"msg_011CiYtpcFTEnt9iTijRqSji","event":{"type":"message_delta","usage":{"input_tokens":2,"cache_creation_input_tokens":0,"cache_read_input_tokens":3002,"output_tokens":4}}}"#,
    ]

    static let codex = [
        #"{"type":"thread.started","thread_id":"01a2c992-f0df-7701-b796-a506aebb367b"}"#,
        #"{"type":"item.completed","item":{"type":"agent_message","text":"OK"}}"#,
        #"{"type":"turn.completed","usage":{"input_tokens":17101,"cached_input_tokens":8960,"cache_write_input_tokens":0,"output_tokens":5,"reasoning_output_tokens":0}}"#,
    ]

    static let antigravitySteps = [
        #"{"event":"step_update","step_update":{"step_index":1,"step_type":"agent_response","state":"DONE","usage":{"input_tokens":18326,"output_tokens":174,"thinking_tokens":118,"cache_read_tokens":0,"total_tokens":18500}}}"#,
        #"{"event":"step_update","step_update":{"step_index":3,"step_type":"agent_response","state":"DONE","usage":{"input_tokens":2422,"output_tokens":32,"thinking_tokens":29,"cache_read_tokens":16115,"total_tokens":2454}}}"#,
    ]

    static let antigravityResult =
        #"{"event":"result","result":{"status":"SUCCESS","response":"PLUM","num_turns":1,"usage":{"input_tokens":20748,"output_tokens":206,"thinking_tokens":147,"cache_read_tokens":16115,"total_tokens":20954}}}"#
}

/// What a run of an assistant used, as the app reads it from the run's stream and writes it to the usage ledger.
final class AssistantUsageHostTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("markview-usage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func used(_ lines: [String], by parser: any CompletionStreamParser) throws -> CompletionUsage {
        var output = CompletionOutput()
        let sink = CompletionSink(onDelta: nil, onActivity: nil)
        for line in lines {
            let event = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
            parser.handle(event, output: &output, sink: sink)
        }
        return output.usage
    }

    func testAClaudeRunIsCountedWithItsSubagentsAndBothOfItsEnds() throws {
        let usage = try used(RealStreams.claudeWithSubagent, by: ClaudeProvider().makeParser())
        XCTAssertEqual(usage.model, "claude-haiku-5-5", "the model is the one the run reports")
        // The run's own account by model. The last `usage` alone says 6,709 input and 28 output tokens: it leaves out the
        // first end of the run and the subagent.
        XCTAssertEqual(usage.tokens, ["claude-haiku-5-5": UsageTokens(input: 23_399, cacheRead: 14_455, cacheWrite: 8_934, output: 407)])
        XCTAssertEqual(usage.requests, 3, "the turns of both ends")
    }

    func testAClaudeRunStoppedBeforeItsEndKeepsWhatItsMessagesReported() throws {
        let parser = ClaudeProvider().makeParser()
        let beforeAnyEnd = try used(Array(RealStreams.claudeWithSubagent.prefix(5)), by: parser)
        XCTAssertEqual(beforeAnyEnd.tokens, ["claude-haiku-5-5": UsageTokens(input: 16_690, cacheRead: 8_407, cacheWrite: 8_277, output: 23)],
                       "three messages, the subagent's included; the one reported twice is counted once")

        let betweenTheEnds = try used(Array(RealStreams.claudeWithSubagent.prefix(8)), by: ClaudeProvider().makeParser())
        XCTAssertEqual(betweenTheEnds.tokens, ["claude-haiku-5-5": UsageTokens(input: 23_399, cacheRead: 14_455, cacheWrite: 8_934, output: 381)],
                       "the totals of the first end and the message after it")

        let whileWriting = try used(RealStreams.claudeMessageStream, by: ClaudeProvider().makeParser())
        XCTAssertEqual(whileWriting.tokens, ["claude-haiku-5-5": UsageTokens(input: 3_004, cacheRead: 3_002, cacheWrite: 0, output: 4)],
                       "a message's later report raises its figures")
    }

    func testCodexAndAntigravityRunsReportTheirTokensWithTheCachedPart() throws {
        let codex = try used(RealStreams.codex, by: CodexProvider().makeParser())
        XCTAssertNil(codex.model, "Codex names no model in its stream")
        XCTAssertEqual(codex.tokens, ["": UsageTokens(input: 17_101, cacheRead: 8_960, cacheWrite: 0, output: 5)],
                       "Codex's input is the whole input, the cached part inside it")
        XCTAssertEqual(codex.requests, 1)

        let stopped = try used(RealStreams.antigravitySteps, by: AntigravityProvider().makeParser())
        XCTAssertEqual(stopped.tokens, ["": UsageTokens(input: 36_863, cacheRead: 16_115, cacheWrite: nil, output: 206)],
                       "a run stopped before its result has used its finished steps; agy counts cache reads apart from the input")
        XCTAssertEqual(stopped.requests, 2)

        let ended = try used(RealStreams.antigravitySteps + [RealStreams.antigravityResult], by: AntigravityProvider().makeParser())
        XCTAssertEqual(ended.tokens, stopped.tokens, "the run's own total is the sum of its steps")
    }

    func testACallIsWrittenWithItsOperationItsModelsItsWaitAndHowItEnded() throws {
        var request = CLICompletion.Request(project: URL(fileURLWithPath: "/p/shop"), prompt: "The prompt is not kept.")
        request.operation = .codeArchitecture
        request.detail = "src/app"
        request.effort = "low"
        request.task = .cockpit(run: "run-1", step: "step-2")
        let record = AssistantCallRecord(request, tool: try XCTUnwrap(CLITool(rawValue: "claude")), model: "haiku")
        let started = Date()
        record.clock.pause()
        Thread.sleep(forTimeInterval: 0.05)
        record.clock.resume()
        record.reported(CompletionUsage(model: "claude-haiku-5-5", tokens: [
            "claude-haiku-5-5": UsageTokens(input: 900, cacheRead: 700, cacheWrite: 100, output: 40),
            "claude-opus-5-5": UsageTokens(input: 50, cacheRead: 0, cacheWrite: 0, output: 5),
        ], requests: 3))

        let entries = record.entries(.timeout, at: started.addingTimeInterval(10))
        XCTAssertEqual(entries.count, 2, "the call, and the further model its run used")
        let call = entries[0]
        XCTAssertEqual([call.key, call.run], [record.key, ""])
        XCTAssertEqual([call.project, call.operation, call.detail, call.assistant, call.effort],
                       ["/p/shop", "code-architecture", "src/app", "claude", "low"])
        XCTAssertEqual(call.work, .analysis, "the type of work is the operation's")
        XCTAssertEqual(call.task, .cockpit(run: "run-1", step: "step-2"), "what the call was made for")
        XCTAssertEqual(call.model, "claude-haiku-5-5", "the model the run reported, not the name it was asked by")
        XCTAssertEqual(call.tokens, UsageTokens(input: 900, cacheRead: 700, cacheWrite: 100, output: 40))
        XCTAssertEqual(call.requests, 3)
        XCTAssertEqual(call.outcome, .timeout, "a run that ran out of time is written with what it had used")
        XCTAssertEqual(call.source, .call)
        XCTAssertGreaterThanOrEqual(call.waited, 0.05)
        XCTAssertEqual(call.seconds + call.waited, 10, accuracy: 0.2, "waiting for the person is not the assistant's work")

        let further = entries[1]
        XCTAssertEqual([further.key, further.run, further.model], [record.key + "#claude-opus-5-5", record.key, "claude-opus-5-5"])
        XCTAssertEqual(further.tokens, UsageTokens(input: 50, cacheRead: 0, cacheWrite: 0, output: 5))
        XCTAssertEqual([further.seconds, further.waited, Double(further.requests)], [0, 0, 0], "it adds tokens and no call")
        XCTAssertEqual(further.outcome, .timeout)
        XCTAssertEqual(further.task, call.task)
    }

    func testAnAssistantThatNamesNoModelIsWrittenUnderTheModelAskedForOrItsDefault() throws {
        let codex = try XCTUnwrap(CLITool(rawValue: "codex"))
        let request = CLICompletion.Request(project: nil, prompt: "x")
        let usage = CompletionUsage(model: nil, tokens: ["": UsageTokens(input: 100, cacheRead: 60, output: 9)], requests: 1)

        let asked = AssistantCallRecord(request, tool: codex, model: "gpt-fixture")
        asked.reported(usage)
        let named = asked.entries(.ok, at: Date())
        XCTAssertEqual(named.map(\.model), ["gpt-fixture"])
        XCTAssertEqual(named[0].tokens.input, 100)

        let byDefault = AssistantCallRecord(request, tool: codex, model: nil)
        byDefault.reported(usage)
        let unnamed = byDefault.entries(.ok, at: Date())
        XCTAssertEqual(unnamed.map(\.model), [""], "the assistant's own default, which it did not name")
        XCTAssertEqual([unnamed[0].operation, unnamed[0].project], ["", ""])
        XCTAssertNil(unnamed[0].task, "a call made for no task has none")
        XCTAssertEqual(unnamed[0].work, .notStated)

        let nothingSaid = AssistantCallRecord(request, tool: codex, model: nil).entries(.failed, at: Date())
        XCTAssertEqual(nothingSaid.map(\.tokens), [UsageTokens()], "a run that failed before it reported anything is still a call")
    }

    func testWhatAFeatureMadeOfAnAnswerIsWrittenToTheCallsEntry() async throws {
        let ledger = AssistantUsage.ledger
        let keys = [UUID().uuidString, UUID().uuidString]
        try ledger.addNow(keys.map {
            UsageEntry(key: $0, started: Date(), seconds: 1, project: folder.path, operation: "criteria", work: .planning,
                       assistant: "claude", model: "m", tokens: UsageTokens(input: 10, output: 5), source: .call)
        })
        // The runs of the two attempts, each with the key its call was written under.
        let answers = try zip(keys, ["not a number", "42"]).map { key, text -> Result<CLICompletion.Result, Error> in
            var result = try CLICompletion.Result(text: text, structured: nil, inputTokens: 10, outputTokens: 5, costUSD: nil)
            result.usageKey = key
            return .success(result)
        }
        struct NotANumber: Error {}
        let operation = AIOperation<CLICompletion.Request, Int>(.criteria, maxRepairAttempts: 1, parse: { result in
            guard let number = Int(result.text) else { throw NotANumber() }
            return number
        }, runner: Phase5ScriptedRunner(answers).run)

        let answer = try await operation.execute(CLICompletion.Request(project: folder, prompt: "How many?")).output
        XCTAssertEqual(answer, 42)
        ledger.waitForWrites()
        let written = Dictionary(uniqueKeysWithValues: ledger.calls(UsageFilter(matching: [.project: folder.path])).map { ($0.key, $0) })
        XCTAssertEqual(written[keys[0]]?.acceptance, .repairNeeded, "the run ended well and its answer was asked again")
        XCTAssertEqual(written[keys[1]]?.acceptance, .accepted)
        XCTAssertEqual(ledger.total(UsageFilter(matching: [.project: folder.path])).notAccepted, 1)
    }

    func testTheEarlierCallLogIsReadIntoTheLedgerOnce() throws {
        func line(_ label: String, tool: String = "claude", input: Int, output: Int, outcome: String = "ok") -> String {
            #"{"timestamp":"2026-10-01T10:00:00Z","project":"/p/shop","label":"\#(label)","tool":"\#(tool)","model":"m","effort":"","#
                + #""seconds":12.5,"inputTokens":\#(input),"outputTokens":\#(output),"costUSD":0.01,"outcome":"\#(outcome)"}"#
        }
        let log = folder.appendingPathComponent("ai-calls.jsonl")
        try [
            line("explore:checkout", input: 1_000, output: 50),
            line("Audit: read a slice", tool: "codex", input: 2_000, output: 70, outcome: "timeout"),
            line("map-report:repair1", input: 300, output: 30),
            line("xray", input: 40, output: 4),
            line("temp-live-subagents", input: 5, output: 1),
            line("", input: 6, output: 2),
            "{ a line that was cut",
        ].joined(separator: "\n").write(to: log, atomically: true, encoding: .utf8)
        let ledger = UsageLedger(url: folder.appendingPathComponent("usage.sqlite"))

        EarlierCallLog.bringIn(from: log, into: ledger)
        EarlierCallLog.bringIn(from: log, into: ledger)   // the next start of the app

        let total = ledger.total()
        XCTAssertEqual([total.entries, total.input, total.output], [6, 3_351, 157], "every call of the log, once")
        XCTAssertEqual(total.failed, 1)
        let calls = Dictionary(uniqueKeysWithValues: ledger.calls().map { ($0.operation, $0) })
        XCTAssertEqual(calls["explore"].map { [$0.detail, $0.work.rawValue] }, ["checkout", "planning"])
        XCTAssertEqual(calls["Audit: read a slice"].map { [$0.detail, $0.work.rawValue, $0.assistant] }, ["", "analysis", "codex"])
        XCTAssertEqual(calls["map-report"].map { [$0.detail, $0.work.rawValue] }, ["repair1", "research"])
        XCTAssertEqual(calls["xray"]?.work, .analysis, "a name of then that has no operation today")
        XCTAssertEqual(calls["temp-live-subagents"]?.work, .notStated, "a name nobody knows is kept as it was")
        XCTAssertEqual(calls[""]?.work, .notStated)
        XCTAssertEqual(calls["explore"]?.seconds, 12.5)
        XCTAssertEqual(calls["explore"]?.started, Date(timeIntervalSince1970: 1_790_848_800))
    }
}
