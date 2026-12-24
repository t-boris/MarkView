import AppKit
import CoreGraphics
import Foundation
import ImageIO
#if canImport(MarkView)
@testable import MarkView
#endif

/// The native QA behavior shared by the isolated app host and the optional fixture driver.
@MainActor
func runQANativeBehaviorChecks(check: (String, Bool) -> Void) {
    let tree = QANativeCheckTree()

    // What the assistant is shown.
    checkRenderedElements(tree, check: check)
    checkRenderedMenuAndReferences(tree, check: check)
    checkSecureValues(tree, check: check)
    checkNames(tree, check: check)
    checkRows(tree, check: check)

    // Limits.
    checkElementLimits(tree, check: check)
    checkDepthAndMenuLimits(tree, check: check)
    checkDenseReading(tree, check: check)

    // Keys, evidence, permissions and addresses.
    checkPromptBoundary(tree, check: check)
    checkKeyNames(check: check)
    checkKeyAliases(check: check)
    checkKeyModifiersAndRefusals(check: check)
    checkEvidenceOfControls(tree, check: check)
    checkEvidenceOfTheEdge(tree, check: check)
    checkCleanEvidenceAndSamples(tree, check: check)
    checkPermissionStatuses(check: check)
    checkPermissionErrors(check: check)
    checkPermissionLinksAndAddresses(check: check)
}

/// What an element of a check's tree has beyond its role, title and children.
private struct QANativeTrait {
    let apply: (inout QANativeElement) -> Void

    private static func setting<Value>(_ field: WritableKeyPath<QANativeElement, Value>, _ value: Value) -> QANativeTrait {
        QANativeTrait { $0[keyPath: field] = value }
    }

    static func subrole(_ value: String) -> QANativeTrait { setting(\.subrole, value) }
    static func description(_ value: String) -> QANativeTrait { setting(\.description, value) }
    static func value(_ value: String) -> QANativeTrait { setting(\.value, value) }
    static func placeholder(_ value: String) -> QANativeTrait { setting(\.placeholder, value) }
    static func label(_ value: String) -> QANativeTrait { setting(\.labelText, value) }
    static func frame(_ value: CGRect) -> QANativeTrait { setting(\.frame, value) }
    static var disabled: QANativeTrait { setting(\.enabled, false) }
    static var focused: QANativeTrait { setting(\.focused, true) }
    static var selected: QANativeTrait { setting(\.selected, true) }
    static var press: QANativeTrait { setting(\.hasPress, true) }
}

/// Makes the elements of the checks' window trees, numbered in the order they are made.
@MainActor
private final class QANativeCheckTree {
    private var nextID = 0

    func el(_ role: String, _ title: String = "", traits: [QANativeTrait] = [], children: [QANativeElement] = []) -> QANativeElement {
        nextID += 1
        var element = QANativeElement(id: nextID, role: role, title: title, children: children)
        for trait in traits { trait.apply(&element) }
        return element
    }

    /// The tree the fixture application shows through Accessibility (read from the real one), with the frames it has.
    func demoWindow(secretValue: String = "") -> [QANativeElement] {
        [
            el("AXStaticText", traits: [.value("Name"), .frame(CGRect(x: 16, y: 40, width: 80, height: 17))]),
            el("AXTextField", traits: [.frame(CGRect(x: 100, y: 38, width: 240, height: 24))]),
            el("AXStaticText", traits: [.value("Password"), .frame(CGRect(x: 16, y: 70, width: 80, height: 17))]),
            el("AXTextField", traits: [.subrole("AXSecureTextField"), .description("Password"), .value(secretValue), .frame(CGRect(x: 100, y: 68, width: 240, height: 24))]),
            el("AXStaticText", traits: [.value("Role"), .frame(CGRect(x: 16, y: 100, width: 80, height: 17))]),
            el("AXPopUpButton", traits: [.description("Role"), .value("Viewer"), .frame(CGRect(x: 96, y: 96, width: 120, height: 27))]),
            el("AXCheckBox", "Remember me", traits: [.value("unchecked"), .frame(CGRect(x: 100, y: 130, width: 140, height: 20))]),
            el("AXButton", "Sign in", traits: [.frame(CGRect(x: 16, y: 160, width: 90, height: 26))]),
            el("AXStaticText", traits: [.value("Not signed in"), .frame(CGRect(x: 116, y: 164, width: 230, height: 17))]),
            el("AXScrollArea", traits: [.description("Notes"), .frame(CGRect(x: 16, y: 200, width: 328, height: 76))], children: [
                el("AXTextArea", traits: [.value("Note line 1\nNote line 2"), .frame(CGRect(x: 16, y: 200, width: 311, height: 560))]),
                el("AXScrollBar", traits: [.frame(CGRect(x: 330, y: 200, width: 14, height: 76))]),
            ]),
            el("AXButton", traits: [.subrole("AXCloseButton"), .frame(CGRect(x: 8, y: 8, width: 14, height: 16))]),
            el("AXButton", traits: [.subrole("AXMinimizeButton"), .frame(CGRect(x: 28, y: 8, width: 14, height: 16))]),
            el("AXButton", traits: [.subrole("AXZoomButton"), .frame(CGRect(x: 48, y: 8, width: 14, height: 16))]),
            el("AXStaticText", traits: [.value("Demo")]),
        ]
    }
}

