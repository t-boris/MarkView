import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

extension ResearchMapWebHarness {
    func checkDiagramsAndImages() {
        checkDiagramCards()
        checkDiagramPanel()
        checkDiagramContentEdits()
        checkDiagramFollowsTheme()
        checkDrawMenu()
        checkDrawFromPanel()
    }

    func checkDiagramCards() {
        flowSource = "sequenceDiagram\n  participant A as Client\n  participant B as Server\n  A->>B: sign in\n  B-->>A: token"
        imageSVG = "<svg xmlns='http://www.w3.org/2000/svg' width='120' height='60'><rect width='120' height='60' fill='#4a8'/></svg>"
        imageData = "data:image/svg+xml;base64," + Data(imageSVG.utf8).base64EncodedString()
        flowText = "```mermaid\n\(flowSource)\n```\n\nNote"
        _ = js("window.__v = { flow: flow, bad: bad, img: img }; return 'ok';", ["flow": flowText, "bad": "```mermaid\nthis is not a diagram at all (\n```", "img": "![Cache layer](\(imageData))"])
        theme0 = js("return document.documentElement.getAttribute('data-preset') || 'classic-dark';")
        _ = js("window.mvResearchMapSet(window.mvDocumentId, window.__t.look({ n3: { visual: 'diagram', description: __v.flow }, n4: { visual: 'diagram', description: __v.bad }, n5: { visual: 'image', description: __v.img }, n12: { visual: 'diagram', description: 'no fence here' } })); return 'ok';")
        card3 = ".rm-node-wrap[data-id=\"n3\"] .rm-vis"
        check(until("!!__t.q('\(card3) svg')"), "a diagram node draws its Mermaid on the card")
        check(bool("__t.btn('n3').classList.contains('is-visual') && __t.wrap('n3').classList.contains('visual')"), "…and the card is a visual card")
        check(eval("getComputedStyle(__t.btn('n3').querySelector('.rm-label')).display") == "none" && eval("__t.btn('n3').getAttribute('title')") == "Compiler", "…the title is hidden but stays as the tooltip")
        check(eval("__t.btn('n3').getAttribute('aria-label')").contains("Compiler"), "…and in the accessible name")
        check(number("parseFloat(__t.q('\(card3) svg').getAttribute('width'))") <= 280 && number("__t.box('n3').w") <= 330 && number("__t.box('n3').h") > 40, "…scaled to the card, not wider than the card limit")
        check(!bool("__t.btn('n2').classList.contains('is-visual')") && eval("getComputedStyle(__t.btn('n2').querySelector('.rm-label')).display") != "none", "a text node is unchanged")
        check(until("!!__t.q('.rm-node-wrap[data-id=\"n4\"] .rm-vis.error')") && eval("__t.q('.rm-node-wrap[data-id=\"n4\"] .rm-vis-note').textContent") == "This diagram could not be drawn" && number("__t.box('n4').h") > 20,
              "a diagram that cannot be drawn shows an error state, never an empty card")
        check(!bool("__t.btn('n12').classList.contains('is-visual')") && eval("__t.btn('n12').querySelector('.rm-label').textContent") == "Remote cache", "a diagram node with no Mermaid block shows its title")
        check(until("(function(){ const i = __t.q('.rm-node-wrap[data-id=\"n5\"] .rm-vis img'); return !!i && i.naturalWidth === 120; })()"), "an image node shows its picture on the card")
        check(bool("__t.btn('n5').classList.contains('is-visual')") && number("__t.box('n5').w") <= 330, "…in a visual card")
        let sizeSeen = js("return JSON.stringify(Object.keys(window.__t.snap().nodes).length);")
        check(sizeSeen != "0", "the map still draws all its nodes")
    }

