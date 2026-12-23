import Foundation
import XCTest
@testable import MarkView

extension EditorHostTests {
    func testPrototypeFixRoundAnalysis() {
        let checks = PrototypeFixRoundChecks()
        checks.filesNamedByProblems()
        checks.strikedeskLoaderDefect()
        checks.clearedHostTaken()
        checks.workingShapes()
        checks.deferredClearingAllowed()
    }
}

private struct PrototypeFixRoundChecks: ConditionFirstChecks {
    func filesNamedByProblems() {
        // 1. The files a problem names.
        let blank = PrototypeAudit.message(for: .init(id: "trade", name: "Trade", route: "/widgets/trade", kind: .blank, sample: ""))
        check(PrototypeAudit.files(in: blank) == ["screens/trade.js"], "a screen finding names its script: \(PrototypeAudit.files(in: blank))")
        check(PrototypeAudit.files(in: "TypeError: Attempted to assign to readonly property. (app.js:93)") == ["app.js"], "a runtime error names its file")
        check(PrototypeAudit.files(in: "boom (screens/trade.js:12) after screens/home.js ran") == ["screens/trade.js", "screens/home.js"], "order of appearance, no repeats")
        check(PrototypeAudit.files(in: "ResizeObserver loop completed with undelivered notifications.").isEmpty, "an error without a file names none")
        check(PrototypeAudit.files(in: "x (original/theme.css:3)") == ["original/theme.css"], "the pattern itself does not judge the folder")
        fixFilesOfPrototype(blank: blank)
    }

    private func fixFilesOfPrototype(blank: String) {
        let existing: Set<String> = ["app.js", "screens/trade.js", "screens/home.js", "data.js"]
        let problems = [blank, "TypeError: x (app.js:93)", "y (original/theme.css:3)", "z (screens/ghost.js:1)", blank,
                        "Screen \"Home\" (#/, screens/home.js) is a placeholder"]
        check(PrototypeAudit.fixFiles(problems: problems, existing: existing) == ["screens/trade.js", "app.js", "screens/home.js"],
              "only files of the prototype, once each, in order: \(PrototypeAudit.fixFiles(problems: problems, existing: existing))")
        check(PrototypeAudit.directFixLimit == 3, "up to three files go to one run")
    }

    func strikedeskLoaderDefect() {
        // 2. The loader defect, as strikedesk's trade.js wrote it.
        let trade = """
        App.register({
          id: 'trade',
          render: function (ctx) {
            var root = h('div', { className: 'sd-widget' });
            function draw() {
              var layout = h('div', { className: 'layout' });
              root.replaceChildren(toolbar(), layout);
            }
            function drawLoading() { root.replaceChildren(h('div', 'Chain Loading…')); setTimeout(draw, 350); }
            root.append(App.load(function () { var content = h('div'); draw(); content.append.apply(content, Array.from(root.childNodes)); return content; }));
            return root;
          }
        });
        """
        let hit = PrototypeAudit.loadProblem(id: "trade", content: trade)
        check(hit != nil, "the strikedesk trade.js pattern is found")
        check(hit?.hasPrefix("screens/trade.js:") == true && hit?.contains("root.replaceChildren(") == true && hit?.contains("through draw()") == true,
              "the message names the file, the call and the function: \(hit ?? "nil")")
        check(PrototypeAudit.files(in: hit ?? "") == ["screens/trade.js"], "the lint message points to the screen file for the fix round")
    }

    func clearedHostTaken() {
        // The host is cleared before the callback returns and the callback takes the host or its children: directly, with innerHTML or
        // textContent, with an arrow function, and through two levels of calls.
        check(PrototypeAudit.loadProblem(id: "a", content: "host.append(App.load(() => { host.innerHTML = ''; return host; }));") != nil, "innerHTML, then the host is returned")
        check(PrototypeAudit.loadProblem(id: "a", content: "const el = h('div'); el.appendChild(App.load(function () { el.textContent = ''; const kids = [...el.children]; return wrap(kids); }));") != nil,
              "textContent, then the children are taken")
        let deep = """
        const draw = () => { paint(); };
        function paint() { box.replaceChildren(a, b); }
        box.append(App.load(() => { draw(); const out = h('div'); out.append(box.firstChild); return out; }));
        """
        check(PrototypeAudit.loadProblem(id: "a", content: deep) != nil, "a call two levels down")
    }