@MainActor
private func lines(_ snapshot: QANativeSnapshot) -> [String] { snapshot.text.components(separatedBy: "\n") }

@MainActor
private func render(_ elements: [QANativeElement], menus: [QANativeMenuEntry] = [], title: String = "Demo", omitted: Int = 0) -> QANativeSnapshot {
    QANativeSnapshot.render(app: "Demo (com.example.demo)", windowTitle: title, elements: elements, menus: menus, coverage: QANativeCoverage(omitted: omitted))
}

private func countOf(_ text: String, _ part: String) -> Int { text.components(separatedBy: part).count - 1 }

/// Whether the text holds every one of the parts.
private func has(_ text: String, _ parts: String...) -> Bool { parts.allSatisfy { text.contains($0) } }

/// How many references (`[e12]`) a text holds; the header's own `[eN]` is not one.
private func referenceCount(_ text: String) -> Int {
    (try? NSRegularExpression(pattern: "\\[e[0-9]+\\]"))?.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text)) ?? -1
}

/// The demo window with a menu bar, as the assistant is shown it.
@MainActor
private func demoSnapshot(_ tree: QANativeCheckTree) -> QANativeSnapshot {
    render(tree.demoWindow(), menus: [
        QANativeMenuEntry(id: 900, path: ["QA Native Demo", "Quit QA Native Demo"]),
        QANativeMenuEntry(id: 901, path: ["File", "Reset"]),
        QANativeMenuEntry(id: 902, path: ["File", "Close Window"], enabled: false),
    ])
}

/// What the assistant is shown: the header and a line for each element.
@MainActor
private func checkRenderedElements(_ tree: QANativeCheckTree, check: (String, Bool) -> Void) {
    let snapshot = demoSnapshot(tree)
    let text = snapshot.text
    check("render: the header names the application and the window", lines(snapshot)[0] == "Application: Demo (com.example.demo)" && lines(snapshot)[1] == "Window: \"Demo\"")
    check("render: the header says refs are valid for one look and how to act", has(text, "valid for this look only", "click", "select", "key"))
    check("render: a field is named by the label to its left", text.contains("[e1] text field \"Name\""))
    check("render: a secure field says its value is hidden", text.contains("[e2] text field \"Password\" (secure field, value hidden)"))
    check("render: a pop-up is named by its description, not by the choice it shows", text.contains("[e3] pop-up \"Role\" = \"Viewer\""))
    check("render: a checkbox shows its state", text.contains("[e4] checkbox \"Remember me\" (unchecked)"))
    check("render: a button has a name", text.contains("[e5] button \"Sign in\""))
    check("render: static text has its text and no reference", text.contains("text \"Not signed in\"") && !lines(snapshot).contains { $0.contains("text \"Not signed in\"") && $0.contains("[e") })
    check("render: the labels next to the fields are shown as text", has(text, "text \"Name\"", "text \"Password\"", "text \"Role\""))
    check("render: the system's window buttons are named", has(text, "button \"Close\"", "button \"Minimize\"", "button \"Zoom\""))
    check("render: the window's own title text is not repeated", !lines(snapshot).contains { $0.hasSuffix("text \"Demo\"") })
    check("render: a text area in a scroll area is named by it", has(text, "scroll area \"Notes\"", "text area \"Notes\" = \"Note line 1 Note line 2\""))
    check("render: a scroll bar is not shown", !text.contains("scroll bar"))
    check("render: the menu bar lists the entries with their path and a reference", has(text, "Menu bar:", "] QA Native Demo > Quit QA Native Demo", "] File > Reset"))
}

