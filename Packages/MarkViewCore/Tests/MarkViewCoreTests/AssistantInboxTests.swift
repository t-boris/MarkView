import XCTest
@testable import MarkViewCore

final class AssistantInboxTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000)
    private let wait: TimeInterval = 600
    private let audit = AssistantAsker(id: UUID(), kind: .background, name: "Audit", project: "/p")
    private let terminal = AssistantAsker(id: UUID(), kind: .terminal, name: "Claude Code", project: "/p")
    private let step = AssistantAsker(id: UUID(), kind: .cockpitStep, name: "Cockpit · step 4", project: "/p")

    private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    private func asked(_ inbox: inout AssistantInbox, by asker: AssistantAsker, recommendation: String? = "One module",
                       ownerOnly: Bool = false) throws -> UUID {
        try inbox.ask(AssistantQuestionDraft(text: "How?", options: ["One module", "Two"], recommendation: recommendation, ownerOnly: ownerOnly),
                      by: asker, wait: wait, now: start).id
    }

    func testABackgroundQuestionNeedsARecommendationUnlessOnlyTheOwnerDecides() throws {
        var inbox = AssistantInbox()
        XCTAssertThrowsError(try asked(&inbox, by: audit, recommendation: "  ")) {
            XCTAssertEqual($0 as? AssistantQuestionDraft.Problem, .recommendationMissing)
        }
        XCTAssertTrue(inbox.notices.isEmpty)
        XCTAssertNoThrow(try asked(&inbox, by: audit, recommendation: nil, ownerOnly: true))
        XCTAssertNoThrow(try asked(&inbox, by: terminal, recommendation: nil))
        XCTAssertNoThrow(try asked(&inbox, by: step, recommendation: nil))
        XCTAssertNoThrow(try inbox.ask(AssistantQuestionDraft(text: "Name?", recommendation: "x"), by: audit, wait: wait, now: start))
        XCTAssertThrowsError(try inbox.ask(AssistantQuestionDraft(text: " \n"), by: terminal, wait: wait, now: start))
    }

    func testTheFirstAnswerCountsOnce() throws {
        var inbox = AssistantInbox()
        let id = try asked(&inbox, by: terminal)
        XCTAssertNil(inbox.answer(id, with: "  ", in: .notification, now: at(1)))
        XCTAssertEqual(inbox.answer(id, with: "Mine", in: .conversation, now: at(1)), .person("Mine", .conversation))
        XCTAssertNil(inbox.answer(id, with: "Later", in: .notification, now: at(2)))
        XCTAssertNil(inbox.dismiss(id, now: at(3)))
        XCTAssertEqual(inbox.question(id)?.state, .answered("Mine", .conversation))
    }

    func testABackgroundQuestionGoesOnWithItsRecommendationWhenTheWaitIsOver() throws {
        var inbox = AssistantInbox()
        inbox.begin(audit, now: start)
        let id = try asked(&inbox, by: audit)
        XCTAssertNil(inbox.expire(id, now: at(599)))
        XCTAssertEqual(inbox.expire(id, now: at(600)), .recommendation("One module", .waited(600)))
        XCTAssertNil(inbox.answer(id, with: "Late", in: .notification, now: at(601)))
        XCTAssertEqual(inbox.assumptions(of: audit.id), ["One module"])
        _ = inbox.end(audit.id, .completed, now: at(700))
        XCTAssertEqual(inbox.notices.first?.content, .ended(.completed, assumptions: ["One module"]))
    }

    func testDismissalTakesTheRecommendationOnlyForABackgroundCall() throws {
        var inbox = AssistantInbox()
        let background = try asked(&inbox, by: audit)
        XCTAssertEqual(inbox.dismiss(background, now: at(1)), .recommendation("One module", .dismissed))
        for asker in [terminal, step] {
            let id = try asked(&inbox, by: asker)
            XCTAssertEqual(inbox.dismiss(id, now: at(1)), AssistantAnswer.none)
            XCTAssertEqual(inbox.question(id)?.state, .noAnswer)
            XCTAssertNil(inbox.answer(id, with: "x", in: .notification, now: at(2)))
        }
        let owners = try asked(&inbox, by: audit, ownerOnly: true)
        XCTAssertEqual(inbox.dismiss(owners, now: at(1)), AssistantAnswer.none)
    }

    func testQuestionsWithoutALimitNeverExpire() throws {
        var inbox = AssistantInbox()
        for id in [try asked(&inbox, by: terminal), try asked(&inbox, by: step), try asked(&inbox, by: audit, ownerOnly: true)] {
            XCTAssertNil(inbox.expire(id, now: at(1_000_000)))
            XCTAssertEqual(inbox.question(id)?.isPending, true)
        }
    }

    func testAQuestionThatWaitedWhenTheAppWentCannotBeAnswered() throws {
        var inbox = AssistantInbox()
        inbox.lost(AssistantQuestionDraft(text: "How?"), by: audit, askedAt: start, reason: "MarkView was closed", now: at(5))
        let question = try XCTUnwrap(inbox.notices.first?.question)
        XCTAssertEqual(question.state, .stale("MarkView was closed"))
        XCTAssertFalse(question.isPending)
        XCTAssertEqual(question.askedAt, start)
    }

    func testAnAskerThatEndsTakesItsQuestionsWithIt() throws {
        var inbox = AssistantInbox()
        inbox.begin(audit, now: start)
        let id = try asked(&inbox, by: audit)
        let other = try asked(&inbox, by: terminal)
        XCTAssertEqual(inbox.end(audit.id, .cancelled, now: at(5)), [id])
        XCTAssertEqual(inbox.question(id)?.state, .stale("Audit was cancelled"))
        XCTAssertNil(inbox.answer(id, with: "x", in: .notification, now: at(6)))
        XCTAssertNil(inbox.expire(id, now: at(601)))
        XCTAssertEqual(inbox.question(other)?.isPending, true)
        XCTAssertEqual(inbox.withdrawAll(of: terminal.id, reason: "The terminal was closed", now: at(7)), [other])
        XCTAssertEqual(inbox.question(other)?.state, .stale("The terminal was closed"))
    }

    func testAWorkHasOneLineAndOnlyAWorkThatSpokeLeavesANotice() throws {
        var inbox = AssistantInbox()
        let silent = AssistantAsker(id: UUID(), kind: .background, name: "Explain", project: "/p")
        inbox.begin(audit, now: start)
        inbox.begin(silent, now: start)
        XCTAssertFalse(inbox.note(" \n ", by: audit.id, now: at(1)))
        XCTAssertTrue(inbox.note("Reading\nfiles", by: audit.id, now: at(1)))
        XCTAssertTrue(inbox.note("Writing", by: audit.id, now: at(2)))
        XCTAssertEqual(inbox.statuses(for: "/p").map(\.note), ["Writing"])
        XCTAssertTrue(inbox.statuses(for: "/other").isEmpty)
        XCTAssertTrue(inbox.notices.isEmpty)
        _ = inbox.end(silent.id, .completed, now: at(3))
        XCTAssertTrue(inbox.notices.isEmpty)
        _ = inbox.end(audit.id, .failed("limit"), now: at(4))
        XCTAssertTrue(inbox.statuses.isEmpty)
        XCTAssertEqual(inbox.notices.map(\.content), [.ended(.failed("limit"), assumptions: [])])
        XCTAssertFalse(inbox.note("Too late", by: audit.id, now: at(5)))
    }

    func testAQuestionAloneMakesNoStatusLine() throws {
        var inbox = AssistantInbox()
        inbox.begin(audit, now: start)
        let id = try asked(&inbox, by: audit)
        XCTAssertTrue(inbox.statuses.isEmpty)
        inbox.note("On it", by: audit.id, now: at(1))
        XCTAssertEqual(inbox.question(id)?.isPending, true)
    }

    func testAFinishedRunIsToldOnce() {
        var inbox = AssistantInbox()
        let run = UUID()
        inbox.itemsWait(0, run: run, name: "Cockpit", project: "/p", summary: "", now: start)
        XCTAssertTrue(inbox.notices.isEmpty)
        inbox.itemsWait(2, run: run, name: "Cockpit", project: "/p", summary: "s", now: start)
        inbox.itemsWait(3, run: run, name: "Cockpit", project: "/p", summary: "s", now: start)
        XCTAssertEqual(inbox.notices.map(\.content), [.itemsWait(count: 2, run: run, summary: "s")])
    }

    func testTheListShowsQuestionsFirstAndKeepsThemWhenTheHistoryIsFull() throws {
        var inbox = AssistantInbox()
        let id = try asked(&inbox, by: terminal)
        for _ in 0..<(AssistantInbox.historyLimit + 5) {
            inbox.itemsWait(1, run: UUID(), name: "Cockpit", project: "/p", summary: "", now: at(1))
        }
        XCTAssertEqual(inbox.list(for: "/p").first?.id, id)
        XCTAssertEqual(inbox.notices.count, AssistantInbox.historyLimit + 1)
        XCTAssertTrue(inbox.list(for: "/other").isEmpty)
    }
}

