import XCTest
@testable import MarkView

/// The capture of the Classic colours, or every check in turn.
extension ThemeWebSuite {
    func capture(to fixturePath: String) throws {
        let page = loadEditor()
        var result: [String: Any] = [:]
        for look in looks where look.classic {
            setLook(page, look)
            result[look.id] = samples(page)
        }
        let codePage = loadCodeView()
        for look in looks where look.classic {
            setLook(codePage, look)
            result["code:" + look.id] = codeSamples(codePage)
        }
        let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: URL(fileURLWithPath: fixturePath))
        print("captured \(result.count) appearances to \(fixturePath)")
    }

    func runChecks(fixturePath: String?) {
        let page = loadEditor()
        let baselineErrors = checkLoadedEditor(page)
        checkTokenContrast(page)
        checkPaintedColours(page)
        checkAccentOverrides(page)
        checkThemeChangeIsARestyle(page, baselineErrors: baselineErrors)
        checkFirstPaint()
        checkTwoWindows()
        checkCodeView(baselineErrors: baselineErrors)
        checkDiscussion()
        checkTerminal()
        checkClassicEqualsBefore(fixturePath: fixturePath)
    }

    /// Returns how many errors the page had after loading.
    private func checkLoadedEditor(_ page: ThemeWebPage) -> Int {
        check(page.eval("!!window.MarkViewThemes && typeof window.setTheme === 'function'") == "true", "the editor page has the window themes and setTheme")
        let loadErrors = page.errors
        print("info page errors after loading: \(loadErrors.count) \(loadErrors.prefix(3))")
        let baselineErrors = loadErrors.count
        check(page.eval("document.querySelector('.editor-rendered h1') !== null") == "true", "the sample document is drawn (heading present)")
        // The page has no colours of any theme of its own: the data of a theme arrives with the call that applies it.
        check(page.eval("Object.keys(MarkViewThemes.themes).length") == "0", "a page that was given no theme data holds none", page.eval("Object.keys(MarkViewThemes.themes).join()"))
        defineAll(page)
        check(page.eval("MarkViewThemes.ids().length") == "\(looks.count)", "after being given them the page knows every appearance (\(looks.count))", page.eval("MarkViewThemes.ids().join()"))
        return baselineErrors
    }
}
