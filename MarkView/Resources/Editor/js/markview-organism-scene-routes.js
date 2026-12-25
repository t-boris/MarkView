// Route lines drawn over the stage for system bundles and message delivery.
(function (/** @type {any} */ S, M) {
    'use strict';

    /** @type {any} */ const kit = S.kit = S.kit || {};

    // Project on the current camera in both renderers. This layer has no layout or
    // camera setters. Every aggregate keeps the individual operation identities.
    //
    // A route is a muted line with no label until it is lit: selected, under the pointer, or at an organ or an
    // outside node that is selected or under the pointer. A route to the outside ends at the drawn node of its
    // peer. When that node is not drawn, or the other organ is filtered out, the route is a short stub that points
    // away from the body and carries the name of what it leads to; a stub with no room for its name is not drawn.
    function systemLayer(host, callbacks) {
        const layer = document.createElement('div');
        layer.className = 'organism-route-map organism-system-map';
        host.append(layer);
        const view = { layer, callbacks, parts: [], /** @type {any} */ hovered: null };
        /**
         * @param {any} layout
         * @param {(p: any) => ({ x: number, y: number }|null)} screen
         * @param {{ placer: any, center: { x: number, y: number }|null, outside: (id: string) => ({ x: number, y: number }|null),
         *     organDisc: (moduleId: string) => ({ x: number, y: number, r: number }|null), lit: (bundle: any) => boolean }} stage
         */
        function project(layout, screen, stage) {
            if (!view.parts.length || !layout) return;
            for (const part of view.parts) projectPart(view, part, { layout, screen, stage });
        }
        return { set: bundles => setBundles(view, bundles), project, hover: point => hoverRoute(view, point),
            remove: () => layer.remove() };
    }

    const icons = { transport: '→', control: '⇢', foundation: '⊥', contracts: '◇',
        state: '▣', exchange: '↗', protection: '⬡' };

    function setBundles(view, bundles) {
        view.layer.replaceChildren();
        view.parts.length = 0;
        view.hovered = null;
        for (const bundle of bundles.slice(0, 40)) addBundle(view, bundle);
    }

    function addBundle(view, bundle) {
        const row = bundle.entries[0];
        const line = document.createElement('div');
        const label = document.createElement('button');
        label.type = 'button';
        const kind = ' is-' + row.layer + (bundle.emphasis ? ' is-current' : '');
        line.className = 'organism-route-line' + kind + (bundle.both ? ' is-both' : '');
        label.className = 'organism-route-label' + kind;
        label.dataset.systemMarker = row.layer;
        label.dataset.mechanism = row.mechanism;
        nameBundle(label, bundle);
        label.addEventListener('click', () => view.callbacks.onSystemMarker(bundle));
        view.layer.append(line, label);
        view.parts.push({ line, label, bundle, a: null, b: null });
    }

    function bundleName({ entries }) {
        const row = entries[0];
        if (row.access) {
            return (entries.length > 1 ? entries.length + ' × ' : '') +
                (row.access.role === 'Write' ? 'Write → ' + row.label : row.label + ' → ' + row.access.role);
        }
        if (entries.length > 1) return entries.length + ' × ' + row.mechanism;
        if (row.layer === 'transport') return row.mechanism + ' · ' + row.label;
        return row.layer === 'state' ? row.points[0].role + ' · ' + row.label : row.label;
    }

    function bundleDirection(bundle) {
        if (bundle.both) return ' ⇄ ';
        return ['contracts', 'foundation'].includes(bundle.entries[0].layer) ? ' — ' : ' → ';
    }

    // Where a route with one drawn end goes, or comes from.
    function bundleContinuation(bundle) {
        const { start, end, hidden } = bundle;
        if (hidden) return (bundle.from ? ' · to ' : ' · from ') + hidden;
        const open = (!bundle.from || !bundle.to) && !['protection', 'state'].includes(bundle.layer);
        return open ? ' · ' + (!bundle.from ? start : end) : '';
    }

    function reachedOrigin(bundle) {
        if (bundle.observed === undefined) return '';
        return bundle.observed ? 'Reached · ' : 'Code · ';
    }

    function nameBundle(label, bundle) {
        const { entries, start, end, hidden } = bundle;
        const row = entries[0];
        const name = bundleName(bundle);
        const continuation = bundleContinuation(bundle);
        const origin = reachedOrigin(bundle);
        if (bundle.observed !== undefined) label.dataset.reached = String(bundle.observed);
        const text = (row.check ? row.mechanism + ' · ' : '') + name;
        // Keep the far endpoint readable when the operation label is truncated.
        label.textContent = icons[row.layer] + ' ' + origin +
            (hidden ? (bundle.from ? 'to ' : 'from ') + hidden + ' · ' + text : text + continuation);
        label.title = row.check ? origin + row.mechanism + ' · ' + name + ' · ' + M.siteKey(row.check.source) :
            start + bundleDirection(bundle) + end + ' · ' + name + continuation;
        label.setAttribute('aria-label', label.title);
    }

    function endpoint({ layout, screen }, id, pin) {
        const p = (pin && layout.functionPositions?.[pin]?.position) || layout.modulePositions[id]?.position;
        return p && screen(p);
    }

    function routeLabelSize(placer, label) {
        const known = placer.known(label.className, label.textContent, '');
        if (known) return known;
        label.hidden = false;
        const size = placer.measure(label, label.className, label.textContent, '') ||
            { w: Math.min(210, label.textContent.length * 6.6 + 18), h: 26 };
        label.hidden = true;
        return size;
    }

    /** @param {{ w: number, h: number }} size @param {number} x @param {number} y */
    const boxAt = (size, x, y) => {
        const halfW = size.w / 2, halfH = size.h / 2;
        return { l: x - halfW, r: x + halfW, t: y - halfH, b: y + halfH };
    };

    function projectPart(view, part, stageView) {
        const { line, label, bundle } = part;
        const stage = stageView.stage;
        part.a = part.b = null;
        line.hidden = label.hidden = true;
        const ends = drawnEnds(stageView, bundle);
        const near = ends.a || ends.b;
        if (!near && !bundle.emphasis) return;
        const lit = bundle.emphasis || view.hovered === bundle || stage.lit(bundle);
        const size = routeLabelSize(stage.placer, label);
        const route = near ? completeRoute(stage, bundle, { ...ends, near, size }) : null;
        if (!route) {
            const anchor = near || stage.center;
            if (bundle.emphasis && anchor) {
                const box = selectedRouteBox(stage, size, anchor.x, anchor.y - 24);
                if (box) showLabel(stage.placer, label, box);
            }
            return;
        }
        const { a, b, stub } = route;
        const box = route.box || (lit ? litBox(stage, bundle, { a, b, size }) : null);
        if (box) showLabel(stage.placer, label, box);
        drawLine(line, { a, b, lit, stub });
        part.a = a;
        part.b = b;
    }

    // A protection or state route with no target stays at its source.
    function drawnEnds(stageView, bundle) {
        const a = endpoint(stageView, bundle.from, bundle.fromFunction);
        const b = endpoint(stageView, bundle.to, bundle.toFunction);
        const single = !bundle.to && ['protection', 'state'].includes(bundle.layer);
        return { a, b: single ? a : b };
    }

    // The far end: the drawn node of the outside peer, else a stub that carries the name. Null when
    // the stub has no room for its name; `box` is the place the stub's name already claimed.
    function completeRoute(stage, bundle, { a, b, near, size }) {
        if (a && b) return { a, b, stub: false, box: null };
        let far = bundle.exchangeId ? stage.outside(bundle.exchangeId) : null;
        let box = null;
        const stub = !far;
        if (stub) {
            const placed = stubEnd(stage, bundle, near, size);
            if (!placed) return null;
            far = placed.end;
            box = placed.box;
        }
        return { a: a || far, b: a ? far : b, stub, box };
    }

    // Away from the middle of the body first, then turned aside until the name has room.
    function stubEnd(stage, bundle, near, size) {
        const disc = stage.organDisc(bundle.from || bundle.to) || { x: near.x, y: near.y, r: 10 };
        const c = stage.center || { x: disc.x, y: disc.y + 1 };
        const out = Math.hypot(disc.x - c.x, disc.y - c.y) < 1 ? -Math.PI / 2 : Math.atan2(disc.y - c.y, disc.x - c.x);
        for (const turn of [0, 0.6, -0.6, 1.2, -1.2, 1.9, -1.9]) {
            const ux = Math.cos(out + turn), uy = Math.sin(out + turn);
            const end = { x: disc.x + ux * (disc.r + 40), y: disc.y + uy * (disc.r + 40) };
            const named = boxAt(size, end.x + ux * (size.w / 2 + 4), end.y + uy * (size.h / 2 + 4));
            if (stage.placer.free(named)) return { end, box: named };
        }
        return null;
    }

    // A lit route is named at its middle and steps aside when the place is taken.
    function litBox(stage, bundle, { a, b, size }) {
        const dx = b.x - a.x, dy = b.y - a.y;
        const at = { x: a.x + dx / 2, y: a.y + dy / 2 - 18 };
        for (let k = 0; k < 9; k++) {
            const tryBox = boxAt(size, at.x, at.y + (k % 2 ? 1 : -1) * Math.ceil(k / 2) * 29);
            if (stage.placer.free(tryBox)) return tryBox;
        }
        return bundle.emphasis ? selectedRouteBox(stage, size, at.x, at.y) : null;
    }

    function selectedRouteBox(stage, size, x, y) {
        const step = size.w + 12;
        for (const offset of [0, -step, step, -2 * step, 2 * step]) {
            const box = stage.placer.forced(boxAt(size, x + offset, y));
            if (box) return box;
        }
        return null;
    }

    function showLabel(placer, label, box) {
        placer.take(box);
        label.hidden = false;
        label.style.transform = 'translate(' + (box.l + box.r) / 2 + 'px,' + (box.t + box.b) / 2 + 'px) translate(-50%,-50%)';
    }

    function drawLine(line, { a, b, lit, stub }) {
        const dx = b.x - a.x, dy = b.y - a.y;
        line.hidden = false;
        line.classList.toggle('is-lit', Boolean(lit));
        line.classList.toggle('is-stub', stub);
        line.style.width = Math.hypot(dx, dy) + 'px';
        line.style.transform = 'translate(' + a.x + 'px,' + a.y + 'px) rotate(' + Math.atan2(dy, dx) + 'rad)';
    }

    /**
     * The route under a point of the stage, or none. Lines take no pointer events of their own, so the stage
     * keeps its drag and wheel; the scene asks here when the pointer is over no body.
     * @param {any} view
     * @param {{ x: number, y: number }|null} point
     * @returns {any} the bundle
     */
    function hoverRoute(view, point) {
        let best = null, bestD = 7;
        if (point) for (const { a, b, bundle } of view.parts) {
            if (!a || !b) continue;
            const d = segmentDistance(point, a, b);
            if (d < bestD) { bestD = d; best = bundle; }
        }
        view.hovered = best;
        return best;
    }

    function segmentDistance(point, a, b) {
        const dx = b.x - a.x, dy = b.y - a.y, len2 = dx * dx + dy * dy || 1;
        const t = Math.max(0, Math.min(1, ((point.x - a.x) * dx + (point.y - a.y) * dy) / len2));
        return Math.hypot(point.x - a.x - t * dx, point.y - a.y - t * dy);
    }

    function messageRouteLayer(host, callbacks) {
        const layer = document.createElement('div');
        layer.className = 'organism-route-map';
        host.append(layer);
        const view = { layer, callbacks, parts: [] };
        let previous = null;
        function project(hit, layout, screen) {
            if (hit?.kind !== 'messageRoute' || !layout) hit = null;
            const key = hit && [hit.id, hit.transport, hit.contracts].join('|');
            if (key !== previous) {
                previous = key;
                layer.replaceChildren();
                view.parts.length = 0;
                if (hit) buildMessageRoute(view, hit);
            }
            if (!hit) return;
            const position = id => id ? layout.modulePositions[id]?.position : hit.item.bus.position;
            for (const part of view.parts) placeSegment(part, position, screen);
        }
        return { project, remove: () => layer.remove() };
    }

    function addSegment(view, { from, to, kind, text, action }) {
        const line = document.createElement('div');
        line.className = 'organism-route-line is-' + kind;
        const label = document.createElement('button');
        label.type = 'button';
        label.className = 'organism-route-label is-' + kind;
        label.dataset.routeMarker = kind;
        label.textContent = text;
        label.title = text;
        label.addEventListener('click', () => view.callbacks.onMessageMarker?.(action));
        view.layer.append(line, label);
        view.parts.push({ line, label, from, to, kind });
    }

    function buildMessageRoute(view, hit) {
        const { bus, sender, subject, receivers } = hit.item;
        if (hit.transport) {
            addSegment(view, { from: sender.moduleId, to: null, kind: 'transport',
                text: '↗ ' + bus.displayName + ' · ' + subject.subject, action: 'transport' });
            addDeliveries(view, receivers);
        }
        if (hit.contracts) {
            const code = sender.code || {};
            addSegment(view, { from: sender.moduleId, to: null, kind: 'contracts',
                text: '◇ ' + (code.payload || 'Wire expression'), action: 'contracts' });
        }
    }

    // One possible delivery for each receiving module.
    function addDeliveries(view, receivers) {
        const shown = new Set();
        for (const [index, receiver] of receivers.entries()) {
            const id = receiver.site.moduleId;
            if (shown.has(id)) continue;
            shown.add(id);
            addSegment(view, { from: null, to: id, kind: 'possible',
                text: '⇢ ' + (receiver.site.code?.callback || 'Possible delivery') + ' ?', action: index });
        }
    }

    function placeSegment({ from, to, line, label, kind }, position, screen) {
        const a = position(from), b = position(to);
        const start = a && screen(a), end = b && screen(b);
        label.hidden = line.hidden = !(start && end);
        if (label.hidden) return;
        const dx = end.x - start.x, dy = end.y - start.y;
        const offset = kind === 'contracts' ? 16 : -16;
        line.style.width = Math.hypot(dx, dy) + 'px';
        line.style.transform = 'translate(' + start.x + 'px,' + start.y + 'px) rotate(' + Math.atan2(dy, dx) + 'rad)';
        label.style.transform = 'translate(' + (start.x + dx / 2) + 'px,' + (start.y + dy / 2 + offset) + 'px) translate(-50%,-50%)';
    }

    Object.assign(kit, { systemLayer, messageRouteLayer });
})(window['MVOrganismScene'] = window['MVOrganismScene'] || {}, window['MVOrganism']);