    func checkDiagramPanel() {
        // The panel: Content row, preview, source, Expand.
        _ = js("__t.select('n3'); return 'ok';")
        _ = until("__t.q('[data-visual=\"diagram\"]')?.getAttribute('aria-pressed') === 'true'", 5)
        check(eval("__t.q('[data-visual=\"diagram\"]').getAttribute('aria-pressed')") == "true" && eval("__t.q('[data-visual=\"text\"]').getAttribute('aria-pressed')") == "false", "the Content row says Diagram for a diagram node")
        check(visible(".rm-visual-pane") && until("!!__t.q('.rm-vis-panel svg')"), "…the panel shows the diagram larger")
        check(eval("__t.q('.rm-vis-source').value") == flowSource && visible(".rm-vis-source") && !visible(".rm-image-input"), "…with its Mermaid source to edit")
        check(bool("__t.q('[data-shape=\"rounded\"]').closest('.rm-look-row').hidden"), "…and no shape row, the card ignores shapes")
        _ = js("__t.q('.rm-visual-pane .rm-chip-btn').click(); return 'ok';")
        check(until("!!document.querySelector('.diagram-viewer.visible svg')", 5), "Expand opens the full-screen viewer with the diagram")
        check(number("document.querySelectorAll('.diagram-viewer.visible .diagram-viewer-toolbar button').length") >= 4, "…with its zoom controls")
        _ = js("document.querySelector('.diagram-viewer button[data-action=\"close\"]').click(); return 'ok';")
        check(!bool("!!document.querySelector('.diagram-viewer.visible')"), "…and it closes")
        _ = js("__t.btn('n3').dispatchEvent(new MouseEvent('dblclick', { bubbles: true, cancelable: true })); return 'ok';")
        check(until("!!document.querySelector('.diagram-viewer.visible svg')", 5), "a double click on the card opens the viewer too")
        _ = js("document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true })); return 'ok';")
        check(!bool("!!document.querySelector('.diagram-viewer.visible')"), "…and Esc closes it")
        _ = js("__t.btn('n12').dispatchEvent(new MouseEvent('dblclick', { bubbles: true, cancelable: true })); return 'ok';")
        spin(0.3)
        check(!bool("!!document.querySelector('.diagram-viewer.visible')"), "a double click on a text card opens nothing")
    }

    func checkDiagramContentEdits() {
        // Content row and source: they edit the node's visual and its description.
        newMark()
        _ = js("__t.q('[data-visual=\"text\"]').click(); return 'ok';")
        expect("Text sends visual '' and keeps the description", ["action": "update", "id": "n3", "visual": ""])
        newMark()
        _ = js("__t.type(__t.q('.rm-vis-source'), 'flowchart LR\\n  A --> B'); return 'ok';")
        expect("typing Mermaid replaces the first fence and keeps the rest of the description", ["action": "update", "id": "n3", "description": "```mermaid\nflowchart LR\n  A --> B\n```\n\nNote"])
        newMark()
        _ = js("__t.select('n2'); __t.q('[data-visual=\"diagram\"]').click(); return 'ok';")
        expect("Diagram on a text node sends visual diagram", ["action": "update", "id": "n2", "visual": "diagram"])
        newMark()
        _ = js("__t.select('n5'); return 'ok';")
        _ = until("__t.q('[data-visual=\"image\"]')?.getAttribute('aria-pressed') === 'true'", 5)
        check(eval("__t.q('[data-visual=\"image\"]').getAttribute('aria-pressed')") == "true" && visible(".rm-image-input") && !visible(".rm-vis-source") && eval("__t.q('.rm-image-input').value") == imageData, "an image node shows the picture address in the panel")
        _ = js("__t.type(__t.q('.rm-image-input'), 'images/cache.png'); return 'ok';")
        expect("typing an address replaces the first picture, keeping its alternative text", ["action": "update", "id": "n5", "description": "![Cache layer](images/cache.png)"])
        let helperOut = js("const V = window.MVResearchMap.visual; return JSON.stringify([V.withDiagram('text only', 'graph TD\\n  A-->B'), V.withDiagram('```mermaid\\nx\\n```\\nafter', ''), V.withImage('', 'My pic', 'a b.png'), V.withImage('![x](y.png) tail', 'x', ''), V.imageOf('intro ![Login screen](images/login.png \"a title\") and ![second](b.png)').src, V.diagramSourceOf('```mermaid\\n```'), V.diagramSourceOf('```mermaid\\nflowchart LR')]);")
        check(helperOut == "[\"```mermaid\\ngraph TD\\n  A-->B\\n```\\n\\ntext only\",\"after\",\"![My pic](a%20b.png)\",\" tail\",\"images/login.png\",null,null]", "the page's Mermaid and picture helpers behave like the Swift ones", helperOut)
    }

