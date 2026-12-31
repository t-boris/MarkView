"""The rules about the editor pages and their web views, the settings, the tabs and unchecked Sendable."""

from harness import app_swift, check, fresh, project, run, says, write


def bridge_no_bypass():
    """bridge-no-bypass"""
    root = fresh()
    write(root, "MarkView/Resources/Editor/js/mv-kit.js", "webkit.messageHandlers[name].postMessage(message);\n")
    write(root, "MarkView/Resources/Editor/js/markview-ui-studio-core.js", "var handlers = window.webkit.messageHandlers;\n")
    write(root, "MarkView/Resources/Editor/js/markview-note.js", "// talks to webkit.messageHandlers.bridge only in this comment\nmvBridge.send('ready', {}, 'bridge');\n")
    code, out = run(root)
    check(code == 0 and "bridge-no-bypass" in out, "the one sender, the other host and a comment do not count as a bypass")
    write(root, "MarkView/Resources/Editor/js/markview-bad.js", "ok();\nwindow.webkit.messageHandlers.bridge.postMessage({ type: 'x' });\n")
    write(root, "MarkView/Models/Workspace/EditorWindowPrefs.swift", "let s = \"window.webkit.messageHandlers.bridge.postMessage({})\"\n")
    write(root, "MarkView/Bridge/WebViewBridge.swift", "switch type {\n    case \"ready\":\n        break\n// case \"ignored\":\n}\n")
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 1 and says(out, "[bridge-no-bypass] MarkView/Resources/Editor/js/markview-bad.js:2", "[bridge-no-bypass] MarkView/Models/Workspace/EditorWindowPrefs.swift:1", "[bridge-no-bypass] MarkView/Bridge/WebViewBridge.swift:2") and out.count("[bridge-no-bypass]") == 3,
          "a direct messageHandlers call in a page script or in EditorWindowPrefs, and a string case in WebViewBridge, fail with file and line"
    )

def no_private_escape():
    """no-private-escape"""
    root = fresh()
    write(root, "MarkView/Resources/Editor/js/mv-kit.js", "var table = { '&': '&amp;' };\n")
    write(root, "MarkView/Resources/Editor/js/markview-iframe.js", "// mvkit-exempt: runs in a document without mv-kit.js\nfunction e(s) {\n    return s.replace(/&/g, '&amp;');\n}\n")
    code, out = run(root)
    check(code == 0, "mv-kit.js and a line with an exemption note above it are not private escaping")
    write(root, "MarkView/Resources/Editor/js/markview-bad.js", "ok();\nfunction esc(s) { return s.replace(/&/g, '&amp;'); }\n")
    code, out = run(root)
    check(code == 1 and "[no-private-escape] MarkView/Resources/Editor/js/markview-bad.js:2" in out and out.count("[no-private-escape]") == 1,
          "a private HTML escape in a page script fails with file and line"
    )

def js_interpolation():
    """js-interpolation"""
    root = fresh()
    write(root, "MarkView/Views/Workspace/GoodPage.swift", (
        "func ok(_ web: WKWebView, _ value: String) {\n"
        "    web.evaluateJavaScript(\"window.reset()\")\n"
        "    if let script = JS.call(\"window.f\", args: [\"a\\(value)\"]) { web.evaluateJavaScript(script) }\n"
        "    web.evaluateJavaScript(JS.call(\"window.g\") ?? \"\")\n"
        "    web.callAsyncJavaScript(\"return x\", arguments: [\"x\": value], in: nil, contentWorld: .page) { _ in }\n"
        "    // web.evaluateJavaScript(\"window.f(\\(value))\") is only a comment\n"
        "    web.evaluateJavaScript(Self.probe)\n"
        "    web.evaluateJavaScript(constant)\n"
        "}\n"
        "let constant = \"window.k()\"\n"
        "static let probe = #\"\"\"\n(function () { var n = \\#(3); })()\n\"\"\"#\n"
    ))
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 0 and "js-interpolation" in out, "constant scripts, JS.call with interpolated Swift arguments, arguments: and a raw-string constant pass js-interpolation")
    write(root, "MarkView/Views/Workspace/BadPage.swift", (
        "func bad(_ web: WKWebView, _ value: String) {\n"
        "    web.evaluateJavaScript(\"window.f(\\(value))\")\n"
        "    let script = \"window.g('\\(value)')\"\n"
        "    web.evaluateJavaScript(script)\n"
        "    web.evaluateJavaScript(Self.build(value))\n"
        "    web.evaluateJavaScript(\"\"\"\n"
        "        window.k(\\(value))\n"
        "        \"\"\")\n"
        "    web.callAsyncJavaScript(\"return \\(value)\", arguments: [:], in: nil, contentWorld: .page) { _ in }\n"
        "    let built = Self.build(value)\n"
        "    web.evaluateJavaScript(built)\n"
        "}\n"
        "static func build(_ v: String) -> String { \"window.h(\\(v))\" }\n"
    ))
    project(root, app_swift(root))
    code, out = run(root)
    reported = {line.split(" ")[3] for line in out.splitlines() if line.startswith("  [js-interpolation]")}
    check(code == 1 and reported == {f"MarkView/Views/Workspace/BadPage.swift:{n}:" for n in (2, 4, 5, 6, 9, 11)},
          "a script built by interpolation fails js-interpolation: directly, through a variable, through a helper function, as a multi-line literal, and in callAsyncJavaScript"
    )
    check("GoodPage.swift" not in out, "the good page is not reported")

