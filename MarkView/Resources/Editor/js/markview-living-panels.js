/* Living map, the side panels: the IN / OUT card on the left and the details on the right lie over the picture, are
 * as wide as the person dragged them, and each folds away. The sizes belong to the project: they are kept under its
 * root, so the windows of two projects never share them. */
(function () {
    'use strict';
    const A = window['MVArchitecture'] || (window['MVArchitecture'] = {});
    if (!A.ready || !A.living) return;

    const USUAL = { left: 280, right: 380, leftOpen: true, rightOpen: true };
    /** The narrowest a panel gets, and the least of the picture that stays open between the two. */
    const NARROWEST = 200, PICTURE = 260;
    /** What a panel takes besides its width: its margin from the edge of the view and its strip to drag. */
    const AROUND = 28;
    let state = Object.assign({}, USUAL), root = null, dom = null, fold = null;

    const key = () => 'markview-xray:' + root + ':living-panels';
    const between = (value, least, most) => Math.max(least, Math.min(most, value));

    /** The sizes the person left this project with, or the usual ones. */
    function load(projectRoot) {
        root = projectRoot;
        state = Object.assign({}, USUAL);
        try {
            const saved = JSON.parse(localStorage.getItem(key()) || 'null') || {};
            for (const side of ['left', 'right']) {
                if (Number.isFinite(saved[side])) state[side] = saved[side];
                if (typeof saved[side + 'Open'] === 'boolean') state[side + 'Open'] = saved[side + 'Open'];
            }
        } catch (error) { console.warn('The sizes of the Living panels could not be read', error); }
        fit();
    }

    function save() {
        if (!root) return;
        try { localStorage.setItem(key(), JSON.stringify(state)); }
        catch (error) { console.warn('The sizes of the Living panels could not be saved', error); }
    }

    /** Whether a side takes room now: the card is on the form only, and either can be folded. */
    const takes = side => side === 'left' ? dom.host.classList.contains('living-carded') : state.rightOpen && !dom.panel.hidden;

    /** Gives the panels the widths asked for, as far as the view has room: the details first, the card what is left. */
    function fit() {
        if (!dom) return;
        const room = dom.host.clientWidth - PICTURE;
        const right = between(state.right, NARROWEST, Math.max(NARROWEST, room - AROUND - (takes('left') ? NARROWEST + AROUND : 0)));
        const left = between(state.left, NARROWEST, Math.max(NARROWEST, room - AROUND - (takes('right') ? right + AROUND : 0)));
        dom.host.style.setProperty('--living-left', left + 'px');
        dom.host.style.setProperty('--living-right', right + 'px');
        dom.host.classList.toggle('living-folded', !state.rightOpen);
        fold.textContent = state.rightOpen ? '›' : '‹ Details';
        fold.title = state.rightOpen ? 'Hide the details' : 'Show the details';
    }

    /** The width a side is drawn with now. */
    const drawn = side => parseFloat(dom.host.style.getPropertyValue('--living-' + side)) || USUAL[side];

    /** A strip on the inner edge of a panel: dragging it changes the width, a double click brings the usual one back. */
    function grip(side, panel) {
        const other = side === 'left' ? 'right' : 'left';
        const node = document.createElement('div');
        node.className = 'living-grip living-grip-' + side;
        node.title = 'Drag to resize · double-click for the usual width';
        panel.after(node);
        node.addEventListener('pointerdown', down => {
            if (down.button !== 0) return;
            down.preventDefault();
            const from = drawn(side), most = Math.max(NARROWEST, dom.host.clientWidth - PICTURE - AROUND - (takes(other) ? drawn(other) + AROUND : 0));
            const move = event => {
                const by = (event.clientX - down.clientX) * (side === 'left' ? 1 : -1);
                state[side] = Math.round(between(from + by, NARROWEST, most));
                fit();
            };
            const end = () => {
                node.classList.remove('dragging');
                window.removeEventListener('pointermove', move);
                window.removeEventListener('pointerup', end);
                window.removeEventListener('pointercancel', end);
                save();
            };
            node.classList.add('dragging');
            // On the window: the pointer leaves the strip as soon as it moves faster than the panel is drawn.
            window.addEventListener('pointermove', move);
            window.addEventListener('pointerup', end);
            window.addEventListener('pointercancel', end);
        });
        node.addEventListener('dblclick', () => { state[side] = USUAL[side]; fit(); save(); });
        return node;
    }

    function toggle(side) {
        state[side + 'Open'] = !state[side + 'Open'];
        fit();
        save();
    }

    /** Adds the strips and the fold button to the view; `parts` is what the Living view is built of. */
    function mount(parts) {
        dom = parts;
        grip('left', dom.io);
        fold = document.createElement('button');
        fold.type = 'button';
        fold.className = 'living-fold';
        fold.addEventListener('click', () => toggle('right'));
        grip('right', dom.panel).after(fold);
        new ResizeObserver(fit).observe(dom.host);
        fit();
    }

    /** How much of the view each panel lies over now, from its edge inward. */
    const covered = () => ({ left: takes('left') ? drawn('left') + AROUND : 0, right: takes('right') ? drawn('right') + AROUND : 0 });

    A.living.panels = { mount, load, toggle, fit, covered, open: side => state[side + 'Open'] };
})();
