import XCTest
@testable import MarkView

/// The sample document and code, and the page scripts that read their colours.
extension ThemeWebSuite {
    static let markdown = """
    # First heading

    Some text with a [link](https://example.com), `inline code`, **bold** and *italic* words.

    ## Second heading

    > A quote that is set apart.

    ### Third heading

    | Name | Value |
    |------|-------|
    | one  | 1     |
    | two  | 2     |

    ```swift
    // a comment
    func greet(_ name: String) -> String { return "Hello, \\(name)" + String(42) }
    ```

    ---

    - a list item
    - another list item
    """

    /// What the sampled elements are called and where they are (the page before themes had all of them).
    static let probes: [(String, String)] = [
        ("html", "html"), ("body", "body"), ("container", ".editor-container"), ("toolbar", ".wysiwyg-toolbar"),
        ("toolbar-button", ".wysiwyg-toolbar button"), ("mode-label", ".wysiwyg-toolbar .mode-label"), ("toolbar-sep", ".wysiwyg-toolbar .sep"),
        ("rendered", ".editor-rendered"), ("source", ".editor-input"), ("h1", ".editor-rendered h1"), ("h2", ".editor-rendered h2"),
        ("h3", ".editor-rendered h3"), ("p", ".editor-rendered p"), ("link", ".editor-rendered a"), ("quote", ".editor-rendered blockquote"),
        ("inline-code", ".editor-rendered p code"), ("pre", ".editor-rendered pre"), ("pre-code", ".editor-rendered pre code"),
        ("th", ".editor-rendered th"), ("td", ".editor-rendered td"), ("hr", ".editor-rendered hr"), ("li", ".editor-rendered li"),
        ("token-comment", ".token.comment"), ("token-keyword", ".token.keyword"), ("token-string", ".token.string"),
        ("token-number", ".token.number"), ("token-function", ".token.function"), ("token-punctuation", ".token.punctuation"),
        ("find-bar", ".find-bar"), ("find-input", ".find-bar input"), ("find-button", ".find-bar button"),
        ("format-bar", ".format-bar"), ("format-button", ".format-bar button"), ("feature-menu", ".feature-menu"),
        ("feature-item", ".feature-menu-item"), ("more-menu", ".editor-more-menu"), ("insight-bar", ".insight-status-bar"),
        ("arch-toolbar", ".arch-toolbar"), ("arch-button", ".arch-btn"), ("empty-title", ".editor-empty-title"),
    ]
    static let sampleScript = """
    const probes = [\(probes.map { "[\"\($0.0)\", \"\($0.1)\"]" }.joined(separator: ", "))];
    const sides = ['Top', 'Bottom', 'Left'];
    const out = {};
    for (const [name, selector] of probes) {
      const el = document.querySelector(selector);
      if (!el) { out[name] = null; continue; }
      const cs = getComputedStyle(el), o = { color: cs.color, backgroundColor: cs.backgroundColor, textShadow: cs.textShadow, boxShadow: cs.boxShadow };
      // A border colour only counts where a border is drawn (otherwise it is just the text colour).
      sides.forEach(function (side) { o['border' + side + 'Color'] = (cs['border' + side + 'Style'] !== 'none' && parseFloat(cs['border' + side + 'Width']) > 0) ? cs['border' + side + 'Color'] : '-'; });
      o.outlineColor = (cs.outlineStyle !== 'none' && parseFloat(cs.outlineWidth) > 0) ? cs.outlineColor : '-';
      out[name] = o;
    }
    return JSON.stringify(out);
    """

    /// The code view (CodeMirror): the editor, its text, its gutter and every coloured token by its text.
    static let codeSource = "func greet() -> String {\n    let n = 42 // a comment\n    return \"Hello\" + String(n)\n}\n"
    static let codeSampleScript = """
    const out = {};
    const sides = function (cs) { return { color: cs.color, backgroundColor: cs.backgroundColor }; };
    [['cm-editor', '.cm-editor'], ['cm-content', '.cm-content'], ['cm-gutters', '.cm-gutters'], ['cm-line', '.cm-line'], ['cm-gutter-element', '.cm-lineNumbers .cm-gutterElement']].forEach(function (p) {
      const el = document.querySelector(p[1]);
      out[p[0]] = el ? sides(getComputedStyle(el)) : null;
    });
    document.querySelectorAll('.cm-line span').forEach(function (span) {
      const text = span.textContent.trim();
      if (text && !out['span:' + text]) out['span:' + text] = sides(getComputedStyle(span));
    });
    return JSON.stringify(out);
    """
}
