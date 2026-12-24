import XCTest
@testable import MarkView

extension QAPageEvidenceChecks {
    func checkRequestTimings() {
        let timed = measureServed("request timings", name: "timed", script: """
        var legacy = new Promise(function (resolve) {
          var x = new XMLHttpRequest();
          x.open('GET', '/api/legacy;jsessionid=ABC123?delay=250&user=alice');
          x.onloadend = resolve;
          x.send();
        });
        Promise.all([fetch('/api/orders?delay=450&token=hunter2-SECRET#frag'), fetch('/api/fast'), legacy]).then(function () { window.qaDone = true; });
        """)
        let e = timed.evidence
        let slowest = e?.slowestRequests ?? []
        check("request timings: the document and the three requests are counted", e?.requestCount == 4, timed.raw)
        check("request timings: the slowest request is named by its path alone, with what started it and how long it took",
              slowest.first?.path == "/api/orders" && slowest.first?.initiator == "fetch" && (400...5000).contains(slowest.first?.milliseconds ?? 0), timed.raw)
        check("request timings: the next one is the old-style request, without its session parameter",
              slowest.count >= 2 && slowest[1].path == "/api/legacy" && slowest[1].initiator == "xmlhttprequest" && (200...5000).contains(slowest[1].milliseconds), timed.raw)
        check("request timings: slowest first, at most three, none under 50 ms",
              slowest.count <= QAPageEvidence.maxRequests && slowest.map(\.milliseconds) == slowest.map(\.milliseconds).sorted(by: >) && slowest.allSatisfy { $0.milliseconds >= 50 }, timed.raw)
        check("request timings: no query string, fragment, session parameter or value of a query leaves the page",
              ["hunter2", "SECRET", "alice", "ABC123", "jsessionid", "frag", "delay", "token", "?", "#"].allSatisfy { !timed.raw.contains($0) }, timed.raw)
        check("request timings: slow requests are facts, not defects: the page is still clean and its summary empty", e?.isClean == true && e?.summary.isEmpty == true, timed.raw)
        check("request timings: the summary names the count and the slowest", e?.timingSummary.hasPrefix("4 requests timed; slowest: /api/orders (fetch) ") == true, e?.timingSummary ?? "")
    }

    func checkManyRequests() {
        let many = measureServed("many requests", name: "many", script: """
        Promise.all(['one', 'two', 'three', 'four', 'five'].map(function (n, i) { return fetch('/slow/' + n + '?delay=' + (100 * (i + 1))); }))
          .then(function () { window.qaDone = true; });
        """)
        check("many requests: all are counted, only the three slowest are named, in order",
              many.evidence?.requestCount == 6 && many.evidence?.slowestRequests.map(\.path) == ["/slow/five", "/slow/four", "/slow/three"], many.raw)

        let quick = measureServed("quick requests", name: "quick", script: "fetch('/api/fast').then(function () { window.qaDone = true; });")
        check("quick requests: nothing under 50 ms is named, and the summary says so",
              quick.evidence?.requestCount == 2 && quick.evidence?.slowestRequests.isEmpty == true && quick.evidence?.timingSummary == "2 requests timed, none took 50 ms or more", quick.raw)
    }

    func checkTypedValues() {
        let secret = measure("typed values", body: """
        <input id="pw" type="password" style="width:10px;height:10px">
        <input id="user" type="text" style="width:10px;height:10px" value="prefilled-attribute-secret">
        <textarea id="note" style="width:10px;height:10px">default-text-in-textarea</textarea>
        <input type="submit" value="Send-secret-label" style="width:10px;height:10px">
        <select id="pick" style="width:10px;height:10px"><option>option-text-secret</option></select>
        <p style="font-size:9px">Visible text only</p>
        """, before: """
        document.getElementById('pw').value = 'hunter2-TYPED';
        document.getElementById('user').value = 'alice@example.com-TYPED';
        document.getElementById('note').value = 'typed-in-textarea';
        """)
        let e = secret.evidence
        let leaks = ["hunter2", "alice@example", "prefilled-attribute-secret", "default-text-in-textarea", "typed-in-textarea", "Send-secret-label", "option-text-secret", "TYPED"]
        check("typed values: none of the typed or default values of fields appears in the result", leaks.allSatisfy { !secret.raw.contains($0) }, secret.raw)
        check("typed values: the fields themselves are in it, by tag and type", e?.smallTargets.samples.contains { $0.hasPrefix("input[password] ") } == true
              && e?.smallTargets.samples.contains { $0.hasPrefix("textarea ") } == true && e?.unlabeledControls.samples.contains { $0.hasPrefix("input[password] @") } == true, secret.raw)
        check("typed values: the visible text of the page still is", e?.smallText.samples.first?.hasPrefix("p \"Visible text only\" 9px @") == true, secret.raw)
    }

    func checkManyOffenders() {
        let many = measure("many offenders", body: (1...200).map { "<p style=\"font-size:9px\">Small paragraph \($0)</p>" }.joined())
        check("many offenders: every one is counted but only five are described", many.evidence?.smallText.count == 200 && many.evidence?.smallText.samples.count == 5, many.raw)
        check("many offenders: the answer stays small and quick", many.raw.utf8.count < 3000 && many.seconds < 5, "\(many.raw.utf8.count) bytes, \(many.seconds) s")

        let controls = measure("many controls", body: (1...300).map { _ in "<button style=\"width:30px;height:30px\"><svg width=\"8\" height=\"8\"><path d=\"M0 0h8v8H0z\"/></svg></button>" }.joined())
        check("many controls: every one with no id or label is counted but only five are described",
              controls.evidence?.withoutStableId.count == 300 && controls.evidence?.interactiveControls == 300 && controls.evidence?.withoutStableId.samples.count == 5, controls.raw)
        check("many controls: the answer stays small and quick", controls.raw.utf8.count < 3000 && controls.seconds < 5, "\(controls.raw.utf8.count) bytes, \(controls.seconds) s")

        let broken = measure("failing measurement", body: "<p>Text</p>", before: "window.getComputedStyle = function () { throw new Error('blocked'); }; 'ready'")
        check("failing measurement: the script says it failed instead of reporting a clean page", broken.raw.contains("\"failed\":true"), broken.raw)
        check("failing measurement: and the reader does not take it for evidence", broken.evidence == nil, broken.raw)
    }
}
