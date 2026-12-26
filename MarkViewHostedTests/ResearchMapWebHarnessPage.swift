import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

extension ResearchMapWebHarness {
    func openEditorPage() throws {
        _ = NSApplication.shared
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(bridge, name: "bridge")
        config.userContentController.addUserScript(try BridgeContract(contentsOf: URL(fileURLWithPath: editor + "/js/bridge-contract.json")).userScript)  // the page gets the bridge contract from the app (AR-28)
        // Every uncaught error and rejected promise of the page is recorded from the very start.
        let recorder = WKUserScript(source: """
        window.__errors = [];
        function recordTestError(message) {
          window.__errors.push(message);
          window.webkit.messageHandlers.bridge.postMessage({type: 'testPageError', payload: {message: message}});
        }
        window.addEventListener('error', function (e) { recordTestError('error: ' + e.message + ' @' + (e.filename || '') + ':' + e.lineno); });
        window.addEventListener('unhandledrejection', function (e) { recordTestError('rejection: ' + (e.reason && e.reason.message || e.reason)); });
        """, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        config.userContentController.addUserScript(recorder)
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 820), configuration: config)
        // Keep the test outside every display and behind other windows, while allowing WebKit's rendering clock to advance.
        window = QAWebWindow(contentRect: NSRect(x: -30000, y: -30000, width: 1280, height: 820), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.contentView = web
        window.orderBack(nil)
    }

    func loadEditorPage() {
        web.navigationDelegate = loaded
        web.loadFileURL(URL(fileURLWithPath: editor + "/index.html"), allowingReadAccessTo: URL(fileURLWithPath: editor))
    }

    func close() {
        guard let web else { return }
        web.stopLoading(); web.navigationDelegate = nil; config.userContentController.removeScriptMessageHandler(forName: "bridge")
        window?.contentView = nil; window?.close()
    }
}

extension ResearchMapWebHarness {
    func setThemeCall(_ id: String) -> String {
        "window.setTheme('\(id)', null, \(themeLibrary.resolve(AppTheme(id), systemIsDark: true).definition.webPayload)); return 'ok';"
    }

    func spin(_ seconds: TimeInterval, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while !done() && Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005)) }
    }

    /// Runs a function body in the page; the result is a string (JSON for structures).
    func js(_ body: String, _ arguments: [String: Any] = [:], timeout: TimeInterval = 20) -> String {
        var out: String?
        web.callAsyncJavaScript(body, arguments: arguments, in: nil, in: .page) { result in
            switch result {
            case .success(let value): out = value as? String ?? "\(String(describing: value))"
            case .failure(let error): out = "JSERROR: " + ((error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription)
            }
        }
        spin(timeout) { out != nil }
        return out ?? "TIMEOUT"
    }
    func json(_ body: String, _ arguments: [String: Any] = [:]) -> [String: Any] {
        let text = js(body, arguments)
        guard let data = text.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return ["error": text] }
        return object
    }
    func eval(_ body: String, _ arguments: [String: Any] = [:]) -> String { js("return String(" + body + ");", arguments) }
    func bool(_ expression: String) -> Bool { eval(expression) == "true" }
    func number(_ expression: String) -> Double { Double(eval(expression)) ?? .nan }

    // ---- messages from the page -----------------------------------------------------------------------------------------
    func newMark() { mark = bridge.messages.count }
    func researchMessages(since: Int? = nil) -> [Message] { bridge.messages[(since ?? mark)...].filter { $0.type == "researchMap" } }
    func describe(_ messages: [Message]) -> String {
        messages.map { m in
            let keys = m.payload.keys.sorted().map { "\($0)=\(m.payload[$0] ?? "")" }.joined(separator: ",")
            return "[\(m.doc.prefix(4)) \(keys)]"
        }.joined(separator: " ")
    }
    func equal(_ a: [String: Any], _ b: [String: Any]) -> Bool { (a as NSDictionary).isEqual(to: b) }

    /// The page must send exactly this researchMap message (and name this document) after the last `newMark()`.
    func expect(_ name: String, _ expected: [String: Any], doc: String? = nil, wait: TimeInterval = 4.5, count: Int = 1) {
        spin(wait) { researchMessages().filter { equal($0.payload, expected) }.count >= count }
        spin(0.03)
        let hits = researchMessages().filter { equal($0.payload, expected) }
        let named = doc.map { d in hits.allSatisfy { $0.doc == d } } ?? true
        check(hits.count == count && named, name, "wanted \(expected) x\(count) \(doc ?? "") got: \(describe(researchMessages()))")
    }
    func expectNone(_ name: String, action: String, wait: TimeInterval = 0.4) {
        // Immediate UI handlers send synchronously over WebKit IPC; longer waits (> 0.3s) guard debounced inputs.
        spin(wait <= 0.3 ? min(wait, 0.15) : wait)
        let hits = researchMessages().filter { ($0.payload["action"] as? String) == action }
        check(hits.isEmpty, name, "unexpected: \(describe(hits))")
    }


    func loadDocument(_ id: String, _ text: String) -> String {
        js("window.mvSetDocument(id); window.setContent(text); return 'ok';", ["id": id, "text": text])
    }
    func deliver(_ overrides: String = "{}", doc: String? = nil) {
        _ = js("""
            window.mvResearchMapSet(doc || window.mvDocumentId, window.__t.snap(\(overrides)));
            await new Promise(r => setTimeout(r, 15));
            return 'ok';
            """, ["doc": doc ?? ""])
    }
    func visible(_ selector: String) -> Bool { bool("(function(){ const e = document.querySelector('\(selector)'); return !!e && getComputedStyle(e).display !== 'none'; })()") }
    func until(_ expression: String, _ seconds: TimeInterval = 25) -> Bool { spin(seconds) { bool(expression) }; return bool(expression) }
}
