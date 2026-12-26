import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

extension ResearchMapWebHarness {
    func checkResizing() {
        checkResizeWidth()
        checkResizeHeight()
        checkResizeCornerAndAutomatic()
        checkHandlesUnderZoomAndTheme()
    }

    func checkResizeWidth() {
        _ = js("__t.select('n3'); return 'ok';")
        newMark()
        let handleViewBefore = js("return JSON.stringify(__t.view());")
        _ = js("__t.resizeStart('n3', 'e'); __t.dragTo(40, 0); return 'ok';")
        check(bool("__t.box('n3').w === 340"), "dragging the east handle by 40 px makes the node 80 px wider (it grows around its centre)", eval("JSON.stringify(__t.box('n3'))"))
        check(eval("__t.q('.rm-readout').textContent").hasPrefix("w 340") && visible(".rm-readout"), "a readout shows the size while dragging", eval("__t.q('.rm-readout').textContent"))
        expectNone("nothing is sent while the handle moves", action: "update", wait: 0.3)
        _ = js("__t.dragEnd(40, 0); return 'ok';")
        expect("releasing sends one update with the width", ["action": "update", "id": "n3", "width": 340], doc: tabM)
        expectNone("a handle never moves the node", action: "moveVisual", wait: 0.2)
        check(js("return JSON.stringify(__t.view());") == handleViewBefore && !visible(".rm-readout"), "…nor pans the map; the readout is gone")
        check(bool("__t.box('n3').w === 340"), "until Swift answers the node keeps the new size")
        deliver(shapedLook(n3: "shape: 'ellipse', width: 340"))
        check(bool("__t.box('n3').w === 340") && eval("__t.q('[data-dim=width]').value") == "340", "…and the snapshot confirms it in the card and in the Width field")
        newMark()
        _ = js("__t.resizeStart('n3', 'w'); __t.dragTo(-30, 0); return 'ok';")
        check(bool("__t.box('n3').w === 400"), "dragging the west handle outwards grows the node too", eval("JSON.stringify(__t.box('n3'))"))
        _ = js("__t.dragEnd(-30, 0); return 'ok';")
        expect("…and sends the width", ["action": "update", "id": "n3", "width": 400], doc: tabM)
        deliver(shapedLook(n3: "shape: 'ellipse', width: 400"))
        newMark()
        _ = js("__t.resizeStart('n3', 'e'); __t.dragTo(5000, 0); return 'ok';")
        check(bool("__t.box('n3').w === 800"), "a width cannot go above the limit", eval("JSON.stringify(__t.box('n3'))"))
        _ = js("__t.dragTo(-5000, 0); return 'ok';")
        check(bool("__t.box('n3').w >= 60 && __t.box('n3').w < 100"), "…nor below the limit (the node is as narrow as its title allows)", eval("JSON.stringify(__t.box('n3'))"))
        _ = js("window.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true, cancelable: true })); __t.dragEnd(-5000, 0); return 'ok';")
        check(bool("__t.box('n3').w === 400"), "Esc during the drag puts the size back")
        expectNone("…and sends nothing", action: "update", wait: 0.3)
        _ = js("__t.resizeStart('n3', 'e'); __t.dragEnd(1, 1); return 'ok';")
        expectNone("a click on a handle (no movement) sends nothing", action: "update", wait: 0.3)
    }

    func checkResizeHeight() {
        // Height: a floor, and a height at or below the title's is automatic.
        _ = js("__t.select('n5'); return 'ok';")
        newMark()
        _ = js("__t.resizeStart('n5', 's'); __t.dragTo(0, 40); return 'ok';")
        check(bool("__t.box('n5').h === 200"), "dragging the south handle by 40 px makes a node 80 px taller", eval("JSON.stringify(__t.box('n5'))"))
        _ = js("__t.dragEnd(0, 40); return 'ok';")
        expect("…and sends the height", ["action": "update", "id": "n5", "height": 200], doc: tabM)
        deliver(shapedLook(n3: "shape: 'ellipse', width: 400", n5: "shape: 'rectangle', height: 200"))
        newMark()
        _ = js("__t.resizeStart('n5', 'n'); __t.dragTo(0, 500); return 'ok';")
        check(bool("__t.box('n5').h < 60"), "dragging the north handle down shrinks the node to the height of its title, no further", eval("JSON.stringify(__t.box('n5'))"))
        _ = js("__t.dragEnd(0, 500); return 'ok';")
        expect("a height at or below the title's is sent as automatic (null)", ["action": "update", "id": "n5", "height": NSNull()], doc: tabM)
        deliver(shapedLook(n3: "shape: 'ellipse', width: 400", n5: "shape: 'rectangle'"))
    }

