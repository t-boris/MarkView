import XCTest
@testable import MarkView

/// Putting an appearance on a page and reading the colours of its elements.
extension ThemeWebSuite {
    /// Sets the appearance through whichever entry point the page has (the old page took 'dark' or 'light').
    func setLook(_ page: ThemeWebPage, _ look: ThemeWebLook, accent: String? = nil) {
        _ = page.js("""
        if (window.MarkViewThemes) \(themeCall("window.setTheme", sentFor(look.id, accent: accent)));
        else { window.setTheme('dark'); window.setTheme(dark ? 'dark' : 'light'); }   // the old page ignored a mode equal to its remembered one
        return 'ok';
        """, ["dark": look.dark])
        themeWebSpin(0.35)
    }
    func samples(_ page: ThemeWebPage) -> [String: [String: String]] {
        let text = page.js(Self.sampleScript)
        if text.hasPrefix("JSERROR") || text == "TIMEOUT" { print("info sampling failed: \(text.prefix(300))") }
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return [:] }
        var out: [String: [String: String]] = [:]
        for (name, value) in object { if let dict = value as? [String: String] { out[name] = dict } }
        return out
    }
    func loadEditor(rewrite: ((String) -> String)? = nil) -> ThemeWebPage {
        let page = ThemeWebPage(context: context)
        page.load("index.html", rewrite: rewrite)
        _ = page.js("window.setContent(text); return 'ok';", ["text": Self.markdown])
        themeWebSpin(1.5)
        return page
    }

    func loadCodeView() -> ThemeWebPage {
        let page = ThemeWebPage(context: context)
        page.load("index.html")
        _ = page.js("window.setCodeContent(text, 'swift', 'Greeter.swift'); return 'ok';", ["text": Self.codeSource])
        themeWebSpin(2.0)
        return page
    }
    func codeSamples(_ page: ThemeWebPage) -> [String: [String: String]] {
        let text = page.js(Self.codeSampleScript)
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return [:] }
        var out: [String: [String: String]] = [:]
        for (name, value) in object { if let dict = value as? [String: String] { out[name] = dict } }
        return out
    }
}
