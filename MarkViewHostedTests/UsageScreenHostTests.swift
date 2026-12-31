import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The AI Usage screen over a real ledger file with made-up entries: what a choice of scope, period, measure and breakdown
/// shows, how a row opens, and how the screen follows the ledger.
@MainActor
final class UsageScreenHostTests: XCTestCase {
    private var folder: URL!
    private var ledger: UsageLedger!
    private let shop = "/p/shop", blog = "/p/blog"

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("usage-screen-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        ledger = UsageLedger(url: folder.appendingPathComponent("usage.sqlite"))
    }

    override func tearDown() async throws {
        ledger = nil
        try? FileManager.default.removeItem(at: folder)
    }

    /// Noon of a day of December 2026 in this Mac's time zone.
    private func noon(_ day: Int, plus seconds: TimeInterval = 0) -> Date {
        var parts = DateComponents()
        (parts.year, parts.month, parts.day, parts.hour) = (2026, 12, day, 12)
        return UsageQuery.calendar.date(from: parts)!.addingTimeInterval(seconds)
    }

    private var now: Date { noon(30, plus: 3600) }

    private func entry(_ key: String, at started: Date, project: String, work: UsageWork, input: Int, cached: Int? = nil, output: Int = 0,
                       seconds: Double = 60, task: UsageTask? = nil, model: String = "model-a", operation: String = "session",
                       source: MarkViewCore.UsageSource = .terminal, session: String = "", outcome: UsageOutcome = .ok,
                       acceptance: UsageAcceptance? = nil) -> UsageEntry {
        UsageEntry(key: key, started: started, seconds: seconds, project: project, operation: operation, work: work, task: task,
                   assistant: "claude", model: model, tokens: UsageTokens(input: input, cacheRead: cached, cacheWrite: nil, output: output),
                   outcome: outcome, acceptance: acceptance, source: source, session: session)
    }

    /// Two projects over December: the shop has a feature, a bug, a chat with no task and a call of MarkView's own; the blog
    /// has a bug with the same id as the shop's.
    private func seed() throws {
        try ledger.addNow([
            entry("today", at: noon(30), project: shop, work: .coding, input: 1_000, cached: 800, output: 100, task: .feature("checkout"), session: "s1"),
            entry("bug", at: noon(29), project: shop, work: .fixing, input: 100, task: .bug("BUG-7"), model: "model-b", session: "s3"),
            entry("xray", at: noon(28), project: shop, work: .analysis, input: 400, output: 40, seconds: 30, model: "model-b",
                  operation: "xray-interpretation", source: .call, acceptance: .rejected),
            entry("chat", at: noon(27), project: shop, work: .conversation, input: 50, seconds: 10, session: "s2"),
            entry("before", at: noon(20), project: shop, work: .coding, input: 500, output: 50, task: .feature("checkout"), session: "s1"),
            entry("first", at: noon(1), project: shop, work: .research, input: 200, source: .outside, session: "s0"),
            entry("blog", at: noon(29), project: blog, work: .fixing, input: 300, task: .bug("BUG-7"), session: "b1", outcome: .failed)
        ])
    }

    private func report(_ edit: (inout UsageQuery) -> Void = { _ in }) -> UsageReport {
        var query = UsageQuery()
        edit(&query)
        return UsageReport.make(query, project: shop, ledger: ledger, now: now, calendar: UsageQuery.calendar)
    }

    // MARK: - The report