    func checkResizeCornerAndAutomatic() {
        // A corner changes both.
        selectAfterDrag("n6")
        newMark()
        let n6Before = json("return JSON.stringify(__t.box('n6'));")
        _ = js("__t.resizeStart('n6', 'se'); __t.dragTo(20, 30); __t.dragEnd(20, 30); return 'ok';")
        let expectedHeight = Int((n6Before["h"] as? Double) ?? 0) + 60
        expect("a corner handle sends the width and the height", ["action": "update", "id": "n6", "width": 340, "height": expectedHeight], doc: tabM)
        deliver(shapedLook(n3: "shape: 'ellipse', width: 400", n5: "shape: 'rectangle'", n6: "width: 340, height: \(expectedHeight)"))
        // A double click on a handle makes the size automatic.
        newMark()
        _ = js("__t.handle('n6', 'e').dispatchEvent(new MouseEvent('dblclick', { bubbles: true, cancelable: true })); return 'ok';")
        expect("a double click on a handle sends automatic width and height", ["action": "update", "id": "n6", "width": NSNull(), "height": NSNull()], doc: tabM)
        check(bool("__t.box('n6').w < 200"), "…and the card is automatic at once")
        deliver()
        newMark()
        _ = js("__t.handle('n6', 'e').dispatchEvent(new MouseEvent('dblclick', { bubbles: true, cancelable: true })); return 'ok';")
        expectNone("a double click on a node that is already automatic sends nothing", action: "update", wait: 0.3)
    }

    func checkHandlesUnderZoomAndTheme() {
        // Zoom: the handles keep their size on the screen.
        _ = js("for (let i = 0; i < 3; i++) __t.q('[data-act=zoom-out]').click(); return 'ok';")
        check(until("(function () { const s = window.MVResearchMap.viewState().scale, h = __t.handle('n6', 'se').getBoundingClientRect(); return s < 0.8 && Math.abs(h.width - 10) < 1.5; })()", 3), "the corner handles stay 10 px on the screen when the map is zoomed out", eval("JSON.stringify({ s: window.MVResearchMap.viewState().scale, w: __t.handle('n6', 'se').getBoundingClientRect().width })"))
        _ = js("__t.q('[data-act=centre]').click(); return 'ok';")
        // Light theme: the diamond follows the theme.
        deliver("{ nodes: __t.look({ n2: { shape: 'diamond' } }).nodes }")
        _ = js(setThemeCall("classic-light"))
        check(eval("getComputedStyle(__t.btn('n2').querySelector('polygon')).fill") != "rgb(37, 37, 38)", "light theme: the diamond is not drawn in the dark card colour", eval("getComputedStyle(__t.btn('n2').querySelector('polygon')).fill"))
        _ = js(setThemeCall("classic-dark"))
        // A node can go back to the plain look.
        deliver()
        check(bool("!__t.btn('n2').querySelector('.rm-shape') && __t.qa('.rm-node-wrap').every(function (w) { return w.className.indexOf('shape-') < 0 && !w.style.width; }) && __t.qa('.rm-node').every(function (b) { return !b.style.minHeight; })"), "a snapshot without shapes and sizes restores the plain cards")
        deliver("{ nodes: __t.look({ n1: { shape: 'pill', width: 320 } }).nodes }")
        check(bool("__t.wrap('n1').classList.contains('shape-pill') && __t.btn('n1').classList.contains('root') && __t.box('n1').w === 320"), "the root can have a shape and a size too")
        deliver()
        _ = js("__t.select('n6'); return 'ok';")
    }

    /// Clicks a node the way a person can after a drag. The page drops a node click that follows a drag's end by under
    /// 60 ms, so a scripted click sent sooner leaves the old node selected and its handles the only visible ones.
    func selectAfterDrag(_ id: String) {
        spin(0.1)
        _ = js("__t.select('\(id)'); return 'ok';")
        check(bool("__t.btn('\(id)').getAttribute('aria-pressed') === 'true'"), "a click after a drag selects node \(id)")
    }

    func shapedLook(n3: String = "shape: 'ellipse', width: 260", n5: String = "shape: 'rectangle', height: 120", n6: String = "width: 300") -> String {
        "{ nodes: __t.look({ n2: { shape: 'diamond' }, n3: { \(n3) }, n4: { shape: 'pill' }, n5: { \(n5) }, n6: { \(n6) } }).nodes }"
    }
}
