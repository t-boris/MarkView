import AppKit
import WebKit
import XCTest
@testable import MarkView

extension EditorHostTests {
    @MainActor func testLargeEditorDiagramsRemainResponsive() throws {
        let bundled = try XCTUnwrap(Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Editor"))
            .deletingLastPathComponent().path
        let editor = ProcessInfo.processInfo.environment["MARKVIEW_DIAGRAM_EDITOR"] ?? bundled
        let testDeadline = Date().addingTimeInterval(300)
        let page = try HostedEditorPage(editor: editor, bridge: SilentScriptHandler(), options: HostedEditorPage.Options(
            keepsWebsiteData: false, deadline: testDeadline, scriptTimeout: 120))
        defer { page.close() }
        let large = LargeDiagramChecks(page: page)
        large.waitForEditor()
        large.largeDocumentStaysResponsive()
        large.brokenDiagramDoesNotStopTheOthers()
        let many = large.replacedDocumentShowsOnlyItsOwnDiagrams()
        large.readingPositionIsKept(many: many)
        large.documentWithoutDiagramsIsUntouched()
    }
}

/// Documents full of diagrams, loaded the way the app loads them.
@MainActor private struct LargeDiagramChecks {
    let page: HostedEditorPage
    let flowchart = "graph TD\n  A[Start] --> B{Choice}\n  B -->|yes| C[Done]\n  B -->|no| D[Retry]\n  D --> B"

    struct Drawn { var complete = false; var seconds = 0.0; var longestStall = 0.0; var diagrams = 0; var pictures = 0; var buttons = 0; var bodyDisplay = "" }

    private func check(_ ok: Bool, _ message: String, _ detail: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(ok, "\(message): \(detail.prefix(600))", file: file, line: line)
    }

    private func spin(_ seconds: TimeInterval) { page.spin(seconds) }
    private func js(_ body: String, arguments: [String: Any] = [:]) -> String { page.js(body, arguments: arguments) }

    func json(_ text: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
    }
    func diagram(_ source: String? = nil) -> String { "```mermaid\n\(source ?? flowchart)\n```\n" }

    /// Loads `markdown` the way the app does and waits until every diagram has its picture and its expand button.
    /// Returns the longest time the page did not answer a timer while it worked, and how long the whole drawing took.
    private func open(_ markdown: String, id: String, expecting diagrams: Int, within limit: TimeInterval = 100) -> Drawn {
        _ = js("""
            window.__stall = { max: 0, last: performance.now(), on: true };
            (function tick() {
                const now = performance.now();
                window.__stall.max = Math.max(window.__stall.max, now - window.__stall.last);
                window.__stall.last = now;
                if (window.__stall.on) setTimeout(tick, 10);
            })();
            return 'ok';
            """)
        let started = Date()
        _ = js("window.mvSetDocument(id); window.setContent(markdown); return 'ok';", arguments: ["id": id, "markdown": markdown])
        var result = Drawn()
        while Date() < page.options.deadline && Date().timeIntervalSince(started) < limit {
            spin(0.25)
            readDrawing(into: &result)
            if result.diagrams == diagrams, result.pictures == diagrams, result.buttons == diagrams {
                result.complete = true
                break
            }
        }
        result.seconds = Date().timeIntervalSince(started)
        spin(0.4) // a stalled page answers its timer only after the stall, so the longest gap is read after a moment
        result.longestStall = (Double(js("window.__stall.on = false; return String(Math.round(window.__stall.max));")) ?? -1) / 1000
        return result
    }

    private func readDrawing(into result: inout Drawn) {
        let state = json(js("""
            const root = document.getElementById('editor-rendered');
            const nodes = Array.from(root.querySelectorAll('.mermaid'));
            return JSON.stringify({ diagrams: nodes.length, pictures: nodes.filter(n => n.querySelector('svg')).length,
                buttons: root.querySelectorAll('.mermaid-expand-btn').length,
                bodyDisplay: (root.querySelector('.markdown-body') || { style: {} }).style.display || '' });
            """))
        result.diagrams = state["diagrams"] as? Int ?? 0
        result.pictures = state["pictures"] as? Int ?? 0
        result.buttons = state["buttons"] as? Int ?? 0
        result.bodyDisplay = state["bodyDisplay"] as? String ?? ""
    }

    func waitForEditor() {
        page.spin(30) { page.isLoaded }
        check(page.isLoaded, "shipping editor loaded")
        page.spin(10) { self.js("return String(typeof window.setContent === 'function' && typeof window.mvSetDocument === 'function');") == "true" }
    }