def webview_configuration():
    """webview-configuration"""
    root = fresh()
    write(root, "MarkView/Views/Workspace/GoodHost.swift", (
        "func make() -> WKWebView {\n"
        "    // WKWebViewConfiguration() is only named in a comment, as is WKWebView(frame: .zero)\n"
        "    let configuration = WebHost.makeConfiguration(handlers: [.message(\"bridge\", handler)])\n"
        "    let view = WebHost.makeWebView(configuration: configuration)\n"
        "    var views: [WKWebView] = []\n"
        "    let none = [WKWebView]()\n"
        "    let browser = BrowserWebView(frame: .zero, configuration: configuration) // WKWebView(frame: .zero) in a trailing comment\n"
        "    WebHost.markInspectable(browser)\n"
        "    return view\n"
        "}\n"
    ))
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 0 and "webview-configuration" in out, "WebHost calls, a subclass, a type annotation and comments pass webview-configuration")
    write(root, "MarkView/Views/Workspace/BadHost.swift", (
        "func make() {\n"
        "    let configuration = WKWebViewConfiguration()\n"
        "    let view = WKWebView(frame: .zero, configuration: configuration)\n"
        "    let other = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())\n"
        "}\n"
    ))
    project(root, app_swift(root))
    code, out = run(root)
    reported = {line.split(" ")[3] for line in out.splitlines() if line.startswith("  [webview-configuration]")}
    check(code == 1 and reported == {f"MarkView/Views/Workspace/BadHost.swift:{n}:" for n in (2, 3, 4)},
          "a configuration or a web view made directly fails webview-configuration with file and line"
    )
    check("GoodHost.swift" not in out, "the good host is not reported")

def operation_text():
    """operation-text"""
    root = fresh()
    write(root, "MarkView/Models/AI/GoodCall.swift", (
        "func ask() async throws {\n"
        "    // AssistantOperation(rawValue: name) is only named in a comment\n"
        "    _ = try await AIOperation<CLICompletion.Request, String>.text(.critic).execute(request)\n"
        "    let id = AssistantOperation.critic.rawValue\n"
        "}\n"
    ))
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 0 and "operation-text" in out, "a call named by a case of the list passes operation-text")
    write(root, "MarkView/Models/AI/BadCall.swift", (
        "func ask(_ name: String) async throws {\n"
        "    let operation = AssistantOperation(rawValue: name) ?? .critic\n"
        "    _ = try await AIOperation<CLICompletion.Request, String>.text(AssistantOperation( rawValue : name)!).execute(request)\n"
        "}\n"
    ))
    project(root, app_swift(root))
    code, out = run(root)
    reported = {line.split(" ")[3] for line in out.splitlines() if line.startswith("  [operation-text]")}
    check(code == 1 and reported == {f"MarkView/Models/AI/BadCall.swift:{n}:" for n in (2, 3)},
          "an operation made from a text fails operation-text with file and line")
    check("GoodCall.swift" not in out, "the good call is not reported")

