import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// End-to-End QA (feature end-to-end-qa, REQ-008, REQ-007): what the runner measures on a web page, in the page itself, as evidence for the
// step-by-step review. The assistant sees the screenshot; these numbers tell it what the picture cannot (a font of 9 px, a contrast of
// 1.9:1, a button without a name). Two more kinds of fact serve an administration application: how long the page's requests took, and how
// many of its controls automation could only find by position. They are facts, not defects: they never make a page unclean. Foundation
// only; the script is checked in a real WKWebView by tools/tests/qa-evidence-web-tests.sh and the reading and the summaries by
// tools/tests/qa-review-tests.sh.

struct QAPageEvidence: Codable, Equatable {
    /// How many elements showed one kind of problem, and a few of them described briefly.
    struct Tally: Codable, Equatable {
        var count = 0
        /// At most `QAPageEvidence.maxSamples`: the element's tag, a short visible text, numbers, and its place on the page in CSS px.
        var samples: [String] = []
    }

    /// Text smaller than 12 px.
    var smallText = Tally()
    /// Text whose contrast against its background is below 4.5:1.
    var lowContrast = Tally()
    /// Content cut off by a container that hides its overflow.
    var clipped = Tally()
    /// Buttons, links and fields smaller than 24x24 CSS px (the label of a checkbox or radio button counts as its target).
    var smallTargets = Tally()
    /// The outermost elements that reach past the right edge of the window; only when the page scrolls sideways.
    var beyondRightEdge = Tally()
    /// Buttons, links and fields with no accessible name or label.
    var unlabeledControls = Tally()
    /// Headings that jump down more than one level (an h2 followed by an h4).
    var skippedHeadings = Tally()
    /// How much wider than the window the page is, in CSS px; 0 when it does not scroll sideways.
    var horizontalScrollPixels = 0
    /// The page's own load time as the browser reports it; nil when it reports none.
    var loadMilliseconds: Int? = nil
    /// How many requests the browser timed for the page: the document and what it loaded or fetched since (the browser keeps the first 250).
    var requestCount = 0
    /// The slowest of those requests, slowest first: at most `maxRequests`, none faster than `slowRequestMilliseconds`.
    var slowestRequests: [Request] = []
    /// Buttons, links and fields with no id, name, test attribute (data-testid, data-test, data-qa, data-cy), aria-label or text label:
    /// automation could only find them by their position.
    var withoutStableId = Tally()
    /// How many buttons, links and fields the page has, whatever they are named: what `withoutStableId` is a part of.
    var interactiveControls = 0
    /// Elements that open with a mouse click (the outermost with a pointer cursor) but are no button, link or field, hold none and cannot
    /// be focused: a keyboard cannot reach them (BUG-130).
    var mouseOnly = Tally()

    /// One request, as the browser timed it. The address never carries a query string or a fragment.
    struct Request: Codable, Equatable {
        /// The path of the address, for example `/api/orders`.
        var path: String
        /// What started it as the browser names it: `navigation` for the document itself, `fetch`, `xmlhttprequest`, `script`, `img`, `css`...
        var initiator: String
        var milliseconds: Int
    }

    static let maxSamples = 5
    /// A sample is at most this long when it is read back, whatever the page sent.
    static let sampleLimit = 120
    static let maxRequests = 3
    /// A request faster than this is not worth naming.
    static let slowRequestMilliseconds = 50

    /// Whether no visual or structural problem was flagged. Slow requests and controls without an identifier are facts for the review of an
    /// administration application, not problems of the page, and do not count here.
    var isClean: Bool {
        horizontalScrollPixels == 0 && [smallText, lowContrast, clipped, smallTargets, beyondRightEdge, unlabeledControls, mouseOnly, skippedHeadings].allSatisfy { $0.count == 0 }
    }

    /// Compact lines for the prompt; empty when nothing was flagged. The load time is not a problem in itself and is left to the caller.
    var summary: String {
        var lines: [String] = []
        func line(_ title: String, _ tally: Tally) {
            guard tally.count > 0 else { return }
            let samples = tally.samples.isEmpty ? "" : " (e.g. " + tally.samples.joined(separator: "; ") + ")"
            lines.append("- \(title): \(tally.count)\(samples)")
        }
        line("Elements with text smaller than 12 px", smallText)
        line("Elements with text contrast below 4.5:1", lowContrast)
        line("Elements clipped or overflowing their container", clipped)
        line("Click targets smaller than 24x24 px", smallTargets)
        if horizontalScrollPixels > 0 { lines.append(sidewaysScrollLine) }
        line("Controls without an accessible name or label", unlabeledControls)
        line("Elements that open with a mouse click but are no button or link and a keyboard cannot reach", mouseOnly)
        line("Skipped heading levels", skippedHeadings)
        return lines.joined(separator: "\n")
    }

    private var sidewaysScrollLine: String {
        var text = "- The page scrolls sideways: it is \(horizontalScrollPixels) px wider than the window"
        if beyondRightEdge.count > 0 {
            text += "; elements past the right edge: \(beyondRightEdge.count)"
            if !beyondRightEdge.samples.isEmpty { text += " (e.g. " + beyondRightEdge.samples.joined(separator: "; ") + ")" }
        }
        return text
    }

    /// One line for the prompt on how long the page's requests took; empty when the browser timed none. For example
    /// `14 requests timed; slowest: /api/orders (fetch) 1240 ms; /static/app.js (script) 310 ms`.
    var timingSummary: String {
        guard requestCount > 0 else { return "" }
        let timed = "\(requestCount) \(requestCount == 1 ? "request" : "requests") timed"
        if slowestRequests.isEmpty { return "\(timed), none took \(QAPageEvidence.slowRequestMilliseconds) ms or more" }
        return timed + "; slowest: " + slowestRequests.map { "\($0.path) (\($0.initiator)) \($0.milliseconds) ms" }.joined(separator: "; ")
    }