/// The menu bar and the references that stand for what is shown.
@MainActor
private func checkRenderedMenuAndReferences(_ tree: QANativeCheckTree, check: (String, Bool) -> Void) {
    let snapshot = demoSnapshot(tree)
    let text = snapshot.text
    check("render: a disabled menu entry says so", text.contains("File > Close Window (disabled)"))
    let reset = snapshot.refs.first { $0.value.summary == "menu item \"File > Reset\"" }
    check("render: a menu entry's reference stands for the entry", reset?.value.id == 901 && reset?.value.isMenuEntry == true)
    check("render: a reference stands for its element", snapshot.refs["e5"]?.summary == "button \"Sign in\"" && snapshot.refs["e2"]?.secure == true && snapshot.refs["e1"]?.secure == false)
    check("render: references are consecutive from e1", Set(snapshot.refs.keys) == Set((1...snapshot.refs.count).map { "e\($0)" }))
    check("render: the same window gives the same text", render(tree.demoWindow(), menus: []).text == render(tree.demoWindow(), menus: []).text
          && referenceCount(render(tree.demoWindow()).text) == 9)
}

@MainActor
private func checkSecureValues(_ tree: QANativeCheckTree, check: (String, Bool) -> Void) {
    // The secure field's value is not read by the reader, and the text refuses it even when it is handed in.
    let secret = "hunter2-very-secret"
    let snapshot = render(tree.demoWindow(secretValue: secret))
    check("secure: a value that was handed in is never shown", !snapshot.text.contains(secret) && !snapshot.refs.values.contains { $0.summary.contains(secret) })
    check("secure: the line still says it is a secure field", snapshot.text.contains("(secure field, value hidden)"))
    let named = render([tree.el("AXTextField", "PIN", traits: [.subrole("AXSecureTextField"), .value("4711")])])
    check("secure: whatever its name, a secure field shows no value", !named.text.contains("4711") && named.text.contains("[e1] text field \"PIN\" (secure field, value hidden)"))
    let search = render([tree.el("AXTextField", traits: [.subrole("AXSearchField"), .description("Search"), .value("cats")])])
    check("secure: a search field is an ordinary field", search.text.contains("[e1] search field \"Search\" = \"cats\""))
}

/// Where the name of an element comes from.
@MainActor
private func checkNames(_ tree: QANativeCheckTree, check: (String, Bool) -> Void) {
    check("names: the title comes first, then the description, then the placeholder",
          render([tree.el("AXButton", "T", traits: [.description("D"), .placeholder("P")])]).text.contains("button \"T\"")
          && render([tree.el("AXButton", traits: [.description("D"), .placeholder("P")])]).text.contains("button \"D\"")
          && render([tree.el("AXTextField", traits: [.placeholder("P")])]).text.contains("text field \"P\""))
    check("names: the label the application links is used", render([tree.el("AXTextField", traits: [.label("Email")])]).text.contains("text field \"Email\""))
    check("names: a label above a field names it", render([
        tree.el("AXStaticText", traits: [.value("Email"), .frame(CGRect(x: 10, y: 10, width: 80, height: 16))]),
        tree.el("AXTextField", traits: [.frame(CGRect(x: 10, y: 30, width: 200, height: 22))]),
    ]).text.contains("text field \"Email\""))
    check("names: the label's colon is dropped", render([tree.el("AXStaticText", traits: [.value("City:")]), tree.el("AXTextField")]).text.contains("text field \"City\""))
    check("names: without frames the text right before the field names it", render([tree.el("AXStaticText", traits: [.value("Zip")]), tree.el("AXTextField")]).text.contains("text field \"Zip\""))
    let farLabel = render([
        tree.el("AXStaticText", traits: [.value("Far"), .frame(CGRect(x: 400, y: 300, width: 40, height: 16))]),
        tree.el("AXTextField", traits: [.frame(CGRect(x: 10, y: 30, width: 200, height: 22))]),
    ])
    check("names: a label that is not beside the field does not name it", lines(farLabel).contains("[e1] text field"))
    check("names: a control with no name is shown with its kind only", render([tree.el("AXButton")]).text.contains("[e1] button") && !render([tree.el("AXButton")]).text.contains("[e1] button \""))
    check("names: quotes in a name do not break the line", render([tree.el("AXButton", "Say \"hi\"")]).text.contains("[e1] button \"Say 'hi'\""))
    check("names: a long name is cut", render([tree.el("AXButton", String(repeating: "n", count: 200))]).text.contains(String(repeating: "n", count: 79) + "…\""))
    check("names: a pop-up with no description of its own takes the label beside it", render([
        tree.el("AXStaticText", traits: [.value("Role")]), tree.el("AXPopUpButton", "Viewer", traits: [.value("Viewer")]),
    ]).text.contains("pop-up \"Role\" = \"Viewer\""))
    check("names: a switch is named like a checkbox", render([tree.el("AXCheckBox", "Wi-Fi", traits: [.subrole("AXSwitch"), .value("checked")])]).text.contains("switch \"Wi-Fi\" (checked)"))
    check("names: a tab in a tab group is a tab", render([tree.el("AXTabGroup", children: [tree.el("AXRadioButton", "General", traits: [.selected]), tree.el("AXRadioButton", "Advanced")])]).text
          .contains("[e1] tab \"General\" (selected)"))
}

