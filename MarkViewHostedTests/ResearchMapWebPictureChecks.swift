import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

extension ResearchMapWebHarness {
    func checkPicturesAndErrors() {
        checkPictureOnCard()
        checkPictureDialogRefusals()
        checkPictureDialogSending()
        checkPictureDroppedOnNode()
        checkPictureRemoval()
        checkOtherContentLeavesMap()
        checkSecondMap()
        checkNoPageErrors()
    }

    func checkPictureOnCard() {
        // ---- a picture on a node, beside its icon (REQ-017, DEC-018) ---------------------------------------------------------------------------------------
        tinyPNG = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
        _ = js("""
        Object.assign(window.__t, {
          withPicture: function (id, extra) { const s = this.snap(); s.nodes.forEach(function (n) { if (n.id === id) Object.assign(n, extra); }); window.mvResearchMapSet(window.mvDocumentId, s); },
          file: function (name, type, bytes) { const dt = new DataTransfer(); dt.items.add(new File([new Uint8Array(bytes)], name, { type: type })); return dt; },
          choose: function (dt) { const input = document.querySelector('.rm-dropzone input[type=file]'); input.files = dt.files; input.dispatchEvent(new Event('change', { bubbles: true })); },
          dropOn: function (id, dt) { const target = id ? this.btn(id) : document.querySelector('.rm-viewport'); const e = new DragEvent('drop', { bubbles: true, cancelable: true, dataTransfer: dt }); target.dispatchEvent(e); return e.defaultPrevented; },
          overNode: function (id, dt) { const e = new DragEvent('dragover', { bubbles: true, cancelable: true, dataTransfer: dt }); this.btn(id).dispatchEvent(e); return e.defaultPrevented; }
        });
        return 'installed';
        """)
        _ = js("__t.withPicture('n2', { image: 'data:image/png;base64,\(tinyPNG)', icon: '🔥' }); return 'ok';")
        _ = until("!__t.q('.rm-node-wrap[data-id=n2] .rm-thumb').hidden", 5)
        check(bool("!__t.q('.rm-node-wrap[data-id=n2] .rm-thumb').hidden"), "a node with a picture shows a thumbnail on its card")
        check(bool("(function(){ const lead = __t.q('.rm-node-wrap[data-id=n2] .rm-lead'); return !lead.hidden && lead.contains(__t.q('.rm-node-wrap[data-id=n2] .rm-glyph')) && lead.contains(__t.q('.rm-node-wrap[data-id=n2] .rm-thumb')) && !__t.q('.rm-node-wrap[data-id=n2] .rm-glyph').hidden; })()"), "…beside its icon, which stays")
        check(bool("(function(){ const w = __t.q('.rm-node-wrap[data-id=n2] .rm-thumb').getBoundingClientRect(); return w.width >= 24 && w.width <= 40 && w.height >= 24 && w.height <= 40; })()"), "…small enough to sit before the title")
        check(bool("__t.q('.rm-node-wrap[data-id=n3] .rm-thumb').hidden && __t.q('.rm-node-wrap[data-id=n3] .rm-lead').hidden"), "a node without a picture shows none and keeps no gap")
        check(eval("__t.btn('n2').getAttribute('aria-label')").contains("With a picture."), "…and the picture is announced")
        _ = js("__t.select('n2'); return 'ok';")
        check(bool("!__t.q('.rm-picture-thumb').hidden && !__t.q('[data-act=image-clear]').hidden"), "the panel shows the picture of the selected node and a cross")
        newMark()
        _ = js("__t.q('[data-act=image-clear]').click(); return 'ok';")
        expect("the cross removes the picture with one update", ["action": "update", "id": "n2", "image": ""], doc: tabM)
        deliver()
        _ = js("__t.select('n3'); return 'ok';")
        check(bool("__t.q('.rm-picture-thumb').hidden && __t.q('[data-act=image-clear]').hidden") && eval("__t.q('[data-act=image] span').textContent") == "None", "a node without a picture says None and has no cross")
    }