    /// One line for the prompt on how many controls automation could only find by position; empty when the page has no controls.
    var automationSummary: String {
        guard interactiveControls > 0 else { return "" }
        let total = "Buttons, links and fields: \(interactiveControls)"
        guard withoutStableId.count > 0 else { return total + "; every one has an id, a name, a test attribute or a label" }
        let samples = withoutStableId.samples.isEmpty ? "" : " (e.g. " + withoutStableId.samples.joined(separator: "; ") + ")"
        return total + "; with no id, name, test attribute (data-testid, data-test, data-qa, data-cy), aria-label or text label, so automation could only find them by position: \(withoutStableId.count)\(samples)"
    }

    // MARK: Reading the answer

    /// What the script returned: its JSON text (what `evaluateJavaScript` gives back) or the object already read. Nil when it is not the
    /// JSON the script returns, or when the script failed half way, because a half measurement would read as a clean page.
    static func parse(_ answer: Any?) -> QAPageEvidence? {
        guard let root = object(of: answer),
              (root["qaPageEvidence"] as? NSNumber)?.intValue == 1, (root["failed"] as? Bool) != true else { return nil }
        func tally(_ key: String) -> Tally { Self.tally(root[key]) }
        let slowest = slowestRequests(root["slowestRequests"])
        let withoutStableId = tally("withoutStableId")
        return QAPageEvidence(
            smallText: tally("smallText"), lowContrast: tally("lowContrast"), clipped: tally("clipped"), smallTargets: tally("smallTargets"),
            beyondRightEdge: tally("beyondRightEdge"), unlabeledControls: tally("unlabeledControls"), skippedHeadings: tally("skippedHeadings"),
            horizontalScrollPixels: whole(root["horizontalScrollPixels"], max: 100_000) ?? 0,
            loadMilliseconds: whole(root["loadMilliseconds"], max: 3_600_000).flatMap { $0 > 0 ? $0 : nil },
            requestCount: Swift.max(whole(root["requestCount"], max: 100_000) ?? 0, slowest.count), slowestRequests: slowest,
            withoutStableId: withoutStableId, interactiveControls: Swift.max(whole(root["interactiveControls"], max: 1_000_000) ?? 0, withoutStableId.count),
            mouseOnly: tally("mouseOnly"))
    }

    private static func object(of answer: Any?) -> [String: Any]? {
        guard let text = answer as? String else { return answer as? [String: Any] }
        do {
            return try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
        } catch {
            // Text that is not JSON is not evidence; the error may quote the page, so only its code is logged.
            AppLog.app.debug("QA page evidence is not JSON (code \((error as NSError).code, privacy: .public))")
            return nil
        }
    }

    private static func whole(_ value: Any?, max: Double) -> Int? {
        guard let number = value as? NSNumber else { return nil }
        return Int(Swift.max(0, Swift.min(number.doubleValue, max)))
    }

    private static func short(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text.count > sampleLimit ? String(text.prefix(sampleLimit - 1)) + "…" : text
    }

    private static func tally(_ value: Any?) -> Tally {
        guard let object = value as? [String: Any] else { return Tally() }
        let samples = ((object["samples"] as? [Any]) ?? []).compactMap(short).prefix(maxSamples)
        return Tally(count: Swift.max(whole(object["count"], max: 1_000_000) ?? 0, samples.count), samples: Array(samples))
    }

    /// A request is kept by its path alone: whatever follows a "?" or a "#" is cut here as well, whatever the page sent.
    private static func slowestRequests(_ value: Any?) -> [Request] {
        let requests = ((value as? [Any]) ?? []).compactMap { item -> Request? in
            guard let object = item as? [String: Any], let milliseconds = whole(object["milliseconds"], max: 3_600_000),
                  let address = object["path"] as? String,
                  let path = short(String(address.prefix { $0 != "?" && $0 != "#" })) else { return nil }
            return Request(path: path, initiator: short(object["initiator"]) ?? "other", milliseconds: milliseconds)
        }
        return Array(requests.prefix(maxRequests))
    }
}

extension QAPageEvidence {
    /// Reads what was stored by an earlier version too: the request timings, the identifier tally and the mouse-only tally did not exist
    /// then, and are none.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        smallText = try container.decode(Tally.self, forKey: .smallText)
        lowContrast = try container.decode(Tally.self, forKey: .lowContrast)
        clipped = try container.decode(Tally.self, forKey: .clipped)
        smallTargets = try container.decode(Tally.self, forKey: .smallTargets)
        beyondRightEdge = try container.decode(Tally.self, forKey: .beyondRightEdge)
        unlabeledControls = try container.decode(Tally.self, forKey: .unlabeledControls)
        skippedHeadings = try container.decode(Tally.self, forKey: .skippedHeadings)
        horizontalScrollPixels = try container.decode(Int.self, forKey: .horizontalScrollPixels)
        loadMilliseconds = try container.decodeIfPresent(Int.self, forKey: .loadMilliseconds)
        requestCount = try container.decodeIfPresent(Int.self, forKey: .requestCount) ?? 0
        slowestRequests = try container.decodeIfPresent([Request].self, forKey: .slowestRequests) ?? []
        withoutStableId = try container.decodeIfPresent(Tally.self, forKey: .withoutStableId) ?? Tally()
        interactiveControls = try container.decodeIfPresent(Int.self, forKey: .interactiveControls) ?? 0
        mouseOnly = try container.decodeIfPresent(Tally.self, forKey: .mouseOnly) ?? Tally()
    }
}