@MainActor
private func checkRows(_ tree: QANativeCheckTree, check: (String, Bool) -> Void) {
    let rows = render([tree.el("AXTable", children: [
        tree.el("AXRow", children: [tree.el("AXCell", children: [tree.el("AXStaticText", traits: [.value("Alice")]), tree.el("AXStaticText", traits: [.value("alice@example.com")])])]),
        tree.el("AXRow", traits: [.selected], children: [tree.el("AXCell", children: [tree.el("AXStaticText", traits: [.value("Bob")])])]),
    ])])
    check("rows: a row is named by the text inside it and that text is not shown twice",
          rows.text.contains("row \"Alice | alice@example.com\"") && countOf(rows.text, "alice@example.com") == 1 && rows.text.contains("row \"Bob\" (selected)"))
    check("rows: a table is shown as the frame of its rows", rows.text.contains("table (inspectable") && rows.refs.values.contains { $0.kind == "table" })
    let pressable = render([tree.el("AXGroup", traits: [.press], children: [tree.el("AXStaticText", traits: [.value("Open settings")])]), tree.el("AXGroup", children: [tree.el("AXStaticText", traits: [.value("Plain")])])])
    check("rows: pressable groups remain clickable and captioned groups become inspectable",
          has(pressable.text, "[e1] group \"Open settings\"", "text \"Plain\"", "(inspectable"))
    check("rows: a disabled control and a focused one say so",
          render([tree.el("AXButton", "Off", traits: [.disabled])]).text.contains("[e1] button \"Off\" (disabled)")
          && render([tree.el("AXTextField", traits: [.description("Q"), .focused])]).text.contains("(focused)"))
    check("rows: a named container is shown above what it holds", render([tree.el("AXGroup", "Settings", children: [tree.el("AXButton", "Save")])]).text.contains("group \"Settings\" (inspectable")
          && render([tree.el("AXGroup", "Settings", children: [tree.el("AXButton", "Save")])]).text.contains("button \"Save\""))
    check("rows: an unnamed container adds no line", !render([tree.el("AXGroup", children: [tree.el("AXButton", "Save")])]).text.contains("group"))
    check("rows: an empty window says so", render([]).text.contains("(the window shows no readable elements)"))
    check("rows: a long text is cut", render([tree.el("AXStaticText", traits: [.value(String(repeating: "w", count: 500))])]).text.contains(String(repeating: "w", count: 159) + "…\""))
}

@MainActor
private func checkElementLimits(_ tree: QANativeCheckTree, check: (String, Bool) -> Void) {
    // MARK: - Limits

    let buttons = (0..<450).map { tree.el("AXButton", "Button \($0)") }
    let texts = (0..<200).map { tree.el("AXStaticText", traits: [.value("Paragraph \($0)")]) }
    let many = render(buttons + texts)
    check("limits: at most 400 elements are shown", referenceCount(many.text) == 400 && many.refs.count == 400)
    check("limits: controls come before text", many.text.contains("button \"Button 399\"") && !many.text.contains("button \"Button 400\"") && !many.text.contains("text \"Paragraph"))
    check("limits: the end says how many were left out", lines(many).last == "[… 250 more elements]")

    let fewButtons = (0..<100).map { tree.el("AXButton", "B\($0)") }
    let longAndShort = (0..<300).map { tree.el("AXStaticText", traits: [.value("Short \($0)")]) } + (0..<300).map { tree.el("AXStaticText", traits: [.value(String(repeating: "long text ", count: 12) + "\($0)")]) }
    let mixed = render(fewButtons + longAndShort)
    check("limits: with room left, short text is kept and the long paragraphs go first",
          referenceCount(mixed.text) == 100 && countOf(mixed.text, "Short ") == 300 && countOf(mixed.text, "long text") == 0 && lines(mixed).last == "[… 300 more elements]")
}

