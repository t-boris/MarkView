// Requests through the bridge, the errors the runtime reports and the reproducible conditions of a scenario.
import Foundation
import XCTest

@testable import MarkView

/// Answers, error reports and the clock, locale and random numbers of the page.
enum StudioPageRuntimeChecks: StudioWebChecks {
    @MainActor
    static func requests(_ harness: UIStudioWebHarness) async {
        // Requests: fetch and XHR are answered by the simulator through the validated bridge (REQ-002, REQ-006).
        watchdog.reached("Requests")
        let items = await harness.js("const list = await window.loadedItems; return list.map(i => i.name).join(',');") as? String
        check("fetch is answered by the simulation", items == "Alpha,Beta", items ?? "nil")
        let xhr = await harness.js("""
            return await new Promise(resolve => { const x = new XMLHttpRequest(); x.open('POST', '/api/items');
              x.setRequestHeader('content-type', 'application/json'); x.onload = () => resolve(x.status + ' ' + JSON.parse(x.responseText).name);
              x.onerror = () => resolve('error'); x.send(JSON.stringify({name: 'Gamma'})); });
            """) as? String
        check("XHR writes go to the shared simulated state", xhr == "201 Gamma", xhr ?? "nil")
        let after = await harness.js("const r = await fetch('/api/items'); return (await r.json()).length;") as? NSNumber
        check("a created record appears in the list", after?.intValue == 3, "\(after ?? -1)")
        check("no message was rejected", harness.rejected.isEmpty, harness.rejected.joined(separator: "; "))
        let passed = await harness.js("""
            const r = await fetch('/__framework?_rsc=1', { headers: { rsc: '1' } });
            return (await r.text()) + ' ' + window.__passed.join(',');
            """) as? String
        check("BUG-070 a pass-through reaches the server with the headers MarkView adds and the page's own", passed == "payload no-cache|1",
              passed ?? "nil")
    }

    /// BUG-079
    @MainActor
    static func loggedErrors(_ harness: UIStudioWebHarness) async {
        // BUG-079: an Error the application logs is reported with its message and stack. An error of the page's handler that a
        // simulated XHR calls is surfaced with reportError: rethrown from the runtime, WebKit showed only "Script error.".
        watchdog.reached("Logged and hidden errors")
        var errorMark = harness.events.count
        _ = await harness.js("console.error('plain text only'); console.error('Failed:', new TypeError('settings is undefined')); return 1;")
        await harness.waitUntil(2.0) { harness.events.dropFirst(errorMark).contains { $0.kind == .logged } }
        let logged = harness.events.dropFirst(errorMark).filter { $0.kind == .logged }.map(\.detail)
        check("BUG-079 an Error passed to console.error is reported with its message",
              logged.contains { $0.hasPrefix("console.error: TypeError: settings is undefined") }, logged.joined(separator: " | "))
        check("BUG-079 console.error without an Error object is not reported", !logged.contains { $0.contains("plain text only") })
        errorMark = harness.events.count
        _ = await harness.js("""
            setTimeout(() => eval("console.error(new Error('render failed')); window.strikedeskMissing.settings.get();\\n//# sourceURL=webpack://shell/./src/renderer/App.tsx"), 0);
            return 1;
            """)
        await harness.waitUntil(2.0) { harness.events.dropFirst(errorMark).contains { $0.kind == .runtimeError && $0.detail.contains("strikedeskMissing") } }
        let thrown = harness.events.dropFirst(errorMark).filter { $0.kind == .runtimeError }.map(\.detail)
        check("BUG-079 an error of eval'd webpack:// code is reported with its message",
              thrown.contains { $0.contains("strikedeskMissing") }, thrown.joined(separator: " | "))

        errorMark = harness.events.count
        _ = await harness.js("""
            const x = new XMLHttpRequest(); x.open('GET', '/api/items');
            x.onload = () => { window.strikedeskMissing.backend.connect(); }; x.send(); return 1;
            """)
        await harness.waitUntil(2.0) { harness.events.dropFirst(errorMark).contains { $0.kind == .runtimeError && $0.detail.contains("strikedeskMissing.backend") } }
        let fromHandler = harness.events.dropFirst(errorMark).filter { $0.kind == .runtimeError }.map(\.detail)
        check("BUG-079 an error of the page's handler of a simulated XHR keeps its message (it was \"Script error.\")",
              fromHandler.contains { $0.contains("strikedeskMissing.backend") }, fromHandler.joined(separator: " | "))
    }

    /// REQ-017
    @MainActor
    static func rejections(_ harness: UIStudioWebHarness) async {
        // REQ-017: WebKit's stack of a rejection has no message line, so Fix data would get "@http://host/app.js:7:89" alone.
        let errorMark = harness.events.count
        _ = await harness.js("""
            (async () => { const bundle = { status: 'draft' }; return ({ editable: 'E' })[bundle.status].toUpperCase(); })();
            Promise.reject('a plain reason');
            return 1;
            """)
        await harness.waitUntil(2.0) {
            let details = harness.events.dropFirst(errorMark).filter { $0.kind == .runtimeError }.map(\.detail)
            return details.contains { $0.hasPrefix("Unhandled rejection: TypeError: ") }
                && details.contains { $0 == "Unhandled rejection: a plain reason" }
        }
        let rejections = harness.events.dropFirst(errorMark).filter { $0.kind == .runtimeError }.map(\.detail)
        check("REQ-017 an unhandled rejection of an Error is reported with its name and message before its stack",
              rejections.contains { $0.hasPrefix("Unhandled rejection: TypeError: ") && $0.contains("toUpperCase") }, rejections.joined(separator: " | "))
        check("REQ-017 an unhandled rejection of a plain value is still reported", rejections.contains { $0 == "Unhandled rejection: a plain reason" },
              rejections.joined(separator: " | "))
    }

    @MainActor
    static func reproducibleConditions(_ harness: UIStudioWebHarness) async {
        // Reproducible conditions: seeded random numbers, the scenario's clock and locale.
        watchdog.reached("Reproducible conditions")
        let first = await harness.js("return [Math.random(), Math.random()].join(',');") as? String
        let now = await harness.js("return Date.now() >= 1767225600000 && Date.now() < 1767225600000 + 60000;") as? Bool
        let locale = await harness.js("return navigator.language + ' ' + new Intl.DateTimeFormat().resolvedOptions().timeZone;") as? String
        check("the clock starts at the scenario's test time", now == true)
        check("the locale and time zone follow the scenario", locale == "de-DE Europe/Berlin", locale ?? "nil")
        await harness.load(uiStudioHarnessPage)
        await harness.waitUntil(2.0) { await harness.js("return typeof window.__markviewStudio;") as? String == "object" }
        let second = await harness.js("return [Math.random(), Math.random()].join(',');") as? String
        check("random numbers repeat for the same seed", first != nil && first == second, "\(first ?? "nil") vs \(second ?? "nil")")
        // DEC-006: the clock shows the test time at MarkView's anchor and runs on from it, across page loads.
        await harness.load(uiStudioHarnessPage, UIStudioPageSettings(clockAnchor: Date().timeIntervalSince1970 * 1000 - 3_600_000))
        await harness.waitUntil(2.0) { await harness.js("return typeof window.__markviewStudio;") as? String == "object" }
        let elapsed = await harness.js("return Date.now() - 1767225600000;") as? NSNumber
        check("DEC-006 a page loaded an hour after the anchor shows the test time plus an hour",
              elapsed.map { abs($0.doubleValue - 3_600_000) < 60_000 } == true, "\(elapsed ?? -1)")
    }
}
