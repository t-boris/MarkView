import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// Required HTML previews for UI features: the link check, the lifecycle condition on every step to Ready and every start, and
/// the paths that make a feature (Quick Feature, Prototype Studio, the project tools) with the real store and files.
@MainActor
private final class PreviewTabsSpy: FeatureFlowTabs {
    var activeTab: OpenTab?
    private(set) var pages: [URL] = []
    func openFile(_ url: URL) {}
    func openFile(_ url: URL, inPlaceOf previous: URL?) {}
    func openHTML(_ url: URL) { pages.append(url) }
    func showGitHubTab(_ item: GitHubItem, root: URL) {}
    func reloadChangedOpenFiles(all: Bool) async {}
}

/// Answers the assistant's calls by their label: the quick intake and the preview generation.
private actor PreviewAssistantFixture {
    var changesUI = true
    /// nil: the preview call fails.
    var previewFiles: [[String: String]]? = [["path": "index.html", "content": "<!doctype html><link rel=\"stylesheet\" href=\"styles.css\"><h1>Preview</h1>"],
                                             ["path": "styles.css", "content": "h1 { color: teal; }"]]
    /// Answers given to the next preview calls, in order, before `previewFiles`.
    private var queuedPreviews: [[[String: String]]] = []
    private(set) var labels: [String] = []
    private(set) var previewPrompts: [String] = []

    func set(changesUI: Bool) { self.changesUI = changesUI }
    func set(previewFiles: [[String: String]]?) { self.previewFiles = previewFiles }
    func queue(previews: [[[String: String]]]) { queuedPreviews = previews }
    func calls(_ prefix: String) -> Int { labels.filter { $0.hasPrefix(prefix) }.count }

    func run(_ request: CLICompletion.Request) throws -> CLICompletion.Result {
        let label = request.label ?? ""
        labels.append(label)
        if label.hasPrefix("preview:") {
            previewPrompts.append(request.prompt)
            if !queuedPreviews.isEmpty {
                return try CLICompletion.Result(text: "", structured: ["summary": "One screen", "files": queuedPreviews.removeFirst()],
                                                inputTokens: 0, outputTokens: 0, costUSD: nil)
            }
            guard let previewFiles else { throw NSError(domain: "PreviewFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "no drawing today"]) }
            return try CLICompletion.Result(text: "", structured: ["summary": "One screen", "files": previewFiles],
                                            inputTokens: 0, outputTokens: 0, costUSD: nil)
        }
        if label == "intake:quick-feature" {
            let object: [String: Any] = ["title": "Quick \(labels.count)", "idea": "A fixture", "problem": "A problem", "scope": "A scope",
                                         "analysis": "An analysis", "assumptions": [], "acceptance_criteria": ["It works"],
                                         "changes_ui": changesUI]
            return try CLICompletion.Result(text: "", structured: object, inputTokens: 0, outputTokens: 0, costUSD: nil)
        }
        // Source facts and anything else: an empty answer.
        return try CLICompletion.Result(text: "", structured: [String: Any](), inputTokens: 0, outputTokens: 0, costUSD: nil)
    }
}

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

final class FeaturePreviewHostTests: XCTestCase {
    private func temporaryFolder(_ name: String) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(name + "-" + UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    // MARK: The link and its check

    func testPreviewLinkAndCheck() throws {
        let folder = try temporaryFolder("preview-check")
        defer { try? FileManager.default.removeItem(at: folder) }
        let fm = FileManager.default

        XCTAssertEqual(FeaturePreview.htmlLinks(in: "See [a](one.html), [b](https://example.com/x.html), [c](notes.md) and [d](sub/two.htm#state \"t\")."),
                       ["one.html", "sub/two.htm"])
        XCTAssertEqual(FeaturePreview.link(in: "# F\n\n[old](mock.html)\n\n## Preview\n\n[Open](preview/index.html?x=1)\n\n## Scope\n\n[x](other.html)\n"),
                       "preview/index.html", "the link of the Preview section wins over an earlier one")
        XCTAssertEqual(FeaturePreview.link(in: "# F\n\nSee [the mock-up](mock%20up.html).\n"), "mock up.html")
        XCTAssertNil(FeaturePreview.link(in: "# F\n\nNo page, only [docs](https://example.com/index.html).\n"))

        let withCriteria = "# F\n\n## Idea\n\nx\n\n## Acceptance Criteria\n\n- [ ] one\n"
        let linked = FeaturePreview.settingLink("preview/index.html", in: withCriteria)
        XCTAssertEqual(FeaturePreview.link(in: linked), "preview/index.html")
        XCTAssertTrue(linked.range(of: "## Preview")!.lowerBound < linked.range(of: "## Acceptance Criteria")!.lowerBound)
        XCTAssertTrue(linked.contains("- [ ] one"))
        let relinked = FeaturePreview.settingLink("mock/start.html", in: linked)
        XCTAssertEqual(FeaturePreview.link(in: relinked), "mock/start.html")
        XCTAssertEqual(relinked.components(separatedBy: "## Preview").count, 2, "the section is replaced, not added twice")

        func problem(_ overview: String) -> String? { FeaturePreview.check(overview: overview, folder: folder).problem }
        XCTAssertTrue(problem("# F\n")?.contains("no link to an HTML preview") == true)
        XCTAssertTrue(problem(linked)?.contains("missing") == true, "a link to a file that is not there does not open")
        XCTAssertTrue(problem("[p](../other/index.html)")?.contains("outside the feature folder") == true)
        XCTAssertTrue(problem("[p](/tmp/index.html)")?.contains("absolute path") == true)
        try fm.createDirectory(at: folder.appendingPathComponent("preview"), withIntermediateDirectories: true)
        let page = folder.appendingPathComponent("preview/index.html")
        try Data().write(to: page)
        XCTAssertTrue(problem(linked)?.contains("empty") == true)
        try fm.createDirectory(at: folder.appendingPathComponent("dir.html"), withIntermediateDirectories: true)
        XCTAssertTrue(problem("[p](dir.html)")?.contains("missing") == true, "a folder is not a page")
        // Only the opening of the HTML is checked: a page whose stylesheet is missing passes (DEC-004).
        try "<link rel=\"stylesheet\" href=\"missing.css\"><h1>x</h1>".write(to: page, atomically: true, encoding: .utf8)
        XCTAssertEqual(FeaturePreview.check(overview: linked, folder: folder), .opens(link: "preview/index.html", file: page.standardizedFileURL))

        // A symbolic link that leaves the feature folder is refused.
        let outside = try temporaryFolder("preview-outside")
        defer { try? fm.removeItem(at: outside) }
        try "<h1>x</h1>".write(to: outside.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: folder.appendingPathComponent("linked"), withDestinationURL: outside)
        XCTAssertTrue(problem("[p](linked/index.html)")?.contains("outside the feature folder") == true)

        // Files an assistant returns: only safe relative paths of text types, and the entry page is required.
        XCTAssertEqual(FeaturePreview.validFilePath("css/site.css"), "css/site.css")
        for bad in ["../x.html", "/x.html", ".hidden/x.html", "a/../b.html", "x.sh", "x", "a\\b.html", ""] {
            XCTAssertNil(FeaturePreview.validFilePath(bad), bad)
        }
        XCTAssertThrowsError(try FeaturePreview.write(files: [("styles.css", "a{}")], to: folder))
        XCTAssertThrowsError(try FeaturePreview.write(files: [("index.html", "x"), ("../escape.html", "x")], to: folder))
        XCTAssertEqual(try String(contentsOf: page, encoding: .utf8).contains("missing.css"), true, "a refused write leaves the earlier preview")
        try FeaturePreview.write(files: [("index.html", "<h1>new</h1>"), ("css/site.css", "a{}")], to: folder)
        XCTAssertEqual(try String(contentsOf: page, encoding: .utf8), "<h1>new</h1>")
        XCTAssertTrue(fm.fileExists(atPath: folder.appendingPathComponent("preview/css/site.css").path))
        XCTAssertFalse(try fm.contentsOfDirectory(atPath: folder.path).contains { $0.hasPrefix(".preview-") }, "no staging folder is left")
    }

    // MARK: Scripts that do not parse (BUG-151)

    func testPreviewScriptsThatDoNotParseAreFound() throws {
        // The three shapes found in generated previews: a call left open after a template literal, an apostrophe that ends a
        // single-quoted string, and a statement left open before the closing brace.
        let page = "<!doctype html>\n<main id=\"app\"></main>\n<script defer src='preview.js?v=2'></script>\n"
        let openCall = "function panel(x){return x}\nfunction btn(x){return x}\nconst view = () => panel(`<div>${btn('Save')}</div>`;\n"
        let apostrophe = "const child = true;\nconst scope = child ? 'Edit the child's relationship.' : 'Record it privately.';\n"
        func problems(_ script: String) -> [FeaturePreviewScripts.Problem] {
            FeaturePreviewScripts.problems(in: [("index.html", page), ("preview.js", script)])
        }
        var found = problems(openCall)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.file, "preview.js")
        XCTAssertEqual(found.first?.line, 3)
        XCTAssertTrue(found.first?.message.contains("SyntaxError") == true, found.first?.message ?? "nil")
        found = problems(apostrophe)
        XCTAssertEqual(found.map(\.line), [2])
        XCTAssertEqual(problems("const view = () => `<p>${'ok'}</p>`;\nconst a = { b: 1 }?.b ?? 2;\nclass A { #x = 1; static y = 2 }\n"), [],
                       "modern syntax parses")

        // An inline script is reported on the line of the page it is on; a module and a non-script type are not parsed; a
        // script that is never loaded and a remote one are not read.
        let inline = "<!doctype html>\n<body>\n<script>\nconst ok = 1;\nconst broken = (;\n</script>\n"
            + "<script type=\"module\">import { x } from './x.js'; export default x;</script>\n"
            + "<script type=\"application/json\">{ not js</script>\n<script src=\"https://example.com/x.js\"></script>\n"
        found = FeaturePreviewScripts.problems(in: [("index.html", inline), ("unused.js", "(((")])
        XCTAssertEqual(found.map(\.text).count, 1)
        XCTAssertEqual(found.first?.file, "index.html")
        XCTAssertEqual(found.first?.line, 5)
        // A script in a subfolder, loaded by a page in another one.
        found = FeaturePreviewScripts.problems(in: [("screens/a.html", "<script src=\"../js/app.js\"></script>"), ("js/app.js", "if (")])
        XCTAssertEqual(found.first?.file, "js/app.js")

        // On disk: the link opens, but the preview is broken, with the file and line; the page can still be opened. Repaired, it
        // passes (the result is kept only while the files stay as they are).
        let folder = try temporaryFolder("preview-scripts")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FeaturePreview.write(files: [("index.html", page), ("preview.js", openCall)], to: folder)
        let overview = FeaturePreview.settingLink(FeaturePreview.entryLink, in: "# F\n")
        let check = FeaturePreview.check(overview: overview, folder: folder)
        let file = folder.appendingPathComponent("preview/index.html").standardizedFileURL
        XCTAssertEqual(check.file, file)
        XCTAssertTrue(check.problem?.contains("preview/preview.js line 3") == true, check.problem ?? "nil")
        var front = FrontMatter()
        FeaturePreview.record(true, in: &front)
        guard case .broken(let problem) = FeaturePreview.evidence(front: front, overview: overview, folder: folder, atReadyOrLater: true) else {
            return XCTFail("a preview whose script does not parse is not working evidence")
        }
        XCTAssertTrue(problem.contains("does not parse"), problem)
        try "function panel(x){return x}\nconst view = () => panel('<div>Save</div>');\n"
            .write(to: folder.appendingPathComponent("preview/preview.js"), atomically: true, encoding: .utf8)
        XCTAssertEqual(FeaturePreview.check(overview: overview, folder: folder), .opens(link: FeaturePreview.entryLink, file: file))
    }

    @MainActor func testAGeneratedPreviewWhoseScriptDoesNotParseIsRepairedOrNotSaved() async throws {
        let root = try temporaryFolder("preview-repair")
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = PreviewAssistantFixture()
        AIAssistantRunner.setTestRunner { request, _, _ in try await fixture.run(request) }
        defer { AIAssistantRunner.setTestRunner(nil) }
        let (window, flow, _) = try makeFlow(root)
        defer { flow.close(); window.composition.close() }
        let store = flow.features
        let assistant = store.assistant
        let made = await assistant.newQuickFeature(from: "Add a filter bar", attachments: [], linkedIssue: 1)
        let slug = try XCTUnwrap(made?.feature)
        let folder = try XCTUnwrap(store.feature(slug)?.folder)
        let script = folder.appendingPathComponent("preview/preview.js")
        let page = ["path": "index.html", "content": "<main></main><script defer src=\"preview.js\"></script>"]
        let broken = ["path": "preview.js", "content": "const a = 1;\nrender(panel(`<p>${a}</p>`;\n"]
        let fixed = ["path": "preview.js", "content": "const a = 1;\nconsole.log(`<p>${a}</p>`);\n"]

        // The first answer does not parse: the assistant gets one repair round with the file and line, and the repaired files are saved.
        let before = await fixture.calls("preview:")
        await fixture.queue(previews: [[page, broken], [page, fixed]])
        var problem = await assistant.generatePreview(slug)
        XCTAssertNil(problem)
        var calls = await fixture.calls("preview:")
        XCTAssertEqual(calls - before, 2)
        var prompts = await fixture.previewPrompts
        let repairPrompt = try XCTUnwrap(prompts.last)
        XCTAssertTrue(repairPrompt.contains("preview.js line 2"), "the repair names the file and line")
        XCTAssertTrue(repairPrompt.contains("render(panel("), "the repair carries the files it returned")
        XCTAssertEqual(try String(contentsOf: script, encoding: .utf8), fixed["content"])

        // Still broken after the repair: nothing is saved, the earlier preview stays, and the problem is named.
        await fixture.queue(previews: [[page, broken], [page, broken]])
        problem = await assistant.generatePreview(slug)
        XCTAssertTrue(problem?.contains("still does not parse") == true && problem?.contains("preview.js line 2") == true, problem ?? "nil")
        XCTAssertEqual(assistant.error, problem, "the panel shows the problem")
        XCTAssertEqual(try String(contentsOf: script, encoding: .utf8), fixed["content"], "the earlier preview is kept")
        calls = await fixture.calls("preview:")
        XCTAssertEqual(calls - before, 4, "one repair round, no more")

        // A broken preview on disk (written by hand or by an agent) is revised with all its files and its parse error.
        try (broken["content"] ?? "").write(to: script, atomically: true, encoding: .utf8)
        await fixture.queue(previews: [[page, fixed]])
        problem = await assistant.generatePreview(slug)
        XCTAssertNil(problem)
        prompts = await fixture.previewPrompts
        let revisionPrompt = try XCTUnwrap(prompts.last)
        XCTAssertTrue(revisionPrompt.contains("### preview.js") && revisionPrompt.contains("render(panel("), "the revision sees every file")
        XCTAssertTrue(revisionPrompt.contains("preview.js line 2"), "the revision is told why the page is blank")
    }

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
        func discussion() -> String { store.discussion(slug, limit: 50_000) }
        func page() throws -> String { try String(contentsOf: folder.appendingPathComponent("preview/index.html"), encoding: .utf8) }

        // An instruction: recorded as the person's decision, written into the requirement, and drawn into the preview, which is
        // made with the discussion. The facilitator was told what MarkView does and how the preview stands.
        let move: [String: Any] = ["title": "The filter bar sits above the list", "context": "Asked in the discussion",
                                   "alternatives": [], "decision": "Move the filter bar above the list.", "reason": "Asked by the owner",
                                   "consequences": ""]
        await fixture.queue(replies: [["reply": "The filter moves above the list.", "changes": [move], "preview_request": "", "has_decision": false]])
        await assistant.chat(slug, message: "Move the filter above the list")
        var feature = try XCTUnwrap(store.feature(slug))
        let decision = try XCTUnwrap(feature.list(.decision).first)
        XCTAssertEqual(decision.status, "accepted")
        XCTAssertTrue(decision.front.string("provenance").hasPrefix("Stated by "), decision.front.string("provenance"))
        XCTAssertFalse(decision.front.string("applied").isEmpty, "the decision is written into the specification at once")
        XCTAssertEqual(feature.object("REQ-001")?.section("Statement"), "The filter bar sits above the list.")
        let chatPrompts = await fixture.prompts("chat:")
        let chatPrompt = try XCTUnwrap(chatPrompts.last)
        XCTAssertTrue(chatPrompt.contains("You cannot write files") && chatPrompt.contains("## HTML preview"), "the facilitator knows what MarkView does")
        var previews = await fixture.prompts("preview:")
        XCTAssertEqual(previews.count, 1)
        XCTAssertTrue(previews.last?.contains("## The discussion") == true && previews.last?.contains("Move the filter above the list") == true,
                      "the preview is drawn with the discussion")
        XCTAssertNotEqual(try page(), "<h1>First</h1>")
        XCTAssertTrue(discussion().contains("\(decision.id) recorded from"), discussion())
        XCTAssertTrue(discussion().contains("\(decision.id) written into REQ-001"), discussion())
        XCTAssertTrue(discussion().contains("The HTML preview was updated to match."), discussion())

        // A request for the preview alone: no decision, the preview is drawn with the request.
        await fixture.queue(replies: [["reply": "The empty state will be shown.", "changes": [], "preview_request": "Show the empty state of REQ-001",
                                       "has_decision": false]])
        await assistant.chat(slug, message: "The preview misses the empty state")
        feature = try XCTUnwrap(store.feature(slug))
        XCTAssertEqual(feature.list(.decision).count, 1)
        previews = await fixture.prompts("preview:")
        XCTAssertEqual(previews.count, 2)
        XCTAssertTrue(previews.last?.contains("## Asked of the preview now\n\nShow the empty state of REQ-001") == true)
        XCTAssertTrue(discussion().hasSuffix("The HTML preview was updated.\n"), discussion())

        // A question: only the reply.
        await fixture.queue(replies: [["reply": "On top reads first.", "changes": [], "preview_request": "", "has_decision": false]])
        await assistant.chat(slug, message: "Is on top better than on the side?")
        XCTAssertEqual(store.feature(slug)?.list(.decision).count, 1)
        previews = await fixture.prompts("preview:")
        XCTAssertEqual(previews.count, 2)
        XCTAssertTrue(discussion().hasSuffix("On top reads first.\n"), discussion())

        // "Create Decision" on a card: recorded and carried out the same way.
        let candidate = DecisionCandidate(title: "Rows are sorted by date", context: "Discussed", alternatives: [],
                                          decision: "Sort the rows by date.", reason: "Newest first")
        let card = FeatureResult(title: "Discussion", text: "x", pending: false, feature: slug)
        assistant.results.insert(card, at: 0)
        assistant.saveDecision(candidate, in: slug, from: card.id)
        for _ in 0..<500 where store.jobs.isRunning("chat:" + slug) { try await Task.sleep(nanoseconds: 10_000_000) }
        feature = try XCTUnwrap(store.feature(slug))
        let saved = try XCTUnwrap(feature.list(.decision).first { $0.title == "Rows are sorted by date" })
        XCTAssertFalse(saved.front.string("applied").isEmpty, "a created decision is written into the specification")
        previews = await fixture.prompts("preview:")
        XCTAssertEqual(previews.count, 3, "and drawn into the preview")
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
        func decisions() -> [FeatureObject] { store.feature(slug)?.list(.decision) ?? [] }
        func log() -> String { store.discussion(slug, limit: 100_000) }
        func lastReply() -> String { assistant.results.first?.text ?? "" }
        func check() -> FeaturePreview.Check {
            let feature = store.feature(slug)!
            return FeaturePreview.check(overview: feature.overviewBody, folder: feature.folder)
        }
        XCTAssertNotNil(check().problem, "the preview starts blank")

        // 1. The preview is blank: it is repaired, and nothing is decided.
        await assistant.chat(slug, message: "Превью пустое — почини его")
        print("LIVE reply 1: \(lastReply())")
        XCTAssertEqual(decisions().count, 0, log())
        XCTAssertNil(check().problem, "the preview opens and its scripts parse: \(check().problem ?? "")")
        XCTAssertTrue(log().contains("The HTML preview was updated."), log())

        // 2. An instruction: a decision of the person, written into the specification, and drawn into the preview.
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

        // 3. A question: only an answer.
        let before = (decisions().count, log().components(separatedBy: "HTML preview was updated").count)
        await assistant.chat(slug, message: "Как думаешь, что удобнее — фильтр сверху или сбоку?")
        print("LIVE reply 3: \(lastReply())")
        XCTAssertEqual(decisions().count, before.0, log())
        XCTAssertEqual(log().components(separatedBy: "HTML preview was updated").count, before.1, log())

        // No reply claims a write it did not make or asks for a permission.
        let replies = log().components(separatedBy: "\n### ").filter { $0.hasPrefix("AI · ") }.joined(separator: "\n")
        for claim in ["read-only", "разрешени", "permission", "approval"] {
            XCTAssertFalse(replies.lowercased().contains(claim), "a reply mentions \(claim): \(replies)")
        }
        print("LIVE discussion:\n\(log())")
    }

    func testPreviewEvidence() throws {
        let folder = try temporaryFolder("preview-evidence")
        defer { try? FileManager.default.removeItem(at: folder) }
        func evidence(_ record: String?, intake: String = "quick", overview: String = "# F\n", atReadyOrLater: Bool = false) -> PreviewEvidence {
            var front = FrontMatter()
            front.set("intake", intake)
            front.set(FeaturePreview.uiChangeKey, record)
            return FeaturePreview.evidence(front: front, overview: overview, folder: folder, atReadyOrLater: atReadyOrLater)
        }
        func isBroken(_ value: PreviewEvidence) -> Bool { if case .broken = value { return true } else { return false } }
        XCTAssertFalse(evidence("no").isRequired, "a feature with no visible change needs no preview")
        XCTAssertFalse(evidence("yes", intake: "ui-studio").isRequired, "a UI Studio feature needs none (DEC-006)")
        XCTAssertFalse(evidence(nil, atReadyOrLater: true).isRequired, "ready before the rule: exempt (DEC-003)")
        XCTAssertTrue(isBroken(evidence(nil)), "a feature on its way to ready must record whether it changes the UI")
        XCTAssertTrue(isBroken(evidence("yes")), "a UI feature without a link")
        XCTAssertTrue(isBroken(evidence("yes", atReadyOrLater: true)), "a recorded UI change ends the exemption")
        try FeaturePreview.write(files: [("index.html", "<h1>x</h1>")], to: folder)
        XCTAssertEqual(evidence("yes", overview: "[p](preview/index.html)"), .working(link: "preview/index.html"))
        var front = FrontMatter()
        XCTAssertNil(FeaturePreview.changesUI(front))
        FeaturePreview.record(true, in: &front)
        XCTAssertEqual(FeaturePreview.changesUI(front), true)
        FeaturePreview.record(false, in: &front)
        XCTAssertEqual(front.string(FeaturePreview.uiChangeKey), "no")
    }

    // MARK: The lifecycle condition

    func testPreviewConditionInThePolicy() {
        let person = LifecycleActor.human("Boris"), agent = LifecycleActor.ai("claude-code"), app = LifecycleActor.system("Quick feature")
        let broken = PreviewEvidence.broken("The overview has no link to an HTML preview.")
        let working = PreviewEvidence.working(link: "preview/index.html")
        let handoff = StartEvidence.handoff(tool: "Claude Code", at: Date())
        func decide(_ kind: IssueKind = .feature, from: String, to: String, actor: LifecycleActor, preview: PreviewEvidence?, start: StartEvidence? = nil,
                    reason: String? = nil, force: Bool = false, workflow: ProjectWorkflow = .standard) -> TransitionDecision {
            LifecyclePolicy.decide(TransitionRequest(kind: kind, issue: kind == .feature ? "f" : "BUG-001", from: from, to: to, actor: actor,
                                                     reason: reason, force: force, evidence: LifecycleEvidence(start: start, preview: preview),
                                                     workflow: workflow))
        }
        func missing(_ decision: TransitionDecision) -> [LifecycleCondition]? { if case .rejected(let r) = decision { return r.missing } else { return nil } }
        func met(_ decision: TransitionDecision) -> [LifecycleCondition]? { if case .allowed(let b) = decision { return b.met } else { return nil } }

        XCTAssertEqual(LifecyclePolicy.readyStatus(.feature, in: .standard), "ready")
        // Every actor's step to Ready.
        for actor in [person, agent, app] {
            XCTAssertEqual(missing(decide(from: "draft", to: "ready", actor: actor, preview: broken)), [.htmlPreview], actor.name)
            XCTAssertEqual(met(decide(from: "draft", to: "ready", actor: actor, preview: working)), [.htmlPreview], actor.name)
            XCTAssertEqual(met(decide(from: "draft", to: "ready", actor: actor, preview: .notRequired("no UI change"))), [], actor.name)
        }
        if case .rejected(let rejection) = decide(from: "review", to: "ready", actor: agent, preview: broken) {
            XCTAssertTrue(rejection.message.contains("a working HTML preview"))
            XCTAssertTrue(rejection.hints.contains("The overview has no link to an HTML preview."), "the refusal names the problem")
        } else { XCTFail("ready without a preview must be refused") }
        // The other specification stages stay free: a UI feature can be saved and discussed as a draft.
        XCTAssertEqual(met(decide(from: "exploring", to: "draft", actor: agent, preview: broken)), [])
        XCTAssertEqual(met(decide(from: "draft", to: "review", actor: person, preview: broken)), [])
        // Every start of implementation, from Ready and from an earlier stage.
        XCTAssertEqual(missing(decide(from: "ready", to: "implementing", actor: person, preview: broken, start: handoff)), [.htmlPreview])
        XCTAssertEqual(missing(decide(from: "draft", to: "implementing", actor: agent, preview: broken, start: handoff)), [.htmlPreview])
        XCTAssertEqual(missing(decide(from: "ready", to: "implementing", actor: agent, preview: broken)), [.startEvidence, .htmlPreview])
        XCTAssertEqual(met(decide(from: "ready", to: "implementing", actor: person, preview: working, start: handoff)), [.startEvidence, .htmlPreview])
        XCTAssertEqual(met(decide(from: "ready", to: "implementing", actor: person, preview: .notRequired("exempt"), start: handoff)), [.startEvidence])
        // A person may override it like any other condition, with a reason; nobody else can (DEC-007).
        if case .overridden(_, let bypassed) = decide(from: "draft", to: "ready", actor: person, preview: broken, reason: "Preview follows tomorrow", force: true) {
            XCTAssertEqual(bypassed, [.htmlPreview])
        } else { XCTFail("a person forces the step with a reason") }
        XCTAssertNotNil(missing(decide(from: "draft", to: "ready", actor: person, preview: broken, force: true)), "not without a reason")
        XCTAssertNotNil(missing(decide(from: "draft", to: "ready", actor: agent, preview: broken, reason: "please", force: true)), "an AI never forces")
        // Steps that are neither Ready nor a start do not ask for a preview.
        XCTAssertEqual(met(decide(from: "implementing", to: "ready", actor: person, preview: broken, reason: "Back to the specification")), [.reason])
        XCTAssertEqual(met(decide(from: "draft", to: "archived", actor: person, preview: broken)), [])
        // A bug has no preview, and a request nobody looked at the preview for asks for none.
        XCTAssertNotNil(met(decide(.bug, from: "open", to: "fixing", actor: person, preview: broken, start: handoff)))
        XCTAssertEqual(met(decide(from: "draft", to: "ready", actor: person, preview: nil)), [])

        // A board without a status named ready: its last not-started status is the one before implementation.
        var board = ProjectWorkflow.standard
        board.feature = WorkflowFlow.scrum.feature
        XCTAssertEqual(LifecyclePolicy.readyStatus(.feature, in: board), "sprint-backlog")
        XCTAssertEqual(missing(decide(from: "product-backlog", to: "sprint-backlog", actor: person, preview: broken, workflow: board)), [.htmlPreview])
        XCTAssertNotNil(met(decide(from: "product-backlog", to: "sprint-backlog", actor: person, preview: working, workflow: board)))

        // What the next steps tell an agent.
        let steps = LifecyclePolicy.nextSteps(.init(kind: .feature, status: "draft", actor: .ai, evidence: LifecycleEvidence(preview: broken)))
        XCTAssertEqual(steps.first { $0.to == "ready" }?.unmet, [.htmlPreview])
        XCTAssertEqual(steps.first { $0.to == "review" }?.unmet, [])
        let context = IssueLifecycleContext.text(IssueContextInput(kind: .feature, issue: "f", title: "F", status: "draft",
                                                                   history: IssueHistory(kind: .feature, issue: "f", all: []),
                                                                   delivery: .notCollected, preview: broken))
        XCTAssertTrue(context.contains("draft → ready"), context)
        XCTAssertTrue(context.contains("The overview has no link to an HTML preview."), context)
        XCTAssertEqual(LifecycleEvidence(preview: working).lines(for: [.htmlPreview]), ["preview: preview/index.html"])
    }

    // MARK: The real store, the hand-off and the paths that make a feature

    @MainActor private func makeFlow(_ root: URL) throws -> (window: WorkspaceManager, flow: FeatureFlowCoordinator, tabs: PreviewTabsSpy) {
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        _ = try ProjectWorkflowStore(projectRoot: root).save(.standard, expectedRevision: 0)
        let tabs = PreviewTabsSpy()
        let flow = FeatureFlowCoordinator(project: window.project, assistants: window.terminals, tabs: tabs, panels: WindowPanels(layout: window.layout, chrome: window.chrome, requests: window.requests),
                                          sources: FeatureFlowSources(gitClient: window.composition.gitClient,
                                                                      research: window.composition.research))
        flow.features.setup(root: root)
        return (window, flow, tabs)
    }

    @MainActor func testPreviewGateOnEveryPathOfTheStore() async throws {
        let root = try temporaryFolder("preview-store")
        defer { try? FileManager.default.removeItem(at: root) }
        let (window, flow, tabs) = try makeFlow(root)
        defer { flow.close(); window.composition.close() }
        let store = flow.features
        let person = LifecycleActor.human("Boris")

        // A feature with no record cannot become ready: it must say whether it changes the UI.
        let slug = try XCTUnwrap(store.createFeature(title: "Preview gate", idea: "A fixture"))
        let folder = try XCTUnwrap(store.feature(slug)?.folder)
        store.moveFeature(slug, to: "draft", by: person)
        XCTAssertEqual(store.feature(slug)?.status, "draft", "a UI feature can be saved as a draft")
        var result = store.moveFeature(slug, to: "ready", by: person, surface: false)
        XCTAssertFalse(result.reachedStatus)
        XCTAssertTrue(result.explanation.contains("does not record whether it changes the UI"), result.explanation)
        // No visible change: no preview needed.
        store.setChangesUI(slug, false)
        XCTAssertNil(store.lifecycle.previewRefusal(slug, to: "ready"))
        // A UI change: the transition is refused, the feature stays editable, and the refusal names the problem.
        store.setChangesUI(slug, true)
        result = store.moveFeature(slug, to: "ready", by: .ai("AI agent"), surface: false)
        XCTAssertFalse(result.reachedStatus)
        XCTAssertEqual(store.feature(slug)?.status, "draft")
        XCTAssertTrue(result.explanation.contains("no link to an HTML preview"), result.explanation)
        store.updateFeature(slug) { _, body in body = FeaturePreview.settingLink(FeaturePreview.entryLink, in: body) }
        result = store.moveFeature(slug, to: "ready", by: person, surface: false)
        XCTAssertTrue(result.explanation.contains("the file is missing"), result.explanation)
        // The hand-off to implementation is refused before anything is sent, also straight from a draft.
        XCTAssertNotNil(store.lifecycle.previewStartRefusal(slug))
        XCTAssertFalse(store.lifecycle.canStartByHandoff(.feature, slug))
        store.lastError = nil
        flow.implementWithAI(folder)
        XCTAssertNil(window.requests.doneRequest, "the hand-off sheet does not open")
        XCTAssertTrue(store.lastError?.contains("the file is missing") == true)
        flow.startImplementation(folder, done: .standard)
        XCTAssertEqual(store.feature(slug)?.status, "draft")
        XCTAssertNil(flow.cockpitLaunch(for: folder, done: .standard), "no Cockpit plan is prepared")
        XCTAssertNil(flow.previewToReview(for: folder))
        store.markImplementing(slug, handoff: "Create issues")
        XCTAssertEqual(store.feature(slug)?.status, "draft", "no start goes around the check")
        // The project tools: a path that does not open is refused; one that opens is linked.
        try FeaturePreview.write(files: [("index.html", "<h1>Preview</h1>")], to: folder)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("preview/index.html"))
        var reply = ProjectToolRunner.run("markview_update_feature", ["feature": slug, "preview": "preview/index.html"], store: store)
        XCTAssertTrue(reply.isError && reply.text.contains("the file is missing"), reply.text)
        reply = ProjectToolRunner.run("markview_set_status", ["feature": slug, "status": "ready"], store: store)
        try FeaturePreview.write(files: [("index.html", "<h1>Preview</h1>")], to: folder)
        reply = ProjectToolRunner.run("markview_update_feature", ["feature": slug, "preview": "preview/index.html"], store: store)
        XCTAssertFalse(reply.isError, reply.text)
        XCTAssertTrue(reply.text.contains("the link opens"), reply.text)
        XCTAssertTrue(ProjectToolRunner.run("markview_get_feature", ["feature": slug], store: store).text.contains("Changes the UI: yes"))
        // With a working preview the same steps go through, and the history keeps the link as the evidence.
        XCTAssertNil(store.lifecycle.previewRefusal(slug, to: "ready"))
        result = store.moveFeature(slug, to: "ready", by: person, surface: false)
        XCTAssertTrue(result.reachedStatus, result.explanation)
        XCTAssertEqual(store.lifecycle.history(.feature, slug)?.changes.last?.evidence, ["preview: preview/index.html"])
        XCTAssertEqual(flow.previewToReview(for: folder)?.link, "preview/index.html")
        flow.openPreview(of: folder)
        XCTAssertEqual(tabs.pages.map(\.lastPathComponent), ["index.html"], "the preview opens rendered, in a browser tab")
        XCTAssertNil(store.lifecycle.previewStartRefusal(slug), "the hand-off is open again")
        XCTAssertTrue(store.lifecycle.canStartByHandoff(.feature, slug))
        // The preview breaks after Ready: the hand-off is refused again.
        try FileManager.default.removeItem(at: folder.appendingPathComponent("preview"))
        XCTAssertNotNil(store.lifecycle.previewStartRefusal(slug))
        store.markImplementing(slug, handoff: "Claude Code")
        XCTAssertEqual(store.feature(slug)?.status, "ready")
        // A person overrides it with a reason, like any other condition (DEC-007).
        result = store.lifecycle.transition(.feature, slug, to: "implementing", actor: person,
                                            with: TransitionOptions(reason: "The preview is on another branch", force: true))
        XCTAssertTrue(result.reachedStatus, result.explanation)

        // A feature that was ready before the rule (no record) starts without a preview; a change of its UI requirements ends that.
        let old = try XCTUnwrap(store.createFeature(title: "Ready before the rule", idea: "A fixture"))
        store.updateFeature(old) { front, _ in front.set("status", "ready") }
        XCTAssertNil(store.lifecycle.previewStartRefusal(old))
        XCTAssertFalse(store.lifecycle.previewEvidence(.feature, old)?.isRequired ?? true)
        store.setChangesUI(old, true)
        XCTAssertNotNil(store.lifecycle.previewStartRefusal(old))
        store.setChangesUI(old, nil)
        store.markImplementing(old, handoff: "Claude Code")
        XCTAssertEqual(store.feature(old)?.status, "implementing")

        // The project tools report a refused ready instead of claiming it.
        reply = ProjectToolRunner.run("markview_create_feature", ["title": "Agent UI feature", "idea": "x", "status": "ready", "changes_ui": true], store: store)
        XCTAssertTrue(reply.text.contains("It was not moved to ready"), reply.text)
        XCTAssertFalse(reply.text.contains("status ready"), reply.text)
        reply = ProjectToolRunner.run("markview_create_feature", ["title": "Agent backend feature", "idea": "x", "status": "ready", "changes_ui": false], store: store)
        XCTAssertTrue(reply.text.contains("status ready"), reply.text)
    }

    @MainActor func testQuickFeatureMakesItsPreview() async throws {
        let root = try temporaryFolder("preview-quick")
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = PreviewAssistantFixture()
        AIAssistantRunner.setTestRunner { request, _, _ in try await fixture.run(request) }
        defer { AIAssistantRunner.setTestRunner(nil) }
        let (window, flow, _) = try makeFlow(root)
        defer { flow.close(); window.composition.close() }
        let store = flow.features
        let assistant = store.assistant

        // A UI request without a mock-up: the preview is generated, saved with the feature, linked, and the feature is ready.
        let made1 = await assistant.newQuickFeature(from: "Add a filter bar", attachments: [], linkedIssue: 1)
        var outcome = try XCTUnwrap(made1)
        var feature = try XCTUnwrap(store.feature(try XCTUnwrap(outcome.feature)))
        XCTAssertNil(outcome.note)
        XCTAssertEqual(feature.status, "ready")
        XCTAssertEqual(FeaturePreview.changesUI(feature.front), true)
        XCTAssertEqual(FeaturePreview.link(in: feature.overviewBody), "preview/index.html")
        XCTAssertTrue(FileManager.default.fileExists(atPath: feature.folder.appendingPathComponent("preview/styles.css").path), "local assets are saved with it")
        XCTAssertNotNil(FeaturePreview.check(overview: feature.overviewBody, folder: feature.folder).file)
        let generated = await fixture.calls("preview:")
        XCTAssertEqual(generated, 1)

        // Generation fails: the feature stays an editable draft and the problem is named.
        await fixture.set(previewFiles: nil)
        let made2 = await assistant.newQuickFeature(from: "Add a second bar", attachments: [], linkedIssue: 2)
        outcome = try XCTUnwrap(made2)
        feature = try XCTUnwrap(store.feature(try XCTUnwrap(outcome.feature)))
        XCTAssertNotEqual(feature.status, "ready")
        XCTAssertTrue(outcome.note?.contains("stays a draft") == true && outcome.note?.contains("not generated") == true, outcome.note ?? "nil")
        XCTAssertEqual(store.lastError, outcome.note)
        XCTAssertTrue(feature.overviewBody.contains("## Acceptance Criteria"), "the specification is kept")
        // The generated files are refused (no entry page): the same.
        await fixture.set(previewFiles: [["path": "styles.css", "content": "a{}"]])
        let made3 = await assistant.newQuickFeature(from: "Add a third bar", attachments: [], linkedIssue: 3)
        outcome = try XCTUnwrap(made3)
        XCTAssertNotEqual(store.feature(outcome.feature ?? "")?.status, "ready")
        XCTAssertTrue(outcome.note?.contains("no index.html") == true, outcome.note ?? "nil")
        // The author generates it later from the panel: the link opens and the feature can become ready.
        await fixture.set(previewFiles: [["path": "index.html", "content": "<h1>later</h1>"]])
        let later = try XCTUnwrap(outcome.feature)
        let problem = await assistant.generatePreview(later)
        XCTAssertNil(problem)
        XCTAssertTrue(store.moveFeature(later, to: "ready", by: .human("Boris"), surface: false).reachedStatus)

        // A supplied HTML mock-up is taken as the preview, with its assets, and nothing is generated.
        let before = await fixture.calls("preview:")
        let mock = root.appendingPathComponent("mock.html"), sheet = root.appendingPathComponent("mock.css")
        try "<link rel=\"stylesheet\" href=\"mock.css\"><h1>Supplied</h1>".write(to: mock, atomically: true, encoding: .utf8)
        try "h1 { color: red; }".write(to: sheet, atomically: true, encoding: .utf8)
        let made4 = await assistant.newQuickFeature(from: "Use my mock-up", attachments: [mock, sheet], linkedIssue: 4)
        outcome = try XCTUnwrap(made4)
        feature = try XCTUnwrap(store.feature(try XCTUnwrap(outcome.feature)))
        XCTAssertEqual(feature.status, "ready")
        XCTAssertEqual(try String(contentsOf: feature.folder.appendingPathComponent("preview/index.html"), encoding: .utf8).contains("Supplied"), true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: feature.folder.appendingPathComponent("preview/mock.css").path))
        let after = await fixture.calls("preview:")
        XCTAssertEqual(after, before)

        // No visible change: ready without a preview, and none is generated.
        await fixture.set(changesUI: false)
        let made5 = await assistant.newQuickFeature(from: "Speed up the index", attachments: [], linkedIssue: 5)
        outcome = try XCTUnwrap(made5)
        feature = try XCTUnwrap(store.feature(try XCTUnwrap(outcome.feature)))
        XCTAssertEqual(feature.status, "ready")
        XCTAssertEqual(FeaturePreview.changesUI(feature.front), false)
        XCTAssertNil(FeaturePreview.link(in: feature.overviewBody))
        let last = await fixture.calls("preview:")
        XCTAssertEqual(last, after)

        // A change of the UI requirements: the record is set and MarkView's own preview is drawn again.
        await fixture.set(previewFiles: [["path": "index.html", "content": "<h1>revised</h1>"]])
        await assistant.previewAfterSpecificationChange(feature.slug)
        feature = try XCTUnwrap(store.feature(feature.slug))
        XCTAssertEqual(FeaturePreview.changesUI(feature.front), true)
        XCTAssertEqual(try String(contentsOf: feature.folder.appendingPathComponent("preview/index.html"), encoding: .utf8), "<h1>revised</h1>")
        XCTAssertTrue(store.discussion(feature.slug, limit: 10_000).contains("The HTML preview was updated to match."))
    }

    @MainActor func testPrototypeHandoffBringsItsSiteAsThePreview() async throws {
        let root = try temporaryFolder("preview-prototype")
        defer { try? FileManager.default.removeItem(at: root) }
        let (window, flow, _) = try makeFlow(root)
        defer { flow.close(); window.composition.close() }
        let store = flow.features
        let fm = FileManager.default
        let prototype = PrototypeFiles.folder(root: root, slug: "shop")
        let site = PrototypeFiles.site(of: prototype)
        try fm.createDirectory(at: site.appendingPathComponent("screens"), withIntermediateDirectories: true)
        try fm.createDirectory(at: site.appendingPathComponent("original/img"), withIntermediateDirectories: true)
        try "<link rel=\"stylesheet\" href=\"styles.css\"><script src=\"screens/cart.js\"></script>".write(to: site.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        try "body{}".write(to: site.appendingPathComponent("styles.css"), atomically: true, encoding: .utf8)
        try "screen()".write(to: site.appendingPathComponent("screens/cart.js"), atomically: true, encoding: .utf8)
        try Data([0x89, 0x50]).write(to: site.appendingPathComponent("original/img/logo.png"))
        func plan(_ title: String, prototype: String) -> PrototypeHandoff.FeaturePlan {
            PrototypeHandoff.FeaturePlan(title: title, idea: "Match the prototype", overview: "# \(title)\n\n## Idea\n\nMatch the prototype\n",
                                         provenance: "Created from prototype \(prototype) v2", prototypeSlug: prototype,
                                         requirements: [.init(unitID: "cart", title: "Cart", statement: "The cart matches.", criteria: ["It matches"])],
                                         pictures: [])
        }
        let created = try await PrototypeFeatureWriter.write(plan("Match the shop", prototype: "shop"), into: store)
        var feature = try XCTUnwrap(store.feature(created.slug))
        XCTAssertEqual(feature.status, "ready")
        XCTAssertTrue(created.skipped.isEmpty, created.skipped.joined())
        XCTAssertEqual(FeaturePreview.changesUI(feature.front), true)
        XCTAssertEqual(store.lifecycle.history(.feature, created.slug)?.changes.last?.evidence, ["preview: preview/index.html"],
                       "ready is reached through the lifecycle, with the link as its evidence")
        // The copy opens without the prototype folder: every local file came along.
        try fm.removeItem(at: prototype)
        XCTAssertNotNil(FeaturePreview.check(overview: feature.overviewBody, folder: feature.folder).file)
        for path in ["styles.css", "screens/cart.js", "original/img/logo.png"] {
            XCTAssertTrue(fm.fileExists(atPath: feature.folder.appendingPathComponent("preview/" + path).path), path)
        }
        // A prototype whose site is gone: the feature is written, stays a draft and says why.
        let draft = try await PrototypeFeatureWriter.write(plan("Match the gone shop", prototype: "gone"), into: store)
        feature = try XCTUnwrap(store.feature(draft.slug))
        XCTAssertNotEqual(feature.status, "ready")
        XCTAssertEqual(draft.requirements, 1)
        XCTAssertTrue(draft.skipped.contains { $0.contains("stays a draft") && $0.contains("could not be copied") }, draft.skipped.joined())
        XCTAssertEqual(store.lastError, draft.skipped.last)
    }
}
