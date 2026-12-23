import XCTest
@testable import MarkView

extension QAPageEvidenceChecks {
    func checkClippedContent() {
        let clipped = measure("clipped", body: """
        <div style="width:120px;height:20px;overflow:hidden">A very long sentence that wraps onto several lines and so does not fit this small box</div>
        <div style="width:120px;height:20px;overflow:auto">Scrolling sentence that wraps onto several lines and is therefore not cut off silently</div>
        <div style="width:80px;overflow:hidden;white-space:nowrap;text-overflow:ellipsis">Truncated with an ellipsis for sure</div>
        <div style="width:300px;height:100px;overflow:hidden">Fits</div>
        """)
        let e = clipped.evidence
        check("clipped: the box that hides its overflow and the truncated line are reported, the scrolling box and the box that fits are not", e?.clipped.count == 2, clipped.raw)
        check("clipped: the sample says how much content is in how much room",
              e?.clipped.samples.first?.hasPrefix("div \"A very long sentence that wraps onto se…\" content 120x") == true && e?.clipped.samples.first?.contains("px in 120x20px @8,8") == true, clipped.raw)
        check("clipped: the truncated line is the second", e?.clipped.samples.last?.contains("Truncated with an ellipsis") == true && !(e?.clipped.samples.joined().contains("Scrolling sentence") ?? true), clipped.raw)
    }

    func checkClickTargets() {
        let targets = measure("click targets", body: """
        <button aria-label="Close one" style="width:10px;height:10px;padding:0;border:0;background:#333"></button>
        <button aria-label="Close two" style="width:10px;height:10px;padding:0;border:0;background:#333"></button>
        <a href="/x" aria-label="Tiny link" style="display:inline-block;width:20px;height:30px"></a>
        <button aria-label="Exactly" style="width:24px;height:24px;padding:0;border:0"></button>
        <button aria-label="Large" style="width:44px;height:44px"></button>
        <input type="checkbox" aria-label="Small box" style="width:13px;height:13px">
        <button disabled aria-label="Disabled" style="width:8px;height:8px"></button>
        """)
        let e = targets.evidence
        check("click targets: the two 10x10 buttons, the 20 px wide link and the bare checkbox are counted; 24x24, 44x44 and a disabled button are not", e?.smallTargets.count == 4, targets.raw)
        check("click targets: the sample names the element and its size", e?.smallTargets.samples.first?.hasPrefix("button 10x10px @8,") == true && e?.smallTargets.samples.contains { $0.hasPrefix("a 20x30px @") } == true, targets.raw)
        check("click targets: the checkbox is described by its type", e?.smallTargets.samples.contains { $0.hasPrefix("input[checkbox] 13x13px @") } == true, targets.raw)
        check("click targets: the named buttons are not reported as unlabeled", e?.unlabeledControls.count == 0, targets.raw)
    }

    func checkWidePage() {
        let wide = measure("wide page", body: """
        <div style="width:2000px;height:20px;background:#ddd"><div style="margin-left:1500px;width:100px">far child</div></div>
        <p>Normal</p>
        <div style="position:fixed;left:1200px;top:0;width:50px;height:20px">fixed</div>
        """)
        let width = Int((page.eval("document.documentElement.clientWidth").value as? NSNumber)?.intValue ?? -1)
        let e = wide.evidence
        check("wide page: the window is as wide as the fixture assumes", (900...1000).contains(width), "\(width)")
        check("wide page: the page is reported as wider than the window by exactly the overflow", e.map { abs($0.horizontalScrollPixels - (2008 - width)) <= 1 } == true, wide.raw)
        check("wide page: only the outermost element past the edge is named, not its far child or the fixed one",
              e?.beyondRightEdge.count == 1 && e?.beyondRightEdge.samples.first?.hasPrefix("div \"far child\" right edge at 2008px @8,8") == true, wide.raw)
        check("wide page: the summary says so", e?.summary.contains("The page scrolls sideways: it is \(e?.horizontalScrollPixels ?? -1) px wider than the window") == true, wide.raw)

        let hidden = measure("wide page with sideways scrolling switched off", body: "<div style=\"width:2000px;height:20px;background:#ddd\">wide</div>", bodyStyle: "overflow-x:hidden")
        check("wide page: a page that cannot scroll sideways is not reported as scrolling", hidden.evidence?.horizontalScrollPixels == 0 && hidden.evidence?.beyondRightEdge.count == 0, hidden.raw)
    }
}
