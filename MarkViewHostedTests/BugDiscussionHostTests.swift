import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// Each call returns the next scripted answer; `hold` keeps a call in flight until it is released.
private final class Script: @unchecked Sendable {
    let lock = NSLock()
    var requests: [CLICompletion.Request] = []
    var answers: [[String: Any]] = []
    var hold = false
    func take(_ request: CLICompletion.Request) -> [String: Any] {
        lock.lock(); defer { lock.unlock() }
        requests.append(request)
        return answers.isEmpty ? [:] : answers.removeFirst()
    }
    var held: Bool { lock.lock(); defer { lock.unlock() }; return hold }
    func set(hold: Bool) { lock.lock(); self.hold = hold; lock.unlock() }
    func queue(_ answer: [String: Any]) { lock.lock(); answers.append(answer); lock.unlock() }
    var seen: [CLICompletion.Request] { lock.lock(); defer { lock.unlock() }; return requests }
}

private func question(_ text: String, _ options: [String] = []) -> [String: Any] {
    ["text": text, "why": "It decides the fix",
     "options": zip(["A", "B", "C", "D"], options).map { ["label": $0.0, "text": $0.1] }]
}

/// The report file of the discussed bug, read back as the app wrote it.
private struct BugReportFile {
    let url: URL

    func report() throws -> (bug: BugReport, sections: [(heading: String, text: String)]) {
        let text = try String(contentsOf: url, encoding: .utf8)
        return (try XCTUnwrap(BugReport.load(url)), BugReportLayout.sections(FrontMatter.split(text).1))
    }

    func section(_ name: String) throws -> String { try report().sections.first { $0.heading == name }?.text ?? "" }
}

extension EditorHostTests {
    /// BUG-141: a message or an answer in a bug's discussion is one turn of the conversation that agrees on the bug before the
    /// hand-off. One assistant call through the app's runner, no check against main and no rewrite of the report; the turn keeps the
    /// Agreed section, the questions and the readiness proposal under the app's own limits, and a second turn waits for the first.
    @MainActor func testBugDiscussionIsOneConversationTurn() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("bug-discussion-" + UUID().uuidString)
        let folder = root.appendingPathComponent("docs/bugs", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let file = BugReportFile(url: folder.appendingPathComponent("BUG-001-videos.md"))
        try writeVideoUploadBug(to: file.url)
        let store = FeatureStore()
        store.setup(root: root)
        defer { store.reset() }
        let assistant = store.assistant

        let script = Script()
        AIAssistantRunner.setTestRunner { request, _, _ in
            let answer = script.take(request)
            while script.held { try await Task.sleep(nanoseconds: 10_000_000) }
            return try CLICompletion.Result(text: "", structured: answer, inputTokens: 0, outputTokens: 0, costUSD: nil)
        }
        defer { AIAssistantRunner.setTestRunner(nil) }

        try await assertMessageTurn(assistant: assistant, script: script, file: file)
        try await assertAnswerTurn(assistant: assistant, script: script, file: file)
        try await assertTurnInFlight(assistant: assistant, script: script, file: file)
    }

    private func writeVideoUploadBug(to url: URL) throws {
        var front = FrontMatter()
        front.set("type", "bug")
        front.set("id", "BUG-001")
        front.set("title", "Videos cannot be uploaded")
        front.set("status", "open")
        front["questions"] = .list([BugQuestion(id: "BQ-1", text: "Which formats must upload?", why: "The fix depends on it",
                                                options: [.init(label: "A", text: "MP4"), .init(label: "B", text: "Any video")]).yaml])
        try front.writeFile(body: "# Videos cannot be uploaded\n\n## Summary\n\nThe media library rejects videos.\n\n"
                            + "## Expected\n\nVideos upload.\n\n## Original description\n\nVideos must upload.", to: url)
    }