    func testAPeriodIsSummedAgainstTheStretchBeforeItAndBrokenDownLargestFirst() throws {
        try seed()
        let week = report()

        XCTAssertEqual(week.now.tokens, 1_690, "the four entries of the shop in the last 7 days")
        XCTAssertEqual(week.now.requests, 4)
        XCTAssertEqual(week.now.seconds, 160)
        XCTAssertEqual(week.before?.tokens, 550, "the 7 days before, up to the same hour")
        XCTAssertEqual(week.rows.map(\.key.value), ["coding", "analysis", "fixing", "conversation"])
        XCTAssertEqual(week.rows.first?.sum.tokens, 1_100)
        XCTAssertEqual(week.rows.first?.before?.tokens, 550)
        XCTAssertNil(week.rows.last?.before, "nothing was a conversation in the stretch before")
        XCTAssertNil(week.rows.first?.key.project, "within one project a row names no project")
        XCTAssertEqual(week.leader?.key.value, "coding")
        XCTAssertEqual(week.largestTask?.key.value, "feature:checkout")
        XCTAssertEqual(week.chats.map(\.session), ["s2"], "the one chat nobody gave a task")
        XCTAssertNil(week.nothing)

        let requests = report { $0.measure = .requests; $0.by = .model }
        XCTAssertEqual(requests.rows.map(\.key.value), ["model-a", "model-b"], "two calls each: the larger in tokens first")
        let time = report { $0.measure = .time }
        XCTAssertEqual(time.rows.map(\.key.value), ["coding", "fixing", "analysis", "conversation"], "largest first by the measure")
        XCTAssertEqual(time.series, week.series, "a value keeps its colour when the measure changes")
        XCTAssertEqual(week.series.map(\.value), ["coding", "analysis", "fixing", "conversation"], "colours go by the tokens of the period")

        let everything = report { $0.choose(.all) }
        XCTAssertEqual(everything.now.tokens, 2_440)
        XCTAssertNil(everything.before, "all the time counted has nothing before it")
    }

    func testTheChartHasABarForEveryStepOfThePeriod() throws {
        try seed()
        let days = report().bars
        XCTAssertEqual(days.map(\.label), ["Dec 24", "Dec 25", "Dec 26", "Dec 27", "Dec 28", "Dec 29", "Dec 30"])
        XCTAssertEqual(days.map { $0.parts.values.reduce(0) { $0 + $1.tokens } }, [0, 0, 0, 50, 440, 100, 1_100])
        XCTAssertEqual(days.last?.parts[UsageRowKey("coding")]?.tokens, 1_100)

        let months = report { $0.choose(.days30); $0.step = .month }.bars
        XCTAssertEqual(months.map(\.label), ["Dec 2026"])
        XCTAssertEqual(months.first?.parts[UsageRowKey("coding")]?.tokens, 1_650)

        let all = report { $0.choose(.all); $0.step = .day }.bars
        XCTAssertEqual(all.count, 30, "all the time counted starts at the first day that has an entry")
        XCTAssertEqual(all.first?.label, "Dec 1")

        var weekly = UsageQuery()
        weekly.choose(.all)
        XCTAssertEqual(weekly.step, .week)
        weekly.firstDay = noon(1)
        weekly.lastDay = noon(3)
        weekly.choose(.dates)
        XCTAssertEqual(weekly.step, .day)
        let three = UsageReport.make(weekly, project: shop, ledger: ledger, now: now, calendar: UsageQuery.calendar)
        XCTAssertEqual(three.bars.map(\.label), ["Dec 1", "Dec 2", "Dec 3"])
        XCTAssertEqual(three.now.tokens, 200)
        XCTAssertEqual(three.span.beforeWords, "the 3 days before")
    }

    func testATaskIsItsProjectsAmongAllProjects() throws {
        try seed()
        let all = report { $0.choose(.all, project: self.shop); $0.by = .task }
        let bugs = all.rows.filter { $0.key.value == "bug:BUG-7" }
        XCTAssertEqual(Set(bugs.map { $0.key.project ?? "-" }), [shop, blog], "two projects have a BUG-7 each")
        XCTAssertEqual(bugs.first { $0.key.project == blog }?.sum.tokens, 300)
        XCTAssertEqual(all.rows.filter { $0.key.value.isEmpty }.map { $0.key.project ?? "-" }, [shop], "Not assigned is a row of each project")

        var opened = all.query
        opened.open("bug:BUG-7", project: blog)
        XCTAssertEqual(opened.filters.map(\.dimension), [.project, .task])
        XCTAssertEqual(opened.by, .work)
        let blogBug = UsageReport.make(opened, project: shop, ledger: ledger, now: now, calendar: UsageQuery.calendar)
        XCTAssertEqual(blogBug.now.tokens, 300)
        XCTAssertEqual(blogBug.now.failed, 1)

        opened.choose(.project, project: shop)
        XCTAssertEqual(opened.filters.map(\.dimension), [.task], "this project's figures are of this project")
        XCTAssertEqual(UsageReport.make(opened, project: shop, ledger: ledger, now: now, calendar: UsageQuery.calendar).now.tokens, 100)

        // Among all projects again, the bug opened in the shop stays the shop's bug.
        opened.choose(.all, project: shop)
        XCTAssertEqual(opened.filters, [UsageQuery.Filter(dimension: .project, value: shop), UsageQuery.Filter(dimension: .task, value: "bug:BUG-7")])
        XCTAssertEqual(UsageReport.make(opened, project: shop, ledger: ledger, now: now, calendar: UsageQuery.calendar).now.tokens, 100)
        opened.drop(0)
        XCTAssertTrue(opened.filters.isEmpty, "a task with no project would be the same id of every project")

        // The chats with no task are those of what is shown, and "no task" is the same in every project.
        var chats = UsageQuery()
        chats.choose(.all, project: shop)
        chats.open("conversation")
        chats.showChatsWithNoTask()
        XCTAssertEqual(chats.filters.map(\.dimension), [.work, .task])
        XCTAssertEqual(chats.by, .source)
        chats.choose(.project, project: shop)
        chats.choose(.all, project: shop)
        XCTAssertEqual(chats.filters.map(\.dimension), [.work, .task], "no project is needed to say which 'no task' is meant")
        chats.showChatsWithNoTask(of: blog)
        XCTAssertEqual(chats.filters.map(\.value), ["conversation", blog, ""])
    }

