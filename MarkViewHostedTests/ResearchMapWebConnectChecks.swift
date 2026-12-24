import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

extension ResearchMapWebHarness {
    func checkArrowsAndConnections() {
        installArrowHelpers()
        checkArrows()
        checkArrowDrag()
        checkRefusedArrowMoves()
        checkCancelledArrowMoves()
        checkConnectionHitLines()
        checkRemovingConnections()
    }

    func installArrowHelpers() {
        _ = js("""
        const q = function (s) { return document.querySelector(s); };
        const fire = function (type, target, x, y) {
          return target.dispatchEvent(new PointerEvent(type, { bubbles: true, cancelable: true, composed: true, pointerId: 9, pointerType: 'mouse', isPrimary: true, button: 0, buttons: type === 'pointerup' ? 0 : 1, clientX: x, clientY: y }));
        };
        const centre = function (e) { const r = e.getBoundingClientRect(); return { x: r.left + r.width / 2, y: r.top + r.height / 2 }; };
        Object.assign(window.__t, {
          arrow: function (id) { return q('.rm-node-wrap[data-id="' + id + '"] .rm-arrow'); },
          connectStart: function (id) { const a = this.arrow(id), c = centre(a); window.__link = { el: a, x: c.x, y: c.y }; fire('pointerdown', a, c.x, c.y); },
          connectTo: function (id) { const c = centre(this.btn(id)); fire('pointermove', this.btn(id), c.x, c.y); },
          connectToEmpty: function () { const v = q('.rm-viewport'), r = v.getBoundingClientRect(); fire('pointermove', v, r.left + 6, r.bottom - 6); },
          connectEnd: function (id) { const t = id ? this.btn(id) : q('.rm-viewport'), c = id ? centre(t) : { x: t.getBoundingClientRect().left + 6, y: t.getBoundingClientRect().bottom - 6 }; fire('pointerup', t, c.x, c.y); },
          hit: function (from, to) { return q('path[data-line="link-hit"][data-from="' + from + '"][data-to="' + to + '"]'); },
          hitClick: function (from, to) { const h = this.hit(from, to), c = centre(h); fire('pointerdown', h, c.x, c.y); fire('pointerup', h, c.x, c.y); }
        });
        return 'installed';
        """)
        deliver()
    }

    func checkArrows() {
        // Every node shown, the map centred at 100%, so that every node can be reached by the pointer.
        _ = js("__t.q('[data-act=expand-all]').click(); __t.q('[data-act=centre]').click(); __t.select('n3'); __t.panning(-300, 0); return 'ok';")
        spin(0.3)
        check(number("document.querySelectorAll('.rm-arrow').length") == 12, "every node has an arrow")
        check(bool("__t.qa('.rm-node-wrap').every(function (w) { return w.querySelector('.rm-arrow').parentNode === w; })"), "…inside its own node")
        check(bool("__t.wrap('n3').classList.contains('arrow-left') === (__t.pos('n3').x < __t.pos('n1').x) && __t.wrap('n2').classList.contains('arrow-left') === (__t.pos('n2').x < __t.pos('n1').x)"), "the arrow sits on the outer edge: left for a node left of its parent, right otherwise")
        check(bool("__t.qa('.rm-node-wrap').some(function (w) { return w.classList.contains('arrow-left'); }) && __t.qa('.rm-node-wrap').some(function (w) { return !w.classList.contains('arrow-left'); })"), "…both kinds occur on a balanced map")
        check(bool("__t.wrap('n1').classList.contains('arrow-left') === false"), "the root's arrow is on the right")
        check(bool("(function(){ const a = __t.arrow('n2').getBoundingClientRect(), b = __t.btn('n2').getBoundingClientRect(); return a.left >= b.right || a.right <= b.left; })()"), "the arrow lies outside the node, clear of the menu button and the fold toggle")
    }

