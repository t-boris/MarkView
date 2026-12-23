import Foundation

// End-to-End QA (feature end-to-end-qa, DEC-012, REQ-003): which Accessibility roles the native player operates, reads and names.
// Foundation only; checked by tools/tests/qa-native-tests.sh.

// MARK: - Roles

enum QANativeRoles {
    /// Elements a person operates; each gets a reference.
    static let controls: Set<String> = [
        "AXButton", "AXPopUpButton", "AXMenuButton", "AXComboBox", "AXTextField", "AXTextArea", "AXCheckBox", "AXRadioButton", "AXSlider",
        "AXLink", "AXDisclosureTriangle", "AXIncrementor", "AXColorWell", "AXMenuItem", "AXMenuBarItem",
    ]
    /// Controls whose size the review judges (menu items and rows are not targets of their own).
    static let targets: Set<String> = [
        "AXButton", "AXPopUpButton", "AXMenuButton", "AXComboBox", "AXTextField", "AXTextArea", "AXCheckBox", "AXRadioButton", "AXSlider",
        "AXLink", "AXDisclosureTriangle", "AXIncrementor", "AXColorWell",
    ]
    /// Roles that are not made something to click by a press action.
    static let neverPress: Set<String> = [
        "AXWindow", "AXApplication", "AXMenuBar", "AXMenu", "AXScrollArea", "AXScrollBar", "AXSplitGroup", "AXSplitter", "AXTabGroup",
        "AXToolbar", "AXSheet", "AXDrawer", "AXTable", "AXOutline", "AXList",
    ]
    /// Roles whose value is read: the others have none worth showing. (A secure field's value is never read, whatever its role.)
    static let valued: Set<String> = [
        "AXTextField", "AXTextArea", "AXComboBox", "AXPopUpButton", "AXCheckBox", "AXRadioButton", "AXSlider", "AXStaticText", "AXHeading",
        "AXIncrementor", "AXDisclosureTriangle",
    ]
    /// Roles asked whether they can be pressed: the ones that are only something to click when they say so.
    static let pressProbed: Set<String> = ["AXCell", "AXGroup", "AXImage", "AXStaticText", "AXUnknown", "AXLayoutItem", "AXLayoutArea", "AXHeading"]
    /// Controls whose children are not read: they only repeat the control (a text run, the label inside a button, the items of a pop-up).
    static let leaves: Set<String> = [
        "AXButton", "AXPopUpButton", "AXMenuButton", "AXComboBox", "AXTextField", "AXTextArea", "AXCheckBox", "AXRadioButton", "AXSlider",
        "AXStaticText", "AXHeading", "AXLink", "AXImage", "AXDisclosureTriangle", "AXIncrementor", "AXColorWell", "AXScrollBar", "AXSplitter",
        "AXValueIndicator", "AXProgressIndicator", "AXBusyIndicator", "AXMenuItem",
    ]
    /// Controls named by the text inside them when they have no title of their own (SwiftUI buttons, WebKit links).
    static let namedByContent: Set<String> = ["AXButton", "AXCheckBox", "AXRadioButton", "AXLink", "AXMenuButton"]
    /// Controls named by a label placed next to them when they have no name of their own.
    static let namedByNeighbour: Set<String> = [
        "AXTextField", "AXTextArea", "AXComboBox", "AXPopUpButton", "AXCheckBox", "AXSlider", "AXIncrementor", "AXColorWell",
    ]
    /// Containers that are worth a line even without a name, because they tell what the controls inside belong to.
    static let alwaysShown: Set<String> = ["AXTable", "AXOutline", "AXList", "AXTabGroup", "AXToolbar", "AXSheet", "AXPopover", "AXDrawer"]
    /// The buttons every window has, which carry no title of their own, by subrole.
    static let windowControls: [String: String] = [
        "AXCloseButton": "Close", "AXMinimizeButton": "Minimize", "AXZoomButton": "Zoom", "AXFullScreenButton": "Full screen",
    ]
    /// Never shown, whatever they hold.
    static let silent: Set<String> = ["AXScrollBar", "AXSplitter", "AXValueIndicator", "AXBusyIndicator", "AXProgressIndicator", "AXMenuBar", "AXMenu"]

    /// The name the assistant is shown for a role.
    static func kind(role: String, subrole: String, inTabGroup: Bool) -> String {
        switch role {
        case "AXCheckBox": return subrole == "AXSwitch" || subrole == "AXToggle" ? "switch" : "checkbox"
        case "AXRadioButton": return inTabGroup ? "tab" : "radio button"
        case "AXTextField": return subrole == "AXSearchField" ? "search field" : "text field"
        default: return kindNames[role] ?? words(of: role)
        }
    }

    /// The names that do not depend on the subrole or the container.
    private static let kindNames: [String: String] = [
        "AXButton": "button", "AXTextArea": "text area", "AXPopUpButton": "pop-up", "AXMenuButton": "menu button", "AXComboBox": "combo box",
        "AXSlider": "slider", "AXLink": "link", "AXDisclosureTriangle": "disclosure triangle", "AXIncrementor": "stepper",
        "AXColorWell": "color well", "AXMenuItem": "menu item", "AXMenuBarItem": "menu", "AXRow": "row", "AXCell": "cell", "AXStaticText": "text",
        "AXHeading": "heading", "AXImage": "image", "AXGroup": "group", "AXScrollArea": "scroll area", "AXTable": "table", "AXOutline": "outline",
        "AXList": "list", "AXTabGroup": "tab group", "AXToolbar": "toolbar", "AXSheet": "sheet", "AXWindow": "window",
        "AXSplitGroup": "split view", "AXWebArea": "web content", "AXRadioGroup": "radio group",
    ]

    /// `AXLayoutArea` → `layout area`; an empty or odd role stays readable.
    private static func words(of role: String) -> String {
        let name = role.hasPrefix("AX") ? String(role.dropFirst(2)) : role
        if name.isEmpty { return "element" }
        var words = ""
        for character in name {
            if character.isUppercase, !words.isEmpty { words.append(" ") }
            words.append(character.lowercased())
        }
        return words
    }
}
