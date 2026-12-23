import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension QAReviewChecks {
    func checkPageEvidence() {
        checkScriptReplyIsRead()
        checkRequestsAndStorage()
        checkRejectedReplies()
        checkRoughReply()
        checkDefensiveRequestReading()
        checkStoredEvidence()
        checkFactsAreNotDefects()
        checkTimingAndAutomationSummaries()
        checkProblemSummary()
        checkScriptShape()
        checkScriptPrivacy()
    }

    func json(_ object: Any) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self) }

    func tally(_ count: Int, _ samples: [Any] = []) -> [String: Any] { ["count": count, "samples": samples] }

    /// What the measuring script returns for a page with problems of every kind.
    var scriptReply: [String: Any] {
        return [
            "qaPageEvidence": 1, "failed": false,
            "smallText": tally(3, ["p \"Fine print\" 9px @10,40", "span \"x\" 8px @1,1"]), "lowContrast": tally(1, ["p \"Light\" 1.9:1 @8,60"]), "clipped": tally(0),
            "smallTargets": tally(2, ["button 10x10px @20,300"]), "beyondRightEdge": tally(1, ["div right edge at 2008px @8,8"]),
            "unlabeledControls": tally(1, ["input[text] @8,100"]), "skippedHeadings": tally(1, ["h4 \"Details\" after h2 @8,200"]),
            "horizontalScrollPixels": 1008, "loadMilliseconds": 840,
            "requestCount": 14, "interactiveControls": 24, "withoutStableId": tally(3, ["button @8,100", "a @40,100"]),
            "slowestRequests": [["path": "/api/orders", "initiator": "fetch", "milliseconds": 1240], ["path": "/static/app.js", "initiator": "script", "milliseconds": 310]],
        ]
    }

    func checkScriptReplyIsRead() {
        let reply = scriptReply
        let parsed = QAPageEvidence.parse(json(reply))
        check("evidence: the text the script returns is read", parsed != nil)
        check("evidence: counts and samples", parsed?.smallText.count == 3 && parsed?.smallText.samples == ["p \"Fine print\" 9px @10,40", "span \"x\" 8px @1,1"] && parsed?.lowContrast.count == 1
              && parsed?.smallTargets.count == 2 && parsed?.unlabeledControls.samples == ["input[text] @8,100"] && parsed?.skippedHeadings.count == 1 && parsed?.clipped == QAPageEvidence.Tally())
        check("evidence: sideways scrolling and the load time", parsed?.horizontalScrollPixels == 1008 && parsed?.beyondRightEdge.count == 1 && parsed?.loadMilliseconds == 840)
    }

    func checkRequestsAndStorage() {
        let reply = scriptReply
        let parsed = QAPageEvidence.parse(json(reply))
        check("evidence: the request count and the slowest requests, in the order sent",
              parsed?.requestCount == 14 && parsed?.slowestRequests == [.init(path: "/api/orders", initiator: "fetch", milliseconds: 1240), .init(path: "/static/app.js", initiator: "script", milliseconds: 310)])
        check("evidence: the tally of controls with no stable identifier, out of all controls",
              parsed?.withoutStableId.count == 3 && parsed?.withoutStableId.samples == ["button @8,100", "a @40,100"] && parsed?.interactiveControls == 24)
        check("evidence: the object already read is accepted too", QAPageEvidence.parse(reply) == parsed)
        check("evidence: it survives being stored and loaded", parsed.flatMap { try? JSONDecoder().decode(QAPageEvidence.self, from: JSONEncoder().encode($0)) } == parsed)
    }

    func checkRejectedReplies() {
        check("evidence: nil, text that is not JSON and an empty text are not evidence", QAPageEvidence.parse(nil) == nil && QAPageEvidence.parse("<html>") == nil && QAPageEvidence.parse("") == nil)
        check("evidence: a list, a number and JSON of another shape are not evidence", QAPageEvidence.parse("[1,2]") == nil && QAPageEvidence.parse(7) == nil && QAPageEvidence.parse("{\"smallText\":{\"count\":2}}") == nil && QAPageEvidence.parse("{}") == nil)
        check("evidence: another version of the script is not read", QAPageEvidence.parse(json(["qaPageEvidence": 2])) == nil && QAPageEvidence.parse(json(["qaPageEvidence": "1"])) == nil)
        check("evidence: a measurement that failed half way is not read as a clean page", QAPageEvidence.parse(json(["qaPageEvidence": 1, "failed": true])) == nil)
        check("evidence: an answer with nothing in it is a clean page", QAPageEvidence.parse(json(["qaPageEvidence": 1])) == QAPageEvidence())
    }

    func checkRoughReply() {
        let reply = scriptReply
        var rough = reply
        rough["smallText"] = tally(1, ["a", "b", "c", "d", "e", "f", "g", 4, "", "  "])
        rough["lowContrast"] = tally(-5, [String(repeating: "z", count: 500)])
        rough["clipped"] = tally(99_999_999)
        rough["smallTargets"] = "many"
        rough["loadMilliseconds"] = NSNull()
        rough["horizontalScrollPixels"] = -40
        let tolerant = QAPageEvidence.parse(json(rough))
        check("evidence: at most five samples, and the count is never below what was sampled", tolerant?.smallText.samples == ["a", "b", "c", "d", "e"] && tolerant?.smallText.count == 5)
        check("evidence: a sample is capped, a negative count is zero or the samples", tolerant?.lowContrast.samples.first?.count == QAPageEvidence.sampleLimit && tolerant?.lowContrast.count == 1)
        check("evidence: an absurd count is capped, a tally of the wrong type is empty", tolerant?.clipped.count == 1_000_000 && tolerant?.smallTargets == QAPageEvidence.Tally())
        check("evidence: no load time and a negative width are nothing", tolerant?.loadMilliseconds == nil && tolerant?.horizontalScrollPixels == 0)
        check("evidence: a load time of zero is no load time", QAPageEvidence.parse(json(["qaPageEvidence": 1, "loadMilliseconds": 0]))?.loadMilliseconds == nil)
    }

    func checkDefensiveRequestReading() {
        // Reading the new fields defensively
        func request(_ path: Any, _ initiator: Any = "fetch", _ milliseconds: Any = 100) -> [String: Any] { ["path": path, "initiator": initiator, "milliseconds": milliseconds] }
        let five = QAPageEvidence.parse(json(["qaPageEvidence": 1, "requestCount": 2, "slowestRequests": (1...5).map { request("/r\($0)", "fetch", 1000 - $0) }]))
        check("evidence: at most three requests are kept, the first three, and the count is never below what was kept", five?.slowestRequests.map(\.path) == ["/r1", "/r2", "/r3"] && five?.requestCount == 3)
        let rude = QAPageEvidence.parse(json(["qaPageEvidence": 1, "requestCount": 99_999_999, "interactiveControls": 99_999_999,
                                              "slowestRequests": [request(5), request("   "), request("?only=a-query"), "text", ["path": "/no-time"], request(String(repeating: "p", count: 500)),
                                                                  request("/neg", "script", -7), request("/huge", "img", 99_999_999_999), request("/cut-by-the-cap")] as [Any]]))
        check("evidence: a request with no readable path or time, or that is not an object, is skipped; the rest are kept in order up to three",
              rude?.slowestRequests.map(\.path) == [String(repeating: "p", count: QAPageEvidence.sampleLimit - 1) + "…", "/neg", "/huge"])
        check("evidence: a path is cut at the sample limit, a negative time is zero, an absurd time and count are capped",
              rude?.slowestRequests.map(\.milliseconds) == [100, 0, 3_600_000] && rude?.requestCount == 100_000 && rude?.interactiveControls == 1_000_000)
        let gaps = QAPageEvidence.parse(json(["qaPageEvidence": 1, "slowestRequests": [request("/a"), request("/b", NSNull())] as [Any]]))
        check("evidence: an initiator of the wrong type is other", gaps?.slowestRequests.map(\.initiator) == ["fetch", "other"])
        let mixed = QAPageEvidence.parse(json(["qaPageEvidence": 1, "slowestRequests": "many", "requestCount": "ten", "withoutStableId": "some", "interactiveControls": [1]]))
        check("evidence: new fields of the wrong type are none", mixed == QAPageEvidence())
        let fewer = QAPageEvidence.parse(json(["qaPageEvidence": 1, "interactiveControls": 1, "withoutStableId": tally(4, ["a", "b"])]))
        check("evidence: there are never fewer controls than controls without an identifier", fewer?.withoutStableId.count == 4 && fewer?.interactiveControls == 4)
        let manyIds = QAPageEvidence.parse(json(["qaPageEvidence": 1, "withoutStableId": tally(9, (1...8).map { "button @\($0),1" })]))
        check("evidence: at most five samples of controls without an identifier", manyIds?.withoutStableId.count == 9 && manyIds?.withoutStableId.samples.count == 5)
    }

    func checkStoredEvidence() {
        // Stored by an earlier version: none of the new fields exist
        let old = "{\"smallText\":{\"count\":1,\"samples\":[\"p 9px @1,1\"]},\"lowContrast\":{\"count\":0,\"samples\":[]},\"clipped\":{\"count\":0,\"samples\":[]},\"smallTargets\":{\"count\":0,\"samples\":[]},"
            + "\"beyondRightEdge\":{\"count\":0,\"samples\":[]},\"unlabeledControls\":{\"count\":0,\"samples\":[]},\"skippedHeadings\":{\"count\":0,\"samples\":[]},\"horizontalScrollPixels\":0,\"loadMilliseconds\":840}"
        let decodedOld = try? JSONDecoder().decode(QAPageEvidence.self, from: Data(old.utf8))
        check("evidence: JSON stored before the request timings and the identifier tally existed still decodes, with none of them",
              decodedOld != nil && decodedOld?.smallText.count == 1 && decodedOld?.loadMilliseconds == 840 && decodedOld?.requestCount == 0 && decodedOld?.slowestRequests.isEmpty == true
                  && decodedOld?.withoutStableId == QAPageEvidence.Tally() && decodedOld?.interactiveControls == 0 && decodedOld?.timingSummary.isEmpty == true && decodedOld?.automationSummary.isEmpty == true)
        let oldNoLoad = old.replacingOccurrences(of: ",\"loadMilliseconds\":840", with: "")
        check("evidence: ... and so does JSON with no load time either", (try? JSONDecoder().decode(QAPageEvidence.self, from: Data(oldNoLoad.utf8)))?.loadMilliseconds == nil)
        check("evidence: JSON of an old version missing an old field is still refused", (try? JSONDecoder().decode(QAPageEvidence.self, from: Data(old.replacingOccurrences(of: "\"clipped\":{\"count\":0,\"samples\":[]},", with: "").utf8))) == nil)
    }

    func checkFactsAreNotDefects() {
        // Facts, not defects
        var busy = QAPageEvidence()
        busy.requestCount = 500
        busy.slowestRequests = [.init(path: "/api/orders", initiator: "fetch", milliseconds: 9000)]
        busy.withoutStableId = QAPageEvidence.Tally(count: 40, samples: ["button @8,8"])
        busy.interactiveControls = 40
        check("evidence: slow requests and controls without an identifier do not make a page unclean, and the summary of problems stays empty", busy.isClean && busy.summary.isEmpty)
        check("evidence: ... while the page's real problems still do", { var flaggedToo = busy; flaggedToo.smallText = QAPageEvidence.Tally(count: 1, samples: []); return !flaggedToo.isClean && flaggedToo.summary.hasPrefix("- Elements with text smaller than 12 px: 1") }())
    }

    func checkTimingAndAutomationSummaries() {
        let parsed = QAPageEvidence.parse(json(scriptReply))
        // The two summaries
        check("timing summary: none for a page whose requests were not timed", QAPageEvidence().timingSummary.isEmpty && QAPageEvidence(loadMilliseconds: 800).timingSummary.isEmpty)
        check("timing summary: the count, then the slowest first", parsed?.timingSummary == "14 requests timed; slowest: /api/orders (fetch) 1240 ms; /static/app.js (script) 310 ms")
        check("timing summary: one request, and none worth naming",
              QAPageEvidence(requestCount: 1).timingSummary == "1 request timed, none took 50 ms or more" && QAPageEvidence(requestCount: 7).timingSummary == "7 requests timed, none took 50 ms or more")
        check("automation summary: none for a page with no controls", QAPageEvidence().automationSummary.isEmpty)
        check("automation summary: how many of how many, with the samples",
              parsed?.automationSummary == "Buttons, links and fields: 24; with no id, name, test attribute (data-testid, data-test, data-qa, data-cy), aria-label or text label, so automation could only find them by position: 3 (e.g. button @8,100; a @40,100)")
        check("automation summary: every control identified, and a count without samples",
              QAPageEvidence(interactiveControls: 2).automationSummary == "Buttons, links and fields: 2; every one has an id, a name, a test attribute or a label"
                  && QAPageEvidence(withoutStableId: QAPageEvidence.Tally(count: 2, samples: []), interactiveControls: 5).automationSummary.hasSuffix("by position: 2"))
    }

    func checkProblemSummary() {
        let parsed = QAPageEvidence.parse(json(scriptReply))
        check("evidence: a clean page has an empty summary", QAPageEvidence().summary.isEmpty && QAPageEvidence().isClean && QAPageEvidence(loadMilliseconds: 900).summary.isEmpty)
        let lines = parsed?.summary.components(separatedBy: "\n") ?? []
        check("evidence: one line for each kind of problem, with the count and the samples, in a fixed order",
              lines.count == 6 && lines[0] == "- Elements with text smaller than 12 px: 3 (e.g. p \"Fine print\" 9px @10,40; span \"x\" 8px @1,1)"
                  && lines[1].hasPrefix("- Elements with text contrast below 4.5:1: 1") && lines[2].hasPrefix("- Click targets smaller than 24x24 px: 2")
                  && lines[3].hasPrefix("- The page scrolls sideways: it is 1008 px wider than the window; elements past the right edge: 1") && lines[4].hasPrefix("- Controls without an accessible name or label: 1")
                  && lines[5].hasPrefix("- Skipped heading levels: 1"))
        check("evidence: a kind of problem that did not occur has no line", !(parsed?.summary.contains("clipped") ?? true))
        check("evidence: a page that is not clean is not called clean", parsed?.isClean == false && QAPageEvidence(horizontalScrollPixels: 5).isClean == false)
    }

    func checkScriptShape() {
        let script = QAPageEvidence.script
        check("evidence script: an immediately invoked function that returns JSON", script.hasPrefix("(function") && script.hasSuffix("})()") && script.contains("JSON.stringify(out)"))
    }

    func checkScriptPrivacy() {
        let script = QAPageEvidence.script
        check("evidence script: it never reads what a person typed", !script.contains(".value") && !script.contains("innerHTML") && !script.contains("outerHTML") && !script.contains("innerText"))
        check("evidence script: it reads the timings of the requests, keeps their path alone, and shares the limits with the reader",
              script.contains("performance.getEntriesByType('resource')") && script.contains(".pathname") && script.contains("MAX_REQUESTS = 3") && script.contains("SLOW_REQUEST_MS = 50")
                  && !script.contains("location.search") && !script.contains(".search") && !script.contains(".hash"))
    }
}
