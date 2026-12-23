import CryptoKit
import Foundation
import XCTest
import MarkViewCore
@testable import MarkView

@MainActor extension PrototypeFilesHostTests {
    func checkScreensAndPlans() throws {
        checkScreenScripts()
        try checkPlanIdentifiers()
        checkParsedChange()
        checkProgressLines()
        checkAttachmentPrompts()
        try checkStoredConversation()
    }

    func checkScreenScripts() {
        // Screen scripts are inserted by the program at the marker.
        let html = "<body>\n<script src=\"app.js\"></script>\n<!--SCREENS-->\n<script>App.start()</script>\n</body>"
        let linked = PrototypeFiles.insertScreenScripts(into: html, ids: ["tickets", "dashboard"]) ?? ""
        check(linked.contains("<script src=\"screens/tickets.js\"></script>\n<script src=\"screens/dashboard.js\"></script>"), "marker gets one script tag per screen")
        check(linked.range(of: "screens/dashboard.js")!.lowerBound < linked.range(of: "App.start()")!.lowerBound, "screen scripts load before App.start()")
        check(PrototypeFiles.insertScreenScripts(into: "<body></body>", ids: ["a"]) == nil, "missing marker is reported")
    }

    func checkPlanIdentifiers() throws {
        // The plan: ids become safe file names, unique, at most ten screens.
        let planAnswer: [String: Any] = ["title": "Desk", "summary": "s", "assumptions": ["a"], "screens":
            [["id": "Tickets List!", "name": "Tickets", "route": "/tickets", "purpose": "p"],
             ["id": "tickets-list", "name": "Again", "route": "/again", "purpose": "p"],
             ["id": "../../etc", "name": "Evil", "route": "/e", "purpose": "p"],
             ["id": "", "name": "Дашборд", "route": "/d", "purpose": "p"]]]
        let plan = try PrototypePlan(structured: planAnswer)
        check(plan.screens.map(\.id) == ["tickets-list", "tickets-list-2", "etc", "screen-4"], "plan ids: safe, unique, never empty")
        check(plan.screens.allSatisfy { (try? PrototypeFiles.validate(path: "screens/\($0.id).js")) != nil }, "plan ids make valid screen paths")
        check(plan.json.contains("tickets-list-2"), "plan json carries the normalised ids")
        let many: [String: Any] = ["screens": (1...14).map { ["id": "s\($0)", "name": "S\($0)"] as [String: Any] }]
        check((try PrototypePlan(structured: many)).screens.count == 10, "plan is capped at ten screens")
        var emptyPlanFails = false
        do { _ = try PrototypePlan(structured: ["screens": []]) } catch { emptyPlanFails = true }
        check(emptyPlanFails, "plan without screens is rejected")
    }

    func checkParsedChange() {
        let parsed = PrototypeFiles.change(from: ["files": [["path": "a.html", "content": "x"]],
                                                  "edits": [["path": "a.html", "find": "x", "replace": "y"]], "delete": ["b.js"]])
        check(parsed == PrototypeFiles.Change(files: [.init(path: "a.html", content: "x")],
                                              edits: [.init(path: "a.html", find: "x", replace: "y")], deletes: ["b.js"]), "parses an answer")
        check(PrototypeFiles.change(from: "nonsense").isEmpty, "ignores a malformed answer")

        // Progress lines: what the studio shows while the assistant works.
    }

    final class Lines: @unchecked Sendable {
        var logs: [String] = [], statuses: [String] = []
    }

    func checkProgressLines() {
        let lines = Lines()
        let tracker = PrototypeProgressTracker(root: URL(fileURLWithPath: "/proj"), emit: { event in
            switch event {
            case .log(let t), .step(let t): lines.logs.append(t)
            case .status(let t): lines.statuses.append(t)
            default: break
            }
        })
        tracker.handle(.read("/proj/docs/req.md"))
        tracker.handle(.read("/proj/docs/api.md"))
        tracker.handle(.search("ticket status"))
        tracker.handle(.thinking); tracker.handle(.thinking)
        for chunk in ["{\"title\":\"X\",\"files\":[{\"pa", "th\":\"index.", "html\",\"content\":\"<h1>", "\"},{\"path\":\"app.js\",\"content\":\"x\"}"] {
            tracker.handle(.answerDelta(chunk))
        }
        check(lines.logs.contains("Reading docs/req.md"), "progress: read path is project-relative")
        check(lines.statuses.contains("Reading the requirements (2 files so far)"), "progress: read counter")
        check(lines.logs.contains("Searching for “ticket status”"), "progress: search")
        check(lines.logs.filter { $0 == "Thinking" }.count == 1, "progress: repeated thinking logged once")
        check(lines.logs.contains("Writing index.html"), "progress: file path split across chunks")
        check(lines.logs.contains("Writing app.js"), "progress: second file")
    }

