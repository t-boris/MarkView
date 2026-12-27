import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// How one repair ended, so that the ledger and the notices tell the truth.
enum StudioFixResult: Equatable {
    /// The corrections were saved (with what Undo needs), or the rules were prepared (nothing to undo).
    case fixed(StudioRepairUndo?)
    /// The assistant found that data did not cause the error.
    case notData(String)
    /// MarkView refused the assistant's corrections.
    case refused(String)
    /// The assistant did not answer, or the run could not finish.
    case failed(String)
    /// The person cancelled.
    case cancelled
    /// The page changed while the assistant worked; nothing was done.
    case dropped
}

/// Problems and repair (REQ-017, REQ-019, REQ-020, DEC-013): Studio repairs the page errors it can repair by itself, after the page has
/// settled at open and after later errors, and the same repairs run on the person's click from the Log. What is repairable is decided by
/// fixed rules (UIStudioRepair.swift); the assistant only proposes data, which MarkView checks before it saves anything. Owns what came of
/// this open's repairs, the last fix for Undo, the sign-in page the application sent the page to, and the debounced automatic look.
@MainActor
final class StudioRepair: ObservableObject {
    /// Unowned: the session owns this part. A task of this part starts through `session.startPartTask`, which holds the session until it ends.
    unowned let session: StudioSession

    /// What came of this open's repairs, so that nothing loops (REQ-020).
    var repairLedger = StudioRepairLedger()

    /// The last fix, for Undo (REQ-020); nil once undone, dismissed or the scenario changed.
    @Published var repairUndo: StudioRepairUndo?

    /// The sign-in page the application sent the current page to, when the scenario did not ask for it (REQ-020).
    @Published var signInWall: String?

    /// Why the test user could not be signed in, in the assistant's words (BUG-177). A sign-in page stands in front of every screen,
    /// so Studio does not try again by itself in this open; the person's own click still may.
    @Published var signInVerdict: String?

    /// The debounced automatic repair waiting to look at the page.
    var autoRepairTask: Task<Void, Never>?

    /// The page's errors Fix data may be offered for: one per message, the latest first, only those of the page as it is now.
    /// A Reset or a fix starts a new page, so an error is offered again only when it comes back after the fix.
    var fixableErrors: [StudioDataFix.PageError] {
        StudioDataFix.fixable(session.events.map { StudioDataFix.Seen(kind: $0.kind, detail: $0.detail, generation: $0.generation, date: $0.date) },
                              generation: session.simulator.generation)
    }

    /// The page error the data fix of `key` is about: one of the page as it is now, or an earlier page of the same scenario (a reload or
    /// a fix starts a new page, not a new scenario), so a row of the Log keeps its action.
    func fixError(for key: String) -> StudioDataFix.PageError? {
        if let current = fixableErrors.first(where: { $0.key == key }) { return current }
        let seen = session.events.filter { $0.scenarioID == session.scenario.id }
            .map { StudioDataFix.Seen(kind: $0.kind, detail: $0.detail, generation: $0.generation, date: $0.date) }
        return StudioDataFix.latest(seen, key: key)
    }

    /// A reference the work of `runWork` writes its result into.
    final class RepairBox {
        var result: StudioFixResult?
        /// The turn the sign-in request will add, to tell it from an earlier one.
        var historyMark: String?
        var identity = ""
    }

    // MARK: - What can be repaired

    /// Remembers the sign-in page the application sent the page to, or forgets it once the page is somewhere else. Not when the scenario
    /// asked for the sign-in screen itself.
    func noteSignInWall(_ route: String) {
        let path = URLComponents(string: route)?.path ?? route
        if !StudioLogFormat.isSignInPath(route) && !StudioLogFormat.isSignInPath(path) {
            signInWall = nil
            return
        }
        let wanted = URLComponents(string: session.scenario.route)?.path ?? session.scenario.route
        guard !StudioLogFormat.isSignInPath(session.scenario.route), !StudioLogFormat.isSignInPath(wanted) else { return }
        signInWall = route
    }

    /// The problems of the page as it is now that a repair may start for, in the order that helps. For an automatic repair, only those
    /// the ledger still allows.
    func repairItems(automatic: Bool) -> [StudioProblem.Item] {
        var items: [StudioProblem.Item] = []
        if let wall = signInWall, !(automatic && signInVerdict != nil) {
            items.append(StudioProblem.Item(kind: .signInRedirect, key: wall, text: "The application sent the page to its sign-in page (\(wall))"))
        }
        let unresolved = session.dependencies.filter { $0.mode == .unresolved }
        if !unresolved.isEmpty {
            items.append(StudioProblem.Item(kind: .missingRule, key: "requests without a rule",
                                            text: "\(unresolved.count) request\(unresolved.count == 1 ? "" : "s") without a simulation rule"))
        }
        for error in fixableErrors {
            items.append(StudioProblem.Item(kind: .dataError, key: error.key, text: error.key))
        }
        return StudioProblem.ordered(items).filter { item in
            repairLedger.mayRun(StudioRepairLedger.identity(kind: item.kind, scenario: session.scenario.id, key: item.key), automatic: automatic)
        }
    }