    func testDaysThatAreNotOverAreComparedWithTheSamePartOfTheStretchBefore() throws {
        try seed()
        // 13:00 on the 30th. Noon of the 29th is before that hour, 14:00 of the 29th is not.
        try ledger.addNow([entry("late", at: noon(29, plus: 7_200), project: shop, work: .coding, input: 7_000)])
        let today = report { $0.choose(.today) }
        XCTAssertEqual(today.now.tokens, 1_100)
        XCTAssertEqual(today.before?.tokens, 100, "yesterday up to the same hour")

        let sameDay = report { $0.firstDay = self.noon(30); $0.lastDay = self.noon(30); $0.choose(.dates) }
        XCTAssertEqual(sameDay.now.tokens, 1_100)
        XCTAssertEqual(sameDay.before?.tokens, today.before?.tokens, "the same day chosen by its date is compared the same way")

        let over = report { $0.firstDay = self.noon(28); $0.lastDay = self.noon(29); $0.choose(.dates) }
        XCTAssertEqual(over.now.tokens, 440 + 100 + 7_000, "days that are over are whole")
        XCTAssertEqual(over.before?.tokens, 50, "and so are the two days before them")

        let ahead = report { $0.firstDay = self.noon(31); $0.lastDay = self.noon(31); $0.choose(.dates) }
        XCTAssertEqual(ahead.nothing, .inPeriod, "a day that has not begun shows nothing and compares with nothing")
    }

    func testTimeIsWrittenInItsLargestWholeUnits() {
        XCTAssertEqual([0, 29.4, 42, 59.4, 59.6, 89, 3_540, 3_600, 4_080].map(UsageFormat.duration),
                       ["0 s", "29 s", "42 s", "59 s", "1 m", "1 m", "59 m", "1 h 00 m", "1 h 08 m"])
    }

    func testARowOpensToTheNextBreakdownAndAtLastToSingleCalls() throws {
        try seed()
        var query = UsageQuery()
        query.open("coding")
        XCTAssertEqual(query.by, .task)
        query.open("feature:checkout")
        XCTAssertEqual(query.by, .operation)
        XCTAssertNil(query.calls)
        query.open("session")
        XCTAssertEqual(query.calls, .all, "after three rows the single calls are shown")
        let calls = UsageReport.make(query, project: shop, ledger: ledger, now: now, calendar: UsageQuery.calendar).calls
        XCTAssertEqual(calls.map(\.key), ["today"])

        query.drop(1)
        XCTAssertNil(query.calls)
        XCTAssertEqual(query.filters.map(\.dimension), [.work, .operation])
        XCTAssertEqual(query.by, .task, "a breakdown by a value already chosen would be one row")
        query.breakDown(by: .work)
        XCTAssertEqual(query.filters.map(\.dimension), [.operation])
        query.showEverything()
        XCTAssertTrue(query.filters.isEmpty)

        XCTAssertEqual(report { $0.list(.all) }.calls.map(\.key), ["today", "bug", "xray", "chat"], "newest first")
        XCTAssertEqual(report { $0.list(.notAccepted) }.calls.map(\.key), ["xray"])
        XCTAssertTrue(report { $0.list(.failed) }.calls.isEmpty)
    }

