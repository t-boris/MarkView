import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

extension ResearchMapWebHarness {
    func checkFoldingAndFocus() {
        checkFolding()
        checkFoldingAllBranches()
        checkFocus()
        checkFocusOnLeafAndRoot()
        checkLongTitle()
    }

    func checkFolding() {
        // ---- folding (BUG-092, DEC-010) ------------------------------------------------------------------------------------------------------
        newMark()
        check(bool("__t.fold('n1').hidden") && bool("__t.fold('n6').hidden") && !bool("__t.fold('n2').hidden"), "a node with children has a fold toggle; a leaf and the root have none")
        check(bool("__t.shown('n6') && __t.shown('n7')"), "everything is shown at first")
        _ = js("__t.fold('n2').click(); return 'ok';")
        check(bool("!__t.shown('n6') && !__t.shown('n7') && __t.shown('n2') && __t.shown('n3')"), "folding a node hides its children and nothing else")
        check(eval("__t.fold('n2').textContent") == "+2" && bool("__t.fold('n2').getAttribute('aria-expanded') === 'false'") && bool("__t.fold('n2').classList.contains('folded')"), "a folded node says how many nodes it hides")
        check(number("document.querySelectorAll('path[data-line=tree]').length") == 9, "the lines into hidden nodes are gone")
        check(number("document.querySelectorAll('path[data-line=link]').length") == 1, "a logical connection to a hidden node is hidden too; the other stays")
        check(bool("(function () { const a = __t.pos('n2'), b = __t.pos('n3'); return isFinite(a.x) && isFinite(b.x); })()"), "the remaining nodes are laid out")
        check(eval("JSON.stringify(window.MVResearchMap.collapsed())") == "[\"n2\"]", "the fold state is kept as view state")
        newMark()
        _ = js("__t.fold('n2').click(); return 'ok';")
        check(bool("__t.shown('n6') && __t.shown('n7')") && number("document.querySelectorAll('path[data-line=tree]').length") == 11 && number("document.querySelectorAll('path[data-line=link]').length") == 2, "folding again shows them")
        expectNone("folding sends nothing to Swift", action: "update", wait: 0.3)
    }

    func checkFoldingAllBranches() {
        _ = js("__t.select('n8'); __t.fold('n3').click(); return 'ok';")
        check(bool("__t.btn('n3').getAttribute('aria-pressed') === 'true'") && eval("__t.q('.rm-title-input').value") == "Compiler", "folding the branch of the selected node selects the branch")
        _ = js("__t.fold('n3').click(); return 'ok';")
        _ = js("__t.q('[data-act=collapse-all]').click(); return 'ok';")
        check(bool("['n1', 'n2', 'n3', 'n4', 'n5'].every(function (id) { return __t.shown(id); }) && ['n6', 'n7', 'n8', 'n9', 'n10', 'n11', 'n12'].every(function (id) { return !__t.shown(id); })"), "Collapse all leaves the root and its main branches")
        check(eval("['n2', 'n3', 'n4', 'n5'].map(function (id) { return __t.fold(id).textContent; }).join()") == "+2,+2,+2,+1", "…each folded branch shows its hidden count")
        _ = js("__t.q('[data-act=expand-all]').click(); return 'ok';")
        check(bool("['n1','n2','n3','n4','n5','n6','n7','n8','n9','n10','n11','n12'].every(function (id) { return __t.shown(id); })") && eval("JSON.stringify(window.MVResearchMap.collapsed())") == "[]", "Expand all shows every node")
        // A node the person adds under a folded branch is shown (it is selected).
        _ = js("__t.fold('n3').click(); return 'ok';")
        deliver("{ created: 'n13', nodes: (function () { const s = __t.snap(); s.nodes.splice(8, 0, { id: 'n13', parent: 'n3', title: 'Fresh', tags: [], color: '', description: '', layout: '', x: null, y: null, evidence: [] }); return s.nodes; })() }")
        check(bool("__t.shown('n13') && __t.shown('n8')") && bool("__t.btn('n13').getAttribute('aria-pressed') === 'true'"), "a created node under a folded branch unfolds the branch and is selected")
        deliver()
    }