def settings_pass(root):
    """settings-literal and settings-observer: what passes"""
    write(root, "MarkView/Views/Workspace/GoodSettings.swift", (
        "struct Good {\n"
        "    @AppStorage(Setting.fontScalePercent) private var percent: Int\n"
        "    @WindowStorage(Setting.qaInspectorWidth) private var width: Double\n"
        "    private let defaults: UserDefaults\n"
        "    init(defaults: UserDefaults = .standard) { self.defaults = defaults; _flag = AppStorage(Setting.gitHubEnabled) }\n"
        "    func f() {\n"
        "        let value = Settings(defaults).value(Setting.autoAnalyze)\n"
        "        Settings.standard.set(value, for: Setting.autoAnalyze)\n"
        "        layer.add(animation, forKey: \"sway\")\n"
        "        view.setValue(false, forKey: \"drawsBackground\")\n"
        "        pending.removeValue(forKey: \"id\")\n"
        "        // UserDefaults.standard.set(1, forKey: \"k\") and didChangeNotification are only named in a comment\n"
        "        let observer = SettingsObserver([Setting.gitHubEnabled.erased]) { }\n"
        "    }\n"
        "}\n"
    ))
    write(root, "Packages/MarkViewCore/Tests/MarkViewCoreTests/SettingsTests.swift", "let d = UserDefaults(suiteName: \"t\")!\nd.set(1, forKey: \"x\")\n")
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 0 and says(out, "settings-literal", "settings-observer"),
          "registry keys, Settings, SettingsObserver, an injected UserDefaults, other forKey: calls, comments, Settings.swift itself and package tests pass the settings rules"
    )

def settings_fail(root):
    """settings-literal and settings-observer: what fails, in the tree that passed"""
    write(root, "MarkView/Views/Workspace/BadSettings.swift", (
        "struct Bad {\n"
        "    @AppStorage(\"legacy.key\") private var a = 1\n"
        "    @WindowStorage(\"window.key\") private var b = 2.0\n"
        "    init() { _c = AppStorage(wrappedValue: true, \"dynamic.key\") }\n"
        "    func f(_ defaults: UserDefaults) {\n"
        "        UserDefaults.standard.set(1, forKey: \"k\")\n"
        "        let v = defaults.string(forKey: key)\n"
        "        let w = UserDefaults(suiteName: \"s\")\n"
        "    }\n"
        "    var body: some View {\n"
        "        Text(\"x\").onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in }\n"
        "    }\n"
        "}\n"
    ))
    write(root, "Packages/MarkViewCore/Sources/MarkViewCore/Elsewhere.swift", "func g(_ ud: UserDefaults) { _ = ud.object(forKey: \"x\") }\nlet n = UserDefaults.didChangeNotification\n")
    project(root, app_swift(root))
    code, out = run(root)
    literal = {line.split(" ")[3] for line in out.splitlines() if line.startswith("  [settings-literal]")}
    observer = {line.split(" ")[3] for line in out.splitlines() if line.startswith("  [settings-observer]")}
    check(code == 1 and literal == {f"MarkView/Views/Workspace/BadSettings.swift:{n}:" for n in (2, 3, 4, 6, 7, 8)} | {"Packages/MarkViewCore/Sources/MarkViewCore/Elsewhere.swift:1:"},
          "a string-literal @AppStorage or @WindowStorage key, and a direct UserDefaults call, fail settings-literal with file and line"
    )
    check(observer == {"MarkView/Views/Workspace/BadSettings.swift:11:", "Packages/MarkViewCore/Sources/MarkViewCore/Elsewhere.swift:2:"},
          "an observer of every UserDefaults write fails settings-observer with file and line"
    )
    check("GoodSettings.swift" not in out and "MarkViewCore/Settings.swift" not in out, "the good file and the settings store itself are not reported")

def settings_rules():
    """settings-literal and settings-observer"""
    root = fresh()
    settings_pass(root)
    settings_fail(root)