    func testNothingToShowSaysWhy() throws {
        try seed()
        XCTAssertEqual(UsageReport.make(UsageQuery(), project: "/p/new", ledger: ledger, now: now, calendar: UsageQuery.calendar).nothing, .ever)
        XCTAssertEqual(report { $0.firstDay = self.noon(10); $0.lastDay = self.noon(12); $0.choose(.dates) }.nothing, .inPeriod)
        XCTAssertEqual(report { $0.open("design") }.nothing, .chosen)
        XCTAssertNil(report().nothing)
    }

    func testAWindowKeepsWhatItShowedAndIgnoresWhatItDoesNotKnow() {
        var query = UsageQuery()
        query.choose(.all, project: shop)
        query.firstDay = noon(1)
        query.lastDay = noon(3)
        query.choose(.thisMonth)
        query.measure = .time
        query.breakDown(by: .model)
        var restored = UsageQuery()
        restored.kept = query.kept
        XCTAssertEqual(restored, query)

        var kept = query.kept
        kept.period = "a period of a later MarkView"
        kept.breakdown = "session"
        restored.kept = kept
        XCTAssertEqual(restored, query, "a value it does not know leaves the choice as it is")
    }

    // MARK: - The model of a window

    private final class Directory {
        var asked = 0
        var opened: [UsageTask] = []
    }

    private func model(_ directory: Directory, runs: [String: String] = [:]) -> UsageScreenModel {
        let intake = SessionUsageIntake(ledger: ledger, home: folder.appendingPathComponent("home", isDirectory: true))
        return UsageScreenModel(ledger: ledger, intake: intake, directory: UsageTaskDirectory(
            title: { $0 == .feature("checkout") ? "Checkout redesign" : nil },
            runTitles: {
                directory.asked += 1
                return runs
            },
            open: { directory.opened.append($0) },
            assignable: { [UsageAssignable(task: .feature("checkout"), title: "Checkout redesign", note: "Feature · in-progress")] }))
    }