@MainActor
private func checkDepthAndMenuLimits(_ tree: QANativeCheckTree, check: (String, Bool) -> Void) {
    // Nesting: an element at depth 14 is shown, one at depth 15 is left out and counted.
    func nested(_ depth: Int, leaf: QANativeElement) -> QANativeElement {
        var inner = leaf
        for level in stride(from: depth - 1, through: 1, by: -1) { inner = tree.el("AXGroup", "Level \(level)", children: [inner]) }
        return inner
    }
    let atLimit = render([nested(14, leaf: tree.el("AXButton", "Deep"))])
    let beyond = render([nested(15, leaf: tree.el("AXButton", "Deeper"))])
    check("limits: depth 14 is shown", atLimit.text.contains("button \"Deep\"") && !atLimit.text.contains("more elements"))
    check("limits: depth 15 is left out and counted", !beyond.text.contains("Deeper") && lines(beyond).last == "[… 1 more elements]")
    check("limits: what the reader could not read is counted too", lines(render([tree.el("AXButton", "A")], omitted: 7)).last == "[… 7 more elements]")

    let menus = (0..<130).map { QANativeMenuEntry(id: 1000 + $0, path: ["Menu", "Item \($0)"]) }
    let big = render([tree.el("AXButton", "A")], menus: menus)
    check("limits: 120 menu entries are shown, the rest are counted", countOf(big.text, "] Menu > Item") == 120 && lines(big).last == "[… 10 more menu entries]" && big.refs.count == 121)
}

@MainActor
private func checkDenseReading(_ tree: QANativeCheckTree, check: (String, Bool) -> Void) {
    // REQ-018: layout depth is not semantic depth; scoped text/cell refs use actual AX geometry.
    var deep = tree.el("AXButton", "Late panel action")
    for _ in 0..<35 { deep = tree.el("AXGroup", children: [deep]) }
    check("dense: unnamed physical wrappers do not hide a real control", render([deep]).text.contains("Late panel action"))
    let partial = QANativeElement(id: 991, role: "AXTable", title: "Chain", childCount: 100, omittedChildren: 76)
    let snapshot = render([partial, tree.el("AXButton", "Positions")])
    check("dense: an omitted table is inspectable and a later panel remains reachable", snapshot.refs.values.contains { $0.id == 991 }
        && has(snapshot.text, "unread children: 76", "Positions"))
    let scoped = QANativeSnapshot.render(app: "Demo", windowTitle: "Chain", elements: [
        tree.el("AXStaticText", traits: [.value("ACTIVITY"), .frame(CGRect(x: 10, y: 20, width: 80, height: 20))]),
        tree.el("AXCell", traits: [.frame(CGRect(x: 100, y: 20, width: 60, height: 20))], children: [tree.el("AXStaticText", traits: [.value("4.70")])]),
        tree.el("AXTextField", traits: [.subrole("AXSecureTextField"), .description("Password"), .value("never-expose")]),
    ], menus: [], coverage: QANativeCoverage(scoped: true))
    check("dense: inspected text and prices have pointer refs from geometry", scoped.refs.values.contains { $0.summary == "text \"ACTIVITY\"" }
        && scoped.refs.values.contains { $0.summary == "cell \"4.70\"" })
    let tabGroup = tree.el("AXGroup", "ACTIVITY", children: [tree.el("AXStaticText", traits: [.value("ACTIVITY"), .frame(CGRect(x: 10, y: 20, width: 80, height: 20))])])
    let tabOverview = render([tabGroup])
    let tabScoped = QANativeSnapshot.render(app: "Demo", windowTitle: "Activity", elements: [tabGroup], menus: [], coverage: QANativeCoverage(scoped: true))
    check("native group tab: the overview exposes an inspection route and its scoped label has a pointer ref",
          tabOverview.refs.values.contains { $0.summary == "group \"ACTIVITY\"" }
          && tabScoped.refs.values.contains { $0.summary == "text \"ACTIVITY\"" })
    check("dense: inspected secure values stay hidden", !scoped.text.contains("never-expose"))
    let denseTable = QANativeElement(id: 70001, role: "AXTable", title: "Long chain", children: (0..<350).map { tree.el("AXStaticText", traits: [.value(String(repeating: "quote ", count: 20) + String($0))]) }, childCount: 350)
    let later = QANativeElement(id: 70002, role: "AXTable", title: "Positions", childCount: 1)
    let indexed = render([denseTable, later])
    check("dense: a later panel's inspection ref precedes the long body", String(indexed.text.prefix(2000)).contains("Positions"))
}

