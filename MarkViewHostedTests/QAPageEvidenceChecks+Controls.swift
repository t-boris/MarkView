import XCTest
@testable import MarkView

extension QAPageEvidenceChecks {
    func checkIconOnlyControls() {
        let icons = measure("icon-only controls", body: """
        <button style="width:40px;height:40px"><svg width="16" height="16"><path d="M0 0h16v16H0z"/></svg></button>
        <a href="/pic" style="display:inline-block;padding:10px"><img alt="" width="16" height="16" src="\(tinyGif)"></a>
        <button aria-label="Close" style="width:40px;height:40px"></button>
        <button title="Help" style="width:40px;height:40px"></button>
        <button style="width:40px;height:40px"><svg width="16" height="16"><title>Menu</title><path d="M0 0h16v16H0z"/></svg></button>
        <a href="/pic2" style="display:inline-block;padding:10px"><img alt="Profile" width="16" height="16" src="\(tinyGif)"></a>
        <button style="width:80px;height:40px">Save</button>
        <span id="lbl">Delete row</span><button aria-labelledby="lbl" style="width:40px;height:40px"></button>
        """)
        let e = icons.evidence
        check("icon-only controls: the button with only a drawing and the link with an empty alt text are reported; the others have names", e?.unlabeledControls.count == 2, icons.raw)
        check("icon-only controls: the sample is the bare element and its place", e?.unlabeledControls.samples.first?.hasPrefix("button @8,") == true && e?.unlabeledControls.samples.last?.hasPrefix("a @") == true, icons.raw)
    }

    func checkMouseOnlyElements() {
        // BUG-130: a row that opens with the mouse only (a script's click handler, no role, no focus) is what a keyboard cannot reach.
        let mouse = measure("mouse-only elements", body: """
        <table><tr style="cursor:pointer"><td>QA Vendor A</td><td><span>added</span></td></tr></table>
        <div style="cursor:pointer" tabindex="0">Focusable card</div>
        <div style="cursor:pointer"><span>Card with its own control</span> <button>Open</button></div>
        <div role="button" style="cursor:pointer">Row with a role</div>
        <button style="cursor:pointer">Plain button</button>
        <label style="cursor:pointer"><input type="checkbox"> Remember</label>
        <a href="/next" style="cursor:pointer">Next</a>
        """)
        let m = mouse.evidence
        check("mouse-only elements: only the row counts, not its cells, a focusable card, a card that holds a control, a role, a button, a label or a link",
              m?.mouseOnly.count == 1 && m?.mouseOnly.samples.first?.hasPrefix("tr \"QA Vendor A added\"") == true, mouse.raw)
        check("mouse-only elements: the summary names them and the page is not clean",
              m?.summary.contains("- Elements that open with a mouse click but are no button or link and a keyboard cannot reach: 1") == true && m?.isClean == false, mouse.raw)
        check("mouse-only elements: an evidence stored before the tally existed reads as none",
              (try? JSONDecoder().decode(QAPageEvidence.self, from: Data(#"{"smallText":{"count":0,"samples":[]},"lowContrast":{"count":0,"samples":[]},"clipped":{"count":0,"samples":[]},"smallTargets":{"count":0,"samples":[]},"beyondRightEdge":{"count":0,"samples":[]},"unlabeledControls":{"count":0,"samples":[]},"skippedHeadings":{"count":0,"samples":[]},"horizontalScrollPixels":0}"#.utf8)))?.mouseOnly.count == 0)
    }

    func checkFields() {
        let fields = measure("fields", body: """
        <input type="text" style="height:30px;width:200px">
        <label for="a">Name</label><input id="a" type="text" style="height:30px">
        <label>Email <input type="email" style="height:30px"></label>
        <input type="text" aria-label="City" style="height:30px">
        <input type="text" placeholder="Search" style="height:30px">
        <select style="height:30px"><option>One</option></select>
        <textarea style="height:40px;width:200px"></textarea>
        <input type="hidden" name="token">
        <label for="b"> </label><input id="b" type="text" style="height:30px">
        """)
        let f = fields.evidence
        check("fields: the bare field, the select, the text area and the field whose label is empty are reported", f?.unlabeledControls.count == 4, fields.raw)
        check("fields: labelled, wrapped, aria-labelled, placeholder and hidden fields are not",
              f?.unlabeledControls.samples.filter { $0.hasPrefix("input[text] @") }.count == 2 && f?.unlabeledControls.samples.contains { $0.hasPrefix("select @") } == true
                  && f?.unlabeledControls.samples.contains { $0.hasPrefix("textarea @") } == true && f?.unlabeledControls.samples.contains { $0.contains("email") } == false, fields.raw)
    }
}
