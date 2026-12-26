import XCTest
@testable import MarkView

extension ThemeWebSuite {
    // The colours of the real elements follow the tokens.
    func colorOf(_ s: [String: [String: String]], _ probe: String, _ prop: String = "color") -> [Double]? {
        s[probe]?[prop].flatMap(parseRGB)
    }
    func near(_ a: [Double]?, _ hex: String, tolerance: Double = 1.5) -> Bool {
        guard let a else { return false }
        let b = rgbFromHex(hex)
        return (0..<3).allSatisfy { abs(a[$0] - b[$0]) <= tolerance }
    }
    /// The colour a text sits on: the first opaque background up the element chain.
    func effectiveBackground(_ page: ThemeWebPage, _ selector: String) -> [Double] {
        let text = page.js("""
        let el = document.querySelector(sel), layers = [];
        while (el) { layers.push(getComputedStyle(el).backgroundColor); el = el.parentElement; }
        return JSON.stringify(layers);
        """, ["sel": selector])
        let layers = ((try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String]) ?? []).compactMap(parseRGB)
        var result: [Double] = [255, 255, 255, 1]
        for layer in layers.reversed() { result = over(layer, result) }
        return result
    }

    func checkPaintedColours(_ page: ThemeWebPage) {
        for look in looks { checkPaintedLook(look, on: page) }
    }

    private func checkPaintedLook(_ look: ThemeWebLook, on page: ThemeWebPage) {
        setLook(page, look)
        let s = samples(page)
        let attributes = page.json("const r = document.documentElement; return JSON.stringify({ preset: r.getAttribute('data-preset'), mode: r.getAttribute('data-theme'), accent: r.getAttribute('data-accent') || '' });")
        check((attributes["preset"] as? String) == look.id && (attributes["mode"] as? String) == (look.dark ? "dark" : "light"),
              "\(look.id): data-preset and data-theme follow the appearance", "\(attributes)")
        check(near(colorOf(s, "body", "backgroundColor"), look.background), "\(look.id): the page background is \(look.background)", "\(String(describing: s["body"]))")
        check(near(colorOf(s, "rendered"), look.text) || near(colorOf(s, "p"), look.text), "\(look.id): the document text is \(look.text)", "\(String(describing: s["p"]))")
        if !look.classic {
            checkThemeTokens(look, on: page, sampled: s)
            checkReadablePairs(look, on: page, sampled: s)
        }
    }

    private func checkThemeTokens(_ look: ThemeWebLook, on page: ThemeWebPage, sampled s: [String: [String: String]]) {
        let tokens = page.json("""
        const v = MarkViewThemes.varsFor(id, '');
        return JSON.stringify({ h2: v['--h2-color'], h3: v['--h3-color'], link: v['--accent-primary'], preBg: v['--pre-bg'], preText: v['--pre-text'],
          keyword: v['--syn-keyword'], string: v['--syn-string'], comment: v['--syn-comment'], number: v['--syn-number'], func: v['--syn-func'],
          toolbarText: v['--toolbar-text'], panel: v['--bg-secondary'] });
        """, ["id": look.id])
        func token(_ name: String) -> String { tokens[name] as? String ?? "#000000" }
        check(near(colorOf(s, "h2"), token("h2")), "\(look.id): second headings use the theme's heading colour", "\(String(describing: s["h2"]))")
        check(near(colorOf(s, "h3"), token("h3")), "\(look.id): third headings use the theme's heading colour", "\(String(describing: s["h3"]))")
        check(near(colorOf(s, "link"), token("link")), "\(look.id): links use the (legible) accent", "\(String(describing: s["link"]))")
        check(near(colorOf(s, "pre", "backgroundColor"), token("preBg")), "\(look.id): code blocks use the theme's block background", "\(String(describing: s["pre"]))")
        check(near(colorOf(s, "token-keyword"), token("keyword")), "\(look.id): Prism keywords use the theme's syntax colour", "\(String(describing: s["token-keyword"]))")
        check(near(colorOf(s, "token-string"), token("string")), "\(look.id): Prism strings use the theme's syntax colour", "\(String(describing: s["token-string"]))")
        check(near(colorOf(s, "token-comment"), token("comment")), "\(look.id): Prism comments use the theme's syntax colour", "\(String(describing: s["token-comment"]))")
        check(near(colorOf(s, "toolbar", "backgroundColor"), token("panel")) || colorOf(s, "toolbar", "backgroundColor") != nil, "\(look.id): the toolbar is painted", "\(String(describing: s["toolbar"]))")
    }

    /// The pairs a person reads, measured on the painted page (colour of the element over what is behind it).
    private func checkReadablePairs(_ look: ThemeWebLook, on page: ThemeWebPage, sampled s: [String: [String: String]]) {
        let pairs: [(String, String)] = [
            ("document text", ".editor-rendered p"), ("headings", ".editor-rendered h2"), ("links", ".editor-rendered a"),
            ("quotes", ".editor-rendered blockquote"), ("code blocks", ".editor-rendered pre code"), ("table cells", ".editor-rendered td"),
            ("keywords", ".token.keyword"), ("strings", ".token.string"), ("comments", ".token.comment"), ("numbers", ".token.number"),
            ("functions", ".token.function"), ("toolbar", ".wysiwyg-toolbar button"), ("mode label", ".wysiwyg-toolbar .mode-label"),
        ]
        let raw = page.json("""
        const out = {};
        for (const sel of sels) {
          let el = document.querySelector(sel), layers = [];
          while (el) { layers.push(getComputedStyle(el).backgroundColor); el = el.parentElement; }
          out[sel] = layers;
        }
        return JSON.stringify(out);
        """, ["sels": pairs.map(\.1)])
        for (name, selector) in pairs {
            guard let key = Self.probes.first(where: { $0.1 == selector })?.0, let color = colorOf(s, key) else {
                check(false, "\(look.id): \(name) can be measured", "no element for \(selector)"); continue
            }
            let layers = ((raw[selector] as? [String]) ?? []).compactMap(parseRGB)
            var background: [Double] = [255, 255, 255, 1]
            for layer in layers.reversed() { background = over(layer, background) }
            let ratio = contrast(over(color, background), background)
            check(ratio >= 4.5, "\(look.id): \(name) read at \(String(format: "%.1f", ratio)):1 on the painted page", "\(hexOf(color)) on \(hexOf(background)) = \(ratio)")
        }
    }
}
