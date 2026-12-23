import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension FeaturePreviewHostTests {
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
}
