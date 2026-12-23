import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

extension ResearchMapWebHarness {
    func checkShapesAndSizes() {
        checkShapeContract()
        checkShapePanel()
        checkSizePresets()
        checkSizeFields()
        checkShapeCards()
        checkShapeLook()
        checkShapeSizes()
        checkInscribedTitles()
        checkShapeOverlapAndButtons()
        checkResizeHandles()
    }

    func checkShapeContract() {
        let swiftShapes: [String] = {
            guard let start = swiftSource.range(of: "static let shapes: [(id: String, name: String)] = ["), let end = swiftSource.range(of: "]", range: start.upperBound..<swiftSource.endIndex) else { return [] }
            return swiftSource[start.upperBound..<end.lowerBound].components(separatedBy: "(\"").dropFirst().map { String($0.prefix(while: { $0 != "\"" })) }
        }()
        let pageShapes = (try? JSONSerialization.jsonObject(with: Data(eval("JSON.stringify(window.MVResearchMap.shapeIDs())").utf8)) as? [String]) ?? []
        check(swiftShapes.count == 5 && pageShapes == swiftShapes, "the page draws exactly the shapes Swift accepts, in the same order", "swift \(swiftShapes) page \(pageShapes)")
        check(swiftSource.contains("widthRange = 60...800") && swiftSource.contains("heightRange = 28...600") && eval("JSON.stringify(window.MVResearchMap.sizeLimits())") == "{\"width\":[60,800],\"height\":[28,600]}", "the page's default limits equal Swift's")
        deliver("{ sizeLimits: { width: [50, 700], height: [20, 500] } }")
        check(eval("JSON.stringify(window.MVResearchMap.sizeLimits())") == "{\"width\":[50,700],\"height\":[20,500]}", "the limits of the snapshot replace the page's defaults")
        deliver()
        check(eval("JSON.stringify(window.MVResearchMap.sizeLimits())") == "{\"width\":[60,800],\"height\":[28,600]}", "…and the next snapshot restores them")
    }

    func checkShapePanel() {
        // The panel: five shapes, Auto/S/M/L, Width and Height.
        _ = js("__t.select('n3'); return 'ok';")
        check(eval("__t.qa('.rm-seg [data-shape]').map(function (b) { return b.getAttribute('data-shape'); }).join()") == "rounded,rectangle,pill,ellipse,diamond", "the panel offers the five shapes in order")
        check(eval("__t.qa('.rm-seg [data-shape][aria-pressed=true]').map(function (b) { return b.getAttribute('data-shape'); }).join()") == "rounded" && bool("__t.qa('.rm-seg [data-shape]').every(function (b) { return !!b.querySelector('svg path') && b.title && b.getAttribute('aria-label'); })"), "a plain node shows Rounded as its shape; every shape button has a drawing and a name")
        check(bool("__t.q('[data-size=auto]').getAttribute('aria-pressed') === 'true' && __t.q('[data-dim=width]').value === '' && __t.q('[data-dim=height]').value === '' && __t.q('[data-dim=width]').placeholder === 'Auto'"), "a plain node shows Auto with empty Width and Height fields")
        newMark()
        _ = js("__t.q('[data-shape=ellipse]').click(); return 'ok';")
        expect("choosing a shape sends update with its id", ["action": "update", "id": "n3", "shape": "ellipse"], doc: tabM)
        newMark()
        _ = js("__t.q('[data-shape=rounded]').click(); return 'ok';")
        expect("choosing the rounded rectangle sends an empty shape (the default is never stored)", ["action": "update", "id": "n3", "shape": ""], doc: tabM)
    }