    func checkAttachmentPrompts() {
        // Images sent with a request are named in the prompt, by project-relative path.
        let withImages = PrototypePrompts.revisePrompt(.init(instruction: "make it like this",
            attachments: [.init(path: ".dde/prototypes/x/attachments/a1.png", note: "image 1 from the reviewer")]), of: .init(siteRelative: "site"))
        check(withImages.contains(".dde/prototypes/x/attachments/a1.png: image 1 from the reviewer") && withImages.contains("Read tool"),
              "prompt lists the images and tells the assistant to open them")
        check(!PrototypePrompts.revisePrompt(.init(instruction: "x"), of: .init(siteRelative: "site"))
                .contains("Images the reviewer sent"), "no images, no image section")
    }

    func checkStoredConversation() throws {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("conv-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: dir) }
            let saved = [PrototypeFiles.StoredMessage(role: "user", text: "Hi", images: ["a.png"]),
                         PrototypeFiles.StoredMessage(role: "error", text: "Timed out")]
            check(PrototypeFiles.loadConversation(dir) == nil, "no conversation file yet")
            PrototypeFiles.saveConversation(saved, in: dir)
            check(PrototypeFiles.loadConversation(dir) == saved, "conversation round-trips")

            // A conversation or a manifest that cannot be read is not "none" (AR-36): it stays, and a save copies it first.
            func backups(_ name: String) -> [URL] {
                ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
                    .filter { $0.lastPathComponent.hasPrefix(name + ".corrupt-") }
            }
            let cut = Data("[{\"role\": \"user\", ".utf8)
            try cut.write(to: PrototypeFiles.conversationURL(of: dir))
            check(PrototypeFiles.loadConversation(dir) == nil, "a damaged conversation reads as none")
            check((try? Data(contentsOf: PrototypeFiles.conversationURL(of: dir))) == cut, "reading a damaged conversation leaves it as it is")
            PrototypeFiles.saveConversation(saved, in: dir)
            check(backups("conversation.json").count == 1 && (try? Data(contentsOf: backups("conversation.json")[0])) == cut,
                  "saving copies the damaged conversation to a dated backup first")
            check(PrototypeFiles.loadConversation(dir) == saved, "and then replaces it")
            PrototypeFiles.saveConversation(saved, in: dir)
            check(backups("conversation.json").count == 1, "a conversation that reads makes no further backup")

            var kept = PrototypeFiles.Manifest(title: "Kept", slug: "kept", brief: "b", sources: [])
            kept.history.append(.init(version: 1, instruction: "first", summary: "s", date: Date(timeIntervalSince1970: 1_700_000_000)))
            try PrototypeFiles.saveManifest(kept, in: dir)
            check(backups("prototype.json").isEmpty && PrototypeFiles.loadManifest(dir) == kept, "a manifest that reads leaves no backup")
            let half = Data("{ \"title\": \"Kept\", ".utf8)
            try half.write(to: PrototypeFiles.manifestURL(of: dir))
            check(PrototypeFiles.loadManifest(dir) == nil, "a damaged manifest reads as none")
            check((try? Data(contentsOf: PrototypeFiles.manifestURL(of: dir))) == half, "reading a damaged manifest leaves it as it is")
            try PrototypeFiles.saveManifest(kept, in: dir)
            check(backups("prototype.json").count == 1 && (try? Data(contentsOf: backups("prototype.json")[0])) == half,
                  "saving copies the damaged manifest to a dated backup first")
            check(PrototypeFiles.loadManifest(dir) == kept, "and then replaces it")

        // MARK: - Previews from Existing Code (code mode)

        // Requirements mode keeps its prompts byte for byte: these SHA-256 digests were taken from the prompts
        // before code mode existed. A pinned digest changes only when a requirements-mode prompt is changed on purpose.
    }

}
