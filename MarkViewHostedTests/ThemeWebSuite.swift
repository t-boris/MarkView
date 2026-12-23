import MarkViewCore
import XCTest
@testable import MarkView

/// The pages and themes of one run of the web-theme test, and the checks made of them.
@MainActor final class ThemeWebSuite {
    let context: ThemeWebContext
    let userThemesFolder = FileManager.default.temporaryDirectory.appendingPathComponent("theme-web-tests-themes-\(UUID().uuidString)", isDirectory: true)
    let looks = ThemeWebLook.shipped + ThemeWebLook.user
    var presets: [ThemeWebLook] { looks.filter { !$0.classic } }
    private let sentCatalog: ThemeCatalog
    private var sentCache: [String: Sent] = [:]

    /// The three forms a window gives the web: the arguments of the page's theme function, the attributes written into the page
    /// text, and the script injected into a page loaded from a file. All of them are produced by WindowTheme from the theme's data.
    struct Sent { let arguments: WebThemeArguments; let payload: String; let attributes: String; let firstPaint: String }

    init(context: ThemeWebContext) {
        self.context = context
        // Two theme files of the kind a person writes: native colours only, so every web token of them is derived.
        let folder = userThemesFolder   // a local: `self` cannot be captured before `sentCatalog` is set
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        context.registerScratch(folder)
        func writeUserTheme(_ id: String, name: String, bg: String, panel: String, text: String, accent: String) {
            let json = ##"{"schema":1,"id":"\##(id)","name":"\##(name)","native":{"bg":"\##(bg)","bgSidebar":"\##(panel)","text":"\##(text)","accent":"\##(accent)"}}"##
            try? Data(json.utf8).write(to: folder.appendingPathComponent("\(id).json"))
        }
        writeUserTheme("ocean", name: "Ocean", bg: "#0B1620", panel: "#101F2C", text: "#E6EEF5", accent: "#4FC3F7")
        writeUserTheme("sand", name: "Sand", bg: "#FBF6EC", panel: "#F0E8D8", text: "#2B2A28", accent: "#9A4F1B")
        sentCatalog = MainActor.assumeIsolated { ThemeCatalog(userFolder: folder) }
    }

    func check(_ ok: Bool, _ message: String, _ detail: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
        if !ok { XCTFail("\(message): \(String(detail().prefix(1200)))", file: file, line: line) }
    }

    func sentFor(_ id: String, accent: String? = nil) -> Sent {
        let key = id + "|" + (accent ?? "")
        if let cached = sentCache[key] { return cached }
        let made: Sent = MainActor.assumeIsolated {
            let name = "theme-web-tests-\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: name)!
            defer { defaults.removePersistentDomain(forName: name) }
            let theme = AppTheme(id)
            let accents: [AppTheme: ThemeColor] = accent.flatMap { ThemeColor(hex: $0) }.map { [theme: $0] } ?? [:]
            let window = WindowTheme(settings: WindowThemeSettings(theme: theme, accents: accents), store: ThemeSettingsStore(defaults: defaults), catalog: sentCatalog)
            return Sent(arguments: window.webArguments, payload: window.webArguments.payload, attributes: window.htmlAttributes, firstPaint: window.firstPaintScript)
        }
        sentCache[key] = made
        return made
    }
    /// The script a host sends to a page to set the theme: the same `JS.call` the hosts use.
    func themeCall(_ function: String, _ sent: Sent) -> String { JS.call(function, args: sent.arguments.list) ?? "throw new Error('theme not encodable')" }
    /// The theme data of an appearance as the page receives it (the JSON after the first two arguments).
    func definitionObject(_ id: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(sentFor(id).payload.utf8)) as? [String: Any]) ?? [:]
    }
    /// Hands every appearance's data to a page, as repeated theme changes would have.
    func defineAll(_ page: ThemeWebPage) {
        _ = page.js("defs.forEach(function (d) { MarkViewThemes.define(d); }); return 'ok';", ["defs": looks.map { definitionObject($0.id) }])
    }
}
