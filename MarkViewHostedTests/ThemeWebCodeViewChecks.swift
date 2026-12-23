import XCTest
@testable import MarkView

extension ThemeWebSuite {
    func checkCodeView(baselineErrors: Int) {
        let codePage = loadCodeView()
        check(codePage.eval("document.querySelector('.cm-editor') !== null") == "true", "the code view (CodeMirror) is drawn")
        for look in looks { checkCodeLook(look, on: codePage) }
        check(codePage.errors.count <= baselineErrors, "theme changes in the code view raise no page errors", "\(codePage.errors)")
    }

    private func checkCodeLook(_ look: ThemeWebLook, on codePage: ThemeWebPage) {
        setLook(codePage, look)
        let cm = codeSamples(codePage)
        let tokens = codePage.json("const v = MarkViewThemes.varsFor(id, ''); return JSON.stringify({ bg: v['--cm-bg'], fg: v['--cm-fg'], kw: v['--cm-kw'], com: v['--cm-com'], num: v['--cm-num'], str: v['--cm-str'] });", ["id": look.id])
        func token(_ name: String) -> String { tokens[name] as? String ?? "#000000" }
        check(near(colorOf(cm, "cm-editor", "backgroundColor"), token("bg")), "\(look.id): the code view is painted with the theme's code background", "\(String(describing: cm["cm-editor"]))")
        check(near(colorOf(cm, "cm-content"), token("fg")) || near(colorOf(cm, "cm-line"), token("fg")), "\(look.id): code text uses the theme's text colour", "\(String(describing: cm["cm-line"]))")
        check(near(colorOf(cm, "span:func"), token("kw")), "\(look.id): code keywords use the theme's keyword colour", "\(String(describing: cm["span:func"]))")
        check(near(colorOf(cm, "span:// a comment"), token("com")), "\(look.id): code comments use the theme's comment colour", "\(cm.keys.sorted())")
        check(near(colorOf(cm, "span:42"), token("num")), "\(look.id): code numbers use the theme's number colour", "\(String(describing: cm["span:42"]))")
        if !look.classic {
            let background = rgbFromHex(token("bg"))
            for name in ["span:func", "span:// a comment", "span:42", "cm-line"] {
                guard let color = colorOf(cm, name) else { check(false, "\(look.id): \(name) is measurable", "no such element"); continue }
                let ratio = contrast(color, background)
                check(ratio >= 4.5, "\(look.id): \(name) in the code view reads at \(String(format: "%.1f", ratio)):1", "\(hexOf(color)) on \(token("bg"))")
            }
        }
    }
}
