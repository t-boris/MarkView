import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

extension ResearchMapWebHarness {
    func checkOpeningAndSelection() {
        checkPlainDocument()
        checkMapDocumentOpens()
        checkSnapshotDrawsNodes()
        checkMenuButtonLook()
        checkDarkThemeLook()
        checkSelectionPanel()
        checkLightThemeLook()
        checkDescriptionResize()
        checkSourcesAndUnlink()
        checkEmptySelection()
    }

    func loadEditorTheme() {
        themeLibrary = ThemeLibrary.load(builtInFolder: ThemeCatalog.bundledFolder, userFolder: nil)
        _ = js(setThemeCall("classic-dark"))
        spin(10) { bool("!!window.MVResearchMap && !!window.MVResearchMapLayout && typeof window.mvResearchMapSet === 'function'") }
        spin(0.1)
        // The shipping page raises one "Script error." of its own while loading; only errors after this point count.
        baselineErrors = Int(js("return String(window.__errors.length);")) ?? 0
        baselineReports = bridge.messages.filter { $0.type == "jsError" }.count
        errorsSeen = bridge.messages.filter { $0.type == "testPageError" }.count
        errorProbe = { [bridge] in bridge.messages.filter { $0.type == "testPageError" }.count }
        print("info page errors before the test: \(baselineErrors) (already present without the research map scripts)")
    }

    func checkPageAPI() {
        let probe = json("""
        const t0 = performance.now();
        await new Promise(function (r) { setTimeout(r, 50); });
        return JSON.stringify({ visibility: document.visibilityState, width: innerWidth, height: innerHeight, timer: Math.round(performance.now() - t0),
          layout: !!window.MVResearchMapLayout, view: !!window.MVResearchMap, leave: typeof window.leaveResearchMap, set: typeof window.mvResearchMapSet });
        """)
        print("info page: \(probe)")
        check((probe["visibility"] as? String) == "visible", "the off-screen page runs with a visible rendering clock", "\(probe)")
        check((probe["layout"] as? Bool) == true && (probe["view"] as? Bool) == true && (probe["leave"] as? String) == "function" && (probe["set"] as? String) == "function",
              "the layout engine and the map view are loaded and expose the API", "\(probe)")
    }

    func checkPlainDocument() {
        // ---- a plain document first -----------------------------------------------------------------------------------------------
        check(loadDocument(tabP, "# Plain document\n\nnothing to see") == "ok", "a plain document loads")
        check(!visible("#research-map-container"), "a plain document does not show the map")
        check(visible("#preview-pane"), "a plain document shows the usual preview")
    }

    func checkMapDocumentOpens() {
        // ---- a research map document ------------------------------------------------------------------------------------------------
        newMark()
        check(loadDocument(tabM, mapText) == "ok", "a research map document loads")
        check(visible("#research-map-container"), "the map view is shown")
        check(eval("document.getElementById('status-mode').textContent") == "MAP", "the status bar names the mode", eval("document.getElementById('status-mode').textContent"))
        check(!visible("#preview-pane") && !visible("#editor-pane"), "the document text is hidden behind the map")
        check(!visible("#wysiwyg-toolbar"), "the formatting bar is hidden while the map is shown")
        expect("entering the map asks Swift for a snapshot, naming the document", ["action": "snapshot"], doc: tabM)
        check(bool("document.querySelectorAll('.rm-node').length === 0"), "no nodes before the snapshot arrives")
    }

    func checkSnapshotDrawsNodes() {
        deliver()
        let nodeCount = number("document.querySelectorAll('.rm-node').length")
        check(nodeCount == 12, "the snapshot draws all 12 nodes", "\(nodeCount)")
        check(number("document.querySelectorAll('.rm-node.root').length") == 1 && bool("__t.btn('n1').classList.contains('root')"), "exactly one root node, the first")
        check(number("document.querySelectorAll('.rm-node.branch').length") == 4, "the root's direct children are branch nodes")
        check(number("document.querySelectorAll('path[data-line=tree]').length") == 11, "11 hierarchy lines")
        check(number("document.querySelectorAll('path[data-line=link]').length") == 2 && bool("__t.q('path[data-line=link]').getAttribute('stroke-dasharray') !== null && getComputedStyle(__t.q('path[data-line=link]')).stroke === 'rgb(128, 128, 128)'"),
              "2 dashed logical connections in the application's secondary text colour")
        check(eval("__t.q('.rm-heading strong').textContent") == "Why do builds get slow?", "the toolbar shows the map title")
        check(eval("__t.q('.rm-zoom').textContent") == "100%", "the initial zoom is 100%")
        let rootBox = json("const r = __t.btn('n1').getBoundingClientRect(), v = __t.q('.rm-viewport').getBoundingClientRect(); return JSON.stringify({ dx: (r.left + r.width / 2) - (v.left + v.width / 2), dy: (r.top + r.height / 2) - (v.top + v.height / 2), w: v.width, h: v.height });")
        check(abs((rootBox["dx"] as? Double) ?? 999) < 3 && abs((rootBox["dy"] as? Double) ?? 999) < 3, "with no saved view the root sits at the centre of the canvas", "\(rootBox)")
        check(((rootBox["w"] as? Double) ?? 0) > 500, "the canvas has a real size in the hidden window", "\(rootBox)")
    }