    /// A message: one call, answered and followed by the next question; the model's readiness is refused while one is open.
    @MainActor private func assertMessageTurn(assistant: FeatureAssistant, script: Script, file: BugReportFile) async throws {
        script.queue(["reply": "Clients will see them in the gallery.", "agreed": ["Videos also play in the client gallery."],
                      "settled": [String](), "questions": [question("Which size limit?", ["100 MB", "200 MB"]),
                                                   question("Second"), question("Third")], "ready_to_fix": true])
        await assistant.discussBug(file.url, message: "Clients must see the videos too. What else should we decide?")
        let seen = script.seen
        XCTAssertEqual(seen.map(\.label), ["discuss:bug:BUG-001"], "One call for a message: no validity check, no analysis")
        XCTAssertTrue(seen[0].prompt.contains("Clients must see the videos too. What else should we decide?"))
        XCTAssertTrue(seen[0].prompt.contains("BQ-1: Which formats must upload?"))
        XCTAssertFalse(seen[0].prompt.contains("Validity check against"))
        let current = try file.report()
        XCTAssertEqual(current.bug.openQuestions.map(\.id), ["BQ-1", "BQ-2", "BQ-3"], "At most three questions are open at once")
        XCTAssertEqual(current.bug.openQuestions.last?.text, "Second")
        XCTAssertFalse(current.bug.readyToFix, "Not ready while questions are open, whatever the answer says")
        XCTAssertEqual(try file.section("Summary"), "The media library rejects videos.", "The report is not rewritten")
        XCTAssertFalse(current.sections.contains { $0.heading == BugValidity.sectionName })
        XCTAssertTrue(try file.section("Agreed").contains("- Videos also play in the client gallery."))
        let discussion = try file.section("Discussion")
        XCTAssertTrue(discussion.contains("Clients must see the videos too."))
        XCTAssertTrue(discussion.contains("### AI · "))
        XCTAssertTrue(discussion.contains("Clients will see them in the gallery.\n\n**Questions:**\n- BQ-2 Which size limit?\n- BQ-3 Second"))
        XCTAssertEqual(current.sections.map(\.heading), ["", "Summary", "Expected", "Agreed", "Discussion", "Original description"])
    }

    /// An answer to a card: kept as a clarification and as the user's entry, then one call; settled questions close and the
    /// Agreed section is replaced by the restated list; with nothing open the readiness proposal stands.
    @MainActor private func assertAnswerTurn(assistant: FeatureAssistant, script: Script, file: BugReportFile) async throws {
        script.queue(["reply": "MP4 with a 200 MB limit is enough to start.",
                      "agreed": ["Videos also play in the client gallery.", "MP4 only, up to 200 MB."],
                      "settled": ["BQ-2", "BQ-3"], "questions": [Any](), "ready_to_fix": true])
        await assistant.answerBug(file.url, question: "BQ-1", answer: "MP4 only")
        let seen = script.seen
        XCTAssertEqual(seen.map(\.label), ["discuss:bug:BUG-001", "discuss:bug:BUG-001"], "One call for an answer")
        XCTAssertTrue(seen[1].prompt.contains("**BQ-1** Which formats must upload?\n→ MP4 only"))
        let current = try file.report()
        XCTAssertTrue(current.bug.openQuestions.isEmpty)
        XCTAssertEqual(current.bug.questions.first { $0.id == "BQ-1" }?.answer, "MP4 only")
        XCTAssertEqual(current.bug.questions.first { $0.id == "BQ-2" }?.answer, "Settled in the discussion.")
        XCTAssertTrue(current.bug.readyToFix)
        XCTAssertEqual(try file.section("Clarifications"), "**BQ-1** Which formats must upload?\n→ MP4 only")
        XCTAssertEqual(try file.section("Agreed").components(separatedBy: "\n- ").count, 3, "The list is replaced, not appended to")
        let discussion = try file.section("Discussion")
        XCTAssertTrue(discussion.contains("**BQ-1** Which formats must upload?\n→ MP4 only\n\n### AI · "))
    }

    /// A turn in flight: the bug counts as worked on, a second turn is refused, and a message takes the readiness away; an
    /// answer without an agreed list keeps the section.
    @MainActor private func assertTurnInFlight(assistant: FeatureAssistant, script: Script, file: BugReportFile) async throws {
        let url = file.url
        script.set(hold: true)
        script.queue(["reply": "Noted.", "agreed": [String](), "settled": [String](), "questions": [Any](), "ready_to_fix": false])
        XCTAssertTrue(assistant.start("discuss:bug:BUG-001") { await $0.discussBug(url, message: "One more thing.") })
        for _ in 0..<500 where script.seen.count < 3 { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(assistant.isWorkingOnBug("BUG-001"))
        XCTAssertFalse(assistant.start("discuss:bug:BUG-001") { await $0.discussBug(url, message: "Too early.") })
        script.set(hold: false)
        for _ in 0..<500 where assistant.isWorkingOnBug("BUG-001") { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertFalse(assistant.isWorkingOnBug("BUG-001"))
        XCTAssertEqual(script.seen.count, 3)
        let current = try file.report()
        XCTAssertFalse(current.bug.readyToFix)
        XCTAssertTrue(try file.section("Agreed").contains("- MP4 only, up to 200 MB."))
        XCTAssertFalse(try file.section("Discussion").contains("Too early."))
    }
}
