import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

extension ResearchMapWebHarness {
    func checkSnapshotsAndViews() {
        checkSnapshotsFromSwift()
        checkUnsolicitedSnapshot()
        checkWaitingEditsAreSentOnLeaving()
        checkSourceView()
        checkModeCycle()
        checkViewAndSourceTrip()
        checkOtherDocuments()
        checkNotAMapAndProblem()
        checkReturnToMap()
    }

    func checkSnapshotsFromSwift() {
        // ---- snapshots from Swift ----------------------------------------------------------------------------------------------------------------------
        let titleBefore = eval("__t.q('.rm-heading strong').textContent")
        let countBefore = number("document.querySelectorAll('.rm-node').length")
        _ = js("window.mvResearchMapSet('some-other-tab', __t.snap({ title: 'Stale', nodes: [{ id: 'z1', parent: '', title: 'Stale root', tags: [], color: '', description: '', layout: '', x: null, y: null, evidence: [] }] })); return 'ok';")
        spin(0.2)
        check(eval("__t.q('.rm-heading strong').textContent") == titleBefore && number("document.querySelectorAll('.rm-node').length") == countBefore, "a snapshot for another document is ignored")

        deliver("{ notice: 'This connection already exists.' }")
        check(visible(".rm-toast") && eval("__t.q('.rm-toast').textContent") == "This connection already exists.", "a notice shows as a transient toast")
        deliver()

        deliver("{ nodes: (function () { const s = __t.snap(); s.nodes.push({ id: 'n13', parent: 'n3', title: 'Fresh node', tags: [], color: '', description: '', layout: '', x: null, y: null, evidence: [] }); return s.nodes; })(), created: 'n13' }")
        check(bool("__t.btn('n13') !== null && __t.btn('n13').getAttribute('aria-pressed') === 'true'") && eval("__t.q('.rm-title-input').value") == "Fresh node", "the node an action created is selected")
    }

    func checkUnsolicitedSnapshot() {
        // An unsolicited snapshot (an AI job adds nodes) keeps the view and what the person is typing.
        _ = js("__t.select('n2'); return 'ok';")
        // The mark goes before the typing: the page sends the typed text after its 300 ms pause, which on a slow machine can be
        // before the lines below have run.
        newMark()
        _ = js("__t.q('[data-act=zoom-in]').click(); const d = __t.q('.rm-desc'); d.focus(); d.value = 'typing in progress'; d.dispatchEvent(new Event('input', { bubbles: true })); d.setSelectionRange(3, 5); return 'ok';")
        let viewBefore = json("return JSON.stringify(Object.assign(__t.view(), { panel: __t.q('.rm-panel').getBoundingClientRect().width }));")
        deliver("{ status: 'researching', job: { kind: 'develop', label: 'Developing', step: 'Adding nodes', startedAt: \(Int(Date().timeIntervalSince1970)) }, nodes: (function () { const s = __t.snap(); s.nodes.find(function (n) { return n.id === 'n2'; }).description = 'changed by the AI'; s.nodes.push({ id: 'n14', parent: 'n2', title: 'Added while typing', tags: [], color: '', description: '', layout: '', x: null, y: null, evidence: [] }); return s.nodes; })() }")
        let keep = json("const d = __t.q('.rm-desc'); const v = __t.view(); return JSON.stringify({ active: document.activeElement === d, value: d.value, from: d.selectionStart, to: d.selectionEnd, selected: __t.btn('n2').getAttribute('aria-pressed'), nodes: document.querySelectorAll('.rm-node').length, scale: v.scale, vx: v.x, vy: v.y, panel: __t.q('.rm-panel').getBoundingClientRect().width });")
        check((keep["active"] as? Bool) == true && (keep["value"] as? String) == "typing in progress" && (keep["from"] as? Int) == 3 && (keep["to"] as? Int) == 5, "an unsolicited snapshot does not overwrite the field being typed in, nor its caret", "\(keep)")
        check((keep["selected"] as? String) == "true" && (keep["nodes"] as? Int) == 13, "…keeps the selection and adds the new node", "\(keep)")
        check((keep["scale"] as? Double) == viewBefore["scale"] as? Double && (keep["vx"] as? Double) == viewBefore["x"] as? Double && (keep["vy"] as? Double) == viewBefore["y"] as? Double && (keep["panel"] as? Double) == viewBefore["panel"] as? Double, "…keeps pan, zoom and panel width", "\(keep) \(viewBefore)")
        expect("the typed description is still sent", ["action": "update", "id": "n2", "description": "typing in progress"], doc: tabM)
        _ = js("__t.q('.rm-desc').blur(); return 'ok';")
        deliver()
        check(eval("__t.q('.rm-desc').value") == "Notes on the dependency graph.", "once the field is left, the snapshot's text shows")
    }