    func checkMenuButtonLook() {
        // Node look: translucent menu button (an ellipsis, not a fold arrow) inside the node, in its top right corner.
        let triangle = json("""
        const n = __t.btn('n3').getBoundingClientRect(), t = __t.q('.rm-node-wrap[data-id="n3"] .rm-tri').getBoundingClientRect(), s = getComputedStyle(__t.q('.rm-node-wrap[data-id="n3"] .rm-tri'));
        return JSON.stringify({ inside: t.left >= n.left && t.right <= n.right + 0.5 && t.top >= n.top && t.bottom <= n.bottom, topRight: (n.right - t.right) < 14 && (t.top - n.top) < 14, opacity: parseFloat(s.opacity), text: __t.q('.rm-node-wrap[data-id="n3"] .rm-tri').textContent });
        """)
        check((triangle["inside"] as? Bool) == true && (triangle["topRight"] as? Bool) == true, "the menu triangle sits inside the node, in its top right corner", "\(triangle)")
        check(((triangle["opacity"] as? Double) ?? 1) < 0.8, "the menu button is translucent", "\(triangle)")
        check((triangle["text"] as? String) == "⋯", "the menu button is an ellipsis, so it cannot be mistaken for a fold toggle (BUG-092)", "\(triangle)")
    }

    func checkDarkThemeLook() {
        let looks = json("""
        const root = getComputedStyle(__t.btn('n1')), node = getComputedStyle(__t.btn('n3')), view = getComputedStyle(__t.q('.rm-viewport'));
        return JSON.stringify({ rootBg: root.backgroundColor, rootRadius: root.borderTopLeftRadius, nodeBorder: node.borderTopWidth, nodeRadius: node.borderTopLeftRadius, nodeBg: node.backgroundColor, viewBg: view.backgroundColor, dots: view.backgroundImage.indexOf('radial-gradient') >= 0, size: view.backgroundSize });
        """)
        check((looks["rootBg"] as? String) == "rgb(45, 45, 48)" && (looks["rootRadius"] as? String) == "8px", "dark theme: the root uses the application's --bg-tertiary (#2d2d30)", "\(looks)")
        check((looks["nodeBg"] as? String) == "rgb(37, 37, 38)" && (looks["nodeRadius"] as? String) == "6px" && (looks["nodeBorder"] as? String) == "1px", "dark theme: nodes use --bg-secondary (#252526), a 6px radius and a 1px border like the application's cards", "\(looks)")
        check((looks["viewBg"] as? String) == "rgb(30, 30, 30)" && (looks["dots"] as? Bool) == true && (looks["size"] as? String) == "24px 24px", "dark theme: the canvas is --bg-primary (#1e1e1e) with the application's dot grid (BUG-091)", "\(looks)")
        let noGlow = json("const n = getComputedStyle(__t.btn('n3')), r = getComputedStyle(__t.btn('n1')); return JSON.stringify({ node: n.boxShadow, root: r.boxShadow, accent: n.borderLeftColor });")
        check(!((noGlow["root"] as? String) ?? "").contains("rgb(62, 49, 120)") && !((noGlow["root"] as? String) ?? "").contains("0px 8px 0px"), "the prototype's 3D root shadow is gone", "\(noGlow)")
        check((noGlow["accent"] as? String) == "rgb(78, 201, 176)", "a branch node carries its branch accent (#4ec9b0, the application's teal) on its left edge", "\(noGlow)")
    }

    func checkSelectionPanel() {
        // Selection and the properties panel.
        check(bool("__t.btn('n1').getAttribute('aria-pressed') === 'true'"), "the root is selected first")
        check(eval("__t.q('.rm-title-input').value") == "Why do builds get slow?", "the panel shows the selected node's title")
        newMark()
        _ = js("__t.select('n2'); return 'ok';")
        check(bool("__t.btn('n2').getAttribute('aria-pressed') === 'true' && __t.btn('n1').getAttribute('aria-pressed') === 'false'"), "clicking a node selects it")
        check(eval("__t.q('.rm-title-input').value") == "Dependencies", "the panel follows the selection")
        check(number("document.querySelectorAll('.rm-tag').length") == 2 && eval("__t.qa('.rm-tag').map(function(t){return t.dataset.tag;}).join()") == "deps,build", "tags are listed")
        check(eval("__t.q('.rm-desc').value") == "Notes on the dependency graph.", "the description fills the textarea")
        check(number("document.querySelectorAll('.rm-ev-row').length") == 4, "four evidence rows")
        check(eval("__t.qa('.rm-ev-chip').map(function(c){return c.textContent;}).join('|')") == "Project fact|External fact|AI inference|Open assumption", "each finding shows its label chip")
        check(eval("__t.q('.rm-ev-row .rm-ev-text').textContent") == "Package.swift lists 14 targets.", "the finding's text is shown")
        check(number("document.querySelectorAll('.rm-ev-source').length") == 2, "only findings with a source show a source link")
        let chipColours = json("return JSON.stringify({ colours: __t.qa('.rm-ev-chip').map(function (c) { return getComputedStyle(c).backgroundColor; }) });")
        check(Set((chipColours["colours"] as? [String]) ?? []).count == 4, "the four labels have four different chip colours", "\(chipColours)")
    }