    /// The error keys of the scenario's page errors Fix can still be offered for (a row of an earlier page keeps its action).
    var fixableKeys: Set<String> {
        Set(session.events.filter { $0.scenarioID == session.scenario.id && StudioDataFix.isFixable(kind: $0.kind, detail: $0.detail) }
            .map { StudioDataFix.key(of: $0.detail) })
    }

    /// The page errors of this scenario the assistant judged not caused by data.
    var notDataKeys: Set<String> { repairLedger.notDataKeys(scenario: session.scenario.id) }

    // MARK: - On the person's click

    /// Fix problems (the Log): every repairable problem of the page, in turn, one assistant run at a time. The list is read again after
    /// each repair, since a sign-in or a rule changes what the page reports.
    func fixProblems() {
        guard session.busy == nil else { return }
        guard let first = repairItems(automatic: false).first, let box = startRepair(first, automatic: false) else {
            session.notice = "Nothing on this page is something Studio can repair: code errors and blocked services are only reported."
            return
        }
        session.startPartTask { session in
            var tried: Set<String> = [first.id]
            await session.awaitWork()
            if case .cancelled? = self.finishRepair(first, box: box, automatic: false) { return }
            for _ in 0..<4 {
                guard let item = self.repairItems(automatic: false).first(where: { !tried.contains($0.id) }) else { break }
                tried.insert(item.id)
                if case .cancelled? = await self.repair(item, automatic: false) { break }
            }
        }
    }

    /// The action of one problem row. The work starts at once (the busy banner is up when this returns).
    func repairProblem(_ item: StudioProblem.Item) {
        guard let box = startRepair(item, automatic: false) else { return }
        session.startPartTask { session in
            await session.awaitWork()
            self.finishRepair(item, box: box, automatic: false)
        }
    }

    // MARK: - By itself

    /// Looks at the page after `delay` seconds, and repairs what it may. Called whenever something may have changed: the end of a
    /// restore, a page error, the end of the map. Calls within the delay make one look.
    func scheduleAutoRepair(delay: TimeInterval = 2) {
        guard session.spec.repairsAutomatically else { return }
        autoRepairTask?.cancel()
        autoRepairTask = session.startPartTask { _ in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self.runAutomaticRepair()
        }
    }

    private func runAutomaticRepair() async {
        // An empty test database comes first (DEC-016): nothing signs in or shows data without it. That step calls back here.
        guard !session.awaitsDatabaseSeed else { return session.scheduleDatabaseSeed() }
        guard session.spec.repairsAutomatically, session.isSettled, let item = repairItems(automatic: true).first else { return }
        if await repair(item, automatic: true) != nil { scheduleAutoRepair(delay: 3) }
    }

    // MARK: - One repair

    /// Repairs one problem. Returns nil when nothing was done (the ledger or the state did not allow it).
    @discardableResult
    func repair(_ item: StudioProblem.Item, automatic: Bool) async -> StudioFixResult? {
        guard let box = startRepair(item, automatic: automatic) else { return nil }
        await session.awaitWork()
        return finishRepair(item, box: box, automatic: automatic)
    }

    /// Starts the work of one repair at once, on the main actor, so that the busy banner is up when this returns; nil when the ledger or
    /// the state does not allow it. `finishRepair` records what came of it once the work has ended.
    func startRepair(_ item: StudioProblem.Item, automatic: Bool) -> RepairBox? {
        let identity = StudioRepairLedger.identity(kind: item.kind, scenario: session.scenario.id, key: item.key)
        guard !session.closed, session.busy == nil, repairLedger.mayRun(identity, automatic: automatic) else { return nil }
        let box = RepairBox()
        box.identity = identity
        switch item.kind {
        case .dataError:
            guard let error = fixError(for: item.key) else { return nil }
            logRepairStart(item, automatic: automatic)
            session.runWork("Fixing data") { _ in box.result = await self.performDataFix(error) }
        case .missingRule:
            logRepairStart(item, automatic: automatic)
            session.runWork("Preparing the missing rules") { _ in box.result = await self.performPrepare() }
        case .signInRedirect:
            logRepairStart(item, automatic: automatic)
            box.historyMark = session.history.last?.id ?? ""
            session.change(Self.signInRequest(wall: item.key, wanted: session.scenario.route))
        case .blockedService, .notData, .noise, .other:
            return nil
        }
        return box
    }

