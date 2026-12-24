import XCTest
@testable import MarkView

extension QAPageEvidenceChecks {
    func checkIdentifiers() {
        let identified = measure("identifiers", body: """
        <button style="width:60px;height:30px">Save</button>
        <button id="export" style="width:30px;height:30px"></button>
        <button data-testid="menu" style="width:30px;height:30px"></button>
        <button data-test="a" style="width:30px;height:30px"></button>
        <button data-qa="b" style="width:30px;height:30px"></button>
        <button data-cy="c" style="width:30px;height:30px"></button>
        <input type="text" name="q" style="height:30px">
        <button aria-label="Close" style="width:30px;height:30px"></button>
        <a href="/orders" style="display:inline-block;padding:10px">Orders</a>
        <input type="hidden" name="csrf">
        <a name="top" style="display:inline-block;width:30px;height:30px"></a>
        <div role="button" style="width:60px;height:30px">Run</div>
        <select aria-label="Sort" style="height:30px"><option>One</option></select>
        <button style="display:none"></button>
        <label>Email <input type="email" style="height:30px"></label>
        <input type="text" placeholder="Search" style="height:30px">
        <button style="width:30px;height:30px"><svg width="16" height="16"><path d="M0 0h16v16H0z"/></svg></button>
        <a href="/pic" style="display:inline-block;padding:10px"><img alt="" width="16" height="16" src="\(tinyGif)"></a>
        <input type="text" style="height:30px">
        <div role="button" style="width:30px;height:30px"></div>
        <span role="link" style="display:inline-block;width:30px;height:30px"></span>
        <textarea style="height:40px;width:100px"></textarea>
        <select style="height:30px"><option>One</option></select>
        """)
        let e = identified.evidence
        check("identifiers: the seven controls with no id, name, test attribute, aria-label or text label are counted among twenty", e?.withoutStableId.count == 7 && e?.interactiveControls == 20, identified.raw)
        check("identifiers: the samples are the first five, by tag and place, in page order",
              e?.withoutStableId.samples.count == 5 && e?.withoutStableId.samples.map { $0.split(separator: " ")[0] } == ["button", "a", "input[text]", "div", "span"], identified.raw)
        check("identifiers: a control with only an id, a name or a test attribute is unlabeled but identifiable, so the two tallies differ", e?.unlabeledControls.count == 13, identified.raw)
        check("identifiers: they are facts, not defects: nothing else is flagged", e?.smallText.count == 0 && e?.lowContrast.count == 0 && e?.clipped.count == 0, identified.raw)
        check("identifiers: the summary says how many of how many", e?.automationSummary.hasPrefix("Buttons, links and fields: 20; with no id, name, test attribute") == true
              && e?.automationSummary.contains("by position: 7 (e.g. button @") == true, e?.automationSummary ?? "")
    }

    func checkIdentifiedPages() {
        let allNamed = measure("every control identified", body: "<button id=\"a\" style=\"width:30px;height:30px\"></button><a href=\"/x\" style=\"display:inline-block;padding:10px\">Home</a>")
        check("identifiers: a page whose controls all have an id or a label has none to report",
              allNamed.evidence?.withoutStableId.count == 0 && allNamed.evidence?.interactiveControls == 2
                  && allNamed.evidence?.automationSummary == "Buttons, links and fields: 2; every one has an id, a name, a test attribute or a label", allNamed.raw)
        let none = measure("no controls", body: "<p>Just text.</p>")
        check("identifiers: a page with no controls says nothing about them", none.evidence?.interactiveControls == 0 && none.evidence?.automationSummary.isEmpty == true, none.raw)
    }

    func checkUnidentifiedTypedValues() {
        let typed = measure("typed values in unidentified fields", body: """
        <input type="password" style="width:60px;height:30px">
        <input type="text" style="width:60px;height:30px" value="prefilled-attribute-secret">
        <textarea style="width:60px;height:30px">default-text-in-textarea</textarea>
        <select style="width:60px;height:30px"><option>option-text-secret</option></select>
        """, before: """
        var fields = document.querySelectorAll('input,textarea');
        fields[0].value = 'hunter2-TYPED'; fields[1].value = 'alice@example.com-TYPED'; fields[2].value = 'typed-in-textarea';
        """)
        let leaks = ["hunter2", "alice@example", "prefilled-attribute-secret", "default-text-in-textarea", "typed-in-textarea", "option-text-secret", "TYPED"]
        check("identifiers: the typed and default values of fields are not in the result", leaks.allSatisfy { !typed.raw.contains($0) }, typed.raw)
        check("identifiers: the fields themselves are counted, by tag and type",
              typed.evidence?.withoutStableId.count == 4 && typed.evidence?.withoutStableId.samples.map { $0.split(separator: " ")[0] } == ["input[password]", "input[text]", "textarea", "select"], typed.raw)
    }
}
