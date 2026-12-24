import MarkViewCore
import Combine
import XCTest
@testable import MarkView

/// The preparation queue (AC-05 to AC-07, BUG-074) and the session log (REQ-011).
extension UIStudioLifetimeHostTests {
    @MainActor func testPreparationQueue() async {
        let checks = PreparationQueueChecks()
        checks.cliLimits()
        await checks.concurrentRequests()
        await checks.invalidAnswers()
        await checks.lateAgent()
        await checks.cancelledPreparation()
        await checks.staleGeneration()
        await checks.concurrencyAndBudget()
        await checks.queuedDeadlines()
        await checks.preparationAhead()
        await checks.closingCancels()
    }

    @MainActor func testSessionLog() async throws {
        let checks = try SessionLogChecks()
        defer { checks.cleanUp() }
        checks.ring()
        checks.secretsStayOut()
        checks.rotation()
        checks.serverOutput()
        checks.errorLines()
        await checks.preparationReports()
    }
}

@MainActor
private final class PreparationQueueChecks: StudioAssertionChecking {
    let app = studioFixtureApp
    let spec = studioProjectSpec()
    let base = StudioScenario(id: "populated", name: "Populated", kind: .populated)
    var requests = StudioRequestFactory()
    lazy var simulator: StudioSimulator = StudioSimulator(spec: spec, scenario: base, appOrigin: studioFixtureApp)

    private var emptyScenario: StudioScenario {
        var emptyScenario = base
        emptyScenario.overrides = [StudioOverride(ruleId: "list-projects", empty: true)]
        return emptyScenario
    }

    func cliLimits() {
        // BUG-077: the agent CLI's own limit follows the attempt's deadline, so a page's preparation ahead gets its 240 s and a
        // timeout ends the attempt in the queue (no retry), instead of a fixed 95 s that failed it twice.
        let limits = StudioPreparationLimits()
        var cliAhead = studioLabelsContext("Page /: server requests")
        cliAhead.ahead = StudioRouteAhead(route: "/", connections: ["API_URL"])
        check("BUG-077 a request's CLI limit is a little after its 90 s deadline", limits.cliTimeout(for: studioLabelsContext("GET /api/labels")) == 95)
        check("BUG-077 a page's preparation ahead gets 240 s, and the CLI a little longer",
              limits.deadline(for: cliAhead) == 240 && limits.cliTimeout(for: cliAhead) == 245)
    }

    func concurrentRequests() async {
        let generation = simulator.generation
        // AC-05: concurrent identical unknown requests share one preparation; the rule is registered; a repeat calls no model.
        let queue = StudioPreparationQueue()
        let preparer = StubPreparer(make: studioLabelsProposal)
        async let one = queue.resolve(studioLabelsContext("GET /api/labels"), generation: generation, preparer: preparer,
                                      currentGeneration: { generation }, commit: { self.simulator.register($0) })
        async let two = queue.resolve(studioLabelsContext("GET /api/labels"), generation: generation, preparer: preparer,
                                      currentGeneration: { generation }, commit: { self.simulator.register($0) })
        let (a, b) = await (one, two)
        check("AC-05 concurrent identical requests prepare once", preparer.calls == 1 && a == b, "calls \(preparer.calls)")
        check("AC-05 the prepared rule is registered", a == .registered(rules: ["list-labels"]))
        let calls = queue.modelCalls
        check("AC-05 a repeated request is served without a model call",
              studioResponse(simulator.handle(requests.request("GET", "/api/labels"))).1?.arrayValue?.count == 1 && queue.modelCalls == calls)
    }