    private func logRepairStart(_ item: StudioProblem.Item, automatic: Bool) {
        session.sessionLog.add(.notice, (automatic ? "Repairing by itself: " : "Repairing: ") + String(item.text.prefix(200)))
    }

    /// Records what came of a repair that `startRepair` began: the ledger, the Undo, the log.
    @discardableResult
    func finishRepair(_ item: StudioProblem.Item, box: RepairBox, automatic: Bool) -> StudioFixResult? {
        if item.kind == .signInRedirect {
            box.result = signInResult(since: box.historyMark)
            noteSignInVerdict(box.result)
        }
        guard let result = box.result else { return nil }
        if let outcome = report(result, of: item, automatic: automatic) {
            repairLedger.record(box.identity, outcome: outcome, automatic: automatic)
        }
        return result
    }

    /// What the sign-in request's turn came to; `historyMark` is the last turn there was before it.
    private func signInResult(since historyMark: String?) -> StudioFixResult {
        guard let last = session.history.last, last.id != historyMark else { return .failed("The signed-in scenario was not made.") }
        switch last.status {
        case .applied, .kept: return .fixed(nil)
        case .clarification: return .refused("The assistant asked a question instead.")
        default:
            // What the assistant found it cannot do is the answer, not a reason to ask it again (BUG-177).
            let reasons = last.context?.unsupported ?? []
            return reasons.isEmpty ? .failed("The signed-in scenario was not made.") : .refused(reasons.joined(separator: " "))
        }
    }

    /// Keeps the reason a sign-in could not be made where the person sees it, and forgets it once a sign-in worked.
    private func noteSignInVerdict(_ result: StudioFixResult?) {
        switch result {
        case .fixed: signInVerdict = nil
        case .refused(let why):
            signInVerdict = why
            session.notice = "Studio could not sign the test user in, so the application shows its sign-in page. " + String(why.prefix(700))
            session.updateReadiness()
        default: break
        }
    }

    /// Logs a result, keeps the Undo of a fix, and says what the ledger records; nil for a repair that was dropped.
    private func report(_ result: StudioFixResult, of item: StudioProblem.Item, automatic: Bool) -> StudioRepairLedger.Outcome? {
        switch result {
        case .fixed(let undo):
            if var undo {
                undo.automatic = automatic
                undo.errorKey = item.key
                repairUndo = undo
            }
            session.sessionLog.add(.notice, (automatic ? "Repaired by itself: " : "Repaired: ") + String(item.text.prefix(160)))
            return .fixed
        case .notData(let why):
            session.sessionLog.add(.notice, "Not caused by data: " + String(why.prefix(300)))
            return .notData
        case .refused, .cancelled: return .refused
        case .failed: return .failed
        case .dropped: return nil
        }
    }

    /// Prepares the rules for the requests nothing could answer, then loads the page again so that it asks for them. The preparation
    /// has its own deadlines; this waits for it (the person can cancel).
    func performPrepare() async -> StudioFixResult {
        let contracts = session.forgetUnresolvedDependencies()
        guard !contracts.isEmpty else { return .failed("No request is waiting for a rule.") }
        session.showBusyDetail("Preparing rules for \(contracts.count) request\(contracts.count == 1 ? "" : "s") again")
        session.reloadPage()
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        do {
            _ = try await session.call("return await window.__markviewStudio.whenIdle(60000, 400);")
        } catch {
            // The loop below still watches the preparations; only the page's own word that it is idle is missing.
            AppLog.browser.notice("UI Studio: the reloaded page did not report that it is idle: \(error.localizedDescription)")
        }
        var quiet = 0
        let deadline = Date().addingTimeInterval(300)
        while Date() < deadline, !Task.isCancelled, quiet < 3 {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            quiet = session.isPreparing ? 0 : quiet + 1
        }
        guard !Task.isCancelled else { return .cancelled }
        session.updateReadiness()
        let still = session.dependencies.filter { $0.mode == .unresolved }.count
        return still == 0 ? .fixed(nil) : .failed("\(still) request\(still == 1 ? "" : "s") still without a rule.")
    }

    /// What the assistant is asked when the application sends the page to its sign-in page: a signed-in scenario, through the same path
    /// as any context change (REQ-010, REQ-013): checked on the page, corrected once, saved, replayed at the next open.
    static func signInRequest(wall: String, wanted: String) -> String {
        "The application sends the page to its sign-in page (\(wall)) because the scenario is not signed in. "
            + "Change only the scenario, not the source code: sign the scenario's simulated test user in by submitting the application's real "
            + "sign-in form in the scenario's restoration steps, with the role the application expects, and end on the page that was wanted "
            + "(\(wanted)) with a screen-specific element from the source as the expectation. The test user and its password are simulated; "
            + "no real account is used."
    }

    func dismissRepairNotice() { repairUndo = nil }

    init(session: StudioSession) {
        self.session = session
    }
}