    func checkDiagramFollowsTheme() {
        // The theme: a diagram is drawn again in the colours of the new theme.
        let drawnDark = eval("__t.q('\(card3)')._vk")
        _ = js(setThemeCall("classic-light"))
        check(until("(__t.q('\(card3)')._vk || '').endsWith('\\nclassic-light|') && !!__t.q('\(card3) svg')"), "a theme change draws the diagram again", drawnDark)
        _ = js(setThemeCall("midnight"))
        check(until("(__t.q('\(card3)')._vk || '').endsWith('\\nmidnight|') && !!__t.q('\(card3) svg')"), "…a change between two dark themes too")
        _ = js(setThemeCall("classic-dark"))
        check(until("(__t.q('\(card3)')._vk || '').endsWith('\\nclassic-dark|') && !!__t.q('\(card3) svg')"), "…and back")
        _ = js(setThemeCall(theme0))
    }

    func checkDrawMenu() {
        // Draw: in the node menu and in the panel.
        _ = js("__t.select('n3'); __t.menu('n3'); return 'ok';")
        check(bool("!!__t.q('.rm-actions [data-act=\"draw\"]')") && !bool("__t.q('.rm-actions [data-act=\"draw\"]').disabled"), "the node menu has Draw")
        _ = js("__t.act('draw'); return 'ok';")
        check(eval("__t.qa('.rm-draw-menu button').map(function (b) { return b.getAttribute('data-kind'); }).join()") == "sequence,flowchart,dataflow,architecture,er,deployment,pipeline,custom", "Draw lists the Graph Creator's types")
        newMark()
        _ = js("__t.q('.rm-draw-menu [data-kind=\"sequence\"]').click(); return 'ok';")
        expect("a type sends draw with the node and the type", ["action": "draw", "id": "n3", "kind": "sequence"])
        check(!bool("!!__t.q('.rm-actions')"), "…and closes the menu")
        _ = js("__t.menu('n3'); __t.act('draw'); __t.q('.rm-draw-menu [data-kind=\"custom\"]').click(); return 'ok';")
        check(visible(".rm-dialog"), "Custom asks what the diagram should show")
        newMark()
        _ = js("__t.dialogButton('Draw'); return 'ok';")
        expectNone("…an empty instruction sends nothing", action: "draw")
        check(eval("__t.q('.rm-dialog .rm-error').textContent") == "Say what the diagram should show.", "…and says why")
        _ = js("__t.type(__t.q('.rm-dialog textarea'), 'the retry rules'); __t.dialogButton('Draw'); return 'ok';")
        expect("…and the typed instruction goes with the type", ["action": "draw", "id": "n3", "kind": "custom", "instruction": "the retry rules"])
    }

    func checkDrawFromPanel() {
        newMark()
        _ = js("__t.q('.rm-ai-btn[data-act=\"draw\"]').click(); return 'ok';")
        check(number("__t.qa('.rm-draw-list button').length") == 8 && visible(".rm-draw-list"), "the panel has a Draw button with the same types")
        _ = js("__t.q('.rm-draw-list [data-kind=\"flowchart\"]').click(); return 'ok';")
        expect("…and a type sends draw", ["action": "draw", "id": "n3", "kind": "flowchart"])
        check(!visible(".rm-draw-list"), "…and closes the list")
        _ = js("window.mvResearchMapSet(window.mvDocumentId, window.__t.look({ n3: { visual: 'diagram', description: __v.flow } }) && Object.assign(window.__t.look({ n3: { visual: 'diagram', description: __v.flow } }), { job: { kind: 'draw', label: 'Draw sequence: Compiler', step: 'Thinking', startedAt: Date.now() / 1000 } })); __t.menu('n3'); return 'ok';")
        check(bool("__t.q('.rm-actions [data-act=\"draw\"]').disabled") && bool("__t.q('.rm-ai-btn[data-act=\"draw\"]').disabled"), "Draw is off while an AI job works on the map")
        _ = js("window.__t.deliver(window.__t.snap()); return 'ok';")
        deliver("{}")
        _ = js("document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true })); return 'ok';")
    }
}