final class TypedLineTests: XCTestCase {
    private func sent(_ keys: [String]) -> TypedLine.Sent? {
        var line = TypedLine()
        return keys.reduce(nil) { line.take($1) ?? $0 }
    }

    func testATypedLineIsSentWithEnter() {
        XCTAssertEqual(sent(["y", "e", "x", "\u{7f}", "s", "\r"]), .init(text: "yes", exact: true))
        XCTAssertEqual(sent(["\u{1b}[200~both\ntargets\u{1b}[201~", "\r"]), .init(text: "both\ntargets", exact: true))
        XCTAssertEqual(sent(["да", "\r"])?.text, "да")
    }

    func testWhatIsNoAnswer() {
        XCTAssertNil(sent(["\r"]))
        XCTAssertNil(sent(["\u{1b}[B", "\r"]))
        XCTAssertNil(sent(["/", "help", "\r"]))
        XCTAssertNil(sent(["abc", "\u{3}", "\r"]))
        XCTAssertNil(sent(["abc", "\u{15}", "\r"]))
        XCTAssertNil(sent(["not sent"]))
    }

    func testAnEditedLineIsNotExact() {
        XCTAssertEqual(sent(["yes", "\u{1b}[D", "x", "\r"])?.exact, false)
    }
}

final class PausableDeadlineTests: XCTestCase {
    func testThePausedTimeDoesNotCount() async throws {
        let fired = expectation(description: "fired")
        let limit = PausableDeadline(seconds: 0.4, queue: .global()) { fired.fulfill() }
        let began = Date()
        limit.pause()
        limit.pause()
        limit.resume()
        try await Task.sleep(nanoseconds: 800_000_000)
        limit.resume()
        await fulfillment(of: [fired], timeout: 5)
        XCTAssertGreaterThan(Date().timeIntervalSince(began), 1.1)
    }

    func testACancelledLimitNeverFires() async throws {
        let fired = expectation(description: "fired")
        fired.isInverted = true
        let limit = PausableDeadline(seconds: 0.1, queue: .global()) { fired.fulfill() }
        limit.cancel()
        limit.resume()
        await fulfillment(of: [fired], timeout: 0.4)
    }

    func testAChildOutlivesItsLimitWhilePaused() async throws {
        let done = expectation(description: "exit")
        let result = ExitBox()
        let child = try Subprocess.start(SubprocessSpec(executable: "/bin/sleep", arguments: ["1"], timeout: 0.5), queue: DispatchQueue(label: "t"),
                                         onStdout: nil, onStderr: nil) { _, exit in
            result.exit = exit
            done.fulfill()
        }
        child.pauseTimeout()
        await fulfillment(of: [done], timeout: 5)
        XCTAssertEqual(result.exit?.timedOut, false)
        XCTAssertEqual(result.exit?.status, 0)
    }

    // unchecked Sendable: written once before the expectation is fulfilled, read after it.
    private final class ExitBox: @unchecked Sendable { var exit: SubprocessExit? }
}