@MainActor
private func checkPromptBoundary(_ tree: QANativeCheckTree, check: (String, Bool) -> Void) {
    // REQ-018: one current prompt must retain facts from panels on both sides of a dense table.
    let chain = tree.el("AXTable", "Option chain", children: (0..<24).map { row in
        tree.el("AXRow", children: (0..<8).map { column in
            tree.el("AXButton", "Contract \(row), quote column \(column), bid / ask / quantity")
        })
    })
    var pagedChain = chain
    pagedChain.childCount = 100
    pagedChain.omittedChildren = 76
    let accountRows = (0..<18).map { column in
        tree.el("AXColumn", children: (0..<6).map { row in
            tree.el("AXCell", "Account metric column \(column), row \(row), current balance", traits: [.press])
        })
    }
    let controls = [
        tree.el("AXComboBox", traits: [.description("Underlying"), .value("SPX")]),
        tree.el("AXPopUpButton", "Status: Connected PAPER"),
        tree.el("AXGroup", "Accounts overview", children: [tree.el("AXTable", "Accounts", children: [tree.el("AXRow", "Individual PAPER")]+accountRows)]),
        tree.el("AXPopUpButton", traits: [.description("Visible strikes"), .value("96")]),
        pagedChain,
        tree.el("AXGroup", "POSITIONS", children: [tree.el("AXImage")]),
        tree.el("AXGroup", "Positions", children: [
            tree.el("AXCheckBox", "Active accounts only", traits: [.value("checked")]),
            tree.el("AXTable", "Holdings", children: [tree.el("AXRow", children: [
                tree.el("AXButton", "SPX 0 strategies 0 legs 1 working"),
                tree.el("AXButton", "Legs of working order 100203"),
            ])]),
        ]),
        tree.el("AXTextField", traits: [.subrole("AXSecureTextField"), .description("Password"), .value("no-overview-secret")]),
    ]
    let snapshot = render(controls)
    let prefix = String(snapshot.text.prefix(QAStepPrompt.maxSnapshot))
    check("prompt boundary: current account and late holding state coexist", has(prefix, "Individual PAPER", "Active accounts only", "0 strategies 0 legs 1 working", "working order 100203"))
    check("prompt boundary: current connection and chain controls coexist", has(prefix, "Status: Connected PAPER", "Visible strikes", "96"))
    check("prompt boundary: account cells do not hide later panel captions", prefix.contains("POSITIONS"))
    check("prompt boundary: full and scoped inspection routes remain current", prefix.contains("Inspection regions") && snapshot.refs.values.contains { $0.id == pagedChain.id })
    check("prompt boundary: no secure value is summarized", !snapshot.text.contains("no-overview-secret"))
}

@MainActor
private func checkKeyNames(check: (String, Bool) -> Void) {
    check("keys: cmd+shift+n", QANativeKeys.parse("cmd+shift+n") == QANativeKey(code: 45, modifiers: [.command, .shift]))
    check("keys: names and case are free", QANativeKeys.parse("Cmd+Shift+N") == QANativeKeys.parse("command+SHIFT+n") && QANativeKeys.parse("Cmd+Shift+N") != nil)
    check("keys: Enter, Escape, Tab, Down, a", QANativeKeys.parse("Enter") == QANativeKey(code: 36, modifiers: []) && QANativeKeys.parse("Escape") == QANativeKey(code: 53, modifiers: [])
          && QANativeKeys.parse("Tab") == QANativeKey(code: 48, modifiers: []) && QANativeKeys.parse("Down") == QANativeKey(code: 125, modifiers: [])
          && QANativeKeys.parse("a") == QANativeKey(code: 0, modifiers: []))
}

