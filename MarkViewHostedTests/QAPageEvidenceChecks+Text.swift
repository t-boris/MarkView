import XCTest
@testable import MarkView

extension QAPageEvidenceChecks {
    func checkCleanPage() {
        let clean = measure("clean page", body: """
        <h1>Orders</h1>
        <h2>Open requests</h2>
        <p>Ordinary paragraph text in sixteen pixels with <a href="/orders/1">an inline link inside the sentence</a> that is not a click target of its own.</p>
        <p style="font-size:12px">Exactly twelve pixels is not small.</p>
        <p style="color:#767676">Grey text at 4.54 to 1 passes.</p>
        <div style="background:#1a1a1a;color:#fff;padding:8px">White on near black.</div>
        <div style="background:#222"><p style="color:#eee;margin:4px">Light text on a dark ancestor.</p></div>
        <div style="background:linear-gradient(#fff,#000);color:#999;padding:8px">Text on a gradient is not judged.</div>
        <label for="name">Name</label> <input id="name" type="text" style="height:30px;width:200px">
        <label style="display:inline-block;padding:6px 8px"><input type="checkbox" style="margin:0"> Remember me</label>
        <button style="width:100px;height:40px">Save</button>
        <a href="/home" style="display:inline-block;padding:12px">Home</a>
        <div style="overflow:auto;width:300px;height:60px"><div style="width:900px">A wide table inside its own scrolling box</div></div>
        <div style="overflow:hidden;width:300px"><p>Overflow hidden around content that fits.</p></div>
        <div style="overflow:auto;width:120px;height:20px">A very long sentence that scrolls inside this box instead of being cut.</div>
        <a href="#top" style="position:absolute;left:-9999px;top:0">Skip to content</a>
        <a href="/sr" style="position:absolute;width:1px;height:1px;overflow:hidden;clip:rect(0 0 0 0)">Screen reader only</a>
        <p style="display:none;font-size:9px;color:#eee">Hidden small text</p>
        <p style="visibility:hidden;font-size:9px">Invisible small text</p>
        <p style="opacity:0;font-size:9px">Transparent small text</p>
        <button aria-label="Close" style="width:32px;height:32px"></button>
        <button style="width:32px;height:32px"><svg width="16" height="16"><title>Menu</title><path d="M0 0h16v16H0z"/></svg></button>
        <a href="/profile" style="display:inline-block;padding:10px"><img alt="Profile" width="16" height="16" src="\(tinyGif)"></a>
        <select aria-label="Sort" style="height:30px"><option>A</option></select>
        <input type="text" placeholder="Search" style="height:30px">
        <input type="submit" value="Send" style="height:30px;width:80px">
        <h3>Details</h3>
        """)
        check("clean page: the result is readable", clean.evidence != nil, clean.raw)
        check("clean page: nothing is reported, whatever looks like a problem is not one", clean.evidence?.isClean == true && clean.evidence?.summary.isEmpty == true, clean.raw)
        check("clean page: ... text of exactly 12 px, 4.54:1 grey, scrolling boxes, hidden and off-screen elements and inline links included",
              clean.evidence?.smallText.count == 0 && clean.evidence?.lowContrast.count == 0 && clean.evidence?.clipped.count == 0 && clean.evidence?.smallTargets.count == 0
                  && clean.evidence?.unlabeledControls.count == 0 && clean.evidence?.skippedHeadings.count == 0, clean.raw)
        check("clean page: the page does not scroll sideways", clean.evidence?.horizontalScrollPixels == 0 && clean.evidence?.beyondRightEdge.count == 0, clean.raw)
        let load = clean.evidence?.loadMilliseconds
        check("clean page: the load time is a real time or absent", load == nil || (1...120_000).contains(load!), String(describing: load))
    }

    func checkSmallText() {
        let small = measure("small text", body: """
        <p style="font-size:9px">Fine print terms</p>
        <p style="font-size:11px">Eleven pixel caption</p>
        <p>Normal text</p>
        """)
        let e = small.evidence
        check("small text: both texts under 12 px are counted", e?.smallText.count == 2, small.raw)
        check("small text: the sample names the element, its text and its size",
              e?.smallText.samples.first?.hasPrefix("p \"Fine print terms\" 9px @8,") == true && e?.smallText.samples.last?.contains("\"Eleven pixel caption\" 11px") == true, small.raw)
        check("small text: nothing else is reported", e?.lowContrast.count == 0 && e?.clipped.count == 0 && e?.smallTargets.count == 0 && e?.unlabeledControls.count == 0, small.raw)
    }

    func checkContrast() {
        let contrast = measure("contrast", body: """
        <p style="color:#bbb">Light grey on white</p>
        <p style="color:#777">Grey at 4.48 to 1</p>
        <p style="color:#767676">Grey at 4.54 to 1</p>
        <div style="background:#ffcc00"><p style="color:#fff;margin:4px">White on yellow</p></div>
        <div style="background:#222"><p style="color:#333;margin:4px">Dark on dark</p></div>
        <div style="background:#222"><p style="color:#eee;margin:4px">Light on dark</p></div>
        <p style="color:rgba(0,0,0,0.25)">Translucent black over white</p>
        """)
        let e = contrast.evidence
        check("contrast: the five texts below 4.5:1 are counted, the two that pass are not", e?.lowContrast.count == 5 && e?.lowContrast.samples.count == 5, contrast.raw)
        check("contrast: light grey on white reads 1.92:1", e?.lowContrast.samples.first?.contains("\"Light grey on white\" 1.92:1") == true, contrast.raw)
        check("contrast: 4.48:1 is reported as under 4.5 and 4.54:1 is not reported",
              e?.lowContrast.samples.contains { $0.contains("Grey at 4.48 to 1") && $0.contains("4.48:1") } == true && e?.lowContrast.samples.contains { $0.contains("4.54 to 1") } == false, contrast.raw)
        check("contrast: the colour behind the text is found through transparent ancestors",
              e?.lowContrast.samples.contains { $0.contains("White on yellow") } == true && e?.lowContrast.samples.contains { $0.contains("Dark on dark") } == true
                  && e?.lowContrast.samples.contains { $0.contains("Light on dark") } == false, contrast.raw)
        check("contrast: a translucent text colour is mixed with its background", e?.lowContrast.samples.contains { $0.contains("Translucent black") } == true, contrast.raw)
        check("contrast: nothing else is reported", e?.smallText.count == 0 && e?.clipped.count == 0, contrast.raw)
    }

    func checkHeadings() {
        let headings = measure("headings", body: """
        <h1>Alpha</h1><h3>Bravo</h3><h2>Charlie</h2><h4 style="display:none">Hidden</h4><h5>Delta</h5><h6>Echo</h6>
        <div role="heading" aria-level="2">Foxtrot</div>
        """)
        let e = headings.evidence
        check("headings: an h3 after an h1 and an h5 after an h2 are skipped levels; going back up, going down one level and a hidden heading are not",
              e?.skippedHeadings.count == 2, headings.raw)
        check("headings: the sample says what it followed", e?.skippedHeadings.samples.first?.hasPrefix("h3 \"Bravo\" after h1 @") == true && e?.skippedHeadings.samples.last?.hasPrefix("h5 \"Delta\" after h2 @") == true, headings.raw)
    }
}
