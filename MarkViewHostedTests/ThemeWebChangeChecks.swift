import XCTest
@testable import MarkView

extension ThemeWebSuite {
    // An accent override reaches the accent colours; a reset returns the appearance's own.
    func checkAccentOverrides(_ page: ThemeWebPage) {
        for look in presets { checkAccentOverride(look, on: page) }
        // A null accent (what Swift sends for "no override") and an unreadable one fall back to the appearance's own accent.
        for value in ["null", "'not a colour'", "undefined"] {
            let fill = page.js("window.setTheme('midnight', \(value)); return getComputedStyle(document.documentElement).getPropertyValue('--accent-fill').trim();")
            check(fill.lowercased() == "#79b8ff", "an accent of \(value) means the appearance's own", fill)
        }
        let unknown = page.js("window.setTheme('no-such-theme', null); return document.documentElement.getAttribute('data-preset');")
        check(unknown == "classic-dark", "an unknown appearance falls back to Classic Dark", unknown)
    }

    private func checkAccentOverride(_ look: ThemeWebLook, on page: ThemeWebPage) {
        let override = look.dark ? "#FF5555" : "#AA2200"
        setLook(page, look, accent: override)
        let overridden = page.json("""
        const v = getComputedStyle(document.documentElement);
        return JSON.stringify({ fill: v.getPropertyValue('--accent-fill').trim(), link: v.getPropertyValue('--accent-primary').trim(), attr: document.documentElement.getAttribute('data-accent') });
        """)
        let fill = overridden["fill"] as? String ?? ""
        let link = overridden["link"] as? String ?? ""
        check(fill.lowercased() == override.lowercased() && (overridden["attr"] as? String) == override, "\(look.id): the accent override is the accent fill", "\(overridden)")
        let linkRatio = contrast(rgbFromHex(link), rgbFromHex(look.background))
        check(linkRatio >= 4.5, "\(look.id): an accent override keeps links legible (\(String(format: "%.1f", linkRatio)):1)", "\(link)")
        setLook(page, look)
        let reset = page.json("""
        const v = getComputedStyle(document.documentElement);
        return JSON.stringify({ fill: v.getPropertyValue('--accent-fill').trim(), attr: document.documentElement.getAttribute('data-accent') || '' });
        """)
        check((reset["fill"] as? String)?.lowercased() == look.accent && (reset["attr"] as? String) == "", "\(look.id): a reset returns the appearance's own accent", "\(reset)")
    }

    /// A theme change is a restyle: no reload, the text and the scroll position stay.
    func checkThemeChangeIsARestyle(_ page: ThemeWebPage, baselineErrors: Int) {
        _ = page.js("window.__reloadMarker = 'same page'; return 'ok';")
        let before = page.json("""
        const r = document.querySelector('.editor-rendered');
        r.style.minHeight = '3000px'; r.scrollTop = 120;
        window.__editorNode = r;
        return JSON.stringify({ html: r.innerHTML.length, text: r.textContent, scroll: r.scrollTop });
        """)
        for look in looks + looks.reversed() { setLook(page, look) }
        let after = page.json("""
        const r = document.querySelector('.editor-rendered');
        return JSON.stringify({ html: r.innerHTML.length, text: r.textContent, scroll: r.scrollTop, marker: window.__reloadMarker, sameNode: r === window.__editorNode });
        """)
        // A reload would drop the marker and replace the element; the clock (performance.timeOrigin) is not used: some WebKit builds
        // report it with a jitter, which made this check fail on the CI image while the page had not reloaded.
        check((after["marker"] as? String) == "same page" && (after["sameNode"] as? Bool) == true, "repeated theme changes do not reload the page", "\(after)")
        check((after["text"] as? String) == (before["text"] as? String) && (after["html"] as? Int) == (before["html"] as? Int), "the document text and structure are untouched by theme changes")
        check((after["scroll"] as? Double) == (before["scroll"] as? Double), "the scroll position survives theme changes", "\(before["scroll"] ?? "") → \(after["scroll"] ?? "")")
        checkUnsavedSourceSurvives(page, baselineErrors: baselineErrors)
    }

    private func checkUnsavedSourceSurvives(_ page: ThemeWebPage, baselineErrors: Int) {
        // Source mode: the unsaved text in the editor field stays too.
        _ = page.js("""
        if (typeof window.toggleSourceMode === 'function') window.toggleSourceMode();
        const input = document.getElementById('editor-input');
        input.value = input.value + '\\n\\nUnsaved words that exist only in the field.';
        void document.documentElement.offsetHeight;
        await new Promise(function (r) { requestAnimationFrame(function () { r(); }); });
        return 'ok';
        """)
        let typed = page.eval("document.getElementById('editor-input').value")
        for look in looks { setLook(page, look) }
        check(page.eval("document.getElementById('editor-input').value") == typed && typed.contains("Unsaved words"), "unsaved text in the source field survives theme changes")
        let sourceColors = samples(page)
        check(near(colorOf(sourceColors, "source"), looks.last!.text), "the source field takes the theme's text colour", "\(String(describing: sourceColors["source"]))")
        let newErrors = page.errors
        check(newErrors.count == baselineErrors, "theme changes raise no page errors", "\(newErrors.dropFirst(baselineErrors))")
    }
}
