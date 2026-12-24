import AppKit
import Combine
import MarkViewCore
import SwiftUI
import WebKit
import XCTest
@testable import MarkView


private let windowStateTestModeKey = SettingsKey<String>("search.panelMode", default: "Project", scope: .window)
// The test's own keys: the registry's names with defaults a stored value can be told from.
let modeKeyX = SettingsKey<String>("search.panelMode", default: "x", scope: .window)
let infoKey = SettingsKey<Bool>("contents.infoExpanded", default: true, scope: .window)
let countKey = SettingsKey<Int>("n", default: 0, scope: .window)
let countKey7 = SettingsKey<Int>("n", default: 7, scope: .window)
let countAsText = SettingsKey<String>("n", default: "", scope: .window)

private func freshDefaults() -> (UserDefaults, () -> Void) {
    let suite = "window-ui-state-tests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    return (defaults, { defaults.removePersistentDomain(forName: suite) })
}

/// What a hosted view last showed, and the binding it was given.
private final class Shown {
    var text = ""
    var renders = 0
    var binding: Binding<String>?
}

private struct ModeView: View {
    @WindowStorage(windowStateTestModeKey) private var mode: String
    let shown: Shown
    var body: some View {
        shown.text = mode
        shown.renders += 1
        shown.binding = $mode
        return Text(mode)
    }
}

private final class WindowPrefMessages: NSObject, WKScriptMessageHandler {
    var received: [[String: Any]] = []
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if let body = message.body as? [String: Any] { received.append(body) }
    }
}

/// Editor pages in real web views that share one website data store, so one localStorage.
@MainActor private final class EditorPagesFixture {
    private let contract: BridgeContract
    private let mvKit: String
    private var keep: [WKWebView] = []
    private let isolatedWebsiteData = WKWebsiteDataStore.nonPersistent()

    init(editorDirectory editor: String) {
        contract = try! BridgeContract(contentsOf: URL(fileURLWithPath: editor + "/js/bridge-contract.json"))
        mvKit = (try! String(contentsOfFile: editor + "/js/mv-kit.js", encoding: .utf8)).replacingOccurrences(of: "</", with: "<\\/")
    }

    func page(own: [String: String]) -> (WKWebView, WindowPrefMessages) {
        let messages = WindowPrefMessages()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = isolatedWebsiteData
        config.userContentController.add(messages, name: "bridge")
        // The page sends through mvBridge (mv-kit.js) with the contract the app gives it, as the editor does (AR-28).
        config.userContentController.addUserScript(contract.userScript)
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 100, height: 100), configuration: config)
        web.loadHTMLString("<html><head><script>\(mvKit)</script><script>\(EditorWindowPrefs.script(values: own))</script></head><body>x</body></html>",
                           baseURL: URL(string: "https://markview.test/"))
        let deadline = Date().addingTimeInterval(10)
        while web.isLoading && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        keep.append(web)
        return (web, messages)
    }

    func run(_ web: WKWebView, _ js: String) -> String {
        var result = "no answer"
        var done = false
        web.evaluateJavaScript(js) { value, error in
            result = (value as? String) ?? error.map { "ERR \($0)" } ?? "nil"
            done = true
        }
        let deadline = Date().addingTimeInterval(5)
        while !done && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return result
    }
}

extension EditorHostTests {
    @MainActor func testWindowStateIsolation() throws {
        let editorDirectory = try XCTUnwrap(Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Editor"))
            .deletingLastPathComponent().path

        checkTwoWindows()
        checkRestoredSession()
        checkEditorPageChoices()
        checkExcludedFoldersPerProject()
        checkHostedWindows()
        checkEditorPagesShareStorage(editorDirectory: editorDirectory)
    }
}

private extension EditorHostTests {
    /// Two windows (WindowUIState belongs to the main actor, as the views that read it do)
    @MainActor func checkTwoWindows() {
        let (defaults, cleanup) = freshDefaults()
        defer { cleanup() }
        let a = WindowUIState(defaults: defaults), b = WindowUIState(defaults: defaults)
        expectTrue(a.value(windowStateTestModeKey) == "Project", "a value nobody set is the fallback")
        expectTrue(b.value(windowStateTestModeKey) == "Project", "the second window starts the same")

        a.set("Documents", for: windowStateTestModeKey)
        expectTrue(a.value(windowStateTestModeKey) == "Documents", "the window that changed a value shows it")
        expectTrue(b.value(windowStateTestModeKey) == "Project", "another window that already shows it stays on its own value")

        b.set(false, for: infoKey)
        expectTrue(a.value(infoKey), "a flag set in one window leaves the other expanded, even one it shows only now")

        checkRedrawsStayInWindow(a, b, defaults: defaults)
    }