    func checkArrowDrag() {
        // A drag from the arrow of n2 over n4: the line follows the pointer and n4 is marked as a valid target.
        newMark()
        mapViewBefore = js("return JSON.stringify(__t.view());")
        _ = js("__t.connectStart('n2'); __t.connectTo('n4'); return 'ok';")
        check(bool("document.querySelector('.rm-viewport').classList.contains('is-connecting')") && number("document.querySelectorAll('path[data-line=connect]').length") == 1, "dragging the arrow draws a line from the node to the pointer")
        check(bool("__t.wrap('n4').classList.contains('connect-ok')") && bool("__t.wrap('n2').classList.contains('connect-from')"), "…marks the node under the pointer as a valid target, and the node it starts from")
        _ = js("__t.connectTo('n6'); return 'ok';")
        check(bool("__t.wrap('n6').classList.contains('connect-no') && !__t.wrap('n4').classList.contains('connect-ok')"), "a node that is already a child of this one is marked as not allowed")
        _ = js("__t.connectTo('n2'); return 'ok';")
        check(bool("__t.wrap('n2').classList.contains('connect-no')"), "so is the node itself")
        _ = js("__t.connectTo('n1'); return 'ok';")
        check(bool("__t.wrap('n1').classList.contains('connect-no')"), "…and the root")
        expectNone("nothing is sent while the arrow moves", action: "move", wait: 0.3)
        _ = js("__t.connectTo('n4'); return 'ok';")
        _ = js("__t.connectEnd('n4'); return 'ok';")
        expect("releasing on n4 sends one move: n4 goes under n2", ["action": "move", "id": "n4", "parent": "n2"], doc: tabM)
        check(!bool("document.querySelector('.rm-viewport').classList.contains('is-connecting')") && number("document.querySelectorAll('path[data-line=connect]').length") == 0 && number("document.querySelectorAll('.connect-ok, .connect-no, .connect-from').length") == 0, "the line and the marks are gone afterwards")
        check(js("return JSON.stringify(__t.view());") == mapViewBefore, "…and the map did not pan")
        expectNone("the node itself is not moved on the canvas", action: "moveVisual", wait: 0.2)
    }

    func checkRefusedArrowMoves() {
        // Refusals: a toast and no message.
        func refused(_ name: String, from: String, to: String, toast text: String) {
            newMark()
            _ = js("__t.connectStart('\(from)'); __t.connectTo('\(to)'); __t.connectEnd('\(to)'); return 'ok';")
            expectNone(name + ": nothing is sent", action: "move", wait: 0.3)
            check(visible(".rm-toast") && eval("__t.q('.rm-toast').textContent").contains(text), name + ": a toast says why", eval("__t.q('.rm-toast').textContent"))
        }
        refused("onto its own child", from: "n2", to: "n6", toast: "already the parent")
        refused("onto itself", from: "n2", to: "n2", toast: "its own child")
        refused("onto the root", from: "n2", to: "n1", toast: "root")
        refused("onto an ancestor", from: "n6", to: "n2", toast: "descendants")
    }

    func checkCancelledArrowMoves() {
        // Cancel: Esc, empty canvas, a click without movement.
        newMark()
        _ = js("__t.connectStart('n2'); __t.connectTo('n4'); window.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true, cancelable: true })); __t.connectEnd('n4'); return 'ok';")
        expectNone("Esc during the drag cancels it", action: "move", wait: 0.3)
        check(number("document.querySelectorAll('path[data-line=connect]').length") == 0 && number("document.querySelectorAll('.connect-ok, .connect-no, .connect-from').length") == 0, "…and clears the line and the marks")
        _ = js("__t.connectStart('n2'); __t.connectTo('n4'); __t.connectToEmpty(); __t.connectEnd(''); return 'ok';")
        expectNone("releasing on the empty canvas changes nothing", action: "move", wait: 0.3)
        _ = js("__t.connectStart('n2'); __t.connectEnd('n2'); return 'ok';")
        expectNone("a click on the arrow without movement changes nothing", action: "move", wait: 0.3)
        expectNone("…nor does any of it send anything else", action: "unlink", wait: 0.1)
    }

