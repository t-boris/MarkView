import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

extension ResearchMapWebHarness {
    func checkIconsAndNumbers() {
        checkIconContract()
        checkBadgesOnNodes()
        checkBadgesInLightThemeAndCard()
        checkBadgePanel()
        checkIconDialog()
        checkNumberChildrenMenu()
        checkTitleEditKeepsBadge()
    }

    func checkIconContract() {
        // ---- icons and numbers on a node (REQ-008, DEC-011) -------------------------------------------------------------------------------
        swiftSource = (try? String(contentsOfFile: editor + "/../../Models/Research/ResearchMapDocument.swift", encoding: .utf8)) ?? ""
        let swiftIcons: [String] = {
            guard let start = swiftSource.range(of: "static let iconIDs = ["), let end = swiftSource.range(of: "]", range: start.upperBound..<swiftSource.endIndex) else { return [] }
            return swiftSource[start.upperBound..<end.lowerBound].components(separatedBy: CharacterSet(charactersIn: ", \n\"")).filter { !$0.isEmpty }
        }()
        check(swiftIcons.count == 41, "the built-in icon ids were read from ResearchMapDocument.swift", "\(swiftIcons)")
        let pageIcons = (try? JSONSerialization.jsonObject(with: Data(eval("JSON.stringify(window.MVResearchMap.iconIDs())").utf8)) as? [String]) ?? []
        check(pageIcons == swiftIcons, "the page draws exactly the icons Swift accepts, in the same order", "swift \(swiftIcons) page \(pageIcons)")
    }

    func checkBadgesOnNodes() {
        newMark()
        check(bool("__t.qa('.rm-lead').every(function (l) { return l.hidden; })") && bool("__t.qa('.rm-badge, .rm-glyph').every(function (e) { return e.hidden; })"), "a node without icon and number shows neither")
        deliver("{ nodes: (function () { const s = __t.snap(); const set = function (id, extra) { Object.assign(s.nodes.find(function (n) { return n.id === id; }), extra); }; set('n3', { number: 3, icon: 'bug' }); set('n4', { number: 12 }); set('n5', { icon: '🔥' }); set('n2', { number: 1, icon: 'rocket', color: '#ffee88' }); return s.nodes; })() }")
        func nodeLead(_ id: String) -> [String: Any] { json("const e = __t.btn('\(id)'); const l = e.querySelector('.rm-lead'), b = e.querySelector('.rm-badge'), g = e.querySelector('.rm-glyph'); return JSON.stringify({ lead: !l.hidden, badge: b.hidden ? '' : b.textContent, glyph: g.hidden ? '' : (g.querySelector('svg') ? 'svg' : g.textContent), label: e.querySelector('.rm-label').textContent, aria: e.getAttribute('aria-label') });") }
        let leadBoth = nodeLead("n3"), leadNumber = nodeLead("n4"), leadEmoji = nodeLead("n5")
        check((leadBoth["badge"] as? String) == "3" && (leadBoth["glyph"] as? String) == "svg" && (leadBoth["label"] as? String) == "Compiler", "a node shows its number badge and icon before the title", "\(leadBoth)")
        check((leadNumber["badge"] as? String) == "12" && (leadNumber["glyph"] as? String) == "", "a number alone shows only the badge", "\(leadNumber)")
        check((leadEmoji["badge"] as? String) == "" && (leadEmoji["glyph"] as? String) == "🔥", "an emoji icon is drawn as text", "\(leadEmoji)")
        check(((leadBoth["aria"] as? String) ?? "").hasPrefix("Number 3. bug icon. Compiler"), "a screen reader hears the number and the icon first", "\(leadBoth)")
        check(eval("__t.btn('n3').querySelector('.rm-glyph svg path').getAttribute('d')").hasPrefix("M9 7a3 3 0 0 1 6 0"), "a built-in icon is its own drawing")
        let badgeLook = json("const b = getComputedStyle(__t.btn('n3').querySelector('.rm-badge')), g = getComputedStyle(__t.btn('n3').querySelector('.rm-glyph')), c = getComputedStyle(__t.btn('n2').querySelector('.rm-badge')); return JSON.stringify({ bg: b.backgroundColor, ink: b.color, glyph: g.color, customBg: c.backgroundColor, customInk: c.color });")
        check((badgeLook["bg"] as? String) == "rgb(78, 201, 176)" && (badgeLook["ink"] as? String) == "rgb(30, 30, 30)" && (badgeLook["glyph"] as? String) == "rgb(78, 201, 176)", "the badge and the icon take the branch colour; the badge text is dark on it (dark theme)", "\(badgeLook)")
        check((badgeLook["customBg"] as? String) == "rgb(255, 238, 136)" && (badgeLook["customInk"] as? String) == "rgb(30, 30, 30)", "on a node with its own light colour the badge is that colour with dark text", "\(badgeLook)")
    }