    @MainActor func checkRedrawsStayInWindow(_ a: WindowUIState, _ b: WindowUIState, defaults: UserDefaults) {
        var changes = 0
        let watcher = b.objectWillChange.sink { changes += 1 }
        a.set("Project", for: windowStateTestModeKey)
        expectTrue(changes == 0, "a change in one window does not redraw another window")
        b.set(350.0, for: Setting.uiStudioInspectorWidth)
        expectTrue(changes == 1, "a change in the window redraws that window")
        b.set(350.0, for: Setting.uiStudioInspectorWidth)
        expectTrue(changes == 1, "setting the same value again redraws nothing")
        b.set(360.0, for: Setting.leftPanelWidth, publishing: false)
        expectTrue(changes == 1, "a divider position kept by an AppKit view redraws nothing")
        watcher.cancel()

        let later = WindowUIState(defaults: defaults)
        expectTrue(later.value(modeKeyX) == "Project", "a window opened later starts from the last value anywhere")
        expectTrue(later.value(Setting.leftPanelWidth) == 360.0, "the seed of a quiet value is kept too")
        a.set("Documents", for: windowStateTestModeKey)
        expectTrue(later.value(modeKeyX) == "Project", "and from then on follows nobody")
    }

    @MainActor func checkRestoredSession() {
        let (defaults, cleanup) = freshDefaults()
        let (emptyDefaults, emptyCleanup) = freshDefaults()
        defer { cleanup(); emptyCleanup() }
        let a = WindowUIState(defaults: defaults)
        a.set("Documents", for: windowStateTestModeKey)
        a.set(412.0, for: Setting.uiStudioInspectorWidth)
        a.set(false, for: infoKey)
        a.set(4, for: countKey)
        let data = try! JSONEncoder().encode(a.saved)
        let decoded = try! JSONDecoder().decode([String: WindowUIValue].self, from: data)
        expectTrue(decoded == a.saved, "the values survive the session file")

        let restored = WindowUIState(defaults: emptyDefaults)
        restored.restore(decoded)
        expectTrue(restored.value(windowStateTestModeKey) == "Documents" &&
              restored.value(Setting.uiStudioInspectorWidth) == 412.0 &&
              !restored.value(infoKey) && restored.value(countKey) == 4,
              "a restored window has its own values, not the starting ones")

        let old = WindowUIState(defaults: emptyDefaults)
        old.restore(nil)
        expectTrue(old.saved.isEmpty && old.value(windowStateTestModeKey) == "Project", "a session saved before interface state has none")

        let wrongType = WindowUIState(defaults: emptyDefaults)
        wrongType.restore(["n": .string("not a number")])
        expectTrue(wrongType.value(countKey7) == 7, "a restored value of the wrong type falls back")
        expectTrue(wrongType.existing(countKey7) == 7 && wrongType.existing(countAsText) == nil, "the fallback replaces it, and existing() reads only the stored type")
    }

    /// The editor page's own choices
    @MainActor func checkEditorPageChoices() {
        let keys = EditorWindowPrefs.keys
        expectTrue(keys.contains("markview-font-size") && keys.contains("markview-xray-details-width") && keys.contains("markview-code-notes-width")
              && keys.contains("markview-xray-details-hidden"), "the text size, the panel widths and the X-Ray details are the window's")
        expectTrue(!keys.contains { $0.hasPrefix("mvMap:") }, "a map's view of a document is not the window's")
        expectTrue(EditorWindowPrefs.accepts(key: "markview-font-size", value: "13"), "the page may save its text size")
        expectTrue(!EditorWindowPrefs.accepts(key: "markview-other", value: "1"), "a key the window does not keep is refused")
        expectTrue(!EditorWindowPrefs.accepts(key: "markview-font-size", value: String(repeating: "9", count: 33)), "a long value is refused")
        expectTrue(Setting.editorPref("markview-font-size").name == "editor.markview-font-size", "the window files the value under its own name")

        let script = EditorWindowPrefs.script(values: ["markview-font-size": "16", "markview-other": "1", "markview-code-notes-width": "</script>"])
        expectTrue(script.contains("\"markview-font-size\":\"16\""), "the window's text size starts the page")
        expectTrue(!script.contains("markview-other\":"), "a value for a key the window does not keep is not passed to the page")
        expectTrue(!script.contains("</script>"), "nothing in the script can end the script element")
    }

    /// Excluded folders belong to the project
    @MainActor func checkExcludedFoldersPerProject() {
        let (defaults, cleanup) = freshDefaults()
        defer { cleanup() }
        let one = URL(fileURLWithPath: "/work/one/app"), two = URL(fileURLWithPath: "/work/two/app")
        expectTrue(ExcludedFolders.key(for: one).name != ExcludedFolders.key(for: two).name, "two projects with the same folder name have different keys")
        expectTrue(ExcludedFolders.load(for: one, defaults: defaults).isEmpty, "a project with nothing excluded has none")
        ExcludedFolders.save(["build", "node_modules"], for: one, defaults: defaults)
        expectTrue(ExcludedFolders.load(for: one, defaults: defaults) == ["build", "node_modules"], "a project's list comes back")
        expectTrue(ExcludedFolders.load(for: two, defaults: defaults).isEmpty, "another project of the same folder name does not get it")

        checkExcludedFoldersSavedByName(defaults: defaults)
    }