    func invalidAnswers() async {
        let generation = simulator.generation
        // AC-06: an invalid answer is retried once, then a controlled failure without partial state.
        let badQueue = StudioPreparationQueue()
        let bad = StubPreparer { _ in var p = StudioProposal(); p.rules = [StudioRule(id: "x", method: "GET", path: "/api/x", operation: .list, entity: "nothing")]; return p }
        let snapshot = simulator.spec
        let badOutcome = await badQueue.resolve(studioLabelsContext("GET /api/x"), generation: generation, preparer: bad,
                                                currentGeneration: { generation }, commit: { self.simulator.register($0) })
        if case .failed = badOutcome { check("AC-06 invalid format fails after two attempts", bad.calls == 2, "calls \(bad.calls)") }
        else { check("AC-06 invalid format fails", false, "\(badOutcome)") }
        check("AC-06 nothing was registered", simulator.spec == snapshot)
        let again = await badQueue.resolve(studioLabelsContext("GET /api/x"), generation: generation, preparer: bad,
                                           currentGeneration: { generation }, commit: { self.simulator.register($0) })
        check("a failed contract is not prepared again until Retry", bad.calls == 2 && again != .registered(rules: []))
    }

    func lateAgent() async {
        let generation = simulator.generation
        let snapshot = simulator.spec
        // AC-06: the agent does not finish in time.
        let slowQueue = StudioPreparationQueue(limits: StudioPreparationLimits(deadline: 0.3, maxAttempts: 2, maxConcurrent: 2, maxContracts: 40))
        let slow = StubPreparer(delay: 2_000_000_000, make: studioLabelsProposal)
        let started = Date()
        let timedOut = await slowQueue.resolve(studioLabelsContext("GET /api/slow"), generation: generation, preparer: slow,
                                               currentGeneration: { generation }, commit: { self.simulator.register($0) })
        check("AC-06 a late agent ends in a timeout", timedOut == .timedOut && Date().timeIntervalSince(started) < 1.5, "\(timedOut)")
        check("AC-06 the timeout changed nothing", simulator.spec == snapshot)
    }

    func cancelledPreparation() async {
        let generation = simulator.generation
        // AC-07: cancel the preparation and switch the scenario; the late answer does not change the new scenario.
        var current = generation
        let cancelQueue = StudioPreparationQueue()
        let late = StubPreparer(delay: 400_000_000, make: studioLabelsProposal)
        var fresh = StudioSimulator(spec: spec, scenario: base, appOrigin: app)
        let pending = Task { @MainActor in
            await cancelQueue.resolve(studioLabelsContext("GET /api/labels"), generation: current, preparer: late,
                                      currentGeneration: { current }, commit: { fresh.register($0) })
        }
        try? await Task.sleep(nanoseconds: 100_000_000)
        fresh.activate(emptyScenario)
        current = fresh.generation
        cancelQueue.cancelAll()
        let cancelled = await pending.value
        check("AC-07 cancelled preparation reports cancelled or stale", cancelled == .cancelled || cancelled == .stale, "\(cancelled)")
        try? await Task.sleep(nanoseconds: 500_000_000)
        check("AC-07 the late answer did not register a rule", fresh.spec.rules.count == spec.rules.count)
    }