@MainActor
private func checkKeyAliases(check: (String, Bool) -> Void) {
    check("keys: aliases", QANativeKeys.parse("Return")?.code == 36 && QANativeKeys.parse("esc")?.code == 53 && QANativeKeys.parse("ArrowUp")?.code == 126 && QANativeKeys.parse("backspace")?.code == 51
          && QANativeKeys.parse("space")?.code == 49 && QANativeKeys.parse("F5")?.code == 96 && QANativeKeys.parse("pagedown")?.code == 121)
    check("keys: option and control", QANativeKeys.parse("alt+left") == QANativeKey(code: 123, modifiers: [.option]) && QANativeKeys.parse("ctrl+opt+1") == QANativeKey(code: 18, modifiers: [.control, .option]))
    check("keys: a capital letter is not a shift", QANativeKeys.parse("A") == QANativeKey(code: 0, modifiers: []) && QANativeKeys.parse("Cmd+N") == QANativeKey(code: 45, modifiers: [.command]))
}

@MainActor
private func checkKeyModifiersAndRefusals(check: (String, Bool) -> Void) {
    check("keys: plus is shift and the key of =", QANativeKeys.parse("cmd++") == QANativeKey(code: 24, modifiers: [.command, .shift]) && QANativeKeys.parse("plus") == QANativeKey(code: 24, modifiers: [.shift])
          && QANativeKeys.parse("cmd+-") == QANativeKey(code: 27, modifiers: [.command]) && QANativeKeys.parse("cmd+,") == QANativeKey(code: 43, modifiers: [.command]))
    check("keys: what is not a key is refused", ["", "  ", "cmd+", "+a", "hyper+a", "cmd+nokey", "ab", "cmd+shift", "enter+a"].allSatisfy { QANativeKeys.parse($0) == nil })
    check("keys: the modifier bits are those of the Quartz event flags",
          QANativeKey.Modifiers.command.rawValue == CGEventFlags.maskCommand.rawValue && QANativeKey.Modifiers.shift.rawValue == CGEventFlags.maskShift.rawValue
          && QANativeKey.Modifiers.option.rawValue == CGEventFlags.maskAlternate.rawValue && QANativeKey.Modifiers.control.rawValue == CGEventFlags.maskControl.rawValue)
    check("keys: every key code is used once for one character", Set(QANativeKeys.keyCodes.filter { $0.key.count == 1 }.values).count == QANativeKeys.keyCodes.filter { $0.key.count == 1 }.count)
}

/// The window the evidence checks measure against.
private let evidenceWindow = CGRect(x: 100, y: 100, width: 400, height: 300)

/// Controls that are too small, unnamed or past the edge, among some that are not.
@MainActor
private func flawedWindow(_ tree: QANativeCheckTree) -> [QANativeElement] {
    [
        tree.el("AXButton", "x", traits: [.frame(CGRect(x: 110, y: 120, width: 16, height: 16))]),
        tree.el("AXButton", "OK", traits: [.frame(CGRect(x: 110, y: 150, width: 90, height: 22))]),
        tree.el("AXCheckBox", "Opt", traits: [.frame(CGRect(x: 110, y: 180, width: 14, height: 14))]),
        tree.el("AXButton", "off", traits: [.frame(CGRect(x: 110, y: 200, width: 10, height: 10)), .disabled]),
        tree.el("AXButton", traits: [.subrole("AXCloseButton"), .frame(CGRect(x: 108, y: 108, width: 14, height: 16))]),
        tree.el("AXButton", traits: [.frame(CGRect(x: 200, y: 200, width: 60, height: 30))]),
        tree.el("AXGroup", traits: [.frame(CGRect(x: 300, y: 250, width: 240, height: 30))], children: [tree.el("AXButton", "In", traits: [.frame(CGRect(x: 480, y: 250, width: 60, height: 30))])]),
        tree.el("AXScrollArea", traits: [.frame(CGRect(x: 110, y: 300, width: 380, height: 80))], children: [tree.el("AXButton", "Far", traits: [.frame(CGRect(x: 700, y: 300, width: 60, height: 30))])]),
        tree.el("AXStaticText", traits: [.value("label"), .frame(CGRect(x: 110, y: 100, width: 5, height: 5))]),
    ]
}

@MainActor
private func checkEvidenceOfControls(_ tree: QANativeCheckTree, check: (String, Bool) -> Void) {
    let evidence = QANativeEvidence.make(from: flawedWindow(tree), windowFrame: evidenceWindow)
    check("evidence: controls under 24x24 pt are small targets, an ordinary button is not", evidence.smallTargets.count == 2
          && evidence.smallTargets.samples.contains { $0.hasPrefix("button \"x\" 16x16pt @10,20") } && evidence.smallTargets.samples.contains { $0.hasPrefix("checkbox \"Opt\" 14x14pt") })
    check("evidence: a disabled control and the window's own buttons are not counted", !evidence.smallTargets.samples.contains { $0.contains("off") || $0.contains("Close") })
    check("evidence: a control with no name is unlabeled", evidence.unlabeledControls.count == 1 && evidence.unlabeledControls.samples == ["button @100,100"])
}