    func checkFocus() {
        // ---- focus (REQ-011) -------------------------------------------------------------------------------------------------------------------
        // A third level (n14 under n8) shows that the children of a focused node's children stay folded.
        deepNodes = "{ nodes: (function () { const s = __t.snap(); s.nodes.push({ id: 'n14', parent: 'n8', title: 'Cache keys', tags: [], color: '', description: '', layout: '', x: null, y: null, evidence: [] }); return s.nodes; })() }"
        deliver(deepNodes)
        _ = js("__t.q('[data-act=expand-all]').click(); __t.select('n12'); __t.menu('n3'); return 'ok';")
        check(bool("!!__t.q('.rm-actions [data-act=focus]')"), "the node menu offers Focus")
        newMark()
        _ = js("__t.act('focus'); return 'ok';")
        check(bool("['n1', 'n2', 'n3', 'n4', 'n5', 'n8', 'n9'].every(function (id) { return __t.shown(id); }) && ['n6', 'n7', 'n10', 'n11', 'n12', 'n14'].every(function (id) { return !__t.shown(id); })"),
              "Focus shows the path from the root, the siblings along it and the node's children, and folds the rest")
        check(eval("JSON.stringify(window.MVResearchMap.collapsed())") == "[\"n2\",\"n4\",\"n5\",\"n8\"]", "…the other branches and the focused node's children are folded; the path and the node are not", eval("JSON.stringify(window.MVResearchMap.collapsed())"))
        check(eval("__t.fold('n8').textContent") == "+1" && bool("__t.fold('n3').getAttribute('aria-expanded') === 'true'"), "…a child of the focused node says what it hides; the focused node is open")
        check(bool("__t.btn('n3').getAttribute('aria-pressed') === 'true'") && eval("__t.q('.rm-title-input').value") == "Compiler", "the focused node is selected, even though the selection was on a node that is now hidden")
        let focusAt = json("const n = __t.btn('n3').getBoundingClientRect(), v = __t.q('.rm-viewport').getBoundingClientRect(); return JSON.stringify({ dx: Math.round((n.left + n.width / 2) - (v.left + v.width / 2)), dy: Math.round((n.top + n.height / 2) - (v.top + v.height / 2)) });")
        check(abs((focusAt["dx"] as? Int) ?? 999) <= 2 && abs((focusAt["dy"] as? Int) ?? 999) <= 2, "the focused node is brought to the middle of the map", "\(focusAt)")
        expectNone("Focus sends nothing to Swift: the file does not change", action: "update", wait: 0.3)
    }

    func checkFocusOnLeafAndRoot() {
        // A leaf at the third level: its whole path is open.
        _ = js("__t.menu('n14'); __t.act('focus'); return 'ok';")
        check(bool("['n1', 'n2', 'n3', 'n4', 'n5', 'n8', 'n9', 'n14'].every(function (id) { return __t.shown(id); }) && ['n6', 'n7', 'n10', 'n11', 'n12'].every(function (id) { return !__t.shown(id); })") && eval("JSON.stringify(window.MVResearchMap.collapsed())") == "[\"n2\",\"n4\",\"n5\"]", "Focus on a leaf opens its path and folds the other branches")
        // The root: the same as Collapse all.
        _ = js("__t.menu('n1'); __t.act('focus'); return 'ok';")
        let focusRoot = eval("JSON.stringify(window.MVResearchMap.collapsed())")
        check(bool("__t.btn('n1').getAttribute('aria-pressed') === 'true'"), "Focus on the root selects the root")
        _ = js("__t.q('[data-act=expand-all]').click(); __t.q('[data-act=collapse-all]').click(); return 'ok';")
        check(focusRoot == eval("JSON.stringify(window.MVResearchMap.collapsed())"), "Focus on the root folds the map like Collapse all", focusRoot)
        _ = js("__t.q('[data-act=expand-all]').click(); return 'ok';")
        check(bool("['n1','n2','n3','n4','n5','n6','n7','n8','n9','n10','n11','n12','n14'].every(function (id) { return __t.shown(id); })"), "Expand all undoes a Focus")
        deliver()
    }

    func checkLongTitle() {
        // A long title is never cut: the title field wraps.
        _ = js("__t.select('n2'); return 'ok';")
        deliver("{ nodes: (function () { const s = __t.snap(); s.nodes.find(function (n) { return n.id === 'n2'; }).title = 'Мне нужно сделать deep research, так сказать, узнать полностью всё о том, как происходят финансы в нашей системе внутри'; return s.nodes; })() }")
        let titleBox = json("const t = __t.q('.rm-title-input'); return JSON.stringify({ tag: t.tagName, offset: t.offsetHeight, scroll: t.scrollHeight, client: t.clientHeight, width: t.offsetWidth, value: t.value.length, style: t.style.height });")
        check((titleBox["tag"] as? String) == "TEXTAREA" && ((titleBox["offset"] as? Double) ?? 0) > 44 && ((titleBox["scroll"] as? Double) ?? 1) <= ((titleBox["client"] as? Double) ?? 0) + 1, "a long title wraps in the panel instead of being cut (BUG-091)", "\(titleBox)")
        deliver()
    }
}
