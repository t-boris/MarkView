// Research map: branch colours, rendering, folding, layout, links, status and web searches.
(function (A) {
    'use strict';
    if (!A.ready) return;   // the page has no editor area, or no layout engine (the first part returned early): nothing to set up
    const { BRANCH_COLOURS, Layout, NS, el, h, icon, nodeById, rm, saveSoon, send } = A;
    Object.assign(A, {
        branchHex, branchIndexes, branchOf, clearLink, closeQueries, collapseAll, descendantCounts, drawLines, expandAll,
        focusNode, hiddenIds, relayout, removeSelectedLink, render, reveal, selectLink, stopTicker, toggleFold,
        toggleQueries
    });

    // ---- colours -------------------------------------------------------------------------------------------------------------
    /** Palette index per node: the position of its top-level branch among the root's children (the root takes the first). */
    function branchIndexes(nodes) {
        const index = new Map();
        const rootId = nodes[0].id;
        const tops = nodes.filter(function (n) { return n.parent === rootId; });
        tops.forEach(function (n, i) { index.set(n.id, i); });
        const byId = rm.snap.byId;
        nodes.forEach(function (n) {
            let cur = n, guard = 0;
            while (cur && cur.id !== rootId && !index.has(cur.id) && guard++ < 1000) cur = byId.get(cur.parent);
            index.set(n.id, cur && index.has(cur.id) ? index.get(cur.id) : 0);
        });
        index.set(rootId, 0);
        return index;
    }

    // ---- rendering -------------------------------------------------------------------------------------------------------------
    function render() {
        if (!rm.snap) return;
        const snap = rm.snap;
        el.loading.textContent = '';
        el.title.textContent = snap.title || snap.nodes[0].title;
        el.question.textContent = snap.question;
        el.title.title = snap.question || '';
        renderStatus();
        renderQueries();
        A.syncNodes();
        relayout();
        if (!rm.viewReady) A.initialView();
        A.applyView();
        A.applyPanelWidth();
        A.syncSelection();
        A.renderAI();
        A.fillPanel();
    }

    /** The CSS colour of a node's branch: a variable, so the theme can change without a redraw. */
    function branchOf(id) { return 'var(--b' + ((rm.branchIdx.get(id) || 0) % BRANCH_COLOURS) + ')'; }
    /** The same colour as #rrggbb, for the colour input. */
    function branchHex(id) {
        const raw = getComputedStyle(el.root).getPropertyValue('--b' + ((rm.branchIdx.get(id) || 0) % BRANCH_COLOURS)).trim();
        return /^#[0-9a-f]{6}$/i.test(raw) ? raw.toLowerCase() : '#569cd6';
    }

    // ---- folding (DEC-010): the children of a folded node are hidden; the state is view state, not part of the file ------------------
    function childrenIndex() {
        const kids = new Map();
        rm.snap.nodes.forEach(function (n) {
            if (!n.parent) return;
            if (!kids.has(n.parent)) kids.set(n.parent, []);
            kids.get(n.parent).push(n.id);
        });
        return kids;
    }
    /** Ids hidden by folded ancestors; the root is never hidden and never folded. */
    function hiddenIds() {
        const hidden = new Set();
        if (!rm.snap || !rm.collapsed.size) return hidden;
        const kids = childrenIndex(), rootId = rm.snap.nodes[0].id;
        rm.collapsed.forEach(function (id) {
            if (id === rootId || !rm.snap.byId.has(id)) return;
            const stack = (kids.get(id) || []).slice();
            while (stack.length) {
                const cur = stack.pop();
                if (hidden.has(cur)) continue;
                hidden.add(cur);
                (kids.get(cur) || []).forEach(function (k) { stack.push(k); });
            }
        });
        return hidden;
    }
    /** Number of descendants per node id, from one pass over the tree. */
    function descendantCounts() {
        const kids = childrenIndex(), counts = new Map();
        const count = function (id, depth) {
            if (counts.has(id)) return counts.get(id);
            let total = 0;
            if (depth < 1000) (kids.get(id) || []).forEach(function (k) { total += 1 + count(k, depth + 1); });
            counts.set(id, total);
            return total;
        };
        rm.snap.nodes.forEach(function (n) { count(n.id, 0); });
        return counts;
    }
    function toggleFold(id) {
        if (!rm.snap || !rm.snap.byId.has(id)) return;
        if (rm.collapsed.has(id)) rm.collapsed.delete(id); else rm.collapsed.add(id);
        A.closeMenu();
        const hidden = hiddenIds();
        if (rm.selected && hidden.has(rm.selected)) { rm.selected = id; A.fillPanel(); }
        refreshTree();
        saveSoon();
    }
    function collapseAll() {
        if (!rm.snap) return;
        const kids = childrenIndex(), rootId = rm.snap.nodes[0].id;
        rm.collapsed = new Set();
        rm.snap.nodes.forEach(function (n) { if (n.id !== rootId && kids.has(n.id)) rm.collapsed.add(n.id); });
        A.closeMenu();
        if (rm.selected && hiddenIds().has(rm.selected)) {
            let cur = nodeById(rm.selected);
            while (cur && hiddenIds().has(cur.id)) cur = nodeById(cur.parent);
            rm.selected = cur ? cur.id : rootId;
            A.fillPanel();
        }
        refreshTree();
        saveSoon();
    }
    function expandAll() {
        if (!rm.collapsed.size) return;
        rm.collapsed = new Set();
        A.closeMenu();
        refreshTree();
        saveSoon();
    }
    /** Focus (REQ-011): the path from the root to the node and the node itself are unfolded, every other node that has children is
     *  folded. So the node's children show one level deep, the siblings along the path stay on the map, and nothing is hidden except
     *  by folding. View state only: the file is not touched. */
    function focusNode(id) {
        if (!rm.snap || !rm.snap.byId.has(id)) return;
        const kids = childrenIndex(), rootId = rm.snap.nodes[0].id, open = new Set();
        for (let cur = nodeById(id), guard = 0; cur && guard++ < 1000; cur = cur.parent ? nodeById(cur.parent) : null) open.add(cur.id);
        rm.collapsed = new Set();
        rm.snap.nodes.forEach(function (n) { if (n.id !== rootId && kids.has(n.id) && !open.has(n.id)) rm.collapsed.add(n.id); });
        A.closeMenu();
        A.select(id);
        refreshTree();
        const p = rm.positions[id];
        if (p) {
            const size = A.viewSize();
            rm.view.x = size.w / 2 - p.x * rm.view.scale;
            rm.view.y = size.h / 2 - p.y * rm.view.scale;
            A.applyView();
        }
        saveSoon();
    }
    /** Unfolds the ancestors of a node so that it is shown; true when something changed. */
    function reveal(id) {
        let changed = false, cur = nodeById(id), guard = 0;
        while (cur && cur.parent && guard++ < 1000) {
            if (rm.collapsed.has(cur.parent)) { rm.collapsed.delete(cur.parent); changed = true; }
            cur = nodeById(cur.parent);
        }
        if (changed) refreshTree();
        return changed;
    }
    function refreshTree() {
        A.syncNodes();
        relayout();
        A.syncSelection();
    }

    function layoutNodes() {
        const hidden = hiddenIds();
        return rm.snap.nodes.filter(function (n) { return !hidden.has(n.id); }).map(function (n) {
            const move = rm.drag && rm.drag.id === n.id ? rm.drag : rm.moves[n.id];
            return move ? Object.assign({}, n, { x: move.x, y: move.y }) : n;
        });
    }
    function relayout() {
        if (!rm.snap) return;
        const result = Layout.compute({
            nodes: layoutNodes(),
            layouts: rm.snap.layouts,
            size: function (node) { return rm.sizes[node.id] || Layout.estimateSize(node, node.id === rm.snap.nodes[0].id); }
        });
        rm.positions = result.positions;
        rm.els.forEach(function (entry, id) {
            const p = rm.positions[id];
            if (!p) return;
            entry.wrap.style.left = p.x + 'px';
            entry.wrap.style.top = p.y + 'px';
            // The arrow sits on the outer edge: the left one for a node that lies to the left of its parent.
            const own = nodeById(id), parentAt = own && own.parent ? rm.positions[own.parent] : null;
            entry.wrap.classList.toggle('arrow-left', !!parentAt && p.x < parentAt.x - 1);
        });
        drawLines();
    }

    function curve(a, b) {
        const dx = b.x - a.x, dy = b.y - a.y;
        if (Math.abs(dx) >= Math.abs(dy)) {
            const mid = (a.x + b.x) / 2;
            return 'M ' + a.x + ' ' + a.y + ' C ' + mid + ' ' + a.y + ', ' + mid + ' ' + b.y + ', ' + b.x + ' ' + b.y;
        }
        const mid = (a.y + b.y) / 2;
        return 'M ' + a.x + ' ' + a.y + ' C ' + a.x + ' ' + mid + ', ' + b.x + ' ' + mid + ', ' + b.x + ' ' + b.y;
    }
    function addPath(d, color, dashed, kind) {
        const path = document.createElementNS(NS, 'path');
        path.setAttribute('d', d);
        path.setAttribute('fill', 'none');
        path.style.stroke = color;
        path.setAttribute('stroke-width', dashed ? '1.5' : '2');
        path.setAttribute('stroke-linecap', 'round');
        path.setAttribute('data-line', kind);
        if (dashed) path.setAttribute('stroke-dasharray', '6 6');
        el.svg.appendChild(path);
        return path;
    }
    function drawLines() {
        while (el.svg.firstChild) el.svg.removeChild(el.svg.firstChild);
        if (el.linkX && el.linkX.parentNode) el.linkX.parentNode.removeChild(el.linkX);
        const snap = rm.snap;
        drawBranchLines(snap);
        const chosen = drawLinkLines(snap);
        if (rm.selLink && !chosen) rm.selLink = '';
        if (chosen) showLinkRemover(chosen);
        if (rm.connect) drawConnectLine();
    }
    /** A line from every node to its parent. */
    function drawBranchLines(snap) {
        snap.nodes.forEach(function (n) {
            const a = rm.positions[n.parent], b = rm.positions[n.id];
            if (a && b) addPath(curve(a, b), n.color || branchOf(n.id), false, 'tree');
        });
    }
    /** The logical connections; returns the selected one with its two ends, or null. */
    function drawLinkLines(snap) {
        let chosen = null;
        snap.links.forEach(function (l) {
            const a = rm.positions[l.from], b = rm.positions[l.to];
            if (!a || !b) return;
            const picked = rm.selLink === l.from + '|' + l.to;
            const line = addPath(curve(a, b), picked ? 'var(--accent-primary)' : 'var(--rm-muted)', true, 'link');
            if (picked) { line.setAttribute('stroke-width', '2.5'); chosen = { l: l, a: a, b: b }; }
            // A wide invisible line over it, so that a connection is easy to hit with the pointer (REQ-015).
            const hit = addPath(curve(a, b), 'transparent', false, 'link-hit');
            hit.setAttribute('data-from', l.from);
            hit.setAttribute('data-to', l.to);
        });
        return chosen;
    }
    function showLinkRemover(chosen) {
        el.linkX = h('button', { class: 'rm-linkx', type: 'button', title: 'Remove this connection', 'aria-label': 'Remove this connection', 'data-from': chosen.l.from, 'data-to': chosen.l.to,
            style: 'left:' + (chosen.a.x + chosen.b.x) / 2 + 'px;top:' + (chosen.a.y + chosen.b.y) / 2 + 'px;',
            onClick: function (event) { event.stopPropagation(); removeSelectedLink(); } }, icon('close'));
        el.world.appendChild(el.linkX);
    }
    /** The line being dragged from a node's arrow. */
    function drawConnectLine() {
        const from = rm.positions[rm.connect.from];
        if (from) addPath('M ' + from.x + ' ' + from.y + ' L ' + rm.connect.x + ' ' + rm.connect.y, 'var(--accent-primary)', true, 'connect');
    }
    /** Selects a logical connection (REQ-015): the line is highlighted and shows a cross in the middle. */
    function selectLink(from, to) {
        if (rm.selected) A.select('');
        rm.selLink = from + '|' + to;
        A.closeMenu();
        drawLines();
    }
    function clearLink() {
        if (!rm.selLink) return;
        rm.selLink = '';
        drawLines();
    }
    function removeSelectedLink() {
        const parts = rm.selLink.split('|');
        if (parts.length !== 2) return;
        rm.selLink = '';
        send('unlink', { from: parts[0], to: parts[1] });
        drawLines();
    }
    function elapsedText(job) {
        if (!job || !job.startedAt) return '';
        const total = Math.max(0, Math.floor(Date.now() / 1000 - job.startedAt));
        return Math.floor(total / 60) + ':' + String(total % 60).padStart(2, '0');
    }
    function renderStatus() {
        const snap = rm.snap, box = el.status;
        box.textContent = '';
        box.classList.remove('warn');
        el.elapsed = null;
        if (snap.job || snap.status === 'researching') {
            const job = snap.job;
            const parts = job ? [job.label || 'Researching', job.step].filter(Boolean).join(' · ') : 'Researching…';
            el.elapsed = h('span', { class: 'rm-elapsed' }, job ? elapsedText(job) : '');
            box.appendChild(h('span', { class: 'rm-spin', 'aria-hidden': 'true' }));
            box.appendChild(h('span', { class: 'rm-status-text', title: parts }, parts));
            box.appendChild(el.elapsed);
            box.appendChild(h('button', { class: 'rm-chip-btn', type: 'button', 'data-act': 'stop', title: 'Stop the research' }, icon('stop'), 'Stop'));
            box.lastChild.addEventListener('click', function () { send('cancel'); });
            box.hidden = false;
            box.setAttribute('data-state', 'researching');
            startTicker();
            return;
        }
        stopTicker();
        if (snap.status === 'incomplete') {
            const reason = snap.incomplete || 'The research stopped early.';
            box.classList.add('warn');
            box.appendChild(h('span', { class: 'rm-status-text', title: reason }, 'Incomplete · ' + reason));
            box.appendChild(h('button', { class: 'rm-chip-btn', type: 'button', 'data-act': 'continue', title: 'Continue the research' }, icon('play'), 'Continue'));
            box.lastChild.addEventListener('click', function () { send('continue'); });
            box.hidden = false;
            box.setAttribute('data-state', 'incomplete');
            return;
        }
        box.hidden = true;
        box.removeAttribute('data-state');
    }
    function startTicker() {
        if (rm.ticker) return;
        rm.ticker = setInterval(function () {
            if (!rm.active || !rm.snap || !rm.snap.job || !el.elapsed) return;
            el.elapsed.textContent = elapsedText(rm.snap.job);
        }, 1000);
    }
    function stopTicker() {
        if (rm.ticker) { clearInterval(rm.ticker); rm.ticker = 0; }
    }

    function renderQueries() {
        const queries = rm.snap.webQueries;
        el.queriesBtn.hidden = queries.length === 0;
        el.queryCount.textContent = String(queries.length);
        el.popover.textContent = '';
        el.popover.appendChild(h('h3', null, 'Web searches (' + queries.length + ')'));
        el.popover.appendChild(h('ol', null, queries.map(function (q) { return h('li', null, q); })));
        if (!queries.length) closeQueries();
    }
    function toggleQueries() { if (rm.queriesOpen) closeQueries(); else { A.closeExport(); rm.queriesOpen = true; el.popover.hidden = false; } }
    function closeQueries() { rm.queriesOpen = false; el.popover.hidden = true; }
})(/** @type {any} */ (window).MVResearchMapView);