    /// A list saved under the folder's name by an earlier version.
    @MainActor func checkExcludedFoldersSavedByName(defaults: UserDefaults) {
        let settings = Settings(defaults)
        settings.set(["dist"], for: Setting.excludedFoldersByName("legacy"))
        let legacy = URL(fileURLWithPath: "/work/legacy")
        expectTrue(ExcludedFolders.load(for: legacy, defaults: defaults) == ["dist"], "a list saved under the folder's name is not lost")
        ExcludedFolders.save(["dist", "out"], for: legacy, defaults: defaults)
        expectTrue(settings.stored(Setting.excludedFoldersByName("legacy")) == ["dist"], "and the project's own changes do not touch the old entry")
        expectTrue(ExcludedFolders.load(for: legacy, defaults: defaults) == ["dist", "out"], "the project then keeps its own list")
    }

    @MainActor func hostModeView(_ state: WindowUIState, _ shown: Shown) -> NSWindow {
        let hosting = NSHostingView(rootView: ModeView(shown: shown).environmentObject(state))
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 200, height: 40), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        return window
    }

    @MainActor func settleHostedWindows() { RunLoop.main.run(until: Date().addingTimeInterval(0.3)) }

    /// Two hosted windows (@WindowStorage)
    @MainActor func checkHostedWindows() {
        _ = NSApplication.shared
        let (defaults, cleanup) = freshDefaults()
        defer { cleanup() }
        let stateA = WindowUIState(defaults: defaults), stateB = WindowUIState(defaults: defaults)
        let shownA = Shown(), shownB = Shown()
        let windows = [hostModeView(stateA, shownA), hostModeView(stateB, shownB)]
        settleHostedWindows()
        expectTrue(shownA.text == "Project" && shownB.text == "Project", "both hosted windows start on the same mode")

        let rendersB = shownB.renders
        shownA.binding?.wrappedValue = "Documents"
        settleHostedWindows()
        expectTrue(shownA.text == "Documents", "the window where the person changed the mode shows it")
        expectTrue(shownB.text == "Project", "the other window stays on its own mode")
        expectTrue(shownB.renders == rendersB, "and is not even redrawn")

        shownB.binding?.wrappedValue = "Project"
        shownB.binding?.wrappedValue = "Documents"
        settleHostedWindows()
        shownA.binding?.wrappedValue = "Project"
        settleHostedWindows()
        expectTrue(shownA.text == "Project" && shownB.text == "Documents", "each window goes its own way")
        expectTrue(stateA.saved["search.panelMode"] == .string("Project") && stateB.saved["search.panelMode"] == .string("Documents"),
              "and each saves its own value with its session")
        windows.forEach { $0.close() }
    }

    /// The editor page, in two real web views that share one localStorage
    @MainActor func checkEditorPagesShareStorage(editorDirectory: String) {
        _ = NSApplication.shared
        let pages = EditorPagesFixture(editorDirectory: editorDirectory)
        let size = "String(localStorage.getItem('markview-font-size'))"

        let (a, messagesA) = pages.page(own: ["markview-font-size": "16"])
        expectTrue(pages.run(a, "localStorage.clear(); 'cleared'") == "cleared", "the page's own localStorage still works")
        let (b, messagesB) = pages.page(own: [:])
        expectTrue(pages.run(a, size) == "16", "a page starts with its window's own text size")
        expectTrue(pages.run(b, size) == "null", "a window with none starts from the shared store (empty here)")

        expectTrue(pages.run(a, "localStorage.setItem('markview-font-size', 18); \(size)") == "18", "a save in the page is read back by the page")
        expectTrue(messagesA.received.count == 1 && messagesA.received[0]["type"] as? String == "editorWindowPref" &&
              (messagesA.received[0]["payload"] as? [String: Any])?["key"] as? String == "markview-font-size" &&
              (messagesA.received[0]["payload"] as? [String: Any])?["value"] as? String == "18",
              "and reported to the app with its key and value")
        expectTrue(pages.run(b, size) == "null", "the other window's page does not see it")
        expectTrue(messagesB.received.isEmpty, "and heard nothing")

        expectTrue(pages.run(b, "localStorage.setItem('other-key', 'x'); String(localStorage.getItem('other-key'))") == "x", "any other key is the shared localStorage as before")
        expectTrue(messagesB.received.isEmpty, "and is not reported")

        let (c, _) = pages.page(own: [:])
        expectTrue(pages.run(c, size) == "18", "a window opened later starts from the last choice anywhere")
        expectTrue(pages.run(a, "localStorage.setItem('markview-code-notes-width', 300); String(localStorage.getItem('markview-code-notes-width'))") == "300",
              "the panel widths go the same way")
        expectTrue(pages.run(c, "String(localStorage.getItem('markview-code-notes-width'))") == "300", "a page that has not read a width yet starts from the shared one")
    }
}