    func checkWaitingEditsAreSentOnLeaving() {
        // ---- leaving and returning ---------------------------------------------------------------------------------------------------------------------
        // Edits that wait for the pause are handed over before the document changes, under the old document's id.
        newMark()
        _ = js("__t.select('n2'); __t.type(__t.q('.rm-title-input'), 'Dependencies final'); window.mvSetDocument(window.__other = ids); return 'ok';", ["ids": tabN])
        let handed = researchMessages().filter { ($0.payload["action"] as? String) == "update" }
        check(handed.count == 1 && handed[0].doc == tabM && (handed[0].payload["title"] as? String) == "Dependencies final", "switching documents hands the waiting edit over, under the old document's id", describe(researchMessages()))
        _ = js("window.mvSetDocument(old); return 'ok';", ["old": tabM])

        newMark()
        _ = js("__t.type(__t.q('.rm-title-input'), 'Dependencies again'); window.switchToSource(); return 'ok';")
        let flushed = researchMessages().filter { ($0.payload["action"] as? String) == "update" }
        check(flushed.count == 1 && flushed[0].doc == tabM && (flushed[0].payload["title"] as? String) == "Dependencies again", "leaving the map sends the waiting edit at once", describe(researchMessages()))
        deliver()
    }

    func checkSourceView() {
        // Map | View | Source (REQ-010): map -> Source (switch) -> top-bar toggle -> map.
        newMark()
        _ = js("window.setContent(text); return 'ok';", ["text": mapText])
        check(visible("#research-map-container"), "loading the same document again shows the map")
        check(number("document.querySelectorAll('.rm-node').length") == 12, "…with the nodes it had, at once (no blank map while Swift answers)", eval("document.querySelectorAll('.rm-node').length"))
        expect("…and asks Swift for a fresh snapshot", ["action": "snapshot"], doc: tabM)
        newMark()
        _ = js("__t.q('.rm-toolbar [data-view=source]').click(); return 'ok';")
        check(!visible("#research-map-container"), "Source in the switch leaves the map")
        check(visible("#editor-pane") && !visible("#preview-pane"), "…and shows the Markdown source")
        check(eval("document.getElementById('status-mode').textContent") == "Source", "…with Source in the status bar", eval("document.getElementById('status-mode').textContent"))
        check(visible("#wysiwyg-toolbar") && visible("#wysiwyg-toolbar .mv-modes") && !visible("#mode-toggle"), "…and the top bar has the switch instead of the single mode label")
        check(eval("__t.qa('#wysiwyg-toolbar [data-view]').map(function(b){return b.dataset.view + ':' + b.getAttribute('aria-pressed');}).join()") == "map:false,view:false,source:true", "…with Source marked", eval("__t.qa('#wysiwyg-toolbar [data-view]').map(function(b){return b.dataset.view + ':' + b.getAttribute('aria-pressed');}).join()"))
        check(eval("document.getElementById('editor-input').value").contains("type: research-map"), "…the source is the document's text")
        // In the Source view of the map document the text follows the file (an AI job adds nodes, another editor saves).
        deliver("{ markdown: '---\\ntype: research-map\\n---\\n\\n## Map\\n\\n- [Changed elsewhere](#n1)\\n' }")
        check(eval("document.getElementById('editor-input').value").contains("Changed elsewhere"), "a snapshot refreshes the Source text of the map document")
        _ = js("const e = document.getElementById('editor-input'); e.value = e.value + ' typed'; return 'ok';")
        deliver("{ markdown: '---\\ntype: research-map\\n---\\n\\n## Map\\n\\n- [Overwrites typing](#n1)\\n' }")
        check(!eval("document.getElementById('editor-input').value").contains("Overwrites typing"), "…but not while the person is typing in it")
        _ = js("window.toggleModeWrapper(); return 'ok';")
        check(visible("#research-map-container") && !visible("#editor-pane"), "the top-bar toggle (Source in the cycle) returns to the map")
        expect("…and asks for the current snapshot", ["action": "snapshot"], doc: tabM)
        check(eval("document.getElementById('status-mode').textContent") == "MAP", "…with MAP in the status bar")
    }