    func checkPictureDialogRefusals() {
        // The dialog: choose, paste, drop; refusals stay in the dialog.
        _ = js("__t.menu('n3'); __t.act('image'); return 'ok';")
        check(visible(".rm-dialog") && eval("__t.q('.rm-dialog h2').textContent") == "Picture for “Compiler”" && number("document.querySelectorAll('.rm-dropzone').length") == 1, "Image… in the node menu opens the picture dialog")
        check(number("document.querySelectorAll('.rm-dialog-actions button').length") == 1, "…with no Remove button while the node has no picture")
        newMark()
        _ = js("__t.choose(__t.file('notes.txt', 'text/plain', [104, 105])); return 'ok';")
        check(visible(".rm-dialog") && eval("__t.q('.rm-dialog .rm-error').textContent") == "Use a PNG, JPEG, GIF or WebP picture.", "a file of another kind is refused in the dialog")
        _ = js("const big = new File([new Uint8Array(6000001)], 'big.png', { type: 'image/png' }); const dt = new DataTransfer(); dt.items.add(big); __t.choose(dt); return 'ok';")
        check(visible(".rm-dialog") && eval("__t.q('.rm-dialog .rm-error').textContent") == "The picture is larger than 6 MB.", "a picture over 6 MB is refused in the dialog")
        pngBytes = [137, 80, 78, 71, 13, 10, 26, 10, 1, 2, 3, 4]
        pngBase64 = Data(pngBytes).base64EncodedString()
        expectNone("nothing was sent for the refused files", action: "attachImage", wait: 0.2)
        _ = js("__t.choose(__t.file('shot.png', 'image/png', [137, 80, 78, 71, 13, 10, 26, 10, 1, 2, 3, 4])); return 'ok';")
        expect("a chosen picture is sent whole, with its name, for this node", ["action": "attachImage", "id": "n3", "name": "shot.png", "data": pngBase64], doc: tabM)
        check(!visible(".rm-dialog"), "…and the dialog closes")
    }

    func checkPictureDialogSending() {
        newMark()
        _ = js("__t.menu('n3'); __t.act('image'); const dt = __t.file('pasted.png', 'image/png', [137, 80, 78, 71, 13, 10, 26, 10, 1, 2, 3, 4]); __t.q('.rm-dialog').dispatchEvent(new ClipboardEvent('paste', { bubbles: true, cancelable: true, clipboardData: dt })); return 'ok';")
        expect("a pasted picture is sent the same way", ["action": "attachImage", "id": "n3", "name": "pasted.png", "data": pngBase64], doc: tabM)
        newMark()
        _ = js("__t.menu('n3'); __t.act('image'); const z = __t.q('.rm-dropzone'); const dt = __t.file('dropped.png', 'image/png', [137, 80, 78, 71, 13, 10, 26, 10, 1, 2, 3, 4]); z.dispatchEvent(new DragEvent('drop', { bubbles: true, cancelable: true, dataTransfer: dt })); return 'ok';")
        expect("a picture dropped in the dialog is sent too", ["action": "attachImage", "id": "n3", "name": "dropped.png", "data": pngBase64], doc: tabM)
    }

    func checkPictureDroppedOnNode() {
        // Dropped on a node of the canvas.
        newMark()
        check(bool("__t.overNode('n4', __t.file('x.png', 'image/png', [1]))") && bool("__t.wrap('n4').classList.contains('picture-drop')"), "a file dragged over a node marks it as the target")
        check(bool("__t.dropOn('n4', __t.file('canvas.png', 'image/png', [137, 80, 78, 71, 13, 10, 26, 10, 1, 2, 3, 4]))"), "…and the drop is taken (the page does not navigate to the file)")
        expect("a picture dropped on a node is sent for that node", ["action": "attachImage", "id": "n4", "name": "canvas.png", "data": pngBase64], doc: tabM)
        check(!bool("__t.wrap('n4').classList.contains('picture-drop')"), "the mark is gone after the drop")
        newMark()
        _ = js("__t.dropOn('', __t.file('empty.png', 'image/png', [1, 2])); return 'ok';")
        expectNone("a drop on the empty canvas is left alone", action: "attachImage", wait: 0.3)
        _ = js("__t.dropOn('n4', __t.file('doc.txt', 'text/plain', [1, 2])); return 'ok';")
        expectNone("a file of another kind dropped on a node sends nothing", action: "attachImage", wait: 0.3)
        check(visible(".rm-toast") && eval("__t.q('.rm-toast').textContent") == "Use a PNG, JPEG, GIF or WebP picture.", "…and a toast says why")
    }