    func largeDocumentStaysResponsive() {
        // A large document: 150 sections of text, a table of 12 rows and a diagram.
        var large = "# A large document\n\n"
        for section in 0..<150 {
            large += "## Section \(section)\n\nParagraph \(section) of the market entry plan, long enough to be a realistic block of prose.\n\n"
            large += "| Item | Owner | Value | Note |\n|---|---|---|---|\n"
            for row in 0..<12 { large += "| row \(section).\(row) | team \(row) | \(row * 7) | note \(row) |\n" }
            large += "\n" + diagram() + "\n"
        }
        let big = open(large, id: UUID().uuidString, expecting: 150)
        check(big.complete, "all 150 diagrams of a large document are drawn and have their expand button",
              "diagrams \(big.diagrams), pictures \(big.pictures), buttons \(big.buttons) after \(big.seconds) s")
        print("    drawn in \(String(format: "%.1f", big.seconds)) s, longest time the page did not answer: \(String(format: "%.1f", big.longestStall)) s")
        check(big.longestStall < 5, "the page answers within 5 s while the diagrams of a large document are drawn", "stalled \(big.longestStall) s")
        check(big.bodyDisplay == "", "the document body is shown again once the diagrams are drawn", big.bodyDisplay)
    }

    func brokenDiagramDoesNotStopTheOthers() {
        // A broken diagram is shown by Mermaid itself and the diagrams around it are still drawn.
        let mixed = open("# Mixed\n\n" + diagram() + "\n" + diagram("graph TD\n  A --> ;;; [[[ broken") + "\n" + diagram(), id: UUID().uuidString, expecting: 3)
        check(mixed.complete, "a broken diagram is drawn by Mermaid and the diagrams around it are drawn", "pictures \(mixed.pictures) of \(mixed.diagrams)")
        let marked = Int(js("return String(document.querySelectorAll('#editor-rendered .mermaid[data-processed]').length);")) ?? -1
        check(marked == 3, "every diagram is marked as processed, as Mermaid's own run marks them", "\(marked) of 3")
    }

    func replacedDocumentShowsOnlyItsOwnDiagrams() -> String {
        // A document that replaces another while its diagrams are still being drawn leaves only its own diagrams.
        var many = "# First\n\n"
        for _ in 0..<60 { many += diagram() + "\nText\n\n" }
        _ = js("window.mvSetDocument('first'); window.setContent(markdown); setTimeout(() => window.setContent('# Second\\n\\n' + diagram), 700); return 'ok';",
               arguments: ["markdown": many, "diagram": diagram()])
        let readReplaced: () -> [String: Any] = {
            self.json(self.js("""
                const nodes = Array.from(document.querySelectorAll('#editor-rendered .mermaid'));
                return JSON.stringify({ diagrams: nodes.length, pictures: nodes.filter(n => n.querySelector('svg')).length,
                    title: (document.querySelector('#editor-rendered h1') || {}).textContent || '' });
                """))
        }
        var replaced: [String: Any] = [:]
        page.spin(15) {
            replaced = readReplaced()
            return replaced["title"] as? String == "Second" && replaced["diagrams"] as? Int == 1 && replaced["pictures"] as? Int == 1
        }
        spin(0.5)
        replaced = readReplaced()
        check(replaced["title"] as? String == "Second" && replaced["diagrams"] as? Int == 1 && replaced["pictures"] as? Int == 1,
              "a document that replaces another while it is being drawn shows only its own diagram", "\(replaced)")
        return many
    }

    func readingPositionIsKept(many: String) {
        // The reading position survives the hiding of the body.
        var long = "# Long\n\n"
        for index in 0..<400 { long += "Paragraph \(index) of filler text that makes the page tall enough to scroll.\n\n" }
        long += many
        _ = js("window.mvSetDocument('scroll'); window.setContent(markdown); return 'ok';", arguments: ["markdown": long])
        spin(0.3)
        _ = js("document.getElementById('editor-rendered').scrollTop = 3000; return 'ok';")
        page.spin(15) {
            var drawing = Drawn()
            self.readDrawing(into: &drawing)
            return drawing.diagrams == 60 && drawing.pictures == 60 && drawing.bodyDisplay == ""
        }
        let scrolled = js("return String(document.getElementById('editor-rendered').scrollTop);")
        check(scrolled == "3000", "the reading position is kept while the diagrams are drawn", scrolled)
    }

    func documentWithoutDiagramsIsUntouched() {
        // A document without diagrams is not touched.
        _ = js("window.mvSetDocument('plain'); window.setContent('# Plain\\n\\nNo diagrams here.'); return 'ok';")
        let readPlain: () -> [String: Any] = {
            self.json(self.js("""
                const root = document.getElementById('editor-rendered');
                return JSON.stringify({ title: (root.querySelector('h1') || {}).textContent || '', diagrams: root.querySelectorAll('.mermaid').length,
                    bodyDisplay: (root.querySelector('.markdown-body') || { style: {} }).style.display || '' });
                """))
        }
        var plain: [String: Any] = [:]
        page.spin(5) {
            plain = readPlain()
            return plain["title"] as? String == "Plain"
        }
        check(plain["title"] as? String == "Plain" && plain["diagrams"] as? Int == 0 && plain["bodyDisplay"] as? String == "",
              "a document without diagrams renders as before", "\(plain)")
    }
}