    func checkConnectionHitLines() {
        // Logical connections: a wide invisible line, selected by a click, removed by the cross or the Delete key.
        check(number("document.querySelectorAll('path[data-line=link-hit]').length") == 2 && number("document.querySelectorAll('path[data-line=link]').length") == 2, "every logical connection has an invisible hit line over it")
        check(number("document.querySelectorAll('path[data-line=link-hit]').length") == number("document.querySelectorAll('path[data-line=link]').length") && bool("getComputedStyle(__t.hit('n6', 'n8')).pointerEvents !== 'none' && parseFloat(getComputedStyle(__t.hit('n6', 'n8')).strokeWidth) >= 10"), "…at least ten pixels wide and able to take the pointer")
        check(bool("__t.qa('path[data-line=tree]').length === 11 && __t.qa('path[data-line=tree]').every(function (p) { return getComputedStyle(p).pointerEvents === 'none'; })"), "the hierarchy lines take no pointer at all: they cannot be selected or removed")
        check(number("document.querySelectorAll('.rm-linkx').length") == 0, "no cross before a connection is chosen")
        newMark()
        _ = js("__t.hitClick('n6', 'n8'); return 'ok';")
        check(number("document.querySelectorAll('.rm-linkx').length") == 1 && eval("__t.q('.rm-linkx').dataset.from + '>' + __t.q('.rm-linkx').dataset.to") == "n6>n8", "a click on the connection shows a cross on it")
        check(bool("(function(){ const x = __t.q('.rm-linkx'), a = __t.pos('n6'), b = __t.pos('n8'); return Math.abs(parseFloat(x.style.left) - (a.x + b.x) / 2) <= 1 && Math.abs(parseFloat(x.style.top) - (a.y + b.y) / 2) <= 1; })()"), "…in the middle of the line")
        check(bool("__t.q('path[data-line=link][stroke-width=\"2.5\"]') !== null") && number("document.querySelectorAll('.rm-node-wrap.selected').length") == 0, "the chosen line is drawn heavier, and no node stays selected")
        expectNone("choosing a connection sends nothing", action: "unlink", wait: 0.2)
        _ = js("__t.q('.rm-linkx').click(); return 'ok';")
        expect("the cross removes the connection", ["action": "unlink", "from": "n6", "to": "n8"], doc: tabM)
        deliver("{ links: [{ from: 'n2', to: 'n5' }] }")
        check(number("document.querySelectorAll('.rm-linkx').length") == 0 && number("document.querySelectorAll('path[data-line=link-hit]').length") == 1, "once the snapshot drops it, the line and the cross are gone")
    }

    func checkRemovingConnections() {
        newMark()
        _ = js("__t.hitClick('n2', 'n5'); document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Delete', bubbles: true, cancelable: true })); return 'ok';")
        expect("the Delete key removes the chosen connection", ["action": "unlink", "from": "n2", "to": "n5"], doc: tabM)
        deliver()
        newMark()
        _ = js("__t.hitClick('n6', 'n8'); document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true, cancelable: true })); return 'ok';")
        check(number("document.querySelectorAll('.rm-linkx').length") == 0, "Esc lets go of the connection")
        _ = js("__t.hitClick('n6', 'n8'); __t.select('n3'); return 'ok';")
        check(number("document.querySelectorAll('.rm-linkx').length") == 0 && number("document.querySelectorAll('.rm-node-wrap.selected').length") == 1, "choosing a node lets go of the connection")
        _ = js("__t.hitClick('n6', 'n8'); __t.panning(0, 0); return 'ok';")
        check(number("document.querySelectorAll('.rm-linkx').length") == 0, "a click on the empty canvas lets go of it too")
        _ = js("__t.hitClick('n6', 'n8'); document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Backspace', bubbles: true, cancelable: true })); return 'ok';")
        expect("Backspace removes it as well", ["action": "unlink", "from": "n6", "to": "n8"], doc: tabM)
        deliver()
        expectNone("none of this ever sends a delete of a node", action: "delete", wait: 0.2)
        check(js("return JSON.stringify(__t.view());") == mapViewBefore, "the map was not panned or zoomed by any of it")
    }
}
