import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

extension ResearchMapWebHarness {
    func checkExportAndArrangement() {
        checkExportDialog()
        checkExportOtherLanguage()
        checkTranslateDialog()
        checkLayoutMenu()
        checkDeleteAndEscape()
    }

    func checkExportDialog() {
        // ---- export and translate (REQ-013, REQ-014) ------------------------------------------------------------------------------------------
        newMark()
        check(!visible(".rm-exportmenu"), "the export menu is closed at first")
        _ = js("localStorage.removeItem('mvMapLang:export'); localStorage.removeItem('mvMapLang:translate'); __t.q('[data-act=export]').click(); return 'ok';")
        check(visible(".rm-exportmenu") && eval("__t.qa('.rm-exportmenu [data-act]').map(function(b){return b.textContent.trim();}).join('|')") == "Markdown report…|PDF…|Translate map…", "Export opens a menu: Markdown report, PDF and Translate map")
        _ = js("__t.q('[data-act=export-markdown]').click(); return 'ok';")
        check(!visible(".rm-exportmenu") && visible(".rm-dialog"), "choosing the report closes the menu and asks for the language")
        check(eval("__t.qa('.rm-dialog select option').map(function(o){return o.textContent;}).join('|')") == "The language of the map|English|Russian|Other…" && eval("__t.q('.rm-dialog select').value") == "", "the dialog offers the map's own language first, then the languages of the snapshot, then Other…")
        check(!bool("!!__t.qa('.rm-dialog input').find(function (i) { return !i.hidden; })"), "…and no name field until Other… is chosen")
        _ = js("__t.dialogButton('Cancel'); return 'ok';")
        expectNone("Cancel sends nothing", action: "export", wait: 0.3)
        _ = js("__t.q('[data-act=export]').click(); __t.q('[data-act=export-markdown]').click(); __t.dialogButton('Export'); return 'ok';")
        expect("the report with the map's own language sends export with an empty language", ["action": "export", "kind": "markdown", "language": ""], doc: tabM)
        newMark()
        _ = js("__t.q('[data-act=export]').click(); __t.q('[data-act=export-pdf]').click(); const s = __t.q('.rm-dialog select'); s.value = 'English'; s.dispatchEvent(new Event('change', { bubbles: true })); __t.dialogButton('Export…'); return 'ok';")
        expect("PDF with English sends export with kind pdf and the language", ["action": "export", "kind": "pdf", "language": "English"], doc: tabM)
        check(js("return localStorage.getItem('mvMapLang:export') || '';") == "English", "the last choice is remembered")
        _ = js("__t.q('[data-act=export]').click(); __t.q('[data-act=export-markdown]').click(); return 'ok';")
        check(eval("__t.q('.rm-dialog select').value") == "English", "…and is the default next time")
    }

    func checkExportOtherLanguage() {
        newMark()
        _ = js("const s = __t.q('.rm-dialog select'); s.value = '__other'; s.dispatchEvent(new Event('change', { bubbles: true })); __t.dialogButton('Export'); return 'ok';")
        expectNone("Other… with no name sends nothing", action: "export", wait: 0.3)
        check(eval("__t.q('.rm-dialog .rm-error').textContent") == "Type the name of the language.", "…and says why")
        _ = js("const i = __t.qa('.rm-dialog input').find(function (x) { return !x.hidden; }); __t.type(i, 'Japanese'); __t.dialogButton('Export'); return 'ok';")
        expect("a typed language is sent as typed", ["action": "export", "kind": "markdown", "language": "Japanese"], doc: tabM)
    }