    func checkSizePresets() {
        for (preset, w, h) in [("s", 140, 44), ("m", 220, 64), ("l", 320, 96)] {
            newMark()
            _ = js("__t.q('[data-size=\(preset)]').click(); return 'ok';")
            expect("the \(preset.uppercased()) preset sends its width and height", ["action": "update", "id": "n3", "width": w, "height": h], doc: tabM)
        }
        newMark()
        _ = js("__t.q('[data-size=auto]').click(); return 'ok';")
        expect("Auto clears the width and the height (null)", ["action": "update", "id": "n3", "width": NSNull(), "height": NSNull()], doc: tabM)
        newMark()
        _ = js("__t.type(__t.q('[data-dim=width]'), '300'); __t.q('[data-dim=width]').dispatchEvent(new Event('change', { bubbles: true })); return 'ok';")
        expect("typing a width sends only the width", ["action": "update", "id": "n3", "width": 300], doc: tabM)
        newMark()
        _ = js("__t.type(__t.q('[data-dim=height]'), '90'); __t.q('[data-dim=height]').dispatchEvent(new Event('change', { bubbles: true })); return 'ok';")
        expect("typing a height sends only the height", ["action": "update", "id": "n3", "height": 90], doc: tabM)
        for (field, value) in [("width", "59"), ("width", "801"), ("width", "0"), ("height", "27"), ("height", "601")] {
            newMark()
            _ = js("__t.type(__t.q('[data-dim=\(field)]'), '\(value)'); __t.q('[data-dim=\(field)]').dispatchEvent(new Event('change', { bubbles: true })); return 'ok';")
            expectNone("a \(field) of \(value) is not sent", action: "update", wait: 0.3)
        }
        check(visible(".rm-toast") && eval("__t.q('.rm-toast').textContent") == "A height is between 28 and 600." && eval("__t.q('[data-dim=height]').value") == "", "…the person is told the limits, and the field shows the stored value again")
    }

    func checkSizeFields() {
        deliver("{ nodes: __t.look({ n3: { width: 300 } }).nodes }")
        newMark()
        _ = js("__t.type(__t.q('[data-dim=width]'), ''); __t.q('[data-dim=width]').dispatchEvent(new Event('change', { bubbles: true })); return 'ok';")
        expect("emptying the width field makes the width automatic (null)", ["action": "update", "id": "n3", "width": NSNull()], doc: tabM)
        _ = js("document.activeElement.blur(); return 'ok';")
        deliver("{ nodes: __t.look({ n3: { width: 140, height: 44 }, n4: { width: 220, height: 64 } }).nodes }")
        check(bool("__t.q('[data-size=s]').getAttribute('aria-pressed') === 'true' && __t.q('[data-size=auto]').getAttribute('aria-pressed') === 'false' && __t.q('[data-dim=width]').value === '140' && __t.q('[data-dim=height]').value === '44'"), "a node that has a preset's size shows that preset and the numbers")
        _ = js("__t.select('n4'); return 'ok';")
        check(bool("__t.q('[data-size=m]').getAttribute('aria-pressed') === 'true'"), "…and another node shows its own")
        deliver()
    }

    func checkShapeCards() {
        // What the cards look like.
        longEllipse = "Whole module optimisation of everything in the project"
        longDiamond = "Incremental builds with a rather long name"
        deliver("{ nodes: __t.look({ n2: { shape: 'diamond' }, n3: { shape: 'ellipse', width: 260 }, n4: { shape: 'pill' }, n5: { shape: 'rectangle', height: 120 }, n6: { width: 300 }, n7: { height: 90 }, n9: { shape: 'ellipse', title: '\(longEllipse)' }, n8: { shape: 'diamond', title: '\(longDiamond)' }, n10: { width: 100, height: 28, title: 'A title that needs several lines' } }).nodes }")
        check(eval("['n1','n2','n3','n4','n5','n6','n7','n8','n9','n10','n11','n12'].map(function (id) { return __t.wrap(id).className.split(' ').filter(function (c) { return c.indexOf('shape-') === 0; }).join('') || '-'; }).join()") == "-,shape-diamond,shape-ellipse,shape-pill,shape-rectangle,-,-,shape-diamond,shape-ellipse,-,-,-", "each node's wrap names its shape; a rounded rectangle has no shape class")
    }

    func checkShapeLook() {
        let shapeLook = checkShapeCorners()
        checkShapeStrokes(shapeLook)
    }

