import XCTest
@testable import MarkView

extension ThemeWebSuite {
    private static let tokenContrastScript = """
        const T = window.MarkViewThemes, c = T.color, bad = [];
        function chk(id, name, fg, bgs, min) {
          bgs.forEach(function (b) { const r = c.contrast(fg, b[1]); if (r < min) bad.push(id + ': ' + name + ' ' + fg + ' on ' + b[0] + ' ' + b[1] + ' = ' + r.toFixed(2) + ' < ' + min); });
        }
        T.ids().filter(function (id) { return !T.themes[id].vars; }).forEach(function (id) {
          const v = T.varsFor(id, ''), bgs = [['bg', v['--bg-primary']], ['panel', v['--bg-secondary']]];
          ['--text-primary', '--text-secondary', '--text-tertiary', '--accent-primary', '--accent-secondary', '--accent-warning', '--accent-success',
           '--accent-danger', '--h2-color', '--h3-color', '--ok-text', '--warn-text', '--bad-text', '--struct-key', '--struct-string', '--struct-number',
           '--struct-boolean', '--struct-null', '--struct-bracket', '--struct-tag', '--struct-attr-name', '--struct-attr-value', '--struct-comment',
           '--struct-count', '--mode-label', '--toolbar-text'].forEach(function (k) { chk(id, k, v[k], bgs, 4.5); });
          chk(id, 'code-text on code-bg', v['--code-text'], [['code-bg', v['--code-bg']]], 4.5);
          chk(id, 'text on tertiary', v['--text-primary'], [['tertiary', v['--bg-tertiary']]], 4.5);
          chk(id, 'secondary on tertiary', v['--text-secondary'], [['tertiary', v['--bg-tertiary']]], 4.5);
          chk(id, 'hover text on hover', v['--toolbar-text-hover'], [['hover', v['--toolbar-hover-bg']]], 4.5);
          chk(id, 'pre-text on pre-bg', v['--pre-text'], [['pre', v['--pre-bg']]], 4.5);
          ['--syn-comment', '--syn-punct', '--syn-property', '--syn-number', '--syn-string', '--syn-operator', '--syn-func', '--syn-keyword', '--syn-regex']
            .forEach(function (k) { chk(id, k, v[k], [['pre', v['--pre-bg']], ['bg', v['--bg-primary']]], 4.5); });
          chk(id, 'on-accent on the accent fill', v['--on-accent'], [['fill', v['--accent-fill']]], 4.5);
          chk(id, 'float text on float bg', v['--float-text'], [['float', v['--float-bg']]], 4.5);
          chk(id, 'float text on float hover', v['--float-text'], [['hover', v['--float-hover']]], 4.5);
          chk(id, 'discussion text on user bubble', v['--dc-fg'], [['user', v['--dc-user']], ['code', v['--dc-code']], ['card', v['--dc-card']]], 4.5);
          chk(id, 'discussion accent on bg', v['--dc-accent'], [['bg', v['--dc-bg']], ['card', v['--dc-card']]], 4.5);
          chk(id, 'discussion dim on bg', v['--dc-dim'], [['bg', v['--dc-bg']], ['card', v['--dc-card']]], 4.5);
          chk(id, 'discussion error on bg', v['--dc-error'], [['bg', v['--dc-bg']]], 4.5);
          const term = T.terminalTheme(id, ''), skip = T.themes[id].mode === 'dark' ? ['black'] : ['white', 'brightWhite'];
          Object.keys(term).forEach(function (k) {
            if (k === 'background' || k === 'selectionBackground' || skip.indexOf(k) >= 0) return;
            chk(id, 'terminal ' + k, term[k], [['terminal bg', term.background]], k === 'cursor' ? 3 : 4.5);
          });
          chk(id, 'terminal text on selection', term.foreground, [['selection', term.selectionBackground]], 4.5);
          ['--cm-fg', '--cm-gutter', '--cm-kw', '--cm-str', '--cm-num', '--cm-com', '--cm-fn', '--cm-type', '--cm-prop', '--cm-op', '--cm-tag'].forEach(function (k) {
            chk(id, k, v[k], [['code bg', v['--cm-bg']], ['code active line', v['--cm-active']]], 4.5);
            if (k !== '--cm-gutter') chk(id, k + ' on selection', v[k], [['code selection', v['--cm-sel']]], k === '--cm-fg' ? 4.5 : 3);
          });
        });
        return JSON.stringify(bad);
        """

    /// The tokens of every appearance: the contrast the specification asks for, computed from the page's own functions.
    func checkTokenContrast(_ page: ThemeWebPage) {
        let tokenReport = page.js(Self.tokenContrastScript)
        let tokenFailures = (try? JSONSerialization.jsonObject(with: Data(tokenReport.utf8)) as? [String]) ?? [tokenReport]
        check(tokenFailures.isEmpty, "every preset's text pairs meet 4.5:1 (cursor and syntax over a selection 3:1)", tokenFailures.joined(separator: "; "))

        // Every appearance defines the same set of custom properties (nothing is left to the previous appearance).
        let keyReport = page.js("""
        const T = window.MarkViewThemes, ids = T.ids(), first = Object.keys(T.varsFor(ids[0], '')).sort().join();
        return JSON.stringify(ids.filter(function (id) { return Object.keys(T.varsFor(id, '')).sort().join() !== first; }));
        """)
        check(keyReport == "[]", "all appearances define the same custom properties", keyReport)
    }
}