    func checkTranslateDialog() {
        newMark()
        _ = js("__t.q('[data-act=export]').click(); __t.q('[data-act=translate]').click(); return 'ok';")
        check(visible(".rm-dialog") && eval("__t.q('.rm-dialog h2').textContent") == "Translate map", "Translate map opens its dialog")
        check(eval("__t.qa('.rm-dialog select')[0].textContent.replace(/\\s+/g, ' ')") == "EnglishRussianOther…" && eval("__t.qa('.rm-dialog select')[1].value") == "copy", "…with the languages and the result, a new map by default")
        _ = js("const s = __t.qa('.rm-dialog select'); s[0].value = 'Russian'; s[0].dispatchEvent(new Event('change', { bubbles: true })); __t.dialogButton('Translate'); return 'ok';")
        expect("Translate sends the language and the mode", ["action": "translate", "language": "Russian", "mode": "copy"], doc: tabM)
        newMark()
        _ = js("__t.q('[data-act=export]').click(); __t.q('[data-act=translate]').click(); const s = __t.qa('.rm-dialog select'); s[1].value = 'replace'; __t.dialogButton('Translate'); return 'ok';")
        expect("replacing is a choice of its own", ["action": "translate", "language": "Russian", "mode": "replace"], doc: tabM)
        _ = js("window.mvResearchMapSet(window.mvDocumentId, Object.assign(window.__t.snap(), { job: { kind: 'translate', label: 'Translate to Russian: x', step: 'Translating nodes 1-12 of 12', startedAt: Date.now() / 1000 } })); __t.q('[data-act=export]').click(); __t.q('[data-act=translate]').click(); return 'ok';")
        check(!visible(".rm-dialog"), "no export or translate dialog opens while an AI job works on the map")
        deliver()
        _ = js("__t.q('[data-act=export]').click(); return 'ok';")
        _ = js("document.body.dispatchEvent(new PointerEvent('pointerdown', { bubbles: true })); return 'ok';")
        check(!visible(".rm-exportmenu"), "a click elsewhere closes the export menu")
    }

    func checkLayoutMenu() {
        newMark()
        _ = js("__t.menu('n3'); __t.act('arrange'); return 'ok';")
        check(number("document.querySelectorAll('.rm-layouts button').length") == 7 && eval("__t.qa('.rm-layouts button').map(function(b){return b.dataset.layout;}).join()") == "balanced,right,left,down,up,radial,outline", "Arrange lists the snapshot's layouts in order")
        check(eval("__t.qa('.rm-layouts button[aria-checked=true]').map(function(b){return b.dataset.layout;}).join()") == "balanced", "the root's default layout is marked as the current one")
        _ = js("__t.q('.rm-layouts button[data-layout=radial]').click(); return 'ok';")
        expect("choosing a layout sends layout", ["action": "layout", "id": "n3", "layout": "radial"], doc: tabM)
        check(!visible(".rm-actions"), "the menu closes after choosing")
        let nestedSnapshot = "{ nodes: (function () { const s = __t.snap(); s.nodes.find(function (n) { return n.id === 'n3'; }).layout = 'down'; return s.nodes; })() }"
        deliver(nestedSnapshot)
        _ = js("__t.menu('n8'); __t.act('arrange'); return 'ok';")
        check(eval("__t.qa('.rm-layouts button[aria-checked=true]').map(function(b){return b.dataset.layout;}).join()") == "down", "a node without its own layout shows the nearest ancestor's layout as current")
        _ = js("__t.menu('n8'); return 'ok';")
        deliver()
    }

    func checkDeleteAndEscape() {
        newMark()
        _ = js("__t.menu('n2'); __t.act('delete'); return 'ok';")
        check(eval("__t.q('.rm-dialog').textContent").contains("Delete node “Dependencies” and its child nodes (2)"), "Delete asks first and states the number of descendants", eval("__t.q('.rm-dialog').textContent"))
        _ = js("__t.dialogButton('Cancel'); return 'ok';")
        expectNone("Cancel sends nothing", action: "delete", wait: 0.3)
        _ = js("__t.menu('n2'); __t.act('delete'); __t.dialogButton('Delete'); return 'ok';")
        expect("confirming sends delete", ["action": "delete", "id": "n2"], doc: tabM)
        _ = js("__t.menu('n7'); __t.act('delete'); return 'ok';")
        check(!eval("__t.q('.rm-dialog').textContent").contains("child nodes"), "a leaf's delete dialog has no descendant count", eval("__t.q('.rm-dialog').textContent"))
        _ = js("__t.q('.rm-btn[data-kind=ghost]').click(); return 'ok';")
        _ = js("__t.menu('n7'); __t.act('add'); return 'ok';")
        _ = js("document.querySelector('.rm-root').dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true })); return 'ok';")
        check(!visible(".rm-dialog"), "Escape closes a dialog")
    }
}
