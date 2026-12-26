import XCTest
@testable import MarkView

/// The discussion thread and the terminal.
extension ThemeWebSuite {
    private static let turnsJSON = """
    [{"question":"What is in the plan?","answer":"## Result\\n\\nSee [the link](https://example.com) and `code`.\\n\\n| a | b |\\n|---|---|\\n| 1 | 2 |\\n\\n```js\\nlet x = 1\\n```\\n\\n> quoted"}]
    """

    func checkDiscussion() {
        let discussion = ThemeWebPage(context: context, firstPaint: sentFor("nord").firstPaint)
        discussion.load("discussion.html")
        check(discussion.json("return JSON.stringify({ preset: document.documentElement.getAttribute('data-preset'), bg: getComputedStyle(document.body).backgroundColor });")["preset"] as? String == "nord" &&
              near(parseRGB(discussion.json("return JSON.stringify({ bg: getComputedStyle(document.body).backgroundColor });")["bg"] as? String ?? ""), "#2e3440"),
              "the discussion page loaded from a file paints the theme of the injected first-paint script before any call")
        check(discussion.eval("typeof window.mvSetTheme === 'function' && !!window.MarkViewThemes") == "true", "the discussion page has mvSetTheme and the window themes")
        _ = discussion.js("window.mvSetTurns(json); return 'ok';", ["json": Self.turnsJSON])
        themeWebSpin(10) {
            discussion.eval("document.querySelectorAll('.turn').length >= 1 && !!document.querySelector('.a a')") == "true"
        }
        let discussionErrors = discussion.errors.count
        for look in looks { checkDiscussionLook(look, on: discussion) }
        check(discussion.errors.count == discussionErrors, "theme changes in the discussion raise no page errors", "\(discussion.errors.dropFirst(discussionErrors))")
        check(discussion.eval("document.querySelectorAll('.turn').length") == "1" && discussion.eval("document.querySelector('.a').textContent.includes('Result')") == "true", "the discussion keeps its turns across theme changes")
    }

    private func checkDiscussionLook(_ look: ThemeWebLook, on discussion: ThemeWebPage) {
        let d = discussion.json("""
        \(themeCall("window.mvSetTheme", sentFor(look.id)));
        void document.documentElement.offsetHeight;
        await new Promise(function (r) { requestAnimationFrame(function () { r(); }); });
        const cs = function (s, p) { const e = document.querySelector(s); return e ? getComputedStyle(e)[p] : null; };
        return JSON.stringify({ bg: cs('body', 'backgroundColor'), fg: cs('body', 'color'), link: cs('.a a', 'color'), th: cs('.a th', 'backgroundColor'), error: getComputedStyle(document.documentElement).getPropertyValue('--dc-error').trim(),
          preset: document.documentElement.getAttribute('data-preset') });
        """)
        let threadText = look.id == "classic-light" ? "#1f2328" : look.text   // the discussion and terminal pages had their own light text
        check(near((d["bg"] as? String).flatMap(parseRGB), look.background) && near((d["fg"] as? String).flatMap(parseRGB), threadText) && (d["preset"] as? String) == look.id,
              "\(look.id): the discussion thread takes the appearance (background \(look.background), text \(threadText))", "\(d)")
        if !look.classic, let link = (d["link"] as? String).flatMap(parseRGB), let bg = (d["bg"] as? String).flatMap(parseRGB) {
            let ratio = contrast(link, bg)
            check(ratio >= 4.5, "\(look.id): discussion links read at \(String(format: "%.1f", ratio)):1", "\(d)")
        }
    }

    func checkTerminal() {
        let terminal = ThemeWebPage(context: context, width: 800, height: 500, firstPaint: sentFor("forest").firstPaint)
        terminal.load("terminal.html")
        check(terminal.json("return JSON.stringify({ preset: document.documentElement.getAttribute('data-preset') });")["preset"] as? String == "forest" &&
              near(parseRGB(terminal.json("return JSON.stringify({ bg: getComputedStyle(document.body).backgroundColor });")["bg"] as? String ?? ""), "#1e2a22"),
              "the terminal page loaded from a file paints the theme of the injected first-paint script before any call")
        check(terminal.eval("typeof window.mvSetTheme === 'function' && !!window.MarkViewThemes") == "true", "the terminal page has mvSetTheme and the window themes")
        _ = terminal.js("window.mvWrite(btoa('plain text and \\u001b[31mred\\u001b[0m')); return 'ok';")
        themeWebSpin(10) {
            terminal.eval("!!document.querySelector('.xterm-rows') && (document.querySelector('.xterm-rows').textContent || '').includes('plain text')") == "true"
        }
        for look in looks { checkTerminalLook(look, on: terminal) }
    }

    private func checkTerminalLook(_ look: ThemeWebLook, on terminal: ThemeWebPage) {
        let t = terminal.json("""
        \(themeCall("window.mvSetTheme", sentFor(look.id)));
        void document.documentElement.offsetHeight;
        await new Promise(function (r) { requestAnimationFrame(function () { r(); }); });
        const rows = document.querySelector('.xterm-rows');
        return JSON.stringify({ page: getComputedStyle(document.body).backgroundColor, rows: rows ? getComputedStyle(rows).color : null, preset: document.documentElement.getAttribute('data-preset') });
        """)
        check(near((t["page"] as? String).flatMap(parseRGB), look.background) && (t["preset"] as? String) == look.id, "\(look.id): the terminal page is \(look.background)", "\(t)")
        if let rows = (t["rows"] as? String).flatMap(parseRGB) {
            let terminalText = look.id == "classic-light" ? "#1f2328" : look.text
            check(near(rows, terminalText), "\(look.id): the terminal draws its text in \(terminalText)", "\(t)")
        } else {
            check(false, "\(look.id): the terminal rows can be read", "\(t)")
        }
    }
}
