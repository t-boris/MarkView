import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

extension ResearchMapWebHarness {
    func checkEditingAndNavigation() {
        checkTitleEditing()
        checkTags()
        checkNodeColour()
        checkDescriptionFormatting()
        checkDragging()
        checkClickAndKeyboardMoves()
        checkZoomAndPan()
        checkPanelDivider()
    }

    func checkTitleEditing() {
        // ---- editing in the properties panel ------------------------------------------------------------------------------------------------------
        _ = js("__t.select('n2'); return 'ok';")
        newMark()
        _ = js("const i = __t.q('.rm-title-input'); __t.type(i, 'D'); __t.type(i, 'De'); __t.type(i, 'Dependencies v2'); return 'ok';")
        spin(0.12)
        check(researchMessages().isEmpty, "typing a title sends nothing yet (debounced)", describe(researchMessages()))
        check(eval("__t.btn('n2').textContent") == "Dependencies v2", "the node on the map follows the typing at once")
        expect("one update with the final title after the pause", ["action": "update", "id": "n2", "title": "Dependencies v2"], doc: tabM)
        newMark()
        _ = js("__t.type(__t.q('.rm-title-input'), '   '); return 'ok';")
        check(eval("__t.q('.rm-error').textContent") == "Enter a node name.", "an empty title shows an inline error")
        expectNone("…and is not sent", action: "update", wait: 0.6)
        _ = js("__t.q('.rm-title-input').blur(); return 'ok';")
        check(eval("__t.q('.rm-title-input').value") == "Dependencies" && eval("__t.q('.rm-error').textContent") == "", "leaving the field restores the saved title", eval("__t.q('.rm-title-input').value"))
        deliver()
    }

    func checkTags() {
        newMark()
        _ = js("const i = __t.q('.rm-tag-input'); i.focus(); i.value = 'New Tag'; __t.key(i, 'Enter'); return 'ok';")
        expect("Enter adds a tag: update with the whole tag list", ["action": "update", "id": "n2", "tags": ["deps", "build", "New Tag"]], doc: tabM)
        newMark()
        _ = js("const i = __t.q('.rm-tag-input'); i.focus(); i.value = 'DEPS'; __t.key(i, 'Enter'); return 'ok';")
        expectNone("a tag that differs only in case is not added", action: "update", wait: 0.5)
        check(eval("__t.q('.rm-tag-input').value") == "", "the tag field is cleared")
        newMark()
        _ = js("__t.q('.rm-tag[data-tag=deps] button').click(); return 'ok';")
        expect("× removes a tag", ["action": "update", "id": "n2", "tags": ["build"]], doc: tabM)
    }

    func checkNodeColour() {
        newMark()
        _ = js("const c = __t.q('.rm-color-input'); c.value = '#aa5500'; c.dispatchEvent(new Event('change', { bubbles: true })); return 'ok';")
        expect("the colour input sends update with the colour", ["action": "update", "id": "n2", "color": "#aa5500"], doc: tabM)
        deliver("{ nodes: (function () { const s = __t.snap(); s.nodes.find(function (n) { return n.id === 'n2'; }).color = '#aa5500'; return s.nodes; })() }")
        let tinted = json("const s = getComputedStyle(__t.btn('n2')); return JSON.stringify({ border: s.borderLeftColor, width: s.borderLeftWidth });")
        check((tinted["border"] as? String) == "rgb(170, 85, 0)", "a node with its own colour takes it as its accent edge", "\(tinted)")
        let lineColours = json("return JSON.stringify({ paths: __t.qa('path[data-line=tree]').map(function (p) { return getComputedStyle(p).stroke; }) });")
        check(((lineColours["paths"] as? [String]) ?? []).contains("rgb(170, 85, 0)"), "the line into a node with its own colour takes that colour (Q-007 A)", "\(lineColours)")
        check(((lineColours["paths"] as? [String]) ?? []).contains("rgb(78, 201, 176)"), "other lines keep their branch colour", "\(lineColours)")
        newMark()
        _ = js("__t.q('.rm-color-row .rm-x').click(); return 'ok';")
        expect("the reset button sends an empty colour", ["action": "update", "id": "n2", "color": ""], doc: tabM)
        deliver()
    }