    private func checkShapeCorners() -> [String: Any] {
        let shapeLook = json("""
        const radius = function (id) { return getComputedStyle(__t.btn(id)).borderTopLeftRadius; };
        const dia = __t.btn('n2');
        return JSON.stringify({ ellipse: radius('n3'), pill: radius('n4'), rect: radius('n5'), rounded: radius('n11'),
          polygon: !!dia.querySelector('.rm-shape polygon'), diaBg: getComputedStyle(dia).backgroundColor, diaBorder: getComputedStyle(dia).borderTopWidth, diaShadow: getComputedStyle(dia).boxShadow,
          stroke: getComputedStyle(dia.querySelector('polygon')).stroke, fill: getComputedStyle(dia.querySelector('polygon')).fill, rectBorder: getComputedStyle(__t.btn('n5')).borderLeftWidth, ellBorder: getComputedStyle(__t.btn('n3')).borderTopWidth, ellColour: getComputedStyle(__t.btn('n3')).borderTopColor,
          noSvg: !__t.btn('n3').querySelector('.rm-shape') });
        """)
        check((shapeLook["ellipse"] as? String) == "50%" && ((shapeLook["pill"] as? String) ?? "").hasPrefix("999") && (shapeLook["rect"] as? String) == "0px" && (shapeLook["rounded"] as? String) == "6px", "ellipse, pill, rectangle and rounded have their corners", "\(shapeLook)")
        check((shapeLook["polygon"] as? Bool) == true && (shapeLook["diaBg"] as? String) == "rgba(0, 0, 0, 0)" && (shapeLook["diaBorder"] as? String) == "0px" && (shapeLook["noSvg"] as? Bool) == true, "a diamond is an SVG polygon on a transparent card; no other shape has one", "\(shapeLook)")
        return shapeLook
    }

    private func checkShapeStrokes(_ shapeLook: [String: Any]) {
        check((shapeLook["stroke"] as? String) == "rgb(86, 156, 214)" && (shapeLook["fill"] as? String) == "rgb(37, 37, 38)" && (shapeLook["rectBorder"] as? String) == "3px" && ["1px", "1.5px"].contains((shapeLook["ellBorder"] as? String) ?? "") && (shapeLook["ellColour"] as? String) == "rgb(78, 201, 176)", "the diamond is outlined in its branch colour on the card colour; the rectangle keeps the 3px branch stripe; the ellipse is outlined in its branch colour", "\(shapeLook)")
    }

    func checkShapeSizes() {
        check(bool("__t.box('n3').w === 260") && bool("__t.box('n6').w === 300") && bool("__t.box('n5').h === 120") && bool("__t.box('n7').h === 90"), "a given width is exact and a given height is the height of a short title's card", eval("JSON.stringify(['n3','n6','n5','n7'].map(function (id) { return __t.box(id); }))"))
        check(bool("(function () { const b = __t.btn('n10'), body = b.querySelector('.rm-body'); return __t.box('n10').w === 100 && __t.box('n10').h > 28 && body.getBoundingClientRect().height <= b.clientHeight + 1 && b.scrollHeight <= b.clientHeight + 1; })()"), "a height below the title's is a floor: the card grows and nothing is cut", eval("JSON.stringify(__t.box('n10'))"))
    }

    func checkInscribedTitles() {
        let inscribed = json("""
        const inside = function (id, kind) {
          const b = __t.btn(id).getBoundingClientRect(), t = __t.btn(id).querySelector('.rm-body').getBoundingClientRect();
          const a = b.width / 2, c = b.height / 2, cx = b.left + a, cy = b.top + c;
          return [[t.left, t.top], [t.right, t.top], [t.left, t.bottom], [t.right, t.bottom]].map(function (p) {
            const dx = Math.abs(p[0] - cx) / a, dy = Math.abs(p[1] - cy) / c;
            return kind === 'ellipse' ? dx * dx + dy * dy : dx + dy;
          }).reduce(function (m, v) { return Math.max(m, v); }, 0);
        };
        return JSON.stringify({ ellipse: inside('n9', 'ellipse'), diamond: inside('n8', 'diamond'), shortEllipse: inside('n3', 'ellipse'), shortDiamond: inside('n2', 'diamond') });
        """)
        check(((inscribed["ellipse"] as? Double) ?? 9) <= 1.03 && ((inscribed["diamond"] as? Double) ?? 9) <= 1.03 && ((inscribed["shortEllipse"] as? Double) ?? 9) <= 1.03 && ((inscribed["shortDiamond"] as? Double) ?? 9) <= 1.03, "in an ellipse and a diamond the whole title lies inside the outline", "\(inscribed)")
        check(bool("__t.box('n9').h > 60 && __t.box('n8').h > 90"), "a long title makes a bigger ellipse and diamond (it wraps, it is not squeezed)", eval("JSON.stringify([__t.box('n9'), __t.box('n8')])"))
    }

