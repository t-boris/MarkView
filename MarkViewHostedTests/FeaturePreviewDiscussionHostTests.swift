import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The assistant's side of a feature discussion (BUG-153): the facilitator's answers in order, the apply that routes every new
/// decision to REQ-001 as a UI change, the rewrite of REQ-001, and the preview. Every prompt is kept by its label.
private actor DiscussionAssistantFixture {
    private var replies: [[String: Any]] = []
    private(set) var prompts: [(label: String, prompt: String)] = []

    func queue(replies: [[String: Any]]) { self.replies = replies }
    func prompts(_ prefix: String) -> [String] { prompts.filter { $0.label.hasPrefix(prefix) }.map(\.prompt) }

    func run(_ request: CLICompletion.Request) throws -> CLICompletion.Result {
        let label = request.label ?? ""
        prompts.append((label, request.prompt))
        let object: [String: Any]
        if label.hasPrefix("chat:") {
            object = replies.isEmpty ? ["reply": "Noted.", "changes": [], "preview_request": "", "has_decision": false] : replies.removeFirst()
        } else if label.hasPrefix("apply:overview:") {
            object = ["edits": []]
        } else if label == "apply:REQ-001" {
            object = ["statement": "The filter bar sits above the list.", "acceptance_criteria": ["The filter is above the first row."]]
        } else if label.hasPrefix("apply:") {
            let ids = Set(request.prompt.matches(of: #/DEC-\d{3}/#).map { String($0.output) })
            object = ["changes": ids.sorted().map { ["id": $0, "requirements": ["REQ-001"]] }, "changes_ui": true]
        } else if label.hasPrefix("preview:") {
            object = ["summary": "The list", "files": [["path": "index.html", "content": "<h1>Preview \(prompts.count)</h1>"]]]
        } else {
            object = [String: Any]()
        }
        return try CLICompletion.Result(text: "", structured: object, inputTokens: 0, outputTokens: 0, costUSD: nil)
    }
}

/// The discussion of one feature with a requirement and a first preview, answered by the discussion fixture.
@MainActor
private struct DiscussionRun {
    let store: FeatureStore
    let assistant: FeatureAssistant
    let fixture: DiscussionAssistantFixture
    let slug: String
    let folder: URL

    private func discussion() -> String { store.discussion(slug, limit: 50_000) }
    private func page() throws -> String { try String(contentsOf: folder.appendingPathComponent("preview/index.html"), encoding: .utf8) }

    /// An instruction: recorded as the person's decision, written into the requirement, and drawn into the preview, which is
    /// made with the discussion. The facilitator was told what MarkView does and how the preview stands.
    func assertAnInstructionIsCarriedOut() async throws {
        let move: [String: Any] = ["title": "The filter bar sits above the list", "context": "Asked in the discussion",
                                   "alternatives": [], "decision": "Move the filter bar above the list.", "reason": "Asked by the owner",
                                   "consequences": ""]
        await fixture.queue(replies: [["reply": "The filter moves above the list.", "changes": [move], "preview_request": "", "has_decision": false]])
        await assistant.chat(slug, message: "Move the filter above the list")
        let feature = try XCTUnwrap(store.feature(slug))
        let decision = try XCTUnwrap(feature.list(.decision).first)
        XCTAssertEqual(decision.status, "accepted")
        XCTAssertTrue(decision.front.string("provenance").hasPrefix("Stated by "), decision.front.string("provenance"))
        XCTAssertFalse(decision.front.string("applied").isEmpty, "the decision is written into the specification at once")
        XCTAssertEqual(feature.object("REQ-001")?.section("Statement"), "The filter bar sits above the list.")
        let chatPrompts = await fixture.prompts("chat:")
        let chatPrompt = try XCTUnwrap(chatPrompts.last)
        XCTAssertTrue(chatPrompt.contains("You cannot write files") && chatPrompt.contains("## HTML preview"), "the facilitator knows what MarkView does")
        let previews = await fixture.prompts("preview:")
        XCTAssertEqual(previews.count, 1)
        XCTAssertTrue(previews.last?.contains("## The discussion") == true && previews.last?.contains("Move the filter above the list") == true,
                      "the preview is drawn with the discussion")
        XCTAssertNotEqual(try page(), "<h1>First</h1>")
        XCTAssertTrue(discussion().contains("\(decision.id) recorded from"), discussion())
        XCTAssertTrue(discussion().contains("\(decision.id) written into REQ-001"), discussion())
        XCTAssertTrue(discussion().contains("The HTML preview was updated to match."), discussion())
    }

    /// A request for the preview alone: no decision, the preview is drawn with the request.
    func assertAPreviewRequestRedrawsWithoutADecision() async throws {
        await fixture.queue(replies: [["reply": "The empty state will be shown.", "changes": [], "preview_request": "Show the empty state of REQ-001",
                                       "has_decision": false]])
        await assistant.chat(slug, message: "The preview misses the empty state")
        let feature = try XCTUnwrap(store.feature(slug))
        XCTAssertEqual(feature.list(.decision).count, 1)
        let previews = await fixture.prompts("preview:")
        XCTAssertEqual(previews.count, 2)
        XCTAssertTrue(previews.last?.contains("## Asked of the preview now\n\nShow the empty state of REQ-001") == true)
        XCTAssertTrue(discussion().hasSuffix("The HTML preview was updated.\n"), discussion())
    }

    /// A question: only the reply.
    func assertAQuestionChangesNothing() async throws {
        await fixture.queue(replies: [["reply": "On top reads first.", "changes": [], "preview_request": "", "has_decision": false]])
        await assistant.chat(slug, message: "Is on top better than on the side?")
        XCTAssertEqual(store.feature(slug)?.list(.decision).count, 1)
        let previews = await fixture.prompts("preview:")
        XCTAssertEqual(previews.count, 2)
        XCTAssertTrue(discussion().hasSuffix("On top reads first.\n"), discussion())
    }

    /// "Create Decision" on a card: recorded and carried out the same way.
    func assertACreatedDecisionIsCarriedOut() async throws {
        let candidate = DecisionCandidate(title: "Rows are sorted by date", context: "Discussed", alternatives: [],
                                          decision: "Sort the rows by date.", reason: "Newest first")
        let card = FeatureResult(title: "Discussion", text: "x", pending: false, feature: slug)
        assistant.results.insert(card, at: 0)
        assistant.saveDecision(candidate, in: slug, from: card.id)
        for _ in 0..<500 where store.jobs.isRunning("chat:" + slug) { try await Task.sleep(nanoseconds: 10_000_000) }
        let feature = try XCTUnwrap(store.feature(slug))
        let saved = try XCTUnwrap(feature.list(.decision).first { $0.title == "Rows are sorted by date" })
        XCTAssertFalse(saved.front.string("applied").isEmpty, "a created decision is written into the specification")
        let previews = await fixture.prompts("preview:")
        XCTAssertEqual(previews.count, 3, "and drawn into the preview")
    }
}

/// What the live discussion test reads of its feature after each message.
@MainActor
private struct LiveDiscussionRun {
    let store: FeatureStore
    let assistant: FeatureAssistant
    let slug: String

    func decisions() -> [FeatureObject] { store.feature(slug)?.list(.decision) ?? [] }
    func log() -> String { store.discussion(slug, limit: 100_000) }
    func lastReply() -> String { assistant.results.first?.text ?? "" }
    func check() -> FeaturePreview.Check {
        let feature = store.feature(slug)!
        return FeaturePreview.check(overview: feature.overviewBody, folder: feature.folder)
    }

    /// 1. The preview is blank: it is repaired, and nothing is decided.
    func assertABlankPreviewIsRepaired() async {
        XCTAssertNotNil(check().problem, "the preview starts blank")

        await assistant.chat(slug, message: "Превью пустое — почини его")
        print("LIVE reply 1: \(lastReply())")
        XCTAssertEqual(decisions().count, 0, log())
        XCTAssertNil(check().problem, "the preview opens and its scripts parse: \(check().problem ?? "")")
        XCTAssertTrue(log().contains("The HTML preview was updated."), log())
    }

    /// 2. An instruction: a decision of the person, written into the specification, and drawn into the preview.
    func assertAnInstructionBecomesADecision() async {
        let updatesBefore = log().components(separatedBy: "HTML preview was updated").count
        await assistant.chat(slug, message: "Перенеси фильтр над списком и добавь пустое состояние, когда задач нет")
        print("LIVE reply 2: \(lastReply())")
        let made = decisions()
        XCTAssertFalse(made.isEmpty, log())
        XCTAssertTrue(made.allSatisfy { $0.status == "accepted" && $0.front.string("provenance").hasPrefix("Stated by ") && !$0.front.string("applied").isEmpty },
                      made.map { "\($0.id) \($0.status) \($0.front.string("applied"))" }.joined(separator: ", "))
        XCTAssertTrue(log().contains("written into"), log())
        XCTAssertGreaterThan(log().components(separatedBy: "HTML preview was updated").count, updatesBefore, log())
        XCTAssertNil(check().problem, check().problem ?? "")
    }

    /// 3. A question: only an answer.
    func assertAQuestionOnlyGetsAnAnswer() async {
        let before = (decisions().count, log().components(separatedBy: "HTML preview was updated").count)
        await assistant.chat(slug, message: "Как думаешь, что удобнее — фильтр сверху или сбоку?")
        print("LIVE reply 3: \(lastReply())")
        XCTAssertEqual(decisions().count, before.0, log())
        XCTAssertEqual(log().components(separatedBy: "HTML preview was updated").count, before.1, log())
    }

    /// No reply claims a write it did not make or asks for a permission.
    func assertNoReplyClaimsAWriteOrAsksPermission() {
        let replies = log().components(separatedBy: "\n### ").filter { $0.hasPrefix("AI · ") }.joined(separator: "\n")
        for claim in ["read-only", "разрешени", "permission", "approval"] {
            XCTAssertFalse(replies.lowercased().contains(claim), "a reply mentions \(claim): \(replies)")
        }
        print("LIVE discussion:\n\(log())")
    }
}

extension FeaturePreviewHostTests {
    // MARK: The discussion carries out what the person asks (BUG-153)

    @MainActor func testTheDiscussionCarriesOutWhatThePersonAsks() async throws {
        let root = try temporaryFolder("preview-discussion")
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = DiscussionAssistantFixture()
        AIAssistantRunner.setTestRunner { request, _, _ in try await fixture.run(request) }
        defer { AIAssistantRunner.setTestRunner(nil) }
        let (window, flow, _) = try makeFlow(root)
        defer { flow.close(); window.composition.close() }
        let store = flow.features
        let assistant = store.assistant
        let slug = try XCTUnwrap(store.createFeature(title: "Filter", idea: "Filter the list"))
        store.create(.requirement, in: slug, FeatureObjectDraft(
            title: "Filter bar", body: "## Statement\n\nA filter bar beside the list.\n\n## Acceptance Criteria\n\n- [ ] It filters.\n", provenance: "test"))
        let folder = try XCTUnwrap(store.feature(slug)?.folder)
        try FeaturePreview.write(files: [("index.html", "<h1>First</h1>")], to: folder)
        store.updateFeature(slug) { front, body in
            FeaturePreview.record(true, in: &front)
            body = FeaturePreview.settingLink(FeaturePreview.entryLink, in: body)
        }
        let run = DiscussionRun(store: store, assistant: assistant, fixture: fixture, slug: slug, folder: folder)

        try await run.assertAnInstructionIsCarriedOut()
        try await run.assertAPreviewRequestRedrawsWithoutADecision()
        try await run.assertAQuestionChangesNothing()
        try await run.assertACreatedDecisionIsCarriedOut()
    }

    /// The same discussion with the real assistant of `MARKVIEW_LIVE_DISCUSSION` (claude, codex, …), in the person's language:
    /// a blank preview is repaired without a decision, an instruction becomes a decision written into the specification and the
    /// preview, and a question changes nothing. Run by tools/tests/discussion-live-run.sh; skipped otherwise.
    @MainActor func testTheDiscussionWithTheRealAssistant() async throws {
        guard let name = ProcessInfo.processInfo.environment["MARKVIEW_LIVE_DISCUSSION"], let tool = CLITool(rawValue: name) else {
            throw XCTSkip("set MARKVIEW_LIVE_DISCUSSION to an assistant (claude, codex, …) to run")
        }
        let root = try temporaryFolder("preview-discussion-live")
        defer { try? FileManager.default.removeItem(at: root) }
        AIAssistantRunner.setTestRunner { request, delta, activity in
            var live = request
            live.toolOverride = tool
            live.assistantOverride = nil
            return try await CLICompletion.run(live, onDelta: delta, onActivity: activity)
        }
        defer { AIAssistantRunner.setTestRunner(nil) }
        let (window, flow, _) = try makeFlow(root)
        defer { flow.close(); window.composition.close() }
        let store = flow.features
        let assistant = store.assistant
        let slug = try makeBlankPreviewFeature(in: store)
        let run = LiveDiscussionRun(store: store, assistant: assistant, slug: slug)
        await run.assertABlankPreviewIsRepaired()
        await run.assertAnInstructionBecomesADecision()
        await run.assertAQuestionOnlyGetsAnAnswer()
        run.assertNoReplyClaimsAWriteOrAsksPermission()
    }

    /// A UI feature with one requirement whose preview script does not parse.
    @MainActor private func makeBlankPreviewFeature(in store: FeatureStore) throws -> String {
        let slug = try XCTUnwrap(store.createFeature(title: "Task list filter", idea: "People filter their task list by status."))
        store.create(.requirement, in: slug, FeatureObjectDraft(
            title: "Filter bar",
            body: "## Statement\n\nThe task list shows a filter bar to the right of the list with the statuses Open, Done and All.\n\n"
                + "## Acceptance Criteria\n\n- [ ] Choosing a status shows only the tasks with that status.\n", provenance: "test"))
        let folder = try XCTUnwrap(store.feature(slug)?.folder)
        try FeaturePreview.write(files: [("index.html", "<!doctype html><main id=\"app\"></main><script src=\"preview.js\"></script>"),
                                         ("preview.js", "const app = document.getElementById('app');\napp.innerHTML = list(`<li>${'Buy milk'}</li>`;\n")],
                                 to: folder)
        store.updateFeature(slug) { front, body in
            FeaturePreview.record(true, in: &front)
            body = FeaturePreview.settingLink(FeaturePreview.entryLink, in: body)
        }
        return slug
    }
}