    func checkDescriptionFormatting() {
        newMark()
        _ = js("const d = __t.q('.rm-desc'); __t.type(d, 'hello world'); d.setSelectionRange(0, 5); __t.q('[data-fmt=bold]').click(); return 'ok';")
        check(eval("__t.q('.rm-desc').value") == "**hello** world", "Bold wraps the selection in Markdown", eval("__t.q('.rm-desc').value"))
        _ = js("const d = __t.q('.rm-desc'); d.value = 'one'; d.setSelectionRange(0, 3); __t.q('[data-fmt=italic]').click(); return 'ok';")
        check(eval("__t.q('.rm-desc').value") == "*one*", "Italic wraps the selection", eval("__t.q('.rm-desc').value"))
        _ = js("const d = __t.q('.rm-desc'); d.value = ''; d.setSelectionRange(0, 0); __t.q('[data-fmt=link]').click(); return 'ok';")
        check(eval("__t.q('.rm-desc').value") == "[text](url)", "Link inserts a link around a placeholder", eval("__t.q('.rm-desc').value"))
        _ = js("const d = __t.q('.rm-desc'); d.value = ''; d.setSelectionRange(0, 0); __t.q('[data-fmt=image]').click(); return 'ok';")
        check(eval("__t.q('.rm-desc').value") == "![description](image url)", "Image inserts Markdown image syntax", eval("__t.q('.rm-desc').value"))
        _ = js("const d = __t.q('.rm-desc'); d.value = 'item'; d.setSelectionRange(0, 4); __t.q('[data-fmt=list]').click(); return 'ok';")
        check(eval("__t.q('.rm-desc').value") == "- item", "List prefixes the selection", eval("__t.q('.rm-desc').value"))
        expect("the description is sent once, after the pause", ["action": "update", "id": "n2", "description": "- item"], doc: tabM)
        deliver()
    }

    func checkDragging() {
        // ---- dragging, keyboard moves and view ---------------------------------------------------------------------------------------------------
        let before = json("return JSON.stringify({ n4: __t.pos('n4'), n10: __t.pos('n10'), n3: __t.pos('n3') });")
        let n4 = before["n4"] as? [String: Double] ?? [:], n10 = before["n10"] as? [String: Double] ?? [:], n3 = before["n3"] as? [String: Double] ?? [:]
        newMark()
        _ = js("__t.dragStart('n4'); __t.dragTo(1, 1); return 'ok';")
        check(bool("__t.btn('n4').getAttribute('aria-pressed') === 'false'") && visible(".rm-readout") == false, "a movement under the threshold is not a drag")
        _ = js("__t.dragTo(60, 30); return 'ok';")
        check(visible(".rm-readout") && eval("__t.q('.rm-readout').textContent").hasPrefix("x "), "dragging shows the live position", eval("__t.q('.rm-readout').textContent"))
        let live = json("return JSON.stringify({ n4: __t.pos('n4'), n10: __t.pos('n10'), n3: __t.pos('n3') });")
        let liveN4 = live["n4"] as? [String: Double] ?? [:], liveN10 = live["n10"] as? [String: Double] ?? [:], liveN3 = live["n3"] as? [String: Double] ?? [:]
        check(liveN4["x"] == (n4["x"] ?? 0) + 60 && liveN4["y"] == (n4["y"] ?? 0) + 30, "the node follows the pointer while dragging", "\(live)")
        check(liveN10["x"] == (n10["x"] ?? 0) + 60 && liveN10["y"] == (n10["y"] ?? 0) + 30, "its branch follows it (the layout travels with the node)", "\(live)")
        check(liveN3 == n3, "other branches stay where they are", "\(live)")
        expectNone("nothing is sent while dragging", action: "moveVisual", wait: 0.3)
        _ = js("__t.dragEnd(60, 30, true); return 'ok';")
        expect("releasing sends moveVisual with the node's centre", ["action": "moveVisual", "id": "n4", "x": Int((n4["x"] ?? 0) + 60), "y": Int((n4["y"] ?? 0) + 30)], doc: tabM)
        check(!visible(".rm-readout"), "the live readout goes away on release")
        check(bool("__t.btn('n4').getAttribute('aria-pressed') === 'false'"), "the click that ends a drag does not select the node")
        let after = json("return JSON.stringify({ n4: __t.pos('n4') });")
        check((after["n4"] as? [String: Double])?["x"] == (n4["x"] ?? 0) + 60, "the node stays at the dropped place until Swift answers")
        // Swift's answer carries the position.
        deliver("{ nodes: (function () { const s = __t.snap(); const n = s.nodes.find(function (m) { return m.id === 'n4'; }); n.x = \(Int((n4["x"] ?? 0) + 60)); n.y = \(Int((n4["y"] ?? 0) + 30)); return s.nodes; })() }")
        let manual = json("return JSON.stringify({ n4: __t.pos('n4'), n10: __t.pos('n10') });")
        check((manual["n4"] as? [String: Double])?["x"] == (n4["x"] ?? 0) + 60 && (manual["n10"] as? [String: Double])?["x"] == (n10["x"] ?? 0) + 60,
              "a snapshot with x and y places the node exactly there and its descendants relative to it", "\(manual)")
        deliver()
    }