    func checkPictureRemoval() {
        // A node that has a picture: the dialog previews it and offers Remove.
        _ = js("__t.withPicture('n3', { image: 'data:image/png;base64,\(tinyPNG)' }); __t.menu('n3'); __t.act('image'); return 'ok';")
        _ = until("!__t.q('.rm-picture-preview').hidden", 5)
        check(bool("!__t.q('.rm-picture-preview').hidden") && number("document.querySelectorAll('.rm-dialog-actions button').length") == 2, "the dialog previews the current picture and offers Remove picture")
        newMark()
        _ = js("__t.dialogButton('Remove picture'); return 'ok';")
        expect("Remove picture sends the same update as the cross", ["action": "update", "id": "n3", "image": ""], doc: tabM)
        deliver()
        check(number("document.querySelectorAll('.rm-thumb:not([hidden])').length") == 0, "a snapshot without pictures leaves no thumbnail")
    }

    func checkOtherContentLeavesMap() {
        _ = js("window.setStructuredContent('{\"a\": 1}', 'json'); return 'ok';")
        check(!visible("#research-map-container"), "structured content leaves the map")
        check(loadDocument(tabM, mapText) == "ok" && visible("#research-map-container"), "the map comes back with its document")
        _ = js("window.leaveResearchMap(); return 'ok';")
        check(!visible("#research-map-container"), "window.leaveResearchMap hides the map")
    }

    func checkSecondMap() {
        // A second map keeps its own view state.
        let firstBefore = js("return localStorage.getItem('mvMap:2026-11-04-builds') || '';")
        let secondText = mapText.replacingOccurrences(of: "2026-11-04-builds", with: "2026-11-05-other")
        check(loadDocument(tabN, secondText) == "ok" && visible("#research-map-container"), "a second map document loads")
        check(number("document.querySelectorAll('.rm-node').length") == 0, "…and starts empty, not with the first map's nodes")
        deliver("{ id: '2026-11-05-other', title: 'Other map', question: 'Other?' }")
        check(eval("__t.q('.rm-heading strong').textContent") == "Other map" && eval("__t.q('.rm-zoom').textContent") == "100%", "…with its own title and a fresh view")
        _ = js("__t.q('[data-act=zoom-in]').click(); return 'ok';")
        _ = until("(JSON.parse(localStorage.getItem('mvMap:2026-11-05-other') || '{}').scale) === 1.2", 5)
        let keys = js("return Object.keys(localStorage).filter(function (k) { return k.indexOf('mvMap:') === 0; }).sort().join();")
        check(keys == "mvMap:2026-11-04-builds,mvMap:2026-11-05-other", "each map keeps its own view under its own key", keys)
        let secondStored = json("return JSON.stringify(JSON.parse(localStorage.getItem('mvMap:2026-11-05-other') || '{}'));")
        let firstAfter = js("return localStorage.getItem('mvMap:2026-11-04-builds') || '';")
        check((secondStored["scale"] as? Double) == 1.2 && !firstBefore.isEmpty && firstBefore == firstAfter, "…and zooming the second map did not touch the first", "\(firstBefore) | \(firstAfter) | \(secondStored)")
    }

    func checkNoPageErrors() {
        // ---- no errors anywhere -----------------------------------------------------------------------------------------------------------------------------
        spin(0.1)
        let errors = js("return JSON.stringify(window.__errors.slice(\(baselineErrors)));")
        check(errors == "[]", "no error or unhandledrejection event in the page since the test began", errors)
        let reported = Array(bridge.messages.filter { $0.type == "jsError" }.dropFirst(baselineReports))
        check(reported.isEmpty, "the page reported no jsError to Swift since the test began", reported.map { String(describing: $0.payload["message"] ?? "") }.joined(separator: " | "))
    }
}
