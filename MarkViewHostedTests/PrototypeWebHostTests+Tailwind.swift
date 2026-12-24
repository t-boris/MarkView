import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

final class TailwindPageLoad: NSObject, WKNavigationDelegate {
    var finished = false
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { finished = true }
}

/// A folder of files that a test serves through the prototype scheme.
struct PrototypeTestSite {
    let url: URL

    func write(_ path: String, _ text: String) {
        let file = url.appendingPathComponent(path)
        try! FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! text.write(to: file, atomically: true, encoding: .utf8)
    }
}

/// A WebKit view on a test site that reads computed styles from the loaded page.
@MainActor final class TailwindPageDriver {
    let page = TailwindPageLoad()
    private let view: WKWebView

    init(site: URL) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(PrototypeSchemeHandler(root: site), forURLScheme: PrototypeSchemeHandler.scheme)
        view = WKWebView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700), configuration: configuration)
        view.navigationDelegate = page
    }

    func close() { view.stopLoading(); view.navigationDelegate = nil }

    func spin(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
    func js(_ source: String) -> Any? {
        var result: Any?, done = false
        view.callAsyncJavaScript(source, arguments: [:], in: nil, in: .page) { outcome in
            if case .success(let value) = outcome { result = value } else if case .failure(let error) = outcome { result = "ERROR \(error)" }
            done = true
        }
        let deadline = Date().addingTimeInterval(30)
        while !done && Date() < deadline { spin(0.05) }
        return result
    }
    func style(_ id: String, _ property: String) -> String { js("return getComputedStyle(document.getElementById('\(id)')).\(property)") as? String ?? "?" }
    func open() {
        page.finished = false
        view.load(URLRequest(url: PrototypeSchemeHandler.address(of: "index.html")!))
        let deadline = Date().addingTimeInterval(15)
        while !page.finished && Date() < deadline { spin(0.05) }
        spin(1.5)
    }
}

extension EditorHostTests {
    @MainActor func testPrototypeTailwindRendering() throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("mvtailwind-render-\(UUID().uuidString)")
        let site = work.appendingPathComponent("site")
        defer { try? fm.removeItem(at: work) }
        let files = PrototypeTestSite(url: site)
        writeTailwindStyles(into: files)
        writeTailwindPage(into: files)

        _ = NSApplication.shared
        let driver = TailwindPageDriver(site: site)
        defer { driver.close() }
        checkUtilitiesWithoutTailwind(driver)
        try addTailwind(to: site)
        checkThemeUtilities(driver)
        checkRemainingUtilities(driver)
    }

    private func writeTailwindStyles(into site: PrototypeTestSite) {
        site.write("original/app/globals.css", """
        @import "tailwindcss";
        @import "./base.css";
        @source '../ui/**/*.tsx';
        @theme {
          --color-canvas: #fff8f4;
          --color-ink: #17202b;
          --color-coral: #d0345a;
          --spacing-sp3: 12px;
          --spacing-sp5: 20px;
          --spacing-sp10: 40px;
        }
        @utility tabular-nums { font-variant-numeric: tabular-nums; }
        """)
        site.write("original/app/base.css", "button { cursor: pointer; }")
        site.write("styles.css", "#app { padding: 1px; }")
    }

    private func writeTailwindPage(into site: PrototypeTestSite) {
        site.write("index.html", """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <title>Tailwind render check</title>
        <link rel="stylesheet" href="original/app/base.css">
        <link rel="stylesheet" href="styles.css">
        </head>
        <body>
        <div id="app">
          <main id="probe" class="flex items-center gap-sp3 mt-sp10 rounded-lg bg-canvas text-ink p-sp5 tabular-nums">Hello</main>
          <span id="late">later</span>
        </div>
        <script>
        window.__errors = [];
        window.addEventListener('error', function (e) { window.__errors.push(String(e.message)); });
        setTimeout(function () { document.getElementById('late').className = 'mt-sp3 bg-coral block'; }, 400);
        </script>
        </body>
        </html>
        """)
    }

    @MainActor private func checkUtilitiesWithoutTailwind(_ driver: TailwindPageDriver) {
        // Without Tailwind the utility classes have no rule: the control that shows the check can fail.
        driver.open()
        checkTailwind(driver.page.finished, "the page loads")
        checkTailwind(driver.style("probe", "display") == "block" && driver.style("probe", "marginTop") == "0px", "before: the classes have no rule (display \(driver.style("probe", "display")), margin-top \(driver.style("probe", "marginTop")))")
    }

    @MainActor private func addTailwind(to site: URL) throws {
        // MarkView adds Tailwind, with the browser build the app ships.
        let vendorURL = try XCTUnwrap(Bundle.main.url(forResource: "tailwind-browser", withExtension: "js", subdirectory: "Editor/vendor/js"))
        let vendor = try Data(contentsOf: vendorURL)
        checkTailwind((try? PrototypeTailwind.ensure(site: site, vendor: { vendor })) == .applied, "ensure adds Tailwind to the site")
    }

    @MainActor private func checkThemeUtilities(_ driver: TailwindPageDriver) {
        driver.open()
        checkTailwind(driver.style("probe", "display") == "flex", "after: flex is a rule (display \(driver.style("probe", "display")))")
        checkTailwind(driver.style("probe", "marginTop") == "40px", "the theme's spacing names work: mt-sp10 is \(driver.style("probe", "marginTop"))")
        checkTailwind(driver.style("probe", "paddingTop") == "20px" && driver.style("probe", "columnGap") == "12px", "padding and gap come from the theme: \(driver.style("probe", "paddingTop")), \(driver.style("probe", "columnGap"))")
        checkTailwind(driver.style("probe", "backgroundColor") == "rgb(255, 248, 244)", "bg-canvas takes the theme's colour: \(driver.style("probe", "backgroundColor"))")
        checkTailwind(driver.style("probe", "color") == "rgb(23, 32, 43)", "text-ink takes the theme's colour: \(driver.style("probe", "color"))")
        checkTailwind(driver.style("probe", "borderTopLeftRadius") != "0px", "rounded-lg rounds the corners: \(driver.style("probe", "borderTopLeftRadius"))")
    }

    @MainActor private func checkRemainingUtilities(_ driver: TailwindPageDriver) {
        checkTailwind(driver.style("probe", "fontVariantNumeric") == "tabular-nums", "an @utility of the source is a rule: \(driver.style("probe", "fontVariantNumeric"))")
        checkTailwind(driver.style("late", "marginTop") == "12px" && driver.style("late", "backgroundColor") == "rgb(208, 52, 90)",
              "a class the page adds later is compiled too: \(driver.style("late", "marginTop")), \(driver.style("late", "backgroundColor"))")
        checkTailwind(driver.style("app", "paddingTop") == "1px", "the prototype's own styles.css still applies")
        checkTailwind((driver.js("return window.__errors.length") as? Int) == 0, "the page raised no error: \(String(describing: driver.js("return window.__errors.join(' | ')")))")
    }

    private func checkTailwind(_ condition: Bool, _ message: String, line: UInt = #line) {
        XCTAssertTrue(condition, message, line: line)
    }
}