    func checkClickAndKeyboardMoves() {
        // A click with a tiny movement is a click.
        newMark()
        _ = js("__t.dragStart('n5'); __t.dragTo(2, 1); __t.dragEnd(2, 1, true); return 'ok';")
        check(bool("__t.btn('n5').getAttribute('aria-pressed') === 'true'"), "a click with 2px of jitter still selects")
        expectNone("…and does not move the node", action: "moveVisual", wait: 0.4)

        // Keyboard moves: arrows 10, shift 40; one message after the last key.
        let key0 = json("return JSON.stringify({ n5: __t.pos('n5') });")
        let n5 = key0["n5"] as? [String: Double] ?? [:]
        newMark()
        _ = js("const i = __t.q('.rm-title-input'); i.focus(); __t.key(i, 'ArrowLeft'); document.body.focus(); __t.key(document.body, 'ArrowRight'); __t.key(document.body, 'ArrowDown', { shiftKey: true }); return 'ok';")
        check((json("return JSON.stringify({ n5: __t.pos('n5') });")["n5"] as? [String: Double])?["x"] == (n5["x"] ?? 0) + 10, "an arrow key moves the selected node by 10 at once (also with no node focused), and not while typing in a field")
        expect("keyboard moves are sent once, together", ["action": "moveVisual", "id": "n5", "x": Int((n5["x"] ?? 0) + 10), "y": Int((n5["y"] ?? 0) + 40)], doc: tabM)
        deliver()
    }