    func workingShapes() {
        // What is fine: the shapes the other screens of strikedesk use.
        let activity = """
        function draw() { root.replaceChildren(toolbar, rows); }
        return App.load(function () { draw(); return root; });
        """
        check(PrototypeAudit.loadProblem(id: "activity", content: activity) == nil, "the loader is returned, not appended to the cleared element")
        let roll = """
        host.append(App.load(() => {
          const content = h('div');
          content.replaceChildren(a, b);
          return content;
        }));
        """
        check(PrototypeAudit.loadProblem(id: "roll", content: roll) == nil, "the callback clears its own content, not the host")
        check(PrototypeAudit.loadProblem(id: "x", content: "root.append(App.load(() => build()));\nfunction later() { root.replaceChildren(); }") == nil,
              "a function the callback never calls may clear the host")
        check(PrototypeAudit.loadProblem(id: "x", content: "// root.append(App.load(() => { root.innerHTML = ''; return root; }))\nconst a = 1;") == nil, "a comment is not code")
        check(PrototypeAudit.loadProblem(id: "x", content: "root.append(App.load(() => build()));\nroot.innerHTML == '';") == nil, "a comparison is not an assignment")
        check(PrototypeAudit.loadProblem(id: "x", content: "App.register({id: 'x', render() { return h('div'); }});") == nil, "no loader, no finding")
    }

    func deferredClearingAllowed() {
        // BUG-064: shapes of the vivaa client-web-app that 5.13.1 flagged although the screens work.
        retryHandlerAndFunctionLiterals()
        hostClearedLaterOrOnlyDrawn()
    }

    private func retryHandlerAndFunctionLiterals() {
        let retry = """
        let slot = h('div');
        function loadAnswer() {
          slot.replaceChildren(App.load(async () => {
            try { return await fetchRows(); }
            catch (_) { return h('div', {}, h('button', { onClick: () => loadAnswer() }, 'Try again')); }
          }));
        }
        """
        check(PrototypeAudit.loadProblem(id: "gallery", content: retry) == nil, "a retry handler inside the callback runs later, not before the callback returns")
        let nested = """
        tab.replaceChildren(App.load(async () => {
          const orders = await DB.list('Order');
          const draw = () => tab.replaceChildren(table(orders));
          return h('div', {}, orders.map(o => cover(o)), h('button', { onClick: function () { draw(); } }, 'Refresh'));
        }));
        function cover(o) { return h('img', {}); }
        """
        check(PrototypeAudit.loadProblem(id: "orders", content: nested) == nil, "function literals inside the callback are not read")
    }

    private func hostClearedLaterOrOnlyDrawn() {
        // The host's children are taken, and the host is cleared only by a click handler, which runs long after the callback returned.
        let handler = """
        box.append(App.load(() => {
          const reset = h('button', { onClick: () => box.replaceChildren(rows) }, 'Reset');
          return [...box.children].length ? reset : h('div', {}, reset);
        }));
        """
        check(PrototypeAudit.loadProblem(id: "handler", content: handler) == nil, "clearing inside a click handler is not clearing before the callback returns")
        let drawsIn = """
        root.append(App.load(() => { paint(); }));
        function paint() { root.replaceChildren(a, b); }
        """
        check(PrototypeAudit.loadProblem(id: "drawsin", content: drawsIn) == nil, "a callback that draws into the host and takes nothing from it leaves a working screen")
        let quoted = "root.append(App.load(() => { const s = 'x => { root.replaceChildren(); return root }'; return h('p', {}, s); }));"
        check(PrototypeAudit.loadProblem(id: "q", content: quoted) == nil, "text inside a string is not code")
    }
}