    func checkShapeOverlapAndButtons() {
        let overlaps = json("""
        const ids = Array.from(document.querySelectorAll('.rm-node-wrap')).filter(function (w) { return !w.hidden; }).map(function (w) { return w.getAttribute('data-id'); });
        const boxes = ids.map(function (id) { return Object.assign({ id: id }, __t.box(id)); });
        const bad = [];
        for (let i = 0; i < boxes.length; i++) for (let j = i + 1; j < boxes.length; j++) {
          const a = boxes[i], b = boxes[j];
          if (a.l < b.r - 0.5 && b.l < a.r - 0.5 && a.t < b.b - 0.5 && b.t < a.b - 0.5) bad.push(a.id + '/' + b.id);
        }
        return JSON.stringify({ count: ids.length, bad: bad });
        """)
        check((overlaps["count"] as? Int) == 12 && ((overlaps["bad"] as? [String]) ?? ["?"]).isEmpty, "with ellipses, diamonds, pills and sized cards among them no two nodes overlap", "\(overlaps)")
        let tri = json("""
        const near = function (id, kind) {
          const b = __t.btn(id).getBoundingClientRect(), t = __t.q('.rm-node-wrap[data-id="' + id + '"] .rm-tri').getBoundingClientRect();
          const a = b.width / 2, c = b.height / 2, dx = Math.abs(t.left + t.width / 2 - (b.left + a)) / a, dy = Math.abs(t.top + t.height / 2 - (b.top + c)) / c;
          return kind === 'ellipse' ? dx * dx + dy * dy : (kind === 'diamond' ? dx + dy : 0);
        };
        return JSON.stringify({ ellipse: near('n3', 'ellipse'), diamond: near('n2', 'diamond') });
        """)
        check(((tri["ellipse"] as? Double) ?? 9) <= 1.05 && ((tri["diamond"] as? Double) ?? 9) <= 1.05, "the ⋯ button of an ellipse and of a diamond sits on the shape, not in the empty corner of its box", "\(tri)")
        check(bool("(function () { const f = __t.fold('n2').getBoundingClientRect(), b = __t.btn('n2').getBoundingClientRect(); return !__t.fold('n2').hidden && Math.abs((f.left + f.width / 2) - (b.left + b.width / 2)) < 2 && f.top < b.bottom + 1 && f.bottom > b.bottom - 1; })()"), "the fold toggle sits on the bottom corner of a diamond")
        _ = js("__t.menu('n3'); return 'ok';")
        check(visible(".rm-actions") && bool("__t.qa('.rm-actions [data-act]').length > 5"), "the node menu opens from an ellipse")
        _ = js("__t.menu('n3'); return 'ok';")
        check(!visible(".rm-actions"), "…and closes again")
    }

    func checkResizeHandles() {
        // Handles.
        _ = js("__t.select('n3'); return 'ok';")
        check(number("document.querySelectorAll('.rm-handle:not([hidden])').length") == 8 && bool("__t.qa('.rm-handle:not([hidden])').every(function (h) { return h.parentNode === __t.wrap('n3'); })"), "the selected node shows eight resize handles and no other node does")
        check(bool("['nw','n','ne','e','se','s','sw','w'].every(function (d) { return !!__t.handle('n3', d); })"), "…at the four corners and the four edges")
        _ = js("__t.select('n4'); return 'ok';")
        check(number("document.querySelectorAll('.rm-handle:not([hidden])').length") == 8 && bool("__t.qa('.rm-handle:not([hidden])').every(function (h) { return h.parentNode === __t.wrap('n4'); })"), "selecting another node moves the handles to it")
    }
}
