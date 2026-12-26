import XCTest
@testable import MarkView

extension ThemeWebSuite {
    /// The first paint follows the attributes Swift writes into the page text (no setTheme call is needed).
    func checkFirstPaint() {
        for look in [looks[3], looks[5], looks[11]] { checkFirstPaint(of: look) }
    }

    private func checkFirstPaint(of look: ThemeWebLook) {
        let attributes = sentFor(look.id, accent: "#C0FFEE").attributes
        let first = ThemeWebPage(context: context)
        first.load("index.html", rewrite: { $0.replacingOccurrences(of: "data-preset=\"classic-dark\" data-theme=\"dark\"", with: attributes) })
        let painted = first.json("""
        const v = getComputedStyle(document.documentElement);
        return JSON.stringify({ bg: getComputedStyle(document.body).backgroundColor, fill: v.getPropertyValue('--accent-fill').trim(), preset: document.documentElement.getAttribute('data-preset'),
          current: MarkViewThemes.current().id, stateTheme: state.theme });
        """)
        check(near(painted["bg"].flatMap { $0 as? String }.flatMap(parseRGB), look.background) && (painted["fill"] as? String)?.lowercased() == "#c0ffee" && (painted["current"] as? String) == look.id,
              "\(look.id): a page written with the theme attributes paints with them before any script call", "\(painted)")
        check((painted["stateTheme"] as? String) == (look.dark ? "dark" : "light"), "\(look.id): the page's mode follows the attributes", "\(painted)")
        check(first.eval("MarkViewThemes.ids().join()") == look.id, "\(look.id): the page learned only the theme in its attributes", first.eval("MarkViewThemes.ids().join()"))
    }

    /// Two windows: two pages hold different appearances at the same time, and a change in one leaves the other alone.
    func checkTwoWindows() {
        let left = loadEditor(rewrite: { $0.replacingOccurrences(of: "data-preset=\"classic-dark\" data-theme=\"dark\"", with: self.sentFor("paper").attributes) })
        let right = loadEditor(rewrite: { $0.replacingOccurrences(of: "data-preset=\"classic-dark\" data-theme=\"dark\"", with: self.sentFor("midnight", accent: "#FFAA00").attributes) })
        func summary(_ p: ThemeWebPage) -> String { p.js("return document.documentElement.getAttribute('data-preset') + '|' + (document.documentElement.getAttribute('data-accent') || '') + '|' + getComputedStyle(document.body).backgroundColor;") }
        check(summary(left) == "paper||rgb(255, 252, 245)" && summary(right) == "midnight|#FFAA00|rgb(21, 28, 43)", "two pages hold Paper and Midnight at the same time", "\(summary(left)) / \(summary(right))")
        _ = left.js("""
        \(themeCall("window.setTheme", sentFor("darcula", accent: "#33AAFF")));
        void document.documentElement.offsetHeight;
        await new Promise(function (r) { requestAnimationFrame(function () { r(); }); });
        return 'ok';
        """)
        check(summary(left) == "darcula|#33AAFF|rgb(43, 43, 43)" && summary(right) == "midnight|#FFAA00|rgb(21, 28, 43)", "changing one page leaves the other as it was", "\(summary(left)) / \(summary(right))")
    }
}