    func checkModeCycle() {
        newMark()
        _ = js("window.switchToPreview(); return 'ok';")
        check(!visible("#research-map-container") && visible("#preview-pane"), "Preview hides the map")
        _ = js("window.toggleModeWrapper(); return 'ok';")
        check(visible("#editor-pane") && !visible("#research-map-container"), "Preview → toggle → Source")
        _ = js("window.toggleModeWrapper(); return 'ok';")
        check(visible("#research-map-container"), "Source → toggle → back to the map")
        _ = js("window.toggleSourceMode(); return 'ok';")
        check(visible("#preview-pane") && !visible("#editor-pane") && !visible("#research-map-container"), "the shortcut cycle goes from the map to View (Swift's toggleSourceMode too)")
        _ = js("window.toggleSourceMode(); return 'ok';")
        check(visible("#editor-pane") && !visible("#research-map-container"), "…then to Source")
        _ = js("window.toggleSourceMode(); return 'ok';")
        check(visible("#research-map-container"), "…and back to the map")
    }

    func checkViewAndSourceTrip() {
        let beforeTrip = checkSwitchAndPrepareTrip()
        checkViewShowsTheFile()
        checkSourceAndBackToMap()
        checkStateSurvivedTrip(beforeTrip)
    }

    private func checkSwitchAndPrepareTrip() -> [String: Any] {
        // The switch itself (REQ-010).
        check(eval("__t.qa('.rm-toolbar [data-view]').map(function(b){return b.textContent + ':' + b.getAttribute('aria-pressed');}).join()") == "Map:true,View:false,Source:false", "the map toolbar has Map | View | Source with Map marked", eval("__t.qa('.rm-toolbar [data-view]').map(function(b){return b.textContent + ':' + b.getAttribute('aria-pressed');}).join()"))
        check(!visible("[data-act=source]"), "the lone Source button is gone")
        // A trip through View and Source and back keeps the map as it was and leaves the text alone.
        _ = js("window.setContent(text); return 'ok';", ["text": mapText])
        deliver()
        _ = js("__t.select('n3'); __t.fold('n2').click(); __t.q('[data-act=zoom-in]').click(); return 'ok';")
        let beforeTrip = json("const v = window.MVResearchMap.viewState(); return JSON.stringify({ scale: v.scale, x: v.x, y: v.y, selected: v.selected, collapsed: window.MVResearchMap.collapsed(), text: document.getElementById('editor-input').value });")
        check((beforeTrip["text"] as? String) == mapText, "the document text is the file's text while the map is shown", "\(beforeTrip["text"] ?? "")")
        return beforeTrip
    }

    private func checkViewShowsTheFile() {
        newMark()
        _ = js("__t.q('.rm-toolbar [data-view=view]').click(); return 'ok';")
        check(visible("#preview-pane") && !visible("#editor-pane") && !visible("#research-map-container"), "View shows the file as ordinary Markdown")
        check(eval("document.getElementById('editor-rendered').innerText").contains("Why do builds get slow?"), "…the rendered page holds the map's text")
        check(eval("document.getElementById('editor-rendered').contentEditable") == "false", "…and is not edited (the page's converter cannot write a map file back)")
        check(visible("#wysiwyg-toolbar .mv-modes") && !visible("#mode-toggle") && eval("__t.qa('#wysiwyg-toolbar [data-view]').map(function(b){return b.getAttribute('aria-pressed');}).join()") == "false,true,false", "…the top bar has the switch with View marked")
        check(!visible("#wysiwyg-toolbar > button[onclick^=fmt]"), "…and no formatting buttons")
    }

