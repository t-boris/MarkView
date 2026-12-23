// Research map: node cards, their diagram or picture, shape and size, and resizing.
(function (A) {
    'use strict';
    if (!A.ready) return;   // the page has no editor area, or no layout engine (the first part returned early): nothing to set up
    const {
        CARD_BOX, HANDLES, LIMITS, NODE_ICONS, NS, SHAPE_FIT, SHAPE_IDS, branchIndexes, branchOf, clamp, descendantCounts, el,
        fillVisual, h, hiddenIds, icon, mix, nodeById, now, readableOn, relayout, rm, send, setGlyph, setThumb, toast,
        toggleFold, visualOf
    } = A;
    Object.assign(A, { boxOf, capturePointer, expandVisual, remeasure, startResize, syncNodes, syncVisual });

    function syncNodes() {
        const snap = rm.snap;
        rm.branchIdx = branchIndexes(snap.nodes);
        const rootId = snap.nodes[0].id;
        const present = new Set();
        const counts = descendantCounts();
        snap.nodes.forEach(function (n) {
            present.add(n.id);
            const entry = rm.els.get(n.id) || makeNode(n.id);
            syncCard(entry, n, rootId, counts.get(n.id) || 0);
        });
        // Hidden nodes are not laid out and not measured.
        const hidden = hiddenIds();
        rm.els.forEach(function (entry, id) { entry.wrap.hidden = hidden.has(id); });
        removeGoneCards(present);
        measureCards(hidden);
    }
    /** Brings one card up to date with its node; `below` is the number of its descendants. */
    function syncCard(entry, n, rootId, below) {
        const colour = branchOf(n.id);
        const isRoot = n.id === rootId, isBranch = n.parent === rootId;
        const own = n.color;
        entry.wrap.classList.toggle('is-root', isRoot);
        entry.btn.className = 'rm-node' + (isRoot ? ' root' : (isBranch ? ' branch' : '')) + (own ? ' has-color' : '');
        const title = (rm.pending[n.id] && rm.pending[n.id].fields.title) || n.title;
        if (entry.label.textContent !== title) entry.label.textContent = title;
        syncVisual(entry, n, title);
        syncLead(entry, n);
        syncCardLabels(entry, n, title);
        syncCardColour(entry, own, colour);
        entry.tri.hidden = false;
        syncFoldToggle(entry, { title: title, below: below, isRoot: isRoot, folded: below > 0 && !isRoot && rm.collapsed.has(n.id) });
    }
    /** Icon and number badge before the title (REQ-008). */
    function syncLead(entry, n) {
        entry.badge.hidden = n.number == null;
        entry.badge.textContent = n.number == null ? '' : String(n.number);
        setGlyph(entry.glyph, n.icon);
        setThumb(entry, n.id, n.image);
        entry.lead.hidden = n.number == null && !n.icon && entry.thumb.hidden;
    }
    function syncCardLabels(entry, n, title) {
        const spoken = (n.number == null ? '' : 'Number ' + n.number + '. ') + (n.icon && NODE_ICONS[n.icon] ? n.icon + ' icon. ' : '') + (n.image ? 'With a picture. ' : '');
        entry.btn.setAttribute('aria-label', spoken + title + '. Select node; arrow keys move the node');
        entry.tri.setAttribute('aria-label', 'Actions for node “' + title + '”');
    }
    function syncCardColour(entry, own, colour) {
        // The wrap carries the colour: the node and its fold toggle both use it.
        entry.wrap.style.setProperty('--branch', own || colour);
        entry.btn.style.setProperty('--tint', own ? mix(own, '#ffffff', 0.14) : '');
        entry.btn.style.setProperty('--tint-dark', own ? mix(own, '#252526', 0.22) : '');
        // The badge text reads on the node's own colour, and on the theme's branch colour otherwise.
        entry.btn.style.setProperty('--badge-ink', own ? readableOn(own) : '');
    }
    /** Fold toggle: only a node with children has one; a folded node says how many nodes it hides. */
    function syncFoldToggle(entry, fold) {
        const below = fold.below, folded = fold.folded, title = fold.title;
        entry.fold.hidden = below === 0 || fold.isRoot;
        entry.fold.classList.toggle('folded', folded);
        entry.fold.setAttribute('aria-expanded', folded ? 'false' : 'true');
        entry.fold.title = folded ? 'Show ' + below + ' hidden ' + (below === 1 ? 'node' : 'nodes') : 'Fold the ' + (below === 1 ? 'child node' : 'child nodes') + ' of this node';
        entry.fold.setAttribute('aria-label', (folded ? 'Expand “' : 'Collapse “') + title + '”');
        entry.fold.textContent = '';
        if (folded) entry.fold.appendChild(document.createTextNode('+' + below));
        else entry.fold.appendChild(icon('chevron'));
    }
    function removeGoneCards(present) {
        rm.els.forEach(function (entry, id) {
            if (present.has(id)) return;
            if (rm.menu === id) A.closeMenu();
            entry.wrap.remove();
            rm.els.delete(id);
        });
    }
    /** Shapes and given sizes, then measure: the layout needs the real sizes, and the labels are in by now. */
    function measureCards(hidden) {
        rm.sizes = {};
        rm.els.forEach(function (entry, id) {
            if (hidden.has(id)) return;
            const node = nodeById(id);
            if (node) applyBox(entry, node, boxOf(node));
            const w = entry.btn.offsetWidth, hgt = entry.btn.offsetHeight;
            if (w > 0 && hgt > 0) rm.sizes[id] = { w: w, h: hgt };
        });
    }

    // ---- diagram and image nodes on the card ----------------------------------------------------------------------------------------
    function syncVisual(entry, node, title) {
        const v = visualOf(node);
        entry.btn.classList.toggle('is-visual', !!v);
        entry.wrap.classList.toggle('visual', !!v);
        if (!v) {
            entry.vis.hidden = true;
            if (entry.vis._vk) { entry.vis.textContent = ''; entry.vis._vk = ''; }
            entry.btn.removeAttribute('title');
            return;
        }
        entry.vis.hidden = false;
        entry.btn.title = title;
        fillVisual(entry.vis, v, CARD_BOX, title, function () { remeasure(node.id); });
    }
    /** Opens the diagram or picture of a node in the full-screen viewer of the Markdown preview (wheel zoom, drag, Fit, 100%, Esc). */
    function expandVisual(id) {
        const entry = rm.els.get(id), node = nodeById(id), v = visualOf(node);
        if (!entry || !v) return;
        if (typeof openDiagramViewer !== 'function') { toast('The full-screen viewer is not available.'); return; }
        const holder = entry.vis;
        if (v.kind === 'diagram') {
            const svg = holder.querySelector('svg');
            if (svg) openDiagramViewer(svg);
            else toast(holder.classList.contains('error') ? 'This diagram could not be drawn.' : 'The diagram is still being drawn.');
            return;
        }
        const img = holder.querySelector('img');
        if (!img || !img.naturalWidth) { toast('The image is not loaded.'); return; }
        // The viewer shows an SVG: the picture goes into one at its natural size.
        const svg = document.createElementNS(NS, 'svg');
        svg.setAttribute('viewBox', '0 0 ' + img.naturalWidth + ' ' + img.naturalHeight);
        const image = document.createElementNS(NS, 'image');
        image.setAttribute('href', img.currentSrc || img.src);
        image.setAttribute('width', String(img.naturalWidth));
        image.setAttribute('height', String(img.naturalHeight));
        svg.appendChild(image);
        openDiagramViewer(svg);
    }

    // ---- shape and size of a node (REQ-009, DEC-012) ------------------------------------------------------------------------------
    /** The width and height that count now: the resize being dragged, else a size sent and not yet confirmed, else the stored one (null is automatic). */
    function boxOf(node) {
        const live = rm.resize && rm.resize.id === node.id ? rm.resize : rm.boxes[node.id];
        return live ? { width: live.width, height: live.height } : { width: node.width, height: node.height };
    }

    /**
     * Gives a node card its shape and size. A width is exact (the title wraps inside it); a height is a floor (the card
     * is never lower than its title). Ellipse and diamond keep the title in the rectangle inscribed in the shape, so their
     * size is worked out here from the measured title. Sets entry.autoH, the height the card would have with no height given.
     */
    function applyBox(entry, node, box) {
        const wrap = entry.wrap;
        // A card that shows a diagram or picture is always the rounded rectangle.
        const shape = visualOf(node) ? '' : node.shape, fit = SHAPE_FIT[shape];
        SHAPE_IDS.forEach(function (id) { wrap.classList.toggle('shape-' + id, id !== 'rounded' && id === shape); });
        syncShapeOutline(entry, shape);
        clearSize(entry, box, !!fit);
        if (fit) sizeInscribed(entry, box, fit);
        else sizeRectangle(entry, box);
    }
    /** The diamond is drawn as an outline inside the card; no other shape needs one. */
    function syncShapeOutline(entry, shape) {
        if (shape === 'diamond' && !entry.shapeSvg) {
            const svg = document.createElementNS(NS, 'svg');
            svg.setAttribute('class', 'rm-shape');
            svg.setAttribute('viewBox', '0 0 100 100');
            svg.setAttribute('preserveAspectRatio', 'none');
            svg.setAttribute('aria-hidden', 'true');
            const polygon = document.createElementNS(NS, 'polygon');
            polygon.setAttribute('points', '50,1 99,50 50,99 1,50');
            svg.appendChild(polygon);
            entry.btn.insertBefore(svg, entry.btn.firstChild);
            entry.shapeSvg = svg;
        } else if (shape !== 'diamond' && entry.shapeSvg) {
            entry.shapeSvg.remove();
            entry.shapeSvg = null;
        }
    }
    /** Removes the size of the previous pass and marks which sides are given. */
    function clearSize(entry, box, shaped) {
        entry.wrap.style.width = '';
        entry.btn.style.minHeight = '';
        entry.body.style.maxWidth = '';
        entry.wrap.classList.toggle('has-w', box.width != null || shaped);
        entry.btn.classList.toggle('boxed', box.height != null || shaped);
        entry.autoH = 0;
    }
    function sizeRectangle(entry, box) {
        if (box.width != null) entry.wrap.style.width = box.width + 'px';
        if (box.height != null) {
            entry.autoH = entry.btn.offsetHeight;
            entry.btn.style.minHeight = box.height + 'px';
        }
    }
    /** Ellipse and diamond: measure the title where it wraps (at its own maximum, or inside the given width), then size the shape around it. */
    function sizeInscribed(entry, box, fit) {
        const wrap = entry.wrap, btn = entry.btn, body = entry.body;
        const width = box.width, height = box.height;
        const textMax = width != null ? Math.max(24, Math.round(width * fit.k) - 2 * fit.padX) : fit.maxText;
        wrap.style.width = 'max-content';
        body.style.maxWidth = textMax + 'px';
        const tw = body.offsetWidth, th = body.offsetHeight;
        if (!tw || !th) { wrap.style.width = ''; return; } // not on screen: nothing to measure; the layout estimates
        const autoW = Math.max(fit.minW, Math.ceil(tw / fit.k) + 2 * fit.padX);
        entry.autoH = Math.max(fit.minH, Math.ceil(th / fit.k) + 2 * fit.padY);
        wrap.style.width = (width != null ? width : autoW) + 'px';
        btn.style.minHeight = Math.max(entry.autoH, height || 0) + 'px';
    }

    /** Applies a size that is changing (a drag, a double click) to one node, then lays the map out again. */
    function remeasure(id) {
        const entry = rm.els.get(id), node = nodeById(id);
        if (!entry || !node) return;
        applyBox(entry, node, boxOf(node));
        const w = entry.btn.offsetWidth, hgt = entry.btn.offsetHeight;
        if (w > 0 && hgt > 0) rm.sizes[id] = { w: w, h: hgt };
        relayout();
    }

    /** setPointerCapture keeps a drag's events coming to its target; without it the drag still works through the window's listeners. */
    function capturePointer(target, pointerId) {
        try {
            target.setPointerCapture(pointerId);
        } catch (e) {
            console.debug('research map: dragging without pointer capture (a synthetic pointer has none)', e.name);
        }
    }

    /** Dragging a handle resizes the node around its centre (the layout decides where the centre is). One update is sent on release. */
    function startResize(event, id, dir) {
        const entry = rm.els.get(id), node = nodeById(id);
        if (!entry || !node) return;
        event.preventDefault();
        const drag = resizeDrag(event, entry, node, dir);
        let active = false, cancelled = false;
        capturePointer(event.target, event.pointerId);
        const onKey = function (e) {
            if (e.key !== 'Escape' || !active) return;
            cancelled = true;
            e.preventDefault();
            finish(null);
        };
        const stop = A.listen(function (e) {
            if (!active) {
                if (Math.hypot(e.clientX - drag.x, e.clientY - drag.y) <= 3) return;
                active = true;
                A.closeMenu();
            }
            previewResize(id, drag, e);
        }, function (e) { finish(e); });
        window.addEventListener('keydown', onKey, true);
        function finish(e) {
            stop();
            window.removeEventListener('keydown', onKey, true);
            el.readout.hidden = true;
            if (!active) return;
            rm.lastDragEnd = now();
            endResize(id, entry, drag, cancelled || !!(e && e.type === 'pointercancel'));
        }
    }
    /** Keeps the dragged size, or goes back to the stored one when the drag was cancelled. */
    function endResize(id, entry, drag, cancelled) {
        const live = rm.resize;
        rm.resize = null;
        if (cancelled || !live) { remeasure(id); return; }
        commitResize(id, entry, drag, live);
    }
    /** What a resize starts from: the pointer, the card's size in map units, the stored size and the sides the handle moves. */
    function resizeDrag(event, entry, node, dir) {
        const rect = entry.btn.getBoundingClientRect(), scale = rm.view.scale;
        return {
            x: event.clientX, y: event.clientY, w: rect.width / scale, h: rect.height / scale, scale: scale,
            before: boxOf(node),
            horizontal: dir.indexOf('e') >= 0 || dir.indexOf('w') >= 0,
            vertical: dir.indexOf('n') >= 0 || dir.indexOf('s') >= 0,
            sx: dir.indexOf('w') >= 0 ? -1 : 1,
            sy: dir.indexOf('n') >= 0 ? -1 : 1
        };
    }
    function previewResize(id, drag, event) {
        const dx = event.clientX - drag.x, dy = event.clientY - drag.y;
        rm.resize = {
            id: id,
            width: drag.horizontal ? clamp(Math.round(drag.w + 2 * drag.sx * dx / drag.scale), LIMITS.width[0], LIMITS.width[1]) : drag.before.width,
            height: drag.vertical ? clamp(Math.round(drag.h + 2 * drag.sy * dy / drag.scale), LIMITS.height[0], LIMITS.height[1]) : drag.before.height
        };
        remeasure(id);
        const size = rm.sizes[id];
        el.readout.hidden = false;
        el.readout.textContent = size ? 'w ' + Math.round(size.w) + ' · h ' + Math.round(size.h) : '';
    }
    function commitResize(id, entry, drag, live) {
        const fields = {};
        if (drag.horizontal) fields.width = live.width;
        // A height at or below the height of the title is no height at all.
        if (drag.vertical) fields.height = entry.autoH && live.height <= entry.autoH ? null : live.height;
        rm.boxes[id] = {
            width: drag.horizontal ? fields.width : drag.before.width,
            height: drag.vertical ? fields.height : drag.before.height
        };
        remeasure(id);
        send('update', Object.assign({ id: id }, fields));
    }

    function makeNode(id) {
        const badge = h('span', { class: 'rm-badge', hidden: true });
        const glyph = h('span', { class: 'rm-glyph', hidden: true, 'aria-hidden': 'true' });
        const thumb = h('img', { class: 'rm-thumb', alt: '', hidden: true, draggable: 'false' });
        const lead = h('span', { class: 'rm-lead', hidden: true }, badge, glyph, thumb);
        const label = h('span', { class: 'rm-label' });
        const visual = h('span', { class: 'rm-vis', hidden: true });
        const body = h('span', { class: 'rm-body' }, lead, label, visual);
        const btn = h('button', { class: 'rm-node', type: 'button', 'aria-pressed': 'false' }, body);
        const tri = h('button', { class: 'rm-tri', type: 'button', title: 'Node menu: AI actions, add, connect, arrange, delete', 'aria-haspopup': 'true', 'aria-expanded': 'false' }, '⋯');
        const fold = h('button', { class: 'rm-fold', type: 'button', hidden: true, 'aria-expanded': 'true' });
        // The arrow on the outer edge: dragged onto another node it makes that node a child of this one (REQ-015, DEC-016).
        const arrow = h('button', { class: 'rm-arrow', type: 'button', tabindex: '-1', title: 'Drag onto another node to make it a child of this node', 'aria-label': 'Drag onto another node to make it a child of this node' }, '→');
        // Eight resize handles, shown on the selected node only (REQ-009). A double click on any of them makes the size automatic.
        const handles = HANDLES.map(function (dir) {
            const handle = h('span', { class: 'rm-handle', 'data-h': dir, 'aria-hidden': 'true', hidden: true });
            handle.addEventListener('dblclick', function (event) {
                event.stopPropagation();
                const node = nodeById(id);
                if (!node) return;
                const current = boxOf(node);
                if (current.width == null && current.height == null) return;
                rm.boxes[id] = { width: null, height: null };
                remeasure(id);
                send('update', { id: id, width: null, height: null });
            });
            return handle;
        });
        const wrap = h('div', { class: 'rm-node-wrap', 'data-id': id }, btn, tri, fold, arrow, handles);
        const entry = { wrap: wrap, btn: btn, body: body, tri: tri, fold: fold, arrow: arrow, lead: lead, badge: badge, glyph: glyph, thumb: thumb, label: label, vis: visual, handles: handles, shapeSvg: null, autoH: 0 };
        // A double click on a diagram or picture opens it full screen (REQ-012).
        btn.addEventListener('dblclick', function () {
            const node = nodeById(id);
            if (node && visualOf(node)) expandVisual(id);
        });
        fold.addEventListener('click', function (event) {
            event.stopPropagation();
            toggleFold(id);
        });
        btn.addEventListener('click', function () {
            if (now() - rm.lastDragEnd < 60) return;
            A.select(id);
        });
        tri.addEventListener('click', function (event) {
            event.stopPropagation();
            if (rm.menu === id) A.closeMenu(); else A.openMenu(id);
        });
        el.world.appendChild(wrap);
        rm.els.set(id, entry);
        return entry;
    }
})(/** @type {any} */ (window).MVResearchMapView);