    func checkLightThemeLook() {
        // Light theme (prototype v9): the window theme Classic Light sets html[data-theme="light"] and the light tokens.
        _ = js(setThemeCall("classic-light"))
        let light = json("""
        const root = getComputedStyle(__t.btn('n1')), node = getComputedStyle(__t.btn('n3')), view = getComputedStyle(__t.q('.rm-viewport')), panel = getComputedStyle(__t.q('.rm-panel'));
        return JSON.stringify({ rootBg: root.backgroundColor, nodeBg: node.backgroundColor, nodeInk: node.color, nodeAccent: node.borderLeftColor, viewBg: view.backgroundColor, panelBg: panel.backgroundColor });
        """)
        check((light["rootBg"] as? String) == "rgb(232, 232, 232)" && (light["viewBg"] as? String) == "rgb(255, 255, 255)" && (light["panelBg"] as? String) == "rgb(243, 243, 243)", "light theme: root, canvas and panel use the application's light tokens", "\(light)")
        check((light["nodeBg"] as? String) == "rgb(243, 243, 243)" && (light["nodeAccent"] as? String) == "rgb(34, 134, 58)", "light theme: a branch node keeps the card fill and takes the darker branch accent", "\(light)")
        _ = js(setThemeCall("classic-dark"))
        let evidenceBelow = bool("__t.q('.rm-desc').getBoundingClientRect().bottom <= __t.q('.rm-ev-row').getBoundingClientRect().top + 1")
        check(evidenceBelow, "the evidence list sits under the description")
    }

    func checkDescriptionResize() {
        // BUG-096: the resize grip of the description field sets an inline height; the field has to follow it.
        let descSizes = json("""
        const d = __t.q('.rm-desc'), height = function () { return Math.round(d.getBoundingClientRect().height); };
        const natural = height();
        d.style.height = '360px'; const tall = height();
        const below = d.getBoundingClientRect().bottom <= __t.q('.rm-ev-row').getBoundingClientRect().top + 1;
        const panel = __t.q('.rm-panel'), scrolls = panel.scrollHeight > panel.clientHeight;
        d.style.height = '170px'; const short = height();
        d.style.height = '';
        return JSON.stringify({ natural: natural, tall: tall, short: short, below: below, scrolls: scrolls });
        """)
        check((descSizes["tall"] as? Int) == 360 && (descSizes["short"] as? Int) == 170, "the description field follows the height its resize grip sets", "\(descSizes)")
        check((descSizes["below"] as? Bool) == true && (descSizes["scrolls"] as? Bool) == true, "a tall description pushes the evidence down and the panel scrolls", "\(descSizes)")
        check(number("document.querySelectorAll('.rm-conn-row').length") == 1 && eval("__t.q('.rm-conn-row .rm-conn-name').textContent").contains("Caching"), "the node's logical connection is listed")
    }

    func checkSourcesAndUnlink() {
        _ = js("__t.q('.rm-ev-source[data-source=\"Package.swift:12\"]').click(); return 'ok';")
        expect("a path source sends open with the text as written", ["action": "open", "source": "Package.swift:12"], doc: tabM)
        newMark()
        _ = js("__t.q('.rm-ev-source[data-source=\"https://swift.org/package-manager\"]').click(); return 'ok';")
        expect("a URL source sends open", ["action": "open", "source": "https://swift.org/package-manager"], doc: tabM)
        newMark()
        _ = js("__t.q('.rm-conn-row .rm-x').click(); return 'ok';")
        expect("the × on a connection sends unlink with the pair", ["action": "unlink", "from": "n2", "to": "n5"], doc: tabM)
    }

    func checkEmptySelection() {
        // An empty selection.
        newMark()
        _ = js("__t.panning(0, 0); return 'ok';")
        check(bool("__t.btn('n2').getAttribute('aria-pressed') === 'false'") && eval("__t.q('.rm-empty').textContent") == "Select a node on the map" && !visible(".rm-panel-body"),
              "clicking the background clears the selection: the panel says to select a node")
        _ = js("__t.select('n2'); return 'ok';")
    }
}