    private func checkSourceAndBackToMap() {
        _ = js("__t.q('#wysiwyg-toolbar [data-view=source]').click(); return 'ok';")
        check(visible("#editor-pane") && !visible("#preview-pane") && eval("document.getElementById('editor-input').value") == mapText, "Source from View shows the same text")
        check(eval("document.getElementById('editor-rendered').contentEditable") == "true", "…and ordinary editing is back")
        _ = js("__t.q('#wysiwyg-toolbar [data-view=map]').click(); return 'ok';")
        check(visible("#research-map-container") && !visible("#editor-pane"), "Map in the top bar returns to the map")
        expect("…and asks for the current snapshot", ["action": "snapshot"], doc: tabM)
    }

    private func checkStateSurvivedTrip(_ beforeTrip: [String: Any]) {
        let afterTrip = json("const v = window.MVResearchMap.viewState(); return JSON.stringify({ scale: v.scale, x: v.x, y: v.y, selected: v.selected, collapsed: window.MVResearchMap.collapsed(), text: document.getElementById('editor-input').value });")
        check((afterTrip["scale"] as? Double) == (beforeTrip["scale"] as? Double) && (afterTrip["x"] as? Double) == (beforeTrip["x"] as? Double) && (afterTrip["y"] as? Double) == (beforeTrip["y"] as? Double) && (afterTrip["selected"] as? String) == (beforeTrip["selected"] as? String) && "\(afterTrip["collapsed"] ?? "")" == "\(beforeTrip["collapsed"] ?? "")",
              "zoom, position, selection and folds survive the trip", "\(beforeTrip) -> \(afterTrip)")
        check((afterTrip["text"] as? String) == mapText, "…and the text is byte for byte the file's text")
        expectNone("…and nothing was written to the map", action: "update", wait: 0.3)
    }

    func checkOtherDocuments() {
        // Another kind of document has no switch, only its own mode label.
        _ = js("window.mvSetDocument(id); window.setContent('# Plain notes'); return 'ok';", ["id": tabP])
        check(visible("#mode-toggle") && !visible("#wysiwyg-toolbar .mv-modes"), "an ordinary document keeps the single mode label and has no switch")
        _ = js("window.toggleModeWrapper(); return 'ok';")
        check(visible("#editor-pane") && !visible("#preview-pane"), "…and its toggle still flips Preview and Source")
        _ = js("window.mvSetDocument(id); window.setContent(text); return 'ok';", ["id": tabM, "text": mapText])
        deliver()
    }

    func checkNotAMapAndProblem() {
        // A text that is no longer a research map does not come back as one.
        _ = js("window.switchToSource(); document.getElementById('editor-input').value = '# Just notes'; window.toggleModeWrapper(); return 'ok';")
        check(!visible("#research-map-container") && visible("#preview-pane"), "a Source text without the research-map front matter toggles to the preview, not the map")

        // A problem snapshot: a one-line notice and the Source view.
        newMark()
        _ = js("window.setContent(text); return 'ok';", ["text": mapText])
        deliver("{ ok: false, problem: 'The file has no \"## Map\" list.' }")
        check(!visible("#research-map-container") && visible("#editor-pane"), "a snapshot with ok false falls back to the Source view")
        check(visible("#research-map-problem") && eval("document.getElementById('research-map-problem').textContent").contains("The file has no \"## Map\" list."), "…with a one-line notice giving the reason", eval("document.getElementById('research-map-problem').textContent"))
        _ = js("window.mvSetDocument(id); window.setContent('# Plain again'); return 'ok';", ["id": tabP])
        check(!visible("#research-map-problem") && !visible("#research-map-container") && visible("#preview-pane"), "a plain document clears the notice and leaves the map")
        check(eval("document.getElementById('status-mode').textContent") == "WYSIWYG", "…and the usual status text returns")
    }

    func checkReturnToMap() {
        // Other views take over.
        check(loadDocument(tabM, mapText) == "ok" && visible("#research-map-container"), "back on the map document")
        deliver()
    }
}