    func staleGeneration() async {
        // A generation change without cancel (Reset while the agent works) also drops the answer.
        var gen2 = 1
        let staleQueue = StudioPreparationQueue()
        var other = StudioSimulator(spec: spec, scenario: base, appOrigin: app)
        let pending2 = Task { @MainActor in
            await staleQueue.resolve(studioLabelsContext("GET /api/labels"), generation: 1, preparer: StubPreparer(delay: 200_000_000, make: studioLabelsProposal),
                                     currentGeneration: { gen2 }, commit: { other.register($0) })
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
        gen2 = 2
        let staleOutcome = await pending2.value
        check("SIM-10 a result of an old generation is dropped", staleOutcome == .stale && other.spec.rules.count == spec.rules.count, "\(staleOutcome)")
    }

    func concurrencyAndBudget() async {
        // Concurrency and budget bounds.
        let bounded = StudioPreparationQueue(limits: StudioPreparationLimits(deadline: 5, maxAttempts: 1, maxConcurrent: 1, maxContracts: 2))
        let counter = StubPreparer(delay: 100_000_000) { context in
            var p = StudioProposal(); p.unsupported = true; p.reason = "needs a WebSocket (\(context.contract))"; return p
        }
        let t0 = Date()
        async let x = bounded.resolve(studioLabelsContext("GET /a"), generation: 1, preparer: counter, currentGeneration: { 1 }, commit: { _ in [] })
        async let y = bounded.resolve(studioLabelsContext("GET /b"), generation: 1, preparer: counter, currentGeneration: { 1 }, commit: { _ in [] })
        let (rx, ry) = await (x, y)
        check("one preparation at a time when the limit is 1", Date().timeIntervalSince(t0) >= 0.19, "\(Date().timeIntervalSince(t0))")
        if case .unsupported = rx, case .unsupported = ry { check("an unsupported dependency is reported, not registered", true) } else { check("unsupported reported", false) }
        let over = await bounded.resolve(studioLabelsContext("GET /c"), generation: 1, preparer: counter, currentGeneration: { 1 }, commit: { _ in [] })
        check("the preparation budget is bounded", over == .limitReached)
    }

    func queuedDeadlines() async {
        // BUG-074: the deadline is per attempt and starts when the attempt gets a slot, so queued preparations still finish.
        let queued = StudioPreparationQueue(limits: StudioPreparationLimits(deadline: 0.5, queueWait: 5, maxAttempts: 1, maxConcurrent: 1, maxContracts: 40))
        let steady = StubPreparer(delay: 300_000_000) { _ in StudioProposal() }
        async let q1 = queued.resolve(studioLabelsContext("GET /q1"), generation: 1, preparer: steady, currentGeneration: { 1 }, commit: { _ in [] })
        async let q2 = queued.resolve(studioLabelsContext("GET /q2"), generation: 1, preparer: steady, currentGeneration: { 1 }, commit: { _ in [] })
        async let q3 = queued.resolve(studioLabelsContext("GET /q3"), generation: 1, preparer: steady, currentGeneration: { 1 }, commit: { _ in [] })
        let (o1, o2, o3) = await (q1, q2, q3)
        check("BUG-074 waiting for a slot does not use up a preparation's deadline",
              [o1, o2, o3].allSatisfy { $0 == .registered(rules: []) }, "\(o1) \(o2) \(o3)")
    }

    func preparationAhead() async {
        // BUG-074: a preparation ahead of a page belongs to the environment: Reset (cancelAll) does not drop it; closing does.
        let aheadQueue = StudioPreparationQueue()
        var aheadSimulator = StudioSimulator(spec: spec, scenario: base, appOrigin: app)
        var aheadContext = studioLabelsContext("Page /: server requests")
        aheadContext.ahead = StudioRouteAhead(route: "/", connections: ["API_URL → http://api.example.test"])
        let aheadTask = Task { @MainActor in
            await aheadQueue.prepareAhead(aheadContext, services: ["http://api.example.test"], preparer: StubPreparer(delay: 300_000_000, make: studioLabelsProposal),
                                          commit: { aheadSimulator.register($0) })
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
        aheadSimulator.activate(emptyScenario)
        aheadQueue.cancelAll()
        // A request to the same service waits for the preparation ahead instead of asking the model a second time.
        let waitStarted = Date()
        await aheadQueue.waitForGroup("http://api.example.test")
        let aheadOutcome = await aheadTask.value
        check("BUG-074 a request to a service that is being prepared waits for it", Date().timeIntervalSince(waitStarted) >= 0.2,
              "\(Date().timeIntervalSince(waitStarted))")
        check("BUG-074 a preparation ahead survives Reset and registers its rules", aheadOutcome == .registered(rules: ["list-labels"])
              && aheadSimulator.spec.rules.contains { $0.id == "list-labels" }, "\(aheadOutcome)")
    }

    func closingCancels() async {
        var aheadContext = studioLabelsContext("Page /: server requests")
        aheadContext.ahead = StudioRouteAhead(route: "/", connections: ["API_URL → http://api.example.test"])
        let closingQueue = StudioPreparationQueue()
        let closing = Task { @MainActor in
            await closingQueue.prepareAhead(aheadContext, services: [], preparer: StubPreparer(delay: 400_000_000, make: studioLabelsProposal), commit: { _ in [] })
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
        closingQueue.cancelEverything()
        let closedOutcome = await closing.value
        check("BUG-074 closing the session cancels a preparation ahead", closedOutcome == .cancelled, "\(closedOutcome)")
    }
}

@MainActor
private final class SessionLogChecks: StudioAssertionChecking {
    let fm = FileManager.default
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mv-studio-log-" + UUID().uuidString, isDirectory: true)
    let ioQueue = DispatchQueue(label: "markview.ui-studio.log-tests")

    init() throws {
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    func cleanUp() {
        try? fm.removeItem(at: tmp)
    }

    func ring() {
        // The ring keeps the newest 2,000 entries and counts the problems among them.
        check("REQ-011 the log keeps 2,000 entries", StudioLogRing.capacity == 2_000)
        let memory = StudioLog(root: nil, redactor: StudioRedactor(), queue: ioQueue)
        for index in 1...2_500 { memory.add(index % 10 == 0 ? .server : .request, problem: index % 10 == 0, "entry \(index)") }
        check("REQ-011 the ring drops the oldest entries beyond 2,000", memory.entries.count == 2_000
              && memory.entries.first?.text == "entry 501" && memory.entries.last?.text == "entry 2500",
              "\(memory.entries.count) \(memory.entries.first?.text ?? "") … \(memory.entries.last?.text ?? "")")
        check("REQ-011 the problem count follows the entries kept", memory.problems == 200, "\(memory.problems)")
        memory.clear()
        check("REQ-011 Clear empties the view", memory.entries.isEmpty && memory.problems == 0)
        memory.add(.notice, "after clear")
        check("REQ-011 entry numbers go on after Clear", memory.entries.first?.id == 2_501, "\(memory.entries.first?.id ?? 0)")
    }

    func secretsStayOut() {
        // Secrets never reach a line: a known secret (by hash, alone or glued to its name), a bearer value and a JWT.
        let secret = "s3cret-" + "value-" + "4711-known"
        let opaque = "opaqueToken" + "9f8e7d6c5b4a"
        let jwt = "eyJ" + "hbGciOiJIUzI1NiJ9" + "." + "eyJzdWIiOiIxMjM0NTY3ODkwIn0" + "." + "dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U"
        let logRoot = tmp.appendingPathComponent("log-project")
        let fileLog = StudioLog(root: logRoot, redactor: StudioRedactor(), queue: ioQueue)
        fileLog.secretHashes = [StudioConnections.hash(secret): "API_SECRET"]
        fileLog.add(.server, "loaded the key \(secret) from .env.local")
        fileLog.add(.server, "calling http://rates.example.test/v2/rates?key=\(secret)&page=2")
        fileLog.add(.request, "Authorization: Bearer \(opaque)")
        fileLog.add(.server, "retrying rates.example.test with bearer \(opaque)")
        fileLog.add(.page, problem: true, "runtimeError: token \(jwt) was rejected\n    at verify (auth.ts:12)")
        ioQueue.sync {}
        let logText = (try? String(contentsOf: StudioStore.logURL(logRoot), encoding: .utf8)) ?? ""
        let kept = fileLog.entries.map(\.text).joined(separator: "\n")
        for (name, value) in [("a known secret", secret), ("a Bearer value", opaque), ("a JWT", jwt), ("a JWT's header", "eyJhbGci")] {
            check("REQ-011 \(name) never reaches the log file or the view", !logText.contains(value) && !kept.contains(value))
        }
        check("REQ-011 a known secret is named, not shown", logText.contains("[redacted:API_SECRET] from .env.local")
              && logText.contains("?key=[redacted:API_SECRET]&page=2"), logText)
        check("REQ-011 the bearer scheme stays readable", fileLog.entries[3].text.hasSuffix("with bearer [redacted]")
              && fileLog.entries[2].text.hasPrefix("Authorization: [redacted]"), "\(fileLog.entries[2].text) | \(fileLog.entries[3].text)")
        logLines(fileLog, root: logRoot, logText: logText)
    }

    private func logLines(_ fileLog: StudioLog, root logRoot: URL, logText: String) {
        let lines = logText.split(separator: "\n", omittingEmptySubsequences: false).dropLast()
        check("REQ-011 one line per entry, line breaks written as \\n", lines.count == 5 && lines[4].contains("rejected\\n    at verify"),
              "\(lines.count): \(lines.last ?? "")")
        check("REQ-011 a line has its time, kind and problem mark", lines[4].contains(StudioLogFormat.tag(.page, problem: true) + "runtimeError:")
              && lines[0].contains(StudioLogFormat.tag(.server, problem: false) + "loaded")
              && lines[0].range(of: #"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}(Z|[+-]\d{4}) "#, options: .regularExpression) != nil,
              "\(lines[0]) | \(lines[4])")
        check("REQ-011 the kind column always ends before the mark", StudioLogFormat.tag(.preparation, problem: true) == "preparation ! "
              && StudioLogFormat.tag(.page, problem: false) == "page        - ")
        check("REQ-011 the log file stays out of Git", fm.fileExists(atPath: StudioStore.localFolder(logRoot).appendingPathComponent(".gitignore").path))
        let attributes = try? fm.attributesOfItem(atPath: StudioStore.logURL(logRoot).path)
        check("REQ-011 the log file is readable by its owner only", (attributes?[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    }

    func rotation() {
        // The file rotates at 2 MB into one `.1` file.
        check("REQ-011 the file rotates at 2 MB", StudioLogFile.rotationSize == 2 * 1024 * 1024)
        check("REQ-011 rotation: a line that fits is appended", !StudioLogFile.shouldRotate(size: 2 * 1024 * 1024 - 10, adding: 10, limit: 2 * 1024 * 1024))
        check("REQ-011 rotation: a line that does not fit rotates first", StudioLogFile.shouldRotate(size: 2 * 1024 * 1024 - 10, adding: 11, limit: 2 * 1024 * 1024))
        check("REQ-011 rotation: an empty file takes any line", !StudioLogFile.shouldRotate(size: 0, adding: 3 * 1024 * 1024, limit: 2 * 1024 * 1024))
        let rotationRoot = tmp.appendingPathComponent("log-rotation")
        let file = StudioLogFile(root: rotationRoot)
        let filler = String(repeating: "x", count: 1_000)
        var written = 0
        var index = 0
        while written <= 2 * 1024 * 1024 + 4_000 {
            let line = String(format: "%06d ", index) + filler + "\n"
            file.append(line)
            written += line.utf8.count
            index += 1
        }
        func size(_ url: URL) -> Int { (try? fm.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? -1 }
        let rotated = size(file.rotatedURL), current = size(file.url)
        check("REQ-011 the full file becomes session.log.1, at most 2 MB", rotated > 2 * 1024 * 1024 - 1_008 && rotated <= 2 * 1024 * 1024
              && file.rotatedURL.lastPathComponent == "session.log.1", "\(rotated)")
        check("REQ-011 writing goes on in a new session.log", current > 0 && current < 8_100 && rotated + current == written, "\(current)")
        let firstRotated = (try? String(contentsOf: file.rotatedURL, encoding: .utf8))?.prefix(6) ?? ""
        while written <= 4 * 1024 * 1024 + 8_000 {
            let line = String(format: "%06d ", index) + filler + "\n"
            file.append(line)
            written += line.utf8.count
            index += 1
        }
        let secondRotated = (try? String(contentsOf: file.rotatedURL, encoding: .utf8))?.prefix(6) ?? ""
        let names = ((try? fm.contentsOfDirectory(atPath: StudioStore.localFolder(rotationRoot).path)) ?? []).filter { $0.hasPrefix("session.log") }.sorted()
        check("REQ-011 a second rotation replaces the one .1 file", firstRotated == "000000" && secondRotated != firstRotated
              && names == ["session.log", "session.log.1"], "\(firstRotated) \(secondRotated) \(names)")
    }

    func serverOutput() {
        // Server output arrives in pieces; lines that read like errors are problems.
        var splitter = StudioLogLines()
        let first = splitter.feed("ready - started\nerr")
        let second = splitter.feed("or: boom\r\n\n\u{1B}[31mred\u{1B}[0m\n")
        check("REQ-011 server output is split into whole lines", first == ["ready - started"] && second == ["error: boom", "red"],
              "\(first) \(second)")
        _ = splitter.feed("no newline at the end")
        check("REQ-011 the last piece is kept until the server ends", splitter.flush() == ["no newline at the end"] && splitter.flush().isEmpty)
    }

    func errorLines() {
        let errorLines = ["Error: Cannot find module 'x'", " ⨯ unhandledRejection: boom", "npm ERR! code ELIFECYCLE", " GET /dashboard 500 in 31ms",
                          #"127.0.0.1 - - [04/Nov/2026 10:00:00] "GET / HTTP/1.1" 502 -"#, "connect ECONNREFUSED 127.0.0.1:5432"]
        let calmLines = ["✓ Ready in 1.2s", "Found 0 errors. Watching for file changes.", " GET /dashboard 307 in 12ms", "  ➜  Local:   http://localhost:5173/"]
        check("REQ-011 error lines are problems", errorLines.allSatisfy(StudioLogFormat.looksLikeError), "\(errorLines.filter { !StudioLogFormat.looksLikeError($0) })")
        check("REQ-011 ordinary lines are not", !calmLines.contains(where: StudioLogFormat.looksLikeError), "\(calmLines.filter(StudioLogFormat.looksLikeError))")
        check("REQ-011 a redirect to a sign-in page is recognised", ["/auth/login", "/login", "/sign-in", "/api/auth/signin?x=1"].allSatisfy(StudioLogFormat.isSignInPath)
              && !["/authors", "/dashboard", "/"].contains(where: StudioLogFormat.isSignInPath))
    }

    func preparationReports() async {
        // The preparation queue reports the start and the end of each preparation, without being polled.
        let reported = StudioPreparationQueue(limits: StudioPreparationLimits(deadline: 0.2, maxAttempts: 1, maxConcurrent: 2, maxContracts: 40))
        var records: [StudioPreparationQueue.Record] = []
        let recordSubscription = reported.recordEvents.sink { records.append($0) }
        let outcome = await reported.resolve(studioLabelsContext("GET /api/slow-log"), generation: 1, preparer: StubPreparer(delay: 1_000_000_000, make: studioLabelsProposal),
                                             currentGeneration: { 1 }, commit: { _ in [] })
        check("REQ-011 a preparation reports its start and its end", outcome == .timedOut && records.count == 2
              && records[0].finished == nil && records[1].status == .timedOut && records[1].finished != nil
              && records[1].message.contains("did not finish"), "\(records.map { "\($0.status) \($0.finished != nil)" })")
        records = []
        var aheadLogContext = studioLabelsContext("Page /log: server requests")
        aheadLogContext.ahead = StudioRouteAhead(route: "/log", connections: [])
        _ = await reported.prepareAhead(aheadLogContext, services: [], preparer: StubPreparer(make: studioLabelsProposal), commit: { _ in [] })
        check("REQ-011 a preparation ahead of a page is reported too", records.map(\.contract) == ["Page /log: server requests", "Page /log: server requests"]
              && records.last?.status == .registered, "\(records.map { "\($0.contract) \($0.status)" })")
        withExtendedLifetime(recordSubscription) {}
    }
}
