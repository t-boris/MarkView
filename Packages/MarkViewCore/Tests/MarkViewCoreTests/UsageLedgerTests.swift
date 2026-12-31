import Foundation
import SQLite3
import XCTest
@testable import MarkViewCore

/// The ledger on real SQLite files in a temporary folder: what is written adds up, and nothing written is ever lowered.
final class UsageLedgerTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("mvcore-usage-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private var file: URL { folder.appendingPathComponent("usage.sqlite") }

    /// Noon of a day of December 2026 in this Mac's time zone, so a day's entries stay in that day wherever the test runs.
    private func noon(_ day: Int, plus seconds: TimeInterval = 0) -> Date {
        var parts = DateComponents()
        (parts.year, parts.month, parts.day, parts.hour) = (2026, 12, day, 12)
        return Calendar.current.date(from: parts)!.addingTimeInterval(seconds)
    }

    private func call(_ key: String, day: Int = 30, project: String = "/p/shop", operation: String = "code-architecture",
                      work: UsageWork = .analysis, task: UsageTask? = nil, model: String = "model-a", input: Int = 1000,
                      cacheRead: Int? = 800, output: Int = 50, seconds: Double = 60, source: UsageSource = .call,
                      session: String = "", outcome: UsageOutcome = .ok) -> UsageEntry {
        UsageEntry(key: key, started: noon(day), seconds: seconds, project: project, operation: operation, work: work, task: task,
                   assistant: "claude", model: model, tokens: UsageTokens(input: input, cacheRead: cacheRead, cacheWrite: nil, output: output),
                   outcome: outcome, source: source, session: session)
    }

    func testEntriesAddUpByProjectTaskModelAndTypeOfWork() throws {
        let ledger = UsageLedger(url: file)
        let feature = UsageTask(kind: "feature", id: "checkout", part: "")
        try ledger.addNow([
            call("a", work: .analysis, model: "model-a", input: 1000, output: 50, seconds: 60),
            call("b", operation: "terminal-chat", work: .coding, task: feature, model: "model-b", input: 5000, cacheRead: 4500, output: 200,
                 seconds: 30, source: .terminal, session: "s1"),
            call("c", operation: "terminal-chat", work: .coding, task: feature, model: "model-b", input: 7000, cacheRead: nil, output: 300,
                 seconds: 45, source: .terminal, session: "s1"),
            call("d", project: "/p/docs", operation: "translate-chunk", work: .documents, model: "model-a", input: 400, cacheRead: 0,
                 output: 380, seconds: 12)
        ])

        let all = ledger.total()
        XCTAssertEqual(all.entries, 4)
        XCTAssertEqual(all.input, 13_400)
        XCTAssertEqual(all.output, 930)
        XCTAssertEqual(all.tokens, 14_330)
        XCTAssertEqual(all.cacheRead, 5300, "an entry that does not say what it read from the cache adds nothing to that figure")
        XCTAssertEqual(all.seconds, 147, accuracy: 0.001)

        let shop = UsageFilter(matching: [.project: "/p/shop"])
        XCTAssertEqual(ledger.total(shop).tokens, 13_550)
        let byWork = Dictionary(uniqueKeysWithValues: ledger.groups(shop, by: .work).map { ($0.key, $0.sum.tokens) })
        XCTAssertEqual(byWork, ["analysis": 1050, "coding": 12_500])
        XCTAssertEqual(ledger.groups(shop, by: .work).map(\.key), ["coding", "analysis"], "the largest group is first")
        let byTask = Dictionary(uniqueKeysWithValues: ledger.groups(shop, by: .task).map { ($0.key, $0.sum.requests) })
        XCTAssertEqual(byTask, ["feature:checkout": 2, "": 1], "calls with no task are one group")
        XCTAssertEqual(ledger.total(UsageFilter(matching: [.task: ""])).entries, 2)
        XCTAssertEqual(ledger.groups(by: .model).map(\.key), ["model-b", "model-a"])
        XCTAssertEqual(ledger.total(UsageFilter(only: .sessions)).entries, 2)
        XCTAssertEqual(ledger.groups(UsageFilter(matching: [.task: "feature:checkout"]), by: .session).map(\.key), ["s1"])
    }

    func testAPeriodTakesTheEntriesStartedInItAndDaysAreLocalDays() throws {
        let ledger = UsageLedger(url: file)
        try ledger.addNow([call("a", day: 28, input: 100, output: 0), call("b", day: 29, input: 200, output: 0),
                           call("c", day: 29, work: .coding, input: 300, output: 0), call("d", day: 30, input: 400, output: 0)])
        let day29 = UsageFilter(from: noon(29, plus: -3600), to: noon(30, plus: -3600))
        XCTAssertEqual(ledger.total(day29).input, 500)
        XCTAssertEqual(ledger.total(UsageFilter(from: noon(29))).input, 900, "the start of a period is inside it")
        XCTAssertEqual(ledger.total(UsageFilter(to: noon(29))).input, 100, "the end of a period is outside it")

        let days = ledger.days(by: .work)
        XCTAssertEqual(days.map(\.day), ["2026-12-28", "2026-12-29", "2026-12-29", "2026-12-30"])
        XCTAssertEqual(days.filter { $0.day == "2026-12-29" }.map(\.sum.input).sorted(), [200, 300])
        XCTAssertEqual(ledger.firstStart(), noon(28))
    }

    func testACallReadAgainIsOneEntryAndNoFigureGoesDown() throws {
        let ledger = UsageLedger(url: file)
        try ledger.addNow([call("turn-1", input: 1000, cacheRead: 600, output: 20, seconds: 4)])
        // The same call once more as its log line was completed, then as an earlier, shorter reading of it.
        try ledger.addNow([call("turn-1", input: 1000, cacheRead: 600, output: 140, seconds: 9)])
        try ledger.addNow([call("turn-1", input: 400, cacheRead: nil, output: 10, seconds: 1)])
        let sum = ledger.total()
        XCTAssertEqual(sum.entries, 1)
        XCTAssertEqual(sum.requests, 1)
        XCTAssertEqual(sum.input, 1000)
        XCTAssertEqual(sum.cacheRead, 600)
        XCTAssertEqual(sum.output, 140)
        XCTAssertEqual(sum.seconds, 9, accuracy: 0.001)
    }

    func testARestartOnlyAddsToWhatWasCounted() throws {
        var ledger: UsageLedger? = UsageLedger(url: file)
        try ledger?.addNow([call("a", input: 1000, output: 50), call("b", input: 2000, output: 70)])
        let before = try XCTUnwrap(ledger?.total())
        ledger = nil

        let reopened = UsageLedger(url: file)
        XCTAssertEqual(reopened.total(), before, "what was counted before the restart is still there")
        reopened.add([call("c", input: 10, output: 5)])
        reopened.waitForWrites()
        XCTAssertEqual(reopened.total().tokens, before.tokens + 15)
        XCTAssertEqual(reopened.calls().map(\.key).sorted(), ["a", "b", "c"])
    }

    func testAnEntryComesBackAsItWasWritten() throws {
        let ledger = UsageLedger(url: file)
        let written = UsageEntry(
            key: "call-1", started: noon(30), seconds: 12.5, waited: 3, project: "/p/shop", operation: "qa-step", detail: "login",
            work: .testing, task: .qa(scenario: "smoke", run: "20261230-120000-ab12"), assistant: "codex", model: "model-c", effort: "low",
            tokens: UsageTokens(input: 900, cacheRead: 100, cacheWrite: 40, output: 30), requests: 4, outcome: .timeout,
            acceptance: nil, source: .call, session: "")
        try ledger.addNow([written])
        XCTAssertEqual(ledger.calls(), [written])
    }

    func testWhatWasNotAcceptedAndWhatFailedIsCountedApart() throws {
        let ledger = UsageLedger(url: file)
        try ledger.addNow([call("ok", input: 100, output: 10), call("again", input: 200, output: 20),
                           call("refused", input: 300, output: 30), call("late", input: 400, output: 0, outcome: .timeout)])
        ledger.judge(key: "ok", .accepted)
        ledger.judge(key: "again", .repairNeeded)
        ledger.judge(key: "refused", .rejected)
        ledger.waitForWrites()

        let sum = ledger.total()
        XCTAssertEqual(sum.notAccepted, 2)
        XCTAssertEqual(sum.notAcceptedTokens, 550)
        XCTAssertEqual(sum.failed, 1)
        XCTAssertEqual(sum.failedTokens, 400, "a call that ran out of time keeps what it had used")
        XCTAssertEqual(ledger.calls(UsageFilter(only: .notAccepted)).map(\.key).sorted(), ["again", "refused"])
        XCTAssertEqual(ledger.calls(UsageFilter(only: .failed)).map(\.key), ["late"])
        XCTAssertEqual(sum.tokens, 1060, "judging an answer changes no figure")
    }

    func testACallMadeBeforeItsTaskExistedIsFiledUnderItLater() throws {
        let ledger = UsageLedger(url: file)
        var helper = call("intake#model-b", model: "model-b", input: 40, output: 4)
        helper.run = "intake"
        try ledger.addNow([call("intake", operation: "intake:feature", input: 500, output: 50), helper, call("other", input: 7, output: 1)])
        let before = ledger.total()

        ledger.assign(key: "intake", to: .feature("checkout"))
        ledger.waitForWrites()

        XCTAssertEqual(ledger.total(), before, "no figure changes")
        let groups = Dictionary(uniqueKeysWithValues: ledger.groups(by: .task).map { ($0.key, $0.sum) })
        XCTAssertEqual(groups["feature:checkout"]?.entries, 1, "the call, with the tokens of both of its models")
        XCTAssertEqual(groups["feature:checkout"]?.tokens, 594)
        XCTAssertEqual(groups[""]?.tokens, 8, "a call nobody filed stays with no task")
    }

    func testEntriesReadInOnceAreNotReadInAgain() throws {
        let ledger = UsageLedger(url: file)
        var asked = 0
        let history = { () -> [UsageEntry] in
            asked += 1
            return [self.call("old-1"), self.call("old-2")]
        }
        XCTAssertTrue(try ledger.addOnce(named: "earlier-log", history))
        XCTAssertFalse(try UsageLedger(url: file).addOnce(named: "earlier-log", history), "a restart does not read it in again")
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(ledger.total().entries, 2)
    }

    func testTheUsualTimeOfAnOperationIsTheMedianOfItsRecentGoodCalls() throws {
        let ledger = UsageLedger(url: file)
        XCTAssertNil(ledger.usualSeconds(of: "intake", project: "/a"), "no calls, no usual time")
        var entries: [UsageEntry] = []
        for (index, seconds) in [90.0, 100, 110, 120].enumerated() {
            entries.append(call("a\(index)", day: 10 + index, project: "/a", operation: "intake", seconds: seconds))
        }
        for (index, seconds) in [20.0, 30].enumerated() {
            entries.append(call("b\(index)", day: 20 + index, project: "/b", operation: "intake", seconds: seconds))
        }
        entries.append(call("failed", day: 25, project: "/a", operation: "intake", seconds: 999, outcome: .failed))
        entries.append(call("other", day: 26, project: "/a", operation: "explore", seconds: 5))
        entries.append(call("chat", day: 27, project: "/a", operation: "intake", seconds: 1, source: .terminal, session: "s"))
        try ledger.addNow(entries)

        XCTAssertEqual(ledger.usualSeconds(of: "intake", project: "/a"), 105, "the median of the project's own four calls")
        XCTAssertEqual(ledger.usualSeconds(of: "intake", project: "/b"), 95, "too few calls of its own: every project's calls")
        XCTAssertEqual(ledger.usualSeconds(of: "intake", project: "/a", recent: 3), 30, "only the newest calls are read")
        XCTAssertNil(ledger.usualSeconds(of: "intake", project: "/a", enough: 7))
        XCTAssertNil(ledger.usualSeconds(of: "explore", project: "/a"), "one call is not a usual time")
    }

    func testASessionIsFiledUnderWhatMarkViewKnowsAboutItFromThatMomentOn() throws {
        let ledger = UsageLedger(url: file)
        func turn(_ key: String, day: Int, work: UsageWork = .coding) -> UsageEntry {
            call(key, day: day, project: "/elsewhere", operation: "session", work: work, input: 100, output: 10, source: .outside, session: "s1")
        }
        try ledger.addNow([turn("t1", day: 10), turn("t2", day: 12, work: .research), turn("t3", day: 14), turn("t4", day: 16)])
        let before = ledger.total()

        let bug = UsageTask(kind: "bug", id: "BUG-7")
        try ledger.attribute(UsageAttribution(assistant: "claude", session: "s1", since: noon(12, plus: -60), project: "/p/shop",
                                              source: .terminal, task: bug))
        let step = UsageTask(kind: "cockpit", id: "run-1", part: "step-3")
        try ledger.attribute(UsageAttribution(assistant: "claude", session: "s1", since: noon(16, plus: -60), project: "/p/shop",
                                              source: .cockpit, task: step, work: .testing))
        // A later look at the first attribution keeps what the second one says about its own calls.
        try ledger.attribute(UsageAttribution(assistant: "claude", session: "s1", since: noon(12, plus: -60), project: "/p/shop",
                                              source: .terminal, task: bug))

        let entries = Dictionary(uniqueKeysWithValues: ledger.calls().map { ($0.key, $0) })
        XCTAssertNil(entries["t1"]?.task, "a call before MarkView knew the session stays where it was")
        XCTAssertEqual(entries["t1"]?.source, .outside)
        XCTAssertEqual(entries["t2"]?.task, bug)
        XCTAssertEqual(entries["t2"]?.work, .research, "no declared type of work: the call keeps what its turn showed")
        XCTAssertEqual(entries["t3"]?.project, "/p/shop")
        XCTAssertEqual(entries["t4"]?.task, step)
        XCTAssertEqual(entries["t4"]?.work, .testing, "a declared type of work is the call's")
        XCTAssertEqual(entries["t4"]?.source, .cockpit)
        XCTAssertEqual(ledger.total(), before, "filing a session elsewhere changes no figure")

        XCTAssertNil(ledger.attribution(assistant: "claude", session: "s1", at: noon(11)))
        XCTAssertEqual(ledger.attribution(assistant: "claude", session: "s1", at: noon(13))?.task, bug)
        XCTAssertEqual(ledger.attribution(assistant: "claude", session: "s1", at: noon(20))?.work, .testing)
        XCTAssertNil(ledger.attribution(assistant: "codex", session: "s1", at: noon(20)), "a session is its assistant's")
    }

    func testARunOnTwoModelsIsOneCallWithTheTokensOfEachModel() throws {
        let ledger = UsageLedger(url: file)
        var own = call("run-1", day: 10, model: "opus", input: 1_000, output: 100)
        own.requests = 4
        var further = call("run-1#haiku", day: 10, model: "haiku", input: 300, output: 30)
        further.run = "run-1"
        further.seconds = 0
        further.requests = 0
        try ledger.addNow([own, further])
        ledger.judge(key: "run-1", .rejected)
        ledger.waitForWrites()

        let total = ledger.total()
        XCTAssertEqual(total.entries, 1, "one run is one call, whatever models it used")
        XCTAssertEqual(total.requests, 4)
        XCTAssertEqual(total.tokens, 1_430, "the tokens of every model of the run are counted")
        XCTAssertEqual(total.notAccepted, 1)
        XCTAssertEqual(total.notAcceptedTokens, 1_430, "a rejected run wasted what all its models used")

        let models = Dictionary(uniqueKeysWithValues: ledger.groups(by: .model).map { ($0.key, $0.sum) })
        XCTAssertEqual(models["opus"]?.tokens, 1_100)
        XCTAssertEqual(models["haiku"]?.tokens, 330, "each model is charged its own tokens")
        XCTAssertEqual(models["haiku"]?.entries, 0, "and the run is counted once, under its own model")
    }

    func testALedgerOfANewerMarkViewIsLeftAsItIsAndSaysSo() throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "CREATE TABLE future(x); PRAGMA user_version = 99", nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let size = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int)

        let ledger = UsageLedger(url: file)
        XCTAssertNotNil(ledger.problem)
        XCTAssertThrowsError(try ledger.addNow([call("a")]))
        XCTAssertEqual(ledger.total(), UsageSum(), "nothing is read from a file this app does not know")
        XCTAssertEqual(try XCTUnwrap(FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int), size)
    }
}