    func checkBadgesInLightThemeAndCard() {
        _ = js(setThemeCall("classic-light"))
        check(eval("getComputedStyle(__t.btn('n3').querySelector('.rm-badge')).color") == "rgb(255, 255, 255)", "light theme: white text on the darker branch colour")
        _ = js(setThemeCall("classic-dark"))
        check(bool("(function () { const b = __t.btn('n3'), l = b.querySelector('.rm-lead').getBoundingClientRect(), r = b.getBoundingClientRect(); return l.left >= r.left && l.right <= r.right && l.top >= r.top && l.bottom <= r.bottom; })()"), "the badge and icon sit inside the node card")
        check(bool("(function () { const b = __t.btn('n3'), t = b.querySelector('.rm-label').getBoundingClientRect(), l = b.querySelector('.rm-lead').getBoundingClientRect(); return l.right <= t.left + 1; })()"), "they come before the title, not over it")
    }

    func checkBadgePanel() {
        // The panel: icon button, number field.
        _ = js("__t.select('n3'); return 'ok';")
        check(eval("__t.q('.rm-icon-pick').textContent.trim()") == "Bug" && bool("!__t.q('[data-act=icon-clear]').hidden") && eval("__t.q('.rm-number-input').value") == "3", "the panel shows the node's icon name and number")
        _ = js("__t.select('n5'); return 'ok';")
        check(eval("__t.q('.rm-icon-pick').textContent.trim()").hasSuffix("Emoji") && eval("__t.q('.rm-number-input').value") == "", "an emoji icon shows as Emoji; no number shows an empty field")
        _ = js("__t.select('n6'); return 'ok';")
        check(eval("__t.q('.rm-icon-pick').textContent.trim()") == "None" && bool("__t.q('[data-act=icon-clear]').hidden"), "a node without an icon says None and offers no remove button")
        newMark()
        _ = js("__t.type(__t.q('.rm-number-input'), '5'); __t.q('.rm-number-input').dispatchEvent(new Event('change', { bubbles: true })); return 'ok';")
        expect("typing a number sends update with the integer", ["action": "update", "id": "n6", "number": 5], doc: tabM)
        newMark()
        _ = js("__t.select('n3'); __t.type(__t.q('.rm-number-input'), ''); __t.q('.rm-number-input').dispatchEvent(new Event('change', { bubbles: true })); return 'ok';")
        expect("emptying the field removes the number (null)", ["action": "update", "id": "n3", "number": NSNull()], doc: tabM)
        newMark()
        _ = js("__t.type(__t.q('.rm-number-input'), '0'); __t.q('.rm-number-input').dispatchEvent(new Event('change', { bubbles: true })); return 'ok';")
        expectNone("0 is not sent", action: "update", wait: 0.5)
        check(visible(".rm-toast") && eval("__t.q('.rm-toast').textContent").contains("between 1 and 999") && eval("__t.q('.rm-number-input').value") == "3", "…the person is told, and the field shows the stored number again")
        newMark()
        _ = js("__t.type(__t.q('.rm-number-input'), '1000'); __t.q('.rm-number-input').dispatchEvent(new Event('change', { bubbles: true })); return 'ok';")
        expectNone("1000 is not sent either", action: "update", wait: 0.5)
    }

