import Foundation
import XCTest
@testable import MarkViewCore

/// The calls of a session as the ledger keeps them, from the events of its log: one entry a call, its largest figures, its time
/// since the event before it, and the type of work of its turn.
final class UsageSessionLogTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("mvcore-session-log-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private var ledger: UsageLedger { UsageLedger(url: folder.appendingPathComponent("usage.sqlite")) }
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    private func line(_ key: String, _ seconds: TimeInterval, thread: String = "", input: Int = 100, output: Int = 10,
                      did: Set<SessionTurnFact> = [], turn: String? = nil) -> SessionLogEvent {
        .call(SessionLogCall(key: key, thread: thread, at: at(seconds), turn: turn, session: "s1", folder: "/p/shop", model: "model-a",
                             effort: "high", tokens: UsageTokens(input: input, cacheRead: 60, cacheWrite: 30, output: output), did: did))
    }

    private func entries(_ events: [SessionLogEvent]) -> [UsageEntry] {
        var fold = SessionLogFold(assistant: "claude")
        events.forEach { fold.take($0) }
        return fold.drain().entries
    }

    func testACallWrittenOnSeveralLinesIsOneEntryWithItsLargestFigures() {
        let found = entries([
            .turn(id: "t1", thread: "", at: at(0)),
            line("m1:r1", 4, output: 3),
            line("m1:r1", 6, output: 3),
            line("m1:r1", 9, output: 250)
        ])

        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.key, "claude:m1:r1")
        XCTAssertEqual(found.first?.tokens, UsageTokens(input: 100, cacheRead: 60, cacheWrite: 30, output: 250),
                       "an early line of a call states fewer output tokens than its last one")
        XCTAssertEqual(found.first?.started, at(4))
        XCTAssertEqual(found.first?.requests, 1)
        XCTAssertEqual(found.first?.session, "s1")
        XCTAssertEqual(found.first?.folder, "/p/shop")
        XCTAssertEqual(found.first?.turn, "t1")
        XCTAssertEqual(found.first?.model, "model-a")
        XCTAssertEqual(found.first?.effort, "high")
        XCTAssertEqual(found.first?.operation, SessionLogFold.operation)
        XCTAssertEqual(found.first?.source, .outside, "a session is one nobody started from MarkView until MarkView says otherwise")
    }

    func testACallIsTimedFromTheEventBeforeItInItsThread() throws {
        let found = entries([
            .turn(id: "t1", thread: "", at: at(0)),
            line("a", 10), line("a", 12),
            // A subagent works for a minute; the session's own thread waits for it.
            .turn(id: "agent:x", thread: "x", at: at(13)),
            line("x1", 30, thread: "x"), line("x2", 73, thread: "x"),
            line("b", 80),
            // The person answers three hours later.
            .turn(id: "t2", thread: "", at: at(10_880)),
            line("c", 10_885)
        ])
        let seconds = Dictionary(uniqueKeysWithValues: found.map { ($0.key, $0.seconds) })

        XCTAssertEqual(seconds["claude:a"], 12, "from the prompt to the call's last line")
        XCTAssertEqual(seconds["claude:b"], 68, "from the call before it, the tools it waited for included")
        XCTAssertEqual(seconds["claude:x1"], 17)
        XCTAssertEqual(seconds["claude:x2"], 43)
        XCTAssertEqual(seconds["claude:c"], 5, "the time the person took to answer is nobody's work")
        XCTAssertEqual(try XCTUnwrap(seconds["claude:a"]) + (try XCTUnwrap(seconds["claude:b"])), 80,
                       "the calls of a turn add up to the time from its prompt to its last line")
    }

    func testAThreadThatGoesOnWithoutAPromptIsTimedFromThere() {
        let found = entries([
            .turn(id: "t1", thread: "", at: at(0)),
            line("a", 10),
            // The turn ended; a notice of finished background work starts the assistant again ten minutes later.
            .resumed(thread: "", at: at(610), after: .unknown),
            line("b", 618)
        ])

        XCTAssertEqual(found.map(\.seconds), [10, 8])
        XCTAssertEqual(found.map(\.turn), ["t1", "t1"])
    }

    func testTheTimeBeforeACallIsWorkWaitingOrNobodysAsTheLogStatesIt() {
        let found = entries([
            .turn(id: "t1", thread: "", at: at(0)),
            // The call asks for a command; it runs for five minutes without asking the person.
            line("a", 10, did: [.acted]),
            .resumed(thread: "", at: at(310), after: .tool),
            line("b", 318),
            // A call that only manages the conversation (it waits for a subagent): the wait is the subagent's own time.
            .resumed(thread: "", at: at(918), after: .tool),
            line("c", 925, did: [.read]),
            // The person is asked and answers an hour later.
            .resumed(thread: "", at: at(4_525), after: .person),
            line("d", 4_531, did: [.acted]),
            // Two tools that say how long they ran: never more than the time that passed.
            .resumed(thread: "", at: at(4_591), after: .ran(seconds: 20)),
            .resumed(thread: "", at: at(4_593), after: .ran(seconds: 50)),
            line("e", 4_600, did: [.acted]),
            // A tool of which the log says nothing.
            .resumed(thread: "", at: at(8_200), after: .unknown),
            line("f", 8_204)
        ])

        XCTAssertEqual(found.map(\.seconds), [10, 308, 7, 6, 29, 4],
                       "the model's own time, and the time of the tools before the call that ran without the person")
        XCTAssertEqual(found.map(\.waited), [0, 0, 0, 3_600, 0, 0], "the time the person took is the call's waiting, never its work")
    }

    func testToolsThatRanBeforeANewPromptAreNoPartOfItsCalls() {
        let found = entries([
            .turn(id: "t1", thread: "", at: at(0)),
            line("a", 10, did: [.acted]),
            .resumed(thread: "", at: at(70), after: .tool),
            // The person interrupts and asks something else.
            .turn(id: "t2", thread: "", at: at(500)),
            line("b", 503)
        ])

        XCTAssertEqual(found.map(\.seconds), [10, 3])
    }

    func testACallNothingPrecedesHasNoTime() {
        XCTAssertEqual(entries([line("a", 500)]).map(\.seconds), [0], "a log that begins in the middle of a conversation")
    }

    func testReadingALogInPartsGivesWhatOneReadingGives() throws {
        let events: [SessionLogEvent] = [
            .session(id: "s1", folder: "/p/shop"),
            .turn(id: "t1", thread: "", at: at(0)),
            line("a", 10, output: 5), line("a", 14, output: 5), line("a", 21, output: 90, did: [.read]),
            line("b", 60, output: 40, did: [.changedFiles]),
            .turn(id: "t2", thread: "", at: at(400)),
            line("c", 407, output: 12)
        ]
        let whole = ledger
        var fold = SessionLogFold(assistant: "claude")
        events.forEach { fold.take($0) }
        let once = fold.drain()
        try whole.record(once.entries, turns: once.turns)

        // The same lines read one at a time, the reader starting again from what it wrote down each time.
        let parts = UsageLedger(url: folder.appendingPathComponent("parts.sqlite"))
        var state = SessionLogState()
        for event in events {
            var part = SessionLogFold(assistant: "claude", state: state)
            part.take(event)
            let read = part.drain()
            try parts.record(read.entries, turns: read.turns)
            state = try JSONDecoder().decode(SessionLogState.self, from: JSONEncoder().encode(part.state))
        }

        let filter = UsageFilter()
        XCTAssertEqual(parts.total(filter), whole.total(filter))
        XCTAssertEqual(parts.calls(filter).map(\.key), whole.calls(filter).map(\.key))
        XCTAssertEqual(parts.calls(filter).map(\.seconds), whole.calls(filter).map(\.seconds))
        XCTAssertEqual(parts.calls(filter).map(\.started), whole.calls(filter).map(\.started))
        XCTAssertEqual(parts.calls(filter).map(\.work), whole.calls(filter).map(\.work))
        XCTAssertEqual(whole.total(filter).output, 142)
        XCTAssertEqual(whole.total(filter).seconds, 67, accuracy: 0.001)

        // Read once more from the start (a log that was rewritten): nothing is counted twice.
        try whole.record(once.entries, turns: once.turns)
        XCTAssertEqual(whole.total(filter).entries, 3)
        XCTAssertEqual(whole.total(filter).output, 142)
    }

    func testATurnHasTheTypeOfWorkOfWhatItDid() throws {
        let ledger = ledger
        var fold = SessionLogFold(assistant: "claude")
        let events: [SessionLogEvent] = [
            .turn(id: "explain", thread: "", at: at(0)), line("e1", 5),
            .turn(id: "look", thread: "", at: at(100)), line("l1", 105, did: [.read]), line("l2", 110),
            .turn(id: "search", thread: "", at: at(200)), line("w1", 205, did: [.read, .searchedWeb]), line("w2", 210, did: [.acted]),
            .turn(id: "run", thread: "", at: at(300)), line("r1", 305, did: [.acted, .read]),
            .turn(id: "build", thread: "", at: at(400)), line("b1", 405, did: [.read]), line("b2", 410, did: [.acted])
        ]
        events.forEach { fold.take($0) }
        var read = fold.drain()
        try ledger.record(read.entries, turns: read.turns)

        func work(_ turn: String) -> Set<UsageWork> {
            Set(ledger.calls(UsageFilter(), limit: 100).filter { $0.turn == turn }.map(\.work))
        }
        XCTAssertEqual(work("explain"), [.conversation])
        XCTAssertEqual(work("look"), [.analysis])
        XCTAssertEqual(work("search"), [.research])
        XCTAssertEqual(work("run"), [.notStated], "a command's effect is not in the log, and nothing is guessed from its text")
        XCTAssertEqual(work("build"), [.notStated])

        // A later reading: the turn that had only looked and run commands edits a file. Its earlier calls follow.
        fold.take(line("b3", 420, did: [.changedFiles]))
        fold.take(.did(.read, thread: ""))
        read = fold.drain()
        XCTAssertEqual(read.turns, [UsageTurnWork(assistant: "claude", session: "s1", turn: "build", work: .coding)])
        let before = ledger.total()
        try ledger.record(read.entries, turns: read.turns)

        XCTAssertEqual(work("build"), [.coding])
        XCTAssertEqual(work("run"), [.notStated], "another turn of the session keeps its own type")
        XCTAssertEqual(ledger.total().tokens, before.tokens + 110, "where calls are shown changed; no figure of them did")
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: ledger.groups(by: .work).map { ($0.key, $0.sum.entries) }),
                       ["conversation": 1, "analysis": 2, "research": 2, "none": 1, "coding": 3])
    }

    /// A subagent's log begins with a copy of the turn that started it, and a log written anew is read from its start: both
    /// show a turn's beginning after the ledger has its end.
    func testATurnShownAgainFromItsStartKeepsTheTypeItReached() throws {
        let ledger = ledger
        var fold = SessionLogFold(assistant: "codex")
        [.turn(id: "t1", thread: "", at: at(0)), line("c1", 5, did: [.read]), line("c2", 9, did: [.changedFiles])].forEach { fold.take($0) }
        var read = fold.drain()
        try ledger.record(read.entries, turns: read.turns)

        var copy = SessionLogFold(assistant: "codex")
        copy.take(.session(id: "s1", folder: "/p/shop"))
        copy.take(.turn(id: "t1", thread: "", at: at(0)))
        copy.take(.did(.read, thread: ""))
        read = copy.drain()
        XCTAssertEqual(read.turns.map(\.work), [.analysis])
        try ledger.record(read.entries, turns: read.turns)
        XCTAssertEqual(Set(ledger.calls().map(\.work)), [.coding])

        // A type somebody declared for the session's calls is none a turn shows: no turn replaces it.
        try ledger.attribute(UsageAttribution(assistant: "codex", session: "s1", since: at(0), project: "/p/shop", source: .cockpit,
                                              work: .testing))
        try ledger.record([], turns: [UsageTurnWork(assistant: "codex", session: "s1", turn: "t1", work: .coding)])
        XCTAssertEqual(Set(ledger.calls().map(\.work)), [.testing])
        XCTAssertEqual(UsageWork.testing.shownLess, [])
        XCTAssertEqual(UsageWork.conversation.shownLess, [])
    }

    func testACallOfASubagentIsMarkedAsThatPartOfItsSession() {
        let found = entries([
            .turn(id: "t1", thread: "", at: at(0)),
            line("own", 4),
            .call(SessionLogCall(key: "sub", thread: "agent-1", at: at(9), session: "s1", folder: "/p/shop", tokens: UsageTokens(input: 7),
                                 subagent: true))
        ])
        XCTAssertEqual(found.map(\.detail), ["", SessionLogFold.subagent])
        XCTAssertEqual(found.map(\.session), ["s1", "s1"], "a subagent's calls belong to the session that started it")
    }

    func testALogThatNamesItsTurnsAndSettingsApartFromItsCalls() {
        var fold = SessionLogFold(assistant: "codex")
        let call = SessionLogCall(key: "resp-1", at: at(9), turn: "turn-1", tokens: UsageTokens(input: 700, cacheRead: 500, output: 20))
        let next = SessionLogCall(key: "resp-2", at: at(30), turn: "turn-1", tokens: UsageTokens(input: 900, cacheRead: 700, output: 35))
        [
            .session(id: "rollout-1", folder: "/p/api"),
            .settings(model: "model-x", effort: "xhigh", folder: "/p/api/service"),
            .turn(id: "turn-1", thread: "", at: at(2)),
            .call(call),
            .did(.changedFiles, thread: ""),
            .call(next)
        ].forEach { fold.take($0) }
        let read = fold.drain()

        XCTAssertEqual(read.entries.map(\.key), ["codex:resp-1", "codex:resp-2"])
        XCTAssertEqual(read.entries.map(\.session), ["rollout-1", "rollout-1"])
        XCTAssertEqual(read.entries.map(\.folder), ["/p/api/service", "/p/api/service"], "the folder of the turn, not of the session's start")
        XCTAssertEqual(read.entries.map(\.model), ["model-x", "model-x"])
        XCTAssertEqual(read.entries.map(\.effort), ["xhigh", "xhigh"])
        XCTAssertEqual(read.entries.map(\.seconds), [7, 21])
        XCTAssertEqual(read.entries.map(\.work), [.conversation, .coding])
        XCTAssertEqual(read.turns, [UsageTurnWork(assistant: "codex", session: "rollout-1", turn: "turn-1", work: .coding)])
    }

    // MARK: - What the ledger keeps for the reader

    func testAPartOfALogIsCountedAndMarkedAsReadInOneStep() throws {
        let ledger = ledger
        var fold = SessionLogFold(assistant: "claude")
        [.turn(id: "t1", thread: "", at: at(0)), line("a", 5)].forEach { fold.take($0) }
        let read = fold.drain()
        let state = String(decoding: try JSONEncoder().encode(fold.state), as: UTF8.self)

        XCTAssertEqual(ledger.logOffsets(), [:])
        XCTAssertNil(ledger.logState(of: "/logs/one.jsonl"))
        try ledger.record(read.entries, turns: read.turns, mark: UsageLogMark(path: "/logs/one.jsonl", offset: 4096, state: state))
        try ledger.record([], mark: UsageLogMark(path: "/logs/two.jsonl", offset: 12, state: "{}"))

        XCTAssertEqual(ledger.logOffsets(), ["/logs/one.jsonl": 4096, "/logs/two.jsonl": 12])
        XCTAssertEqual(ledger.logState(of: "/logs/one.jsonl"), state)
        try ledger.record([], mark: UsageLogMark(path: "/logs/one.jsonl", offset: 8192, state: "{}"))
        XCTAssertEqual(ledger.logOffsets()["/logs/one.jsonl"], 8192)

        // A log its assistant deleted: the mark goes, what was read from it stays.
        try ledger.forgetLogs(["/logs/one.jsonl"])
        XCTAssertEqual(ledger.logOffsets(), ["/logs/two.jsonl": 12])
        XCTAssertEqual(ledger.total().entries, 1)

        // Another process opening the file sees the same.
        let reopened = UsageLedger(url: folder.appendingPathComponent("usage.sqlite"))
        XCTAssertEqual(reopened.logOffsets(), ["/logs/two.jsonl": 12])
        XCTAssertEqual(reopened.total().tokens, 110)
    }

    func testASessionNobodyStartedIsCountedForTheProjectItsFolderLiesIn() throws {
        XCTAssertEqual(UsageFolders.project(of: "/p/shop/web/src", among: ["/p/shop", "/p", "/p/shop/web"]), "/p/shop/web")
        XCTAssertEqual(UsageFolders.project(of: "/p/shop", among: ["/p/shop"]), "/p/shop")
        XCTAssertEqual(UsageFolders.project(of: "/p/shop-old", among: ["/p/shop"]), "/p/shop-old", "a name that only begins the same")
        XCTAssertEqual(UsageFolders.project(of: "/elsewhere/tool", among: ["/p/shop", "", "/"]), "/elsewhere/tool")

        let ledger = ledger
        func session(_ key: String, in folder: String, source: UsageSource = .outside, project: String? = nil) -> UsageEntry {
            UsageEntry(key: key, started: at(0), seconds: 1, project: project ?? folder, operation: SessionLogFold.operation, work: .coding,
                       assistant: "claude", model: "model-a", tokens: UsageTokens(input: 100, output: 1), source: source,
                       session: key, folder: folder)
        }
        try ledger.record([
            session("in", in: "/p/shop/web"), session("root", in: "/p/shop"), session("unknown", in: "/elsewhere/tool"),
            session("tab", in: "/p/docs/site", source: .terminal, project: "/p/docs"),
            UsageEntry(key: "call", started: at(0), seconds: 1, project: "/p/shop", operation: "code-architecture", work: .analysis,
                       assistant: "claude", model: "model-a", tokens: UsageTokens(input: 100, output: 1), source: .call)
        ])
        XCTAssertEqual(Set(ledger.projects()), ["/p/shop", "/p/docs"], "the folders MarkView itself worked in")

        XCTAssertEqual(try ledger.fileOutsideSessions(among: ledger.projects()), 1)
        func project(_ key: String) -> String? { ledger.calls(UsageFilter(), limit: 100).first { $0.key == key }?.project }
        XCTAssertEqual(project("in"), "/p/shop")
        XCTAssertEqual(project("root"), "/p/shop")
        XCTAssertEqual(project("unknown"), "/elsewhere/tool")
        XCTAssertEqual(project("tab"), "/p/docs", "a session MarkView started stays where MarkView filed it")
        XCTAssertEqual(try ledger.fileOutsideSessions(among: ledger.projects()), 0, "a second pass finds nothing to move")

        // The person opens the inner folder as a project of its own, and later no project is known for the other one.
        XCTAssertEqual(try ledger.fileOutsideSessions(among: ["/p/shop", "/p/shop/web", "/elsewhere"]), 2)
        XCTAssertEqual(project("in"), "/p/shop/web")
        XCTAssertEqual(project("unknown"), "/elsewhere")
        XCTAssertEqual(ledger.total().tokens, 505)
    }

    func testEverythingMarkViewWasToldAboutASessionIsReadInOrder() throws {
        let ledger = ledger
        try ledger.attribute(UsageAttribution(assistant: "codex", session: "s1", since: at(100), project: "/p/shop", source: .cockpit,
                                              task: .cockpit(run: "run-1", step: "step-2"), work: .testing))
        try ledger.attribute(UsageAttribution(assistant: "codex", session: "s1", since: at(0), project: "/p/shop", source: .terminal))
        try ledger.attribute(UsageAttribution(assistant: "claude", session: "s1", since: at(0), project: "/p/docs", source: .call))

        let told = ledger.attributions(assistant: "codex", session: "s1")
        XCTAssertEqual(told.map(\.since), [at(0), at(100)])
        XCTAssertEqual(told.map(\.source), [.terminal, .cockpit])
        XCTAssertEqual(told.last?.task, .cockpit(run: "run-1", step: "step-2"))
        XCTAssertEqual(told.last?.work, .testing)
        XCTAssertNil(told.first?.work)
        XCTAssertEqual(ledger.attributions(assistant: "codex", session: "other"), [])
    }

    func testASessionKeptForAOneShotCallNamesThatCall() throws {
        let ledger = ledger
        let call = UsageSessionCall(key: "call-1", operation: "xray.analyze", detail: "module")
        try ledger.attribute(UsageAttribution(assistant: "codex", session: "kept", since: at(0), project: "/p/shop", source: .call,
                                              task: .feature("checkout"), work: .analysis, call: call))
        XCTAssertEqual(UsageLedger(url: folder.appendingPathComponent("usage.sqlite")).attribution(assistant: "codex", session: "kept", at: at(5))?.call,
                       call)
        XCTAssertNil(ledger.attributions(assistant: "codex", session: "s1").first?.call)
    }
}
