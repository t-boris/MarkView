import AppKit
import WebKit
import XCTest
@testable import MarkView

private struct PageMessage { let type: String; let doc: String; let payload: [String: Any] }

private final class PageMessageRecorder: NSObject, WKScriptMessageHandler {
    var messages: [PageMessage] = []
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        messages.append(PageMessage(type: type, doc: body["doc"] as? String ?? "<missing>", payload: body["payload"] as? [String: Any] ?? [:]))
    }
}

extension EditorHostTests {
    @MainActor func testEditorMessagesCarryDocumentIdentity() throws {
        let editor = try XCTUnwrap(Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Editor"))
            .deletingLastPathComponent().path
        let bridge = PageMessageRecorder()
        let page = try HostedEditorPage(editor: editor, bridge: bridge)
        defer { page.close() }
        let identity = DocumentIdentityChecks(page: page, bridge: bridge)
        identity.waitForEditor()
        identity.loadedDocumentsAreNamed()
        identity.savingSendsTheShownDocument()
        identity.clearedIdentityNamesNothing()
        identity.unsavedEditsSurviveASwitch()
        identity.refreshFromDiskReplacesEdits()
        identity.editsSeenInSourceAreHandedOver()
    }
}

/// The editor page with two or three documents loaded into it in turn, as the app does.
@MainActor private struct DocumentIdentityChecks {
    let page: HostedEditorPage
    let bridge: PageMessageRecorder
    let tabA = UUID().uuidString, tabB = UUID().uuidString
    let tabC = UUID().uuidString

    private func check(_ condition: Bool, _ message: String, _ detail: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(condition, "\(message): \(detail.prefix(600))", file: file, line: line)
    }

    private func spin(_ seconds: TimeInterval, until done: () -> Bool = { false }) { page.spin(seconds, until: done) }
    private func js(_ body: String) -> String { page.js(body) }

    /// Messages of `type` that arrived since `mark`, after giving the page a moment to send them.
    private func messages(_ type: String, since mark: Int, wait: TimeInterval = 3) -> [PageMessage] {
        spin(wait) { bridge.messages[mark...].contains { $0.type == type } }
        spin(0.05)
        return bridge.messages[mark...].filter { $0.type == type }
    }

    func load(_ id: String, _ markdown: String) {
        let result = js("window.mvSetDocument(\"\(id)\"); window.setContent('\(markdown)'); return 'ok';")
        check(result == "ok", "document \(markdown.prefix(12)) loads", result)
    }
    func typeInWysiwyg(_ text: String) {
        let result = js("""
        const rendered = document.getElementById('editor-rendered');
        rendered.querySelector('h1').textContent = '\(text)';
        rendered.dispatchEvent(new Event('input', {bubbles: true}));
        return 'ok';
        """)
        check(result == "ok", "typing in the WYSIWYG view", result)
    }
    private func markdown(_ message: PageMessage) -> String { (message.payload["markdown"] as? String) ?? "" }

    func waitForEditor() {
        spin(30) { page.isLoaded }
        check(page.isLoaded, "shipping editor loaded")
        spin(10) { js("return String(typeof window.setContent === 'function' && typeof window.mvSetDocument === 'function');") == "true" }
    }

    func loadedDocumentsAreNamed() {
        // The app loads a document and names its tab in the same script (WebViewBridge.documentIDScript: mvSetDocument, then the load).
        var mark = bridge.messages.count
        var result = js("window.mvSetDocument(\"\(tabA)\"); window.setContent('# Alpha\\n\\nfirst document'); return 'ok';")
        check(result == "ok", "document A loads", result)
        var sent = messages("contentChanged", since: mark)
        check(!sent.isEmpty && sent.allSatisfy { $0.doc == tabA }, "text reported after loading A names tab A", sent.map { $0.doc }.joined(separator: ","))
        check(sent.contains { ($0.payload["markdown"] as? String)?.contains("Alpha") == true }, "that text is document A's")

        mark = bridge.messages.count
        result = js("window.mvSetDocument(\"\(tabB)\"); window.setContent('# Beta\\n\\nsecond document'); return 'ok';")
        sent = messages("contentChanged", since: mark)
        check(!sent.isEmpty && sent.allSatisfy { $0.doc == tabB }, "after switching to B, text names tab B", sent.map { $0.doc }.joined(separator: ","))
    }

