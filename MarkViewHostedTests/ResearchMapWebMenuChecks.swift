import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

extension ResearchMapWebHarness {
    func checkMenusAndDialogs() {
        checkToolbarStatus()
        checkWebQueries()
        checkNodeMenu()
        checkAddChildDialog()
        checkExpandAndEditDialogs()
        checkConnectionDialog()
        checkAIActionsFromMenu()
        checkAIActionsFromPanel()
    }

    func checkToolbarStatus() {
        // ---- toolbar status ---------------------------------------------------------------------------------------------------------------
        check(!visible(".rm-status"), "a complete map shows no status chip")
        // 75 s ago; the page is read a few seconds later, and a slow runner needs up to about 30 s for it, so any 1:1x to 1:3x is right
        let started = Int(Date().timeIntervalSince1970) - 75
        deliver("{ status: 'researching', job: { kind: 'research', label: 'Researching the question', step: 'Reading Package.swift', startedAt: \(started) } }")
        check(visible(".rm-status") && eval("__t.q('.rm-status').textContent").contains("Reading Package.swift") && eval("__t.q('.rm-status').textContent").contains("Researching the question"),
              "researching: the chip shows the job and its current step", eval("__t.q('.rm-status').textContent"))
        check(eval("__t.q('.rm-elapsed').textContent").range(of: #"^1:[1-3]\d$"#, options: .regularExpression) != nil, "researching: the elapsed time counts from startedAt", eval("__t.q('.rm-elapsed').textContent"))
        check(bool("!!__t.q('.rm-status .rm-spin')"), "researching: a spinner")
        newMark()
        _ = js("__t.q('.rm-status [data-act=stop]').click(); return 'ok';")
        expect("Stop sends cancel", ["action": "cancel"], doc: tabM)
        deliver("{ status: 'incomplete', incomplete: 'Stopped after 60 nodes.' }")
        check(visible(".rm-status") && eval("__t.q('.rm-status').textContent").contains("Stopped after 60 nodes.") && !bool("!!__t.q('.rm-status .rm-spin')"), "incomplete: the chip shows the reason, no spinner", eval("__t.q('.rm-status').textContent"))
        newMark()
        _ = js("__t.q('.rm-status [data-act=continue]').click(); return 'ok';")
        expect("Continue sends continue", ["action": "continue"], doc: tabM)
        deliver()
        check(!visible(".rm-status"), "complete again: the chip goes away")
    }

    func checkWebQueries() {
        check(visible("[data-act=queries]") && eval("__t.q('[data-act=queries] .rm-count').textContent") == "2", "the web-queries button shows how many searches ran")
        _ = js("__t.q('[data-act=queries]').click(); return 'ok';")
        check(visible(".rm-popover") && eval("__t.qa('.rm-popover li').map(function(l){return l.textContent;}).join('|')") == "swiftpm resolution time|xcode build cache", "the popover lists the web queries")
        _ = js("__t.q('[data-act=queries]').click(); return 'ok';")
        check(!visible(".rm-popover"), "the popover closes")
    }

    func checkNodeMenu() {
        // ---- the node menu and its dialogs ---------------------------------------------------------------------------------------------------
        newMark()
        _ = js("__t.menu('n3'); return 'ok';")
        check(eval("__t.qa('.rm-actions [data-act]').map(function(b){return b.dataset.act;}).join()") == "describe,develop,correct,investigate,draw,add,link,edit,icon,image,number-children,focus,arrange,delete", "the menu holds the four AI actions and Draw first, then add, connect, edit, icon, image, number children, focus, arrange and delete; there is no move to another branch (BUG-093)")
        check(eval("__t.qa('.rm-actions [data-act]').map(function(b){return b.textContent.trim();}).join('|')") == "Expand description|Expand topic…|Correct…|Research|Draw▾|Add child node…|Add logical connection…|Edit title…|Icon…|Image…|Number children 1, 2, 3…|Focus on this node|Arrange branch▾|Delete node…", "every action has a visible label (BUG-092/093: icons alone were not enough)")
        check(bool("__t.qa('.rm-actions [data-act]').every(function (b) { return !!b.querySelector('svg') && b.title && b.getAttribute('aria-label'); })"), "…and an icon and a tooltip")
        check(bool("!__t.q('.rm-actions').closest('.rm-world')"), "the menu is drawn at screen size, outside the zoomed map")
        check(bool("(function () { const m = __t.q('.rm-actions').getBoundingClientRect(), l = __t.q('.rm-left').getBoundingClientRect(); return m.left >= l.left && m.right <= l.right + 0.5 && m.top >= l.top && m.bottom <= l.bottom + 0.5; })()"), "the menu stays inside the map area")
        let ordinary = json("return JSON.stringify({ off: __t.qa('.rm-actions button').filter(function (b) { return b.disabled; }).map(function (b) { return b.dataset.act; }) });")
        check(((ordinary["off"] as? [String]) ?? ["x"]).isEmpty, "an ordinary node has every action enabled", "\(ordinary)")
        _ = js("__t.menu('n3'); return 'ok';")
        check(!visible(".rm-actions"), "the triangle closes its menu")
        _ = js("__t.menu('n1'); return 'ok';")
        let rootMenu = json("return JSON.stringify({ off: __t.qa('.rm-actions button').filter(function (b) { return b.disabled; }).map(function (b) { return b.dataset.act; }) });")
        check((rootMenu["off"] as? [String]) == ["delete"], "the root cannot be deleted", "\(rootMenu)")
        _ = js("document.body.dispatchEvent(new PointerEvent('pointerdown', { bubbles: true })); return 'ok';")
        check(!visible(".rm-actions"), "a click elsewhere closes the menu")
    }

    func checkAddChildDialog() {
        _ = js("__t.menu('n3'); __t.act('add'); return 'ok';")
        check(visible(".rm-dialog") && eval("__t.q('.rm-dialog h2').textContent") == "Add child node" && eval("__t.q('.rm-dialog').textContent").contains("Parent node: Compiler"), "Add child opens a dialog naming the parent")
        _ = js("__t.dialogButton('Add'); return 'ok';")
        check(visible(".rm-dialog") && eval("__t.q('.rm-dialog .rm-error').textContent") == "Enter a node name.", "an empty name is refused inside the dialog")
        expectNone("…and nothing is sent", action: "addChild", wait: 0.3)
        _ = js("__t.type(__t.q('.rm-dialog input'), '  Cache layers '); __t.dialogButton('Add'); return 'ok';")
        expect("Add sends addChild with the parent and the trimmed title", ["action": "addChild", "parent": "n3", "title": "Cache layers"], doc: tabM)
        check(!visible(".rm-dialog"), "the dialog closes after Add")
    }

    func checkExpandAndEditDialogs() {
        newMark()
        _ = js("__t.menu('n3'); __t.act('develop'); return 'ok';")
        check(eval("__t.q('.rm-dialog h2').textContent") == "Expand topic", "Expand topic opens its dialog")
        _ = js("__t.dialogButton('Expand'); return 'ok';")
        expect("an empty direction is allowed: the AI chooses the sub-topics", ["action": "develop", "id": "n3", "direction": ""], doc: tabM)
        newMark()
        _ = js("__t.menu('n3'); __t.act('develop'); __t.type(__t.q('.rm-dialog input'), 'compare the options'); __t.dialogButton('Expand'); return 'ok';")
        expect("Expand topic sends the direction in words", ["action": "develop", "id": "n3", "direction": "compare the options"], doc: tabM)

        newMark()
        _ = js("__t.menu('n3'); __t.act('edit'); return 'ok';")
        check(eval("__t.q('.rm-dialog input').value") == "Compiler", "Edit opens a dialog with the current title")
        _ = js("__t.type(__t.q('.rm-dialog input'), 'Compiler front end'); __t.dialogButton('Save'); return 'ok';")
        expect("Edit sends update with the new title", ["action": "update", "id": "n3", "title": "Compiler front end"], doc: tabM)
    }

    func checkConnectionDialog() {
        newMark()
        _ = js("__t.menu('n6'); __t.act('link'); return 'ok';")
        check(eval("__t.q('.rm-dialog h2').textContent") == "Add logical connection" && eval("__t.q('.rm-dialog select[aria-label=\"First node\"]').value") == "n6", "the connection dialog starts from the node it was opened on")
        _ = js("__t.q('.rm-dialog select[aria-label=\"Second node\"]').value = 'n6'; __t.dialogButton('Add'); return 'ok';")
        check(eval("__t.q('.rm-dialog .rm-error').textContent") == "Select two different nodes.", "a connection to itself is refused")
        _ = js("__t.q('.rm-dialog select[aria-label=\"Second node\"]').value = 'n8'; __t.dialogButton('Add'); return 'ok';")
        check(eval("__t.q('.rm-dialog .rm-error').textContent") == "This connection already exists.", "a repeated connection is refused")
        _ = js("__t.q('.rm-dialog select[aria-label=\"First node\"]').value = 'n8'; __t.q('.rm-dialog select[aria-label=\"Second node\"]').value = 'n6'; __t.dialogButton('Add'); return 'ok';")
        check(eval("__t.q('.rm-dialog .rm-error').textContent") == "This connection already exists.", "…also in the other direction")
        expectNone("…nothing was sent so far", action: "link", wait: 0.3)
        _ = js("__t.q('.rm-dialog select[aria-label=\"First node\"]').value = 'n4'; __t.q('.rm-dialog select[aria-label=\"Second node\"]').value = 'n5'; __t.dialogButton('Add'); return 'ok';")
        expect("Add sends link with both ends", ["action": "link", "from": "n4", "to": "n5"], doc: tabM)

        newMark()
        _ = js("__t.menu('n2'); return 'ok';")
        check(!bool("!!__t.q('.rm-actions [data-act=move]')"), "there is no Move to another branch action any more (DEC-010)")
        _ = js("__t.menu('n2'); return 'ok';")
    }

    func checkAIActionsFromMenu() {
        // ---- AI actions on a node (REQ-006) -------------------------------------------------------------------------------------------------
        newMark()
        _ = js("__t.menu('n3'); __t.act('describe'); return 'ok';")
        expect("Expand description sends describe at once, with the node", ["action": "describe", "id": "n3"], doc: tabM)
        newMark()
        _ = js("__t.menu('n3'); __t.act('investigate'); return 'ok';")
        expect("Research sends investigate at once, with the node", ["action": "investigate", "id": "n3"], doc: tabM)
        newMark()
        _ = js("__t.menu('n3'); __t.act('correct'); return 'ok';")
        check(eval("__t.q('.rm-dialog h2').textContent") == "Correct node" && bool("__t.q('.rm-dialog textarea') !== null"), "Correct opens a dialog with a text area for the person's note")
        _ = js("__t.dialogButton('Correct'); return 'ok';")
        check(eval("__t.q('.rm-dialog .rm-error').textContent") == "Say what is wrong with this node.", "an empty note is refused")
        expectNone("…and nothing is sent", action: "correct", wait: 0.3)
        _ = js("__t.type(__t.q('.rm-dialog textarea'), 'The cache is not LRU'); __t.dialogButton('Correct'); return 'ok';")
        expect("Correct sends the note", ["action": "correct", "id": "n3", "note": "The cache is not LRU"], doc: tabM)
    }

    func checkAIActionsFromPanel() {
        _ = js("__t.select('n2'); return 'ok';")
        check(eval("__t.qa('.rm-ai [data-act]').map(function(b){return b.textContent.trim();}).join('|')") == "Expand description|Expand topic|Correct|Research|Draw▾", "the properties panel shows the four AI actions and Draw as labelled buttons")
        newMark()
        _ = js("__t.q('.rm-ai [data-act=describe]').click(); return 'ok';")
        expect("the panel's Expand description acts on the selected node", ["action": "describe", "id": "n2"], doc: tabM)
        newMark()
        _ = js("__t.q('.rm-ai [data-act=investigate]').click(); return 'ok';")
        expect("the panel's Research acts on the selected node", ["action": "investigate", "id": "n2"], doc: tabM)
        newMark()
        _ = js("__t.q('.rm-ai [data-act=develop]').click(); return 'ok';")
        check(eval("__t.q('.rm-dialog h2').textContent") == "Expand topic", "the panel's Expand topic opens the same dialog")
        _ = js("__t.dialogButton('Cancel'); return 'ok';")
        deliver("{ status: 'researching', job: { kind: 'describe', label: 'Expand description: Dependencies', step: 'Reading', startedAt: \(Int(Date().timeIntervalSince1970)) } }")
        check(bool("__t.qa('.rm-ai-btn').every(function (b) { return b.disabled; })") && eval("__t.q('.rm-ai-note').textContent").contains("already working"), "while a job runs, the AI buttons are off and say why")
        _ = js("__t.menu('n3'); return 'ok';")
        check(bool("__t.qa('.rm-actions .rm-item.ai').every(function (b) { return b.disabled; })"), "…and so are the AI items of the node menu")
        _ = js("__t.menu('n3'); return 'ok';")
        deliver()
        check(bool("__t.qa('.rm-ai-btn').every(function (b) { return !b.disabled; })"), "when the job is over the buttons are back")
    }
}