    func checkZoomAndPan() {
        // Wheel zoom (never pans), buttons, limits, pan, centre.
        let wheelBefore = json("return JSON.stringify(__t.view());")
        let vbox = json("const r = __t.q('.rm-viewport').getBoundingClientRect(); return JSON.stringify({ left: r.left, top: r.top });")
        let originX = (vbox["left"] as? Double ?? 0) + (wheelBefore["x"] as? Double ?? 0), originY = (vbox["top"] as? Double ?? 0) + (wheelBefore["y"] as? Double ?? 0)
        let prevented = js("return String(__t.wheel(\(originX), \(originY), -100));")
        let wheelAfter = json("return JSON.stringify(__t.view());")
        check(prevented == "true", "the wheel is captured by the canvas (the page does not scroll)")
        check(abs((wheelAfter["scale"] as? Double ?? 0) - 1.1) < 0.001, "a wheel notch up zooms in by 1.1", "\(wheelAfter)")
        check(abs((wheelAfter["x"] as? Double ?? 0) - (wheelBefore["x"] as? Double ?? 0)) < 1 && abs((wheelAfter["y"] as? Double ?? 0) - (wheelBefore["y"] as? Double ?? 0)) < 1, "zooming around the pointer does not pan (the world point under the pointer stays put)", "\(wheelBefore) \(wheelAfter)")
        _ = js("__t.wheel(10, 10, 100); return 'ok';")
        check(abs((json("return JSON.stringify(__t.view());")["scale"] as? Double ?? 0) - 1.0) < 0.001, "a wheel notch down zooms out")
        _ = js("__t.wheel(300, 300, 40); __t.wheel(300, 300, 40); return 'ok';")
        check(number("__t.view().scale") < 0.85, "the plain wheel only ever zooms")
        _ = js("__t.q('[data-act=centre]').click(); return 'ok';")
        check(eval("__t.q('.rm-zoom').textContent") == "100%", "Centre returns to 100%")
        _ = js("__t.q('[data-act=zoom-in]').click(); return 'ok';")
        check(eval("__t.q('.rm-zoom').textContent") == "120%", "the zoom button multiplies by 1.2", eval("__t.q('.rm-zoom').textContent"))
        _ = js("for (let i = 0; i < 12; i++) __t.q('[data-act=zoom-in]').click(); return 'ok';")
        check(eval("__t.q('.rm-zoom').textContent") == "200%", "zoom stops at 200%", eval("__t.q('.rm-zoom').textContent"))
        _ = js("for (let i = 0; i < 25; i++) __t.q('[data-act=zoom-out]').click(); return 'ok';")
        check(eval("__t.q('.rm-zoom').textContent") == "40%", "zoom stops at 40%", eval("__t.q('.rm-zoom').textContent"))
        _ = js("__t.q('[data-act=centre]').click(); return 'ok';")
        let panBefore = json("return JSON.stringify(__t.view());")
        _ = js("__t.panning(50, 20); return 'ok';")
        let panAfter = json("return JSON.stringify(__t.view());")
        check((panAfter["x"] as? Double ?? 0) - (panBefore["x"] as? Double ?? 0) == 50 && (panAfter["y"] as? Double ?? 0) - (panBefore["y"] as? Double ?? 0) == 20, "dragging the background pans the map", "\(panBefore) \(panAfter)")
        _ = until("(function(){ const s = JSON.parse(localStorage.getItem('mvMap:2026-11-04-builds') || '{}'); return s.scale === 1 && s.x === \(panAfter["x"] as? Double ?? 0) && s.selected === 'n5' && s.panel === 320; })()", 5)
        let stored = json("return JSON.stringify(JSON.parse(localStorage.getItem('mvMap:2026-11-04-builds') || '{}'));")
        check((stored["scale"] as? Double) == 1 && (stored["x"] as? Double) == panAfter["x"] as? Double && (stored["selected"] as? String) == "n5" && (stored["panel"] as? Double) == 320,
              "pan, zoom, panel width and selection are kept per map id in localStorage", "\(stored)")
    }

    func checkPanelDivider() {
        // The panel divider.
        let width0 = number("__t.q('.rm-panel').getBoundingClientRect().width")
        check(width0 == 320, "the panel starts at 320px", "\(width0)")
        _ = js("__t.q('.rm-divider').dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowLeft', bubbles: true, cancelable: true })); return 'ok';")
        check(number("__t.q('.rm-panel').getBoundingClientRect().width") == 340, "ArrowLeft on the divider widens the panel by 20")
        _ = js("for (let i = 0; i < 40; i++) __t.q('.rm-divider').dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowRight', bubbles: true, cancelable: true })); return 'ok';")
        check(number("__t.q('.rm-panel').getBoundingClientRect().width") == 240, "the panel is at least 240px")
        _ = js("for (let i = 0; i < 60; i++) __t.q('.rm-divider').dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowLeft', bubbles: true, cancelable: true })); return 'ok';")
        check(number("__t.q('.rm-panel').getBoundingClientRect().width") == 600, "the panel is at most 600px", eval("__t.q('.rm-panel').getBoundingClientRect().width"))
        _ = js("""
        const d = __t.q('.rm-divider'), r = d.getBoundingClientRect();
        const f = function (type, x) { d.dispatchEvent(new PointerEvent(type, { bubbles: true, cancelable: true, pointerId: 9, pointerType: 'mouse', button: 0, clientX: x, clientY: r.top + 40 })); };
        f('pointerdown', r.left + 4); f('pointermove', r.left + 4 + 100); f('pointerup', r.left + 4 + 100);
        return 'ok';
        """)
        check(number("__t.q('.rm-panel').getBoundingClientRect().width") == 500, "dragging the divider resizes the panel", eval("__t.q('.rm-panel').getBoundingClientRect().width"))
        _ = js("__t.q('.rm-divider').dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowRight', bubbles: true, cancelable: true })); for (let i = 0; i < 9; i++) __t.q('.rm-divider').dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowRight', bubbles: true, cancelable: true })); return 'ok';")
        _ = js("for (let i = 0; i < 9; i++) __t.q('.rm-divider').dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowLeft', bubbles: true, cancelable: true })); return 'ok';")
    }
}