def tabs_direct():
    """tabs-direct"""
    root = fresh()
    write(root, "MarkView/Views/Workspace/Reader.swift", "struct Reader {\n    // workspaceManager.activeTab in a comment does not count\n    @EnvironmentObject var tabs: TabsController\n    var url: URL? { tabs.activeTab?.url }\n    var tree: FileNode? { workspaceManager.tabs.activeTab == nil ? nil : workspaceManager.rootNode }\n}\n")
    write(root, "MarkView/Models/Workspace/WorkspaceManager.swift", "final class WorkspaceManager {\n    func start() {\n        objectWillChange.send()\n        // tabs.objectWillChange in a comment does not count\n        tabs.events.sink { _ in }\n    }\n}\n")
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 0 and "tabs-direct" in out, "views that observe the tabs, a manual objectWillChange and a comment do not break tabs-direct")
    write(root, "MarkView/Views/Workspace/Bad.swift", "struct Bad {\n    var count: Int { workspaceManager.openTabs.count }\n    var index: Int { manager.activeTabIndex }\n    var text: String? { wm?.lastSaveError }\n}\n")
    write(root, "MarkView/Models/Workspace/WorkspaceManager.swift", "final class WorkspaceManager {\n    init() {\n        tabs.objectWillChange\n            .sink { [weak self] _ in self?.objectWillChange.send() }\n        gitClient.objectWillChange.sink { _ in }\n    }\n}\n")
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 1 and says(out, "[tabs-direct] MarkView/Views/Workspace/Bad.swift:2", "[tabs-direct] MarkView/Views/Workspace/Bad.swift:3", "[tabs-direct] MarkView/Views/Workspace/Bad.swift:4", "[tabs-direct] MarkView/Models/Workspace/WorkspaceManager.swift:3", "[tabs-direct] MarkView/Models/Workspace/WorkspaceManager.swift:5")
          and out.count("[tabs-direct]") == 5,
          "a view that reads the tabs through the manager and a manager that forwards a part's changes fail with file and line"
    )

def unchecked_sendable():
    """unchecked-sendable (AR-43)"""
    root = fresh()
    write(root, "MarkView/Models/QA/GoodBoxes.swift", (
        "// unchecked Sendable: in a whole-line comment only, as is nonisolated(unsafe)\n"
        "/// A doc comment may say @unchecked Sendable without being a site.\n"
        "// unchecked Sendable: `lock` guards every field.\n"
        "final class Above: @unchecked Sendable {}\n"
        "final class Same: @unchecked Sendable {} // unchecked Sendable: only `queue` touches it\n"
        "enum Registry {\n"
        "    // unchecked Sendable: every access is inside `lock.withLock`.\n"
        "    nonisolated(unsafe) private static var running: [Int: Int] = [:]\n"
        "    private nonisolated(unsafe) var other = 0 // unchecked Sendable: main actor only\n"
        "}\n"
        "final class Checked: Sendable {}\n"
        "let note = \"@unchecked Sendable in a string\" // @unchecked Sendable in a trailing comment\n"
    ))
    write(root, "Packages/MarkViewCore/Sources/MarkViewCore/GoodBox.swift", (
        "// unchecked Sendable: `lock` guards every field.\n"
        "public final class Box: @unchecked Sendable {}\n"
    ))
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 0 and "unchecked-sendable" in out, "a justified escape hatch (same line or previous line), a checked Sendable and comments pass unchecked-sendable")
    write(root, "MarkView/Models/QA/BadBoxes.swift", (
        "final class NoComment: @unchecked Sendable {}\n"
        "// unchecked Sendable: this comment belongs to the line below, not to the one after it\n"
        "let unrelated = 1\n"
        "final class TwoAway: @unchecked Sendable {}\n"
        "// unchecked Sendable:\n"
        "final class EmptyReason: @unchecked Sendable {}\n"
        "// guarded by a lock\n"
        "final class WrongMarker: @unchecked Sendable {}\n"
        "enum Statics {\n"
        "    nonisolated(unsafe) static var counter = 0\n"
        "    nonisolated (unsafe) static var spaced = 0\n"
        "}\n"
    ))
    write(root, "Packages/MarkViewCore/Sources/MarkViewCore/BadBox.swift", "public final class Box2: @unchecked Sendable {}\n")
    project(root, app_swift(root))
    code, out = run(root)
    reported = {line.split(" ")[3] for line in out.splitlines() if line.startswith("  [unchecked-sendable]")}
    check(code == 1 and reported == {f"MarkView/Models/QA/BadBoxes.swift:{n}:" for n in (1, 4, 6, 8, 10, 11)}
          | {"Packages/MarkViewCore/Sources/MarkViewCore/BadBox.swift:1:"},
          "an @unchecked Sendable or nonisolated(unsafe) with no `// unchecked Sendable: <reason>` on the same or the previous line fails unchecked-sendable with file and line"
    )
    check("GoodBoxes.swift" not in out and "GoodBox.swift" not in out, "the justified file is not reported")