@MainActor
private func checkEvidenceOfTheEdge(_ tree: QANativeCheckTree, check: (String, Bool) -> Void) {
    let evidence = QANativeEvidence.make(from: flawedWindow(tree), windowFrame: evidenceWindow)
    check("evidence: the outermost element past the right edge is counted once, what scrolls is not", evidence.beyondRightEdge.count == 1
          && evidence.beyondRightEdge.samples.first?.hasPrefix("group @200,150") == true && evidence.beyondRightEdge.samples.first?.hasSuffix("right edge at 440pt") == true)
    check("evidence: the reach past the edge is told as the width over", evidence.horizontalScrollPixels == 40 && evidence.summary.contains("elements past the right edge: 1"))
    check("evidence: what cannot be measured stays empty", evidence.smallText.count == 0 && evidence.lowContrast.count == 0 && evidence.clipped.count == 0 && evidence.skippedHeadings.count == 0
          && evidence.loadMilliseconds == nil)
}

@MainActor
private func checkCleanEvidenceAndSamples(_ tree: QANativeCheckTree, check: (String, Bool) -> Void) {
    let clean = QANativeEvidence.make(from: tree.demoWindow(), windowFrame: CGRect(x: 0, y: 0, width: 360, height: 292))
    check("evidence: the fixture window is clean", clean.isClean)
    check("evidence: samples are limited", QANativeEvidence.make(from: (0..<20).map { tree.el("AXButton", "b\($0)", traits: [.frame(CGRect(x: 0, y: 0, width: 10, height: 10))]) }, windowFrame: evidenceWindow).smallTargets.samples.count == QAPageEvidence.maxSamples)
}

@MainActor
private func checkPermissionStatuses(check: (String, Bool) -> Void) {
    typealias Permissions = QANativePermissions
    check("permissions: all four combinations", Permissions.status(accessibility: true, screenRecording: true) == .granted
          && Permissions.status(accessibility: false, screenRecording: true) == .accessibilityMissing
          && Permissions.status(accessibility: true, screenRecording: false) == .screenRecordingMissing && Permissions.status(accessibility: false, screenRecording: false) == .both)
    check("permissions: what is missing", Permissions.Status.both.missing == [.accessibility, .screenRecording] && Permissions.Status.granted.missing.isEmpty
          && Permissions.Status.screenRecordingMissing.missing == [.screenRecording])
}

@MainActor
private func checkPermissionErrors(check: (String, Bool) -> Void) {
    typealias Permissions = QANativePermissions
    func name(_ error: QANativeError?) -> String {
        switch error { case .accessibilityNotGranted?: return "accessibility"; case .screenRecordingNotGranted?: return "screen"; case nil: return "none"; default: return "other" }
    }
    check("permissions: a missing permission is the error that stops the launch", name(Permissions.Status.granted.error) == "none" && name(Permissions.Status.accessibilityMissing.error) == "accessibility"
          && name(Permissions.Status.screenRecordingMissing.error) == "screen" && name(Permissions.Status.both.error) == "accessibility")
    check("permissions: the errors say where to allow it", (QANativeError.accessibilityNotGranted.errorDescription ?? "").contains("Accessibility")
          && (QANativeError.screenRecordingNotGranted.errorDescription ?? "").contains("Screen"))
}

@MainActor
private func checkPermissionLinksAndAddresses(check: (String, Bool) -> Void) {
    typealias Permissions = QANativePermissions
    check("permissions: the deep links open the privacy pages", Permissions.systemSettingsURL(for: .accessibility).absoluteString.hasSuffix("Privacy_Accessibility")
          && Permissions.systemSettingsURL(for: .screenRecording).absoluteString.hasSuffix("Privacy_ScreenCapture"))
    check("address: the bundle identifier is read from the address", QANativeActor.bundleIdentifier(from: "com.example.App") == "com.example.App"
          && QANativeActor.bundleIdentifier(from: " app://com.example.App/Untitled%20window ") == "com.example.App" && QANativeActor.bundleIdentifier(from: "app://com.example.App") == "com.example.App")
}