    func checkIconDialog() {
        // The icon dialog.
        newMark()
        _ = js("__t.q('[data-act=icon]').click(); return 'ok';")
        check(eval("__t.q('.rm-dialog h2').textContent").hasPrefix("Icon for") && number("document.querySelectorAll('.rm-icongrid button').length") == 41, "the icon button opens a dialog with the 41 built-in icons")
        check(bool("__t.q('.rm-icongrid button[data-icon=bug]').getAttribute('aria-pressed') === 'true' && __t.qa('.rm-icongrid button[aria-pressed=true]').length === 1"), "the node's current icon is marked in the grid")
        check(bool("__t.qa('.rm-icongrid button').every(function (b) { return !!b.querySelector('svg path') && b.title && b.getAttribute('aria-label'); })"), "every icon has a drawing and a name")
        _ = js("__t.q('.rm-icongrid button[data-icon=lock]').click(); return 'ok';")
        expect("choosing an icon sends update with its id and closes the dialog", ["action": "update", "id": "n3", "icon": "lock"], doc: tabM)
        check(!visible(".rm-dialog"), "the dialog is closed")
        newMark()
        _ = js("__t.q('[data-act=icon]').click(); __t.type(__t.q('.rm-dialog input'), 'ab'); __t.dialogButton('Use emoji'); return 'ok';")
        check(eval("__t.q('.rm-dialog .rm-error').textContent").contains("one emoji"), "text that is not an emoji is refused in the dialog")
        expectNone("…and not sent", action: "update", wait: 0.4)
        _ = js("__t.type(__t.q('.rm-dialog input'), '🔥'); __t.dialogButton('Use emoji'); return 'ok';")
        expect("an emoji is sent as it is", ["action": "update", "id": "n3", "icon": "🔥"], doc: tabM)
        newMark()
        _ = js("__t.q('[data-act=icon]').click(); __t.dialogButton('Remove icon'); return 'ok';")
        expect("Remove icon in the dialog clears it", ["action": "update", "id": "n3", "icon": ""], doc: tabM)
        newMark()
        _ = js("__t.q('[data-act=icon-clear]').click(); return 'ok';")
        expect("the × beside the icon clears it too", ["action": "update", "id": "n3", "icon": ""], doc: tabM)
    }

    func checkNumberChildrenMenu() {
        // The node menu: Icon… and Number children.
        newMark()
        _ = js("__t.menu('n6'); return 'ok';")
        check(bool("__t.q('.rm-actions [data-act=number-children]').disabled"), "Number children is off for a node without children")
        _ = js("__t.menu('n6'); return 'ok';")
        newMark()
        _ = js("__t.menu('n1'); __t.act('number-children'); return 'ok';")
        expect("Number children sends numberChildren for the node", ["action": "numberChildren", "id": "n1", "clear": false], doc: tabM)
        deliver("{ nodes: (function () { const s = __t.snap(); ['n2', 'n3', 'n4', 'n5'].forEach(function (id, i) { s.nodes.find(function (n) { return n.id === id; }).number = i + 1; }); return s.nodes; })() }")
        _ = js("__t.menu('n1'); return 'ok';")
        check(eval("__t.q('.rm-actions [data-act=number-children]').textContent.trim()") == "Remove numbers from children", "when the children are numbered 1…n the action offers to remove the numbers")
        newMark()
        _ = js("__t.act('number-children'); return 'ok';")
        expect("…and sends clear", ["action": "numberChildren", "id": "n1", "clear": true], doc: tabM)
        newMark()
        _ = js("__t.menu('n6'); __t.act('icon'); return 'ok';")
        check(eval("__t.q('.rm-dialog h2').textContent").hasPrefix("Icon for") && bool("__t.btn('n6').getAttribute('aria-pressed') === 'true'"), "Icon… in the node menu selects the node and opens the dialog")
        _ = js("__t.dialogButton('Cancel'); return 'ok';")
        deliver()
    }

    func checkTitleEditKeepsBadge() {
        // ---- shape and size of a node (REQ-009, DEC-012) -------------------------------------------------------------------------------------
        // Editing a title in the panel must not rebuild the node card: the badge and the icon stay (a 5.31.0 regression).
        deliver("{ nodes: __t.look({ n3: { number: 3, icon: 'bug' } }).nodes }")
        _ = js("__t.select('n3'); __t.type(__t.q('.rm-title-input'), 'Compiler flags'); return 'ok';")
        check(bool("(function () { const b = __t.btn('n3'); return b.querySelector('.rm-label').textContent === 'Compiler flags' && b.querySelector('.rm-badge').textContent === '3' && !b.querySelector('.rm-glyph').hidden && !b.querySelector('.rm-lead').hidden; })()"), "editing a title keeps the node's number badge and icon (5.31.0 regression)", eval("__t.btn('n3').outerHTML"))
        _ = js("__t.select('n6'); return 'ok';")
        deliver()
    }
}
