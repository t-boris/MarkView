import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

extension ResearchMapWebHarness {
    /// Helpers that drive the page the way a person would (clicks, pointer drags, typing, keys, wheel).
    static let pageHelpers = #"""
    const q = function (s) { return document.querySelector(s); };
    const qa = function (s) { return Array.from(document.querySelectorAll(s)); };
    const fire = function (type, target, x, y) {
      return target.dispatchEvent(new PointerEvent(type, { bubbles: true, cancelable: true, composed: true, pointerId: 7, pointerType: 'mouse', isPrimary: true, button: 0, buttons: type === 'pointerup' ? 0 : 1, clientX: x, clientY: y }));
    };
    const centre = function (e) { const r = e.getBoundingClientRect(); return { x: r.left + r.width / 2, y: r.top + r.height / 2 }; };
    window.__t = {
      q: q, qa: qa,
      wrap: function (id) { return q('.rm-node-wrap[data-id="' + id + '"]'); },
      btn: function (id) { return q('.rm-node-wrap[data-id="' + id + '"] .rm-node'); },
      pos: function (id) { const w = q('.rm-node-wrap[data-id="' + id + '"]'); return { x: parseFloat(w.style.left), y: parseFloat(w.style.top) }; },
      select: function (id) { q('.rm-node-wrap[data-id="' + id + '"] .rm-node').click(); },
      menu: function (id) { q('.rm-node-wrap[data-id="' + id + '"] .rm-tri').click(); },
      fold: function (id) { return q('.rm-node-wrap[data-id="' + id + '"] .rm-fold'); },
      shown: function (id) { const w = q('.rm-node-wrap[data-id="' + id + '"]'); return !w.hidden; },
      act: function (name) { q('.rm-actions [data-act="' + name + '"]').click(); },
      dialogButton: function (text) { const b = qa('.rm-dialog-actions button').find(function (x) { return x.textContent.trim() === text; }); if (!b) throw new Error('no dialog button ' + text); b.click(); },
      type: function (el, value) { el.focus(); el.value = value; el.dispatchEvent(new Event('input', { bubbles: true })); },
      key: function (el, key, opts) { return el.dispatchEvent(new KeyboardEvent('keydown', Object.assign({ key: key, bubbles: true, cancelable: true }, opts || {}))); },
      dragStart: function (id) { const b = this.btn(id), c = centre(b); window.__drag = { id: id, x: c.x, y: c.y, el: b }; fire('pointerdown', b, c.x, c.y); },
      dragTo: function (dx, dy) { const d = window.__drag; fire('pointermove', d.el, d.x + dx, d.y + dy); },
      dragEnd: function (dx, dy, click) { const d = window.__drag; fire('pointerup', d.el, d.x + dx, d.y + dy); if (click) d.el.click(); },
      wheel: function (x, y, deltaY) { const e = new WheelEvent('wheel', { bubbles: true, cancelable: true, clientX: x, clientY: y, deltaY: deltaY }); q('.rm-viewport').dispatchEvent(e); return e.defaultPrevented; },
      view: function () { const m = /translate\(([-\d.e]+)px,\s*([-\d.e]+)px\)\s*scale\(([-\d.e]+)\)/.exec(q('.rm-world').style.transform); return { x: parseFloat(m[1]), y: parseFloat(m[2]), scale: parseFloat(m[3]) }; },
      panning: function (dx, dy) { const v = q('.rm-viewport'), r = v.getBoundingClientRect(), x = r.left + 8, y = r.bottom - 8; fire('pointerdown', v, x, y); fire('pointermove', v, x + dx, y + dy); fire('pointerup', v, x + dx, y + dy); },
      deliver: function (snapshot) { window.mvResearchMapSet(window.mvDocumentId, snapshot); },
      snap: function (over) {
        const node = function (id, parent, title, extra) { return Object.assign({ id: id, parent: parent, title: title, tags: [], color: '', icon: '', number: null, shape: '', width: null, height: null, description: '', layout: '', x: null, y: null, evidence: [] }, extra || {}); };
        const nodes = [
          node('n1', '', 'Why do builds get slow?', { tags: ['question'], description: 'The central question.' }),
          node('n2', 'n1', 'Dependencies', { tags: ['deps', 'build'], description: 'Notes on the dependency graph.', evidence: [
            { label: 'Project fact', text: 'Package.swift lists 14 targets.', source: 'Package.swift:12' },
            { label: 'External fact', text: 'SwiftPM resolves packages in parallel.', source: 'https://swift.org/package-manager' },
            { label: 'AI inference', text: 'Resolution is probably cached.', source: '' },
            { label: 'Open assumption', text: 'CI starts from a cold cache.', source: '' }] }),
          node('n3', 'n1', 'Compiler'), node('n4', 'n1', 'Linking'), node('n5', 'n1', 'Caching'),
          node('n6', 'n2', 'Module graph'), node('n7', 'n2', 'Version pins'),
          node('n8', 'n3', 'Incremental builds'), node('n9', 'n3', 'Whole module optimisation'),
          node('n10', 'n4', 'Static libraries'), node('n11', 'n4', 'Dynamic libraries'), node('n12', 'n5', 'Remote cache')];
        const layouts = ['balanced', 'right', 'left', 'down', 'up', 'radial', 'outline'].map(function (id) { return { id: id, name: id.charAt(0).toUpperCase() + id.slice(1) }; });
        return Object.assign({ ok: true, problem: '', id: '2026-11-04-builds', title: 'Why do builds get slow?', question: 'Why do builds get slow?', status: 'complete', incomplete: '', job: null,
          webQueries: ['swiftpm resolution time', 'xcode build cache'], nodes: nodes, links: [{ from: 'n6', to: 'n8' }, { from: 'n2', to: 'n5' }], layouts: layouts, created: '', notice: '',
          shapes: [['rounded', 'Rounded'], ['rectangle', 'Rectangle'], ['pill', 'Pill'], ['ellipse', 'Ellipse'], ['diamond', 'Diamond']].map(function (s) { return { id: s[0], name: s[1] }; }),
          drawKinds: [['sequence', 'Sequence'], ['flowchart', 'Flowchart'], ['dataflow', 'Data flow'], ['architecture', 'Architecture'], ['er', 'Entity-relationship'], ['deployment', 'Deployment'], ['pipeline', 'Pipeline'], ['custom', 'Custom']].map(function (k) { return { id: k[0], name: k[1], hint: k[1] + ' diagram' }; }),
          languages: [['en', 'English'], ['ru', 'Russian']].map(function (l) { return { code: l[0], name: l[1] }; }),
          sizeLimits: { width: [60, 800], height: [28, 600] } }, over || {});
      },
      /** A snapshot where the given nodes carry extra fields: extras maps a node id to an object of fields. */
      look: function (extras) {
        const s = this.snap();
        s.nodes.forEach(function (n) { if (extras[n.id]) Object.assign(n, extras[n.id]); });
        return s;
      },
      handle: function (id, dir) { return q('.rm-node-wrap[data-id="' + id + '"] .rm-handle[data-h="' + dir + '"]'); },
      resizeStart: function (id, dir) { const hd = this.handle(id, dir), c = centre(hd); window.__drag = { id: id, x: c.x, y: c.y, el: hd }; fire('pointerdown', hd, c.x, c.y); },
      box: function (id) { const r = this.btn(id).getBoundingClientRect(), s = window.MVResearchMap.viewState().scale; return { w: Math.round(r.width / s), h: Math.round(r.height / s), l: r.left, t: r.top, r: r.right, b: r.bottom, cx: r.left + r.width / 2, cy: r.top + r.height / 2 }; }
    };
    return 'installed';
    """#
}
