// Text written over the stage: the one placer of labels and the layer of organ names.
(function (/** @type {any} */ S, M) {
    'use strict';

    /** @type {any} */ const kit = S.kit = S.kit || {};

    /** @typedef {{ l: number, r: number, t: number, b: number }} Box */
    const EDGE = 4;
    /** @param {string} cls @param {string} text @param {string} sub */
    const sizeKey = (cls, text, sub) => cls + '\n' + text + '\n' + sub;
    /** @param {Box} a @param {Box} b */
    const cross = (a, b) => a.l < b.r && a.r > b.l && a.t < b.b && a.b > b.t;

    /**
     * The one placer of everything written over the stage. A label is placed where it covers no other label, no
     * drawn body (an organ with its ring, an outside node), no panel of the stage, and stays inside the view; a
     * label with no such place is left out. Panels are the other children of the stage.
     * @param {HTMLElement} host
     */
    function createLabelPlacer(host) {
        const p = {
            host,
            /** @type {Box[]} */ boxes: [],
            /** @type {Box[]} */ panels: [],
            /** @type {Array<{ x: number, y: number, r: number }>} */ discs: [],
            panelsReadAt: -1e9, width: 0, height: 0,
            // The size a label really has, measured once for each class and text: fonts differ between engines and
            // scales, and a size guessed from the number of letters lets a label reach over its neighbour.
            /** @type {Map<string, { w: number, h: number }>} */ sizes: new Map()
        };
        return {
            /**
             * Start a frame: nothing is placed yet. The frame loop reads the panels at most twice a second; anything
             * else that re-places the labels (a selection, a resize, a new legend) passes `fresh` and reads them now.
             * @param {boolean} fresh
             */
            begin(fresh) { beginFrame(p, fresh); },
            /** A drawn body no label may cover. */
            body(/** @type {number} */ x, /** @type {number} */ y, /** @type {number} */ r) { p.discs.push({ x, y, r }); },
            /** Whether a label may stand here. */
            free(/** @type {Box} */ box) { return inView(p, box) && !inPanel(p, box) && !onBody(p, box) && !onLabel(p, box); },
            /** The same for a label that stands on its own body: bodies do not stop it. */
            freeOfLabels(/** @type {Box} */ box) { return standsClear(p, box); },
            /**
             * The place of a label that matters most (what is selected or lit): moved into the view, it may stand on
             * a body, and steps up or down past the labels and panels in its way. With no such place it is left out:
             * nothing is ever written over another label or a panel.
             * @param {Box} box
             * @returns {Box|null}
             */
            forced(box) { return forcedPlace(p, box); },
            take(/** @type {Box} */ box) { p.boxes.push(box); },
            /** The measured size of a label of this class and text, when it has been measured. */
            known(/** @type {string} */ cls, /** @type {string} */ text, /** @type {string} */ sub) {
                return p.sizes.get(sizeKey(cls, text, sub)) || null;
            },
            /**
             * Measure a label that is in the document and shown, dressed with this class and text.
             * @param {HTMLElement} el @param {string} cls @param {string} text @param {string} sub
             * @returns {{ w: number, h: number }|null} null while the stage is not laid out
             */
            measure(el, cls, text, sub) { return measureLabel(p, el, sizeKey(cls, text, sub)); },
            /** Forget the measured sizes: the theme or the scale of the text changed. */
            forget() { p.sizes.clear(); }
        };
    }

    const inPanel = (p, /** @type {Box} */ box) => p.panels.some(panel => cross(box, panel));
    const onLabel = (p, /** @type {Box} */ box) => p.boxes.some(o => cross(box, o));
    const inView = (p, /** @type {Box} */ box) =>
        box.l >= EDGE && box.t >= EDGE && box.r <= p.width - EDGE && box.b <= p.height - EDGE;
    const standsClear = (p, /** @type {Box} */ box) => inView(p, box) && !inPanel(p, box) && !onLabel(p, box);

    function onBody(p, /** @type {Box} */ box) {
        return p.discs.some(d => {
            const dx = d.x - Math.max(box.l, Math.min(d.x, box.r)), dy = d.y - Math.max(box.t, Math.min(d.y, box.b));
            return dx * dx + dy * dy < d.r * d.r;
        });
    }

    function beginFrame(p, fresh) {
        const host = p.host;
        p.boxes = [];
        p.discs = [];
        const width = host.clientWidth || 1, height = host.clientHeight || 1;
        if (width !== p.width || height !== p.height) p.sizes.clear();
        p.width = width;
        p.height = height;
        const now = performance.now();
        if ((!fresh && now - p.panelsReadAt < 500) || !host.parentElement) return;
        p.panelsReadAt = now;
        p.panels = readPanels(p);
    }

    function readPanels(p) {
        const origin = p.host.getBoundingClientRect();
        const stage = { l: 0, t: 0, r: p.width, b: p.height };
        return Array.from(p.host.parentElement.children).filter(el => el !== p.host).map(el => {
            const r = el.getBoundingClientRect();
            return { l: r.left - origin.left - 3, t: r.top - origin.top - 3,
                r: r.right - origin.left + 3, b: r.bottom - origin.top + 3 };
        }).filter(r => r.r - r.l > 6 && r.b - r.t > 6 && cross(r, stage));
    }

    /** @returns {Box|null} */
    function forcedPlace(p, /** @type {Box} */ box) {
        const dx = Math.max(EDGE - box.l, 0) + Math.min(p.width - EDGE - box.r, 0);
        const dy = Math.max(EDGE - box.t, 0) + Math.min(p.height - EDGE - box.b, 0);
        const step = box.b - box.t + 3;
        for (let k = 0; k < 9; k++) {
            const shift = dy + (k % 2 ? 1 : -1) * Math.ceil(k / 2) * step;
            const moved = { l: box.l + dx, r: box.r + dx, t: box.t + shift, b: box.b + shift };
            if (standsClear(p, moved)) return moved;
        }
        return null;
    }

    function measureLabel(p, /** @type {HTMLElement} */ el, /** @type {string} */ key) {
        const w = el.offsetWidth, h = el.offsetHeight;
        if (!w || !h) return null;
        if (p.sizes.size > 4000) p.sizes.clear();
        const size = { w: w + 2, h: h + 2 };
        p.sizes.set(key, size);
        return size;
    }

    /** @param {HTMLElement} host @param {any} callbacks */
    function organLabelLayer(host, callbacks) {
        const layer = document.createElement('div');
        layer.className = 'organism-labels-layer';
        layer.setAttribute('aria-hidden', 'true');
        layer.addEventListener('click', function (ev) {
            const id = ev.target instanceof HTMLElement && ev.target.dataset.organId;
            if (id && callbacks.onSelect) callbacks.onSelect({ kind: 'organ', id });
        });
        host.appendChild(layer);
        return layer;
    }

    Object.assign(kit, { createLabelPlacer, organLabelLayer });
})(window['MVOrganismScene'] = window['MVOrganismScene'] || {}, window['MVOrganism']);