    func savingSendsTheShownDocument() {
        // The reported failure: the page still shows B, typed into, while the app believes another tab is selected.
        // Cmd+S must send B's text and name B, so the app can write B's file and leave the selected tab alone.
        let mark = bridge.messages.count
        var result = ""
        result = js("""
        const rendered = document.getElementById('editor-rendered');
        rendered.querySelector('h1').textContent = 'Beta edited';
        rendered.dispatchEvent(new Event('input', {bubbles: true}));
        rendered.dispatchEvent(new KeyboardEvent('keydown', {key: 's', metaKey: true, bubbles: true, cancelable: true}));
        return 'ok';
        """)
        check(result == "ok", "Cmd+S is sent from the WYSIWYG view", result)
        let content = messages("contentChanged", since: mark)
        let saves = messages("saveRequested", since: mark)
        check(content.last.map { $0.doc == tabB && (($0.payload["markdown"] as? String) ?? "").contains("Beta edited") } == true,
              "Cmd+S sends the edited text of the shown document and names it", content.map { "\($0.doc):\($0.payload["markdown"] ?? "")" }.joined(separator: " | "))
        check(saves.count == 1 && saves[0].doc == tabB, "the save request names the shown document", saves.map { $0.doc }.joined(separator: ","))
        if let a = bridge.messages[mark...].firstIndex(where: { $0.type == "contentChanged" }),
           let b = bridge.messages[mark...].firstIndex(where: { $0.type == "saveRequested" }) {
            check(a < b, "the text arrives before the save request")
        }
    }

    func clearedIdentityNamesNothing() {
        // No tab's document (the app clears the id for an insight or the X-Ray): messages carry an empty id.
        let mark = bridge.messages.count
        _ = js("window.mvSetDocument(''); window.setContent('# Loose'); return 'ok';")
        let sent = messages("contentChanged", since: mark)
        check(!sent.isEmpty && sent.allSatisfy { $0.doc == "" }, "with the id cleared, messages name no document", sent.map { $0.doc }.joined(separator: ","))
    }

    func unsavedEditsSurviveASwitch() {
        // BUG-043: unsaved WYSIWYG edits survive a switch to another document.
        load(tabA, "# Alpha\\n\\nfirst document")
        typeInWysiwyg("Alpha typed, not saved")
        var mark = bridge.messages.count
        load(tabB, "# Beta\\n\\nsecond document")
        var sent = messages("contentChanged", since: mark)
        check(sent.first.map { $0.doc == tabA && markdown($0).contains("Alpha typed, not saved") } == true,
              "switching documents first hands over the unsaved edits, under the old id", sent.map { "\($0.doc.prefix(4)):\(markdown($0).prefix(30))" }.joined(separator: " | "))
        check(sent.dropFirst().allSatisfy { $0.doc == tabB && !markdown($0).contains("typed, not saved") },
              "what follows is the new document's own text, under the new id")
        check(sent.contains { $0.doc == tabB && markdown($0).contains("Beta") }, "the new document is reported")

        // Nothing was typed: no hand-over, the first message already belongs to the new document.
        mark = bridge.messages.count
        load(tabC, "# Gamma\\n\\nthird document")
        sent = messages("contentChanged", since: mark)
        check(!sent.isEmpty && sent.allSatisfy { $0.doc == tabC }, "without edits nothing is handed over for the old document", sent.map { $0.doc.prefix(4) }.joined(separator: ","))
    }

    func refreshFromDiskReplacesEdits() {
        var mark = 0
        var sent: [PageMessage] = []
        // The same document loading again (a refresh from disk) keeps replacing the edits.
        typeInWysiwyg("Gamma typed, then refreshed")
        mark = bridge.messages.count
        load(tabC, "# Gamma\\n\\nfresh from disk")
        sent = messages("contentChanged", since: mark)
        check(!sent.isEmpty && sent.allSatisfy { $0.doc == tabC && !markdown($0).contains("then refreshed") },
              "reloading the same document does not hand its edits over", sent.map { markdown($0).prefix(30) }.joined(separator: " | "))
    }

    func editsSeenInSourceAreHandedOver() {
        var mark = 0
        var sent: [PageMessage] = []
        // The edits were synced into the Source view and never sent: they still must not be lost.
        load(tabA, "# Alpha\\n\\nfirst document")
        typeInWysiwyg("Alpha typed, then Source")
        _ = js("switchToSource(); return 'ok';")
        mark = bridge.messages.count
        load(tabB, "# Beta\\n\\nsecond document")
        sent = messages("contentChanged", since: mark)
        check(sent.first.map { $0.doc == tabA && markdown($0).contains("Alpha typed, then Source") } == true,
              "edits seen in the Source view are handed over too", sent.map { "\($0.doc.prefix(4)):\(markdown($0).prefix(30))" }.joined(separator: " | "))

        // Edits are handed over once: coming back and leaving again without typing sends nothing for that document.
        _ = js("switchToPreview(); return 'ok';")
        mark = bridge.messages.count
        load(tabC, "# Gamma\\n\\nthird document")
        sent = messages("contentChanged", since: mark)
        check(!sent.isEmpty && sent.allSatisfy { $0.doc == tabC }, "a second switch hands nothing over again", sent.map { $0.doc.prefix(4) }.joined(separator: ","))
    }
}