    private func wait(_ what: String, seconds: Double = 15, _ reached: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !reached() {
            guard Date() < end else { XCTFail("timed out waiting for " + what); return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    func testTheScreenReadsTheLedgerWhenItIsShownAndAgainAfterAWrite() async throws {
        let root = folder.appendingPathComponent("project", isDirectory: true)
        let project = AssistantUsage.project(root)
        let hour: TimeInterval = 3600
        try ledger.addNow([entry("a", at: Date().addingTimeInterval(-hour), project: project, work: .coding, input: 1_000, session: "s1")])

        let model = model(Directory())
        model.prepare(root)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertNil(model.report, "a screen nobody looks at reads nothing")

        model.appeared(restoring: model.query.kept)
        try await wait("the first report") { model.report != nil }
        XCTAssertEqual(model.report?.now.tokens, 1_000)

        try ledger.addNow([entry("b", at: Date().addingTimeInterval(-60), project: project, work: .coding, input: 500, session: "s1")])
        try await wait("the report after a write") { model.report?.now.tokens == 1_500 }

        model.change { $0.measure = .requests; $0.by = .model }
        try await wait("the report for another choice") { model.report?.query.by == .model }
        XCTAssertEqual(model.report?.rows.map(\.key.value), ["model-a"])

        // A second window shows the same project; this one is hidden when the next call is written.
        let shown = self.model(Directory())
        shown.prepare(root)
        shown.appeared(restoring: shown.query.kept)
        try await wait("the other window's first report") { shown.report != nil }
        model.disappeared()
        try ledger.addNow([entry("c", at: Date().addingTimeInterval(-30), project: project, work: .coding, input: 250, session: "s1")])
        try await wait("the window that is shown to follow the write") { shown.report?.now.tokens == 1_750 }
        XCTAssertEqual(model.report?.now.tokens, 1_500, "hidden, it does not follow the ledger")
        model.appeared(restoring: model.query.kept)
        try await wait("catching up when shown again") { model.report?.now.tokens == 1_750 }

        model.projectClosed()
        XCTAssertNil(model.report)
        XCTAssertNil(model.project)
    }

    func testTheLineOnAFeatureOpensTheWholeOfItsTaskOverWhatTheWindowKept() async throws {
        let root = folder.appendingPathComponent("project", isDirectory: true)
        let project = AssistantUsage.project(root)
        let feature = UsageTask.feature("checkout"), day: TimeInterval = 86_400
        try ledger.addNow([
            entry("old", at: Date().addingTimeInterval(-40 * day), project: project, work: .planning, input: 300, task: feature, session: "s1"),
            entry("new", at: Date().addingTimeInterval(-3600), project: project, work: .coding, input: 1_000, task: feature, session: "s2"),
            entry("run", at: Date().addingTimeInterval(-1800), project: project, work: .coding, input: 5_000,
                  task: .cockpit(run: "R1", step: "S1"), source: .cockpit, session: "s3"),
            entry("bug", at: Date().addingTimeInterval(-900), project: project, work: .fixing, input: 70, task: .bug("BUG-7"), session: "s4")
        ])
        ledger.file(.cockpit(run: "R1"), of: project, under: feature)
        // The window kept: today, in time.
        var kept = UsageQuery()
        kept.measure = .time
        kept.choose(.today)

        let model = model(Directory())
        model.prepare(root)
        model.show(feature)
        XCTAssertTrue(model.query.filters.isEmpty, "asked for before the screen is on the window: shown when it is")
        model.appeared(restoring: kept.kept)
        XCTAssertEqual(model.query.filters, [UsageQuery.Filter(dimension: .task, value: "feature:checkout")])
        XCTAssertEqual([model.query.scope.rawValue, model.query.period.rawValue], [UsageScope.project.rawValue, UsagePeriod.all.rawValue],
                       "the whole of the task, since its first call")
        XCTAssertEqual(model.query.measure, .time, "what the window kept besides stays")
        XCTAssertEqual(model.query.by, .work)
        try await wait("the task's report") { model.report?.query == model.query }
        XCTAssertEqual(model.report?.now.tokens, 6_300, "with the Cockpit run made for it")
        XCTAssertEqual(model.report?.rows.map(\.key.value), ["coding", "planning"])

        // The line itself reads the same sum, and says it in the screen's units.
        let sum = ledger.total(UsageFilter(matching: [.project: project, .task: feature.key]))
        XCTAssertEqual(sum.tokens, 6_300)
        XCTAssertEqual(TaskUsageLine.words(sum), "AI usage: 6.3K tokens · 3 requests · 3 m")
        XCTAssertEqual(TaskUsageLine.words(UsageSum()), "AI usage: nothing counted yet")
        XCTAssertEqual(TaskUsageLine.words(nil), "AI usage")

        // The choices are the screen's own from then on: coming back does not take the window's kept ones again.
        model.disappeared()
        model.change { $0.choose(.week) }
        model.appeared(restoring: kept.kept)
        XCTAssertEqual(model.query.period, .week)
        // Asked for while the screen is shown: at once.
        model.show(.bug("BUG-7"))
        XCTAssertEqual(model.query.filters.map(\.value), ["bug:BUG-7"])
        try await wait("the bug's report") { model.report?.query == model.query }
        XCTAssertEqual(model.report?.now.tokens, 70)
    }

    func testAWindowThatOpensAnotherFolderWhileTheLedgerIsReadShowsThatFolder() async throws {
        let first = folder.appendingPathComponent("first", isDirectory: true), second = folder.appendingPathComponent("second", isDirectory: true)
        let recent = Date().addingTimeInterval(-3600)
        try ledger.addNow([
            entry("a", at: recent, project: AssistantUsage.project(first), work: .coding, input: 1_000, session: "s1"),
            entry("b", at: recent, project: AssistantUsage.project(second), work: .coding, input: 70, session: "s2")
        ])
        let model = model(Directory())
        model.prepare(first)
        model.appeared(restoring: model.query.kept)
        // The reading for the first folder is under way: nothing here has let it finish.
        model.prepare(second)
        try await wait("the second folder's report") { model.report != nil }
        XCTAssertEqual(model.report?.now.tokens, 70)
    }

    func testAChatIsFiledUnderTheTaskThePersonChoosesAndNoFigureChanges() async throws {
        let root = folder.appendingPathComponent("project", isDirectory: true)
        let project = AssistantUsage.project(root)
        try ledger.addNow([
            entry("a", at: Date().addingTimeInterval(-7200), project: project, work: .coding, input: 1_000, session: "loose"),
            entry("b", at: Date().addingTimeInterval(-3600), project: project, work: .coding, input: 400, session: "loose"),
            entry("c", at: Date().addingTimeInterval(-1800), project: project, work: .analysis, input: 70, operation: "xray-interpretation", source: .call)
        ])
        let model = model(Directory())
        model.prepare(root)
        model.appeared(restoring: model.query.kept)
        try await wait("the first report") { model.report != nil }
        let report = try XCTUnwrap(model.report)
        XCTAssertEqual(report.chats.map(\.session), ["loose"], "MarkView's own call is no chat")
        let finding = try XCTUnwrap(model.findings(for: report).first { $0.action == .showChats })
        XCTAssertEqual(finding.phrases.map(\.text).joined(), "1 chat with no task used 1.4K tokens (95% of what is shown).")

        model.act(.showChats)
        XCTAssertTrue(model.query.showsChatsWithNoTask)
        XCTAssertEqual(model.query.by, .source)
        XCTAssertEqual(model.assignable.map(\.task), [.feature("checkout")])

        model.assign(report.chats[0], to: .feature("checkout"))
        try await wait("the chat to leave the chats with no task") { model.report?.query.showsChatsWithNoTask == true && model.report?.chats.isEmpty == true }
        XCTAssertNil(model.problem)
        XCTAssertEqual(ledger.total(UsageFilter(matching: [.task: "feature:checkout"])).tokens, 1_400)
        XCTAssertEqual(ledger.total(UsageFilter(matching: [.project: project])).tokens, 1_470)
        XCTAssertEqual(ledger.attribution(assistant: "claude", session: "loose", at: Date())?.task, .feature("checkout"), "its later calls too")
    }

    func testATaskIsNamedByItsTitleInThisWindowsProjectOnly() async throws {
        let root = folder.appendingPathComponent("project", isDirectory: true)
        let project = AssistantUsage.project(root)
        let run = UUID().uuidString
        let recent = Date().addingTimeInterval(-3600)
        try ledger.addNow([
            entry("a", at: recent, project: project, work: .coding, input: 900, task: .feature("checkout"), session: "s1"),
            entry("b", at: recent, project: project, work: .testing, input: 500, task: .cockpit(run: run, step: "s"), source: .cockpit, session: "s2"),
            entry("c", at: recent, project: blog, work: .coding, input: 100, task: .feature("checkout"), session: "s3")
        ])
        let directory = Directory()
        let model = model(directory, runs: [run: "Ship the checkout"])
        model.prepare(root)
        model.appeared(restoring: model.query.kept)
        model.change { $0.by = .task }
        try await wait("the report by task") { model.report?.query.by == .task }
        try await wait("the titles of the runs") { !model.runTitles.isEmpty }

        XCTAssertEqual(model.name(of: UsageRowKey("feature:checkout"), by: .task), "Checkout redesign")
        XCTAssertEqual(model.name(of: UsageRowKey("cockpit:" + run), by: .task), "Ship the checkout")
        XCTAssertEqual(model.note(of: UsageRowKey("cockpit:" + run), by: .task), "Cockpit run")
        XCTAssertEqual(model.name(of: UsageRowKey("feature:checkout", project: blog), by: .task), "checkout", "another project's feature has no title here")
        XCTAssertEqual(model.note(of: UsageRowKey("feature:checkout", project: blog), by: .task), "Feature · blog")
        XCTAssertNil(model.ownTask(of: UsageRowKey("feature:checkout", project: blog)), "it cannot be opened in this window")
        XCTAssertEqual(model.name(of: UsageRowKey(""), by: .task), "Not assigned")
        XCTAssertEqual(model.name(of: UsageRowKey("xray-interpretation"), by: .operation), AssistantOperation.xrayInterpretation.title)
        XCTAssertEqual(model.name(of: UsageRowKey("session"), by: .operation), "Assistant session")
        XCTAssertEqual(model.name(of: UsageRowKey("outside"), by: .source), "Outside MarkView")

        let task = try XCTUnwrap(model.ownTask(of: UsageRowKey("feature:checkout")))
        model.open(task)
        XCTAssertEqual(directory.opened, [.feature("checkout")])

        let sentence = model.sentence(for: try XCTUnwrap(model.report)).map(\.text).joined()
        XCTAssertEqual(sentence, "In the last 7 days this project used 1.4K tokens in 2 requests and 2 m of assistant time; nothing was used "
                       + "in the 7 days before. 64% went to coding; the largest task is Checkout redesign (900).")

        model.change { $0.measure = .time }
        try await wait("another report") { model.report?.query.measure == .time }
        XCTAssertEqual(directory.asked, 1, "the runs are asked for once, not at every reading")
    }
}
