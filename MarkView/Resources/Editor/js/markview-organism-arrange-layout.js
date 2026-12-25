/*
 * Code Organism: the model and layout of one arrangement.
 *
 * Pure functions added to `window.MVOrganism` (no DOM, no Three.js): everything that follows the modules when an
 * arrangement of `markview-organism-arrange.js` moves them, and the message bus hubs.
 */
(function () {
    'use strict';

    /** @type {any} */
    const O = window['MVOrganism'];
    if (!O) return;

    /** The organ groups of the model as labelled regions. @param {any} anatomy @param {any=} model */
    function organRegionsOf(anatomy, model) {
        const fileModuleById = new Map(((model && model.files) || []).map(f => [f.id, f.moduleId]));
        return ((anatomy && anatomy.organGroups) || []).map(function (/** @type {any} */ g) {
            const moduleIds = g.moduleIds || [];
            const fileIds = g.fileIds || [];
            const memberModuleIds = moduleIds.length ? moduleIds
                : Array.from(new Set(fileIds.map(id => fileModuleById.get(id)).filter(Boolean)));
            return {
                id: g.id, kind: 'organ', name: g.name, origin: O.boundaryOrigin(g),
                moduleIds, fileIds, memberModuleIds,
                center: g.center || { x: 0, y: 0, z: 0 }, radius: Number(g.radius) || 0,
                colorDark: '#e8f1fb', colorLight: '#1e293b'
            };
        });
    }

    /**
     * Spread the function markers of one pinned cell over a sphere around the organ's centre.
     * @param {Record<string, any>} functionPositions receives the places
     * @param {any} group
     * @param {{ x: number, y: number, z: number }} center
     */
    function placePinnedFunctions(functionPositions, group, center) {
        const radius = (group.radius || 1) * 0.45;
        for (const [i, id] of group.functionIds.entries()) {
            const angle = i * 2.399963;
            const y = (2 * i + 1) / group.functionIds.length - 1;
            const ring = radius * Math.sqrt(1 - y * y);
            functionPositions[id] = { radius: functionPositions[id]?.radius || 0.12,
                position: { x: center.x + ring * Math.cos(angle), y: center.y + y * radius,
                    z: center.z + ring * Math.sin(angle) } };
        }
    }

    /** The app's own layout, with the organ regions named. @param {any} model @param {any} layout */
    function organArrangement(model, layout) {
        const anatomy = model.anatomy || null;
        const organRegions = organRegionsOf(anatomy, model);
        const organModel = anatomy ? Object.assign({}, model, { anatomy: Object.assign({}, anatomy, { regions: organRegions }) }) : model;
        // A pinned cell may share a file with a sibling in another organ.
        // Move only its function markers, keeping the source layout intact.
        const pins = organRegions.length && anatomy.organGroups.filter(group => group.functionIds?.length);
        if (!pins?.length) return { model: organModel, layout, mode: 'organs' };
        const functionPositions = { ...layout.functionPositions };
        for (const group of pins) {
            const center = group.center || layout.modulePositions[group.moduleIds[0]]?.position;
            if (center) placePinnedFunctions(functionPositions, group, center);
        }
        return { model: organModel, layout: { ...layout, functionPositions }, mode: 'organs' };
    }

    /**
     * Saved places of files or functions, carried along by how far their module moved.
     * @param {Record<string, any>|undefined} saved
     * @param {any[]} items
     * @param {Map<string, { x: number, y: number, z: number }>} delta
     */
    function movedWithModules(saved, items, delta) {
        /** @type {Record<string, any>} */ const out = {};
        if (!saved) return out;
        items.forEach(function (item) {
            const place = saved[item.id];
            const d = delta.get(item.moduleId);
            if (!place || !place.position) return;
            out[item.id] = d
                ? { position: { x: place.position.x + d.x, y: place.position.y + d.y, z: place.position.z + d.z }, radius: place.radius }
                : place;
        });
        return out;
    }

    /**
     * The layout with the modules at their new places, and the room they now take.
     * @param {any} model
     * @param {any} layout
     * @param {Map<string, { x: number, y: number, z: number }>} positions
     */
    function moveModules(model, layout, positions) {
        /** @type {Record<string, any>} */ const modulePositions = {};
        /** @type {Map<string, { x: number, y: number, z: number }>} */ const delta = new Map();
        /** @type {Array<{ position: { x: number, y: number, z: number }, radius: number }>} */ const occupied = [];
        (model.modules || []).forEach(function (/** @type {any} */ m) {
            const tf = O.resolveNodeTransform(m, 'module', model, layout, null);
            const next = positions.get(m.id) || tf.position;
            modulePositions[m.id] = { position: next, radius: tf.radius };
            delta.set(m.id, { x: next.x - tf.position.x, y: next.y - tf.position.y, z: next.z - tf.position.z });
            occupied.push({ position: next, radius: tf.radius });
        });
        const nextLayout = Object.assign({}, layout, {
            modulePositions: modulePositions,
            filePositions: movedWithModules(layout.filePositions, model.files || [], delta),
            functionPositions: movedWithModules(layout.functionPositions, model.functions || [], delta)
        });
        return { layout: nextLayout, modulePositions: modulePositions, occupied: occupied };
    }

    /** The box around the placed modules, with a margin and a minimum size. */
    /** @param {Array<{ position: { x: number, y: number, z: number }, radius: number }>} occupied */
    function bodyBoundsOf(occupied) {
        if (!occupied.length) return { center: { x: 0, y: 0, z: 0 }, radii: { x: 8, y: 10, z: 8 } };
        let minX = Infinity, maxX = -Infinity, minY = Infinity, maxY = -Infinity, minZ = Infinity, maxZ = -Infinity;
        occupied.forEach(function (o) {
            minX = Math.min(minX, o.position.x - o.radius); maxX = Math.max(maxX, o.position.x + o.radius);
            minY = Math.min(minY, o.position.y - o.radius); maxY = Math.max(maxY, o.position.y + o.radius);
            minZ = Math.min(minZ, o.position.z - o.radius); maxZ = Math.max(maxZ, o.position.z + o.radius);
        });
        return {
            center: { x: (minX + maxX) / 2, y: (minY + maxY) / 2, z: (minZ + maxZ) / 2 },
            radii: { x: Math.max(8, (maxX - minX) / 2 + 3), y: Math.max(10, (maxY - minY) / 2 + 3), z: Math.max(8, (maxZ - minZ) / 2 + 3) }
        };
    }

    /**
     * The unit direction from one point to another, or `fallback` when they coincide.
     * @param {{ x: number, y: number, z: number }} from
     * @param {{ x: number, y: number, z: number }} to
     * @param {{ x: number, y: number, z: number }} fallback a unit vector
     */
    function directionFrom(from, to, fallback) {
        const dx = to.x - from.x, dy = to.y - from.y, dz = to.z - from.z;
        const len = Math.sqrt(dx * dx + dy * dy + dz * dz);
        if (len < 1e-6) return fallback;
        return { x: dx / len, y: dy / len, z: dz / len };
    }

    /**
     * The free point nearest to `wanted`, moving away from the middle of the body. The point is then taken.
     * @param {any} body the placed modules: `modulePositions`, `occupied` and `bounds`
     * @param {{ x: number, y: number, z: number }} wanted
     * @param {number} radius
     */
    function freePoint(body, wanted, radius) {
        const away = directionFrom(body.bounds.center, wanted, { x: 0, y: 0, z: 1 });
        const p = { x: wanted.x, y: wanted.y, z: wanted.z };
        for (let tries = 0; tries < 200; tries++) {
            const blocked = body.occupied.some(function (/** @type {any} */ o) {
                const ex = p.x - o.position.x, ey = p.y - o.position.y, ez = p.z - o.position.z;
                return Math.sqrt(ex * ex + ey * ey + ez * ez) < radius + o.radius + 3;
            });
            if (!blocked) break;
            p.x += away.x * 2; p.y += away.y * 2; p.z += away.z * 2;
        }
        body.occupied.push({ position: p, radius: radius });
        return p;
    }

    /** The modules among `ids` that have a place. @param {any} body @param {string[]|undefined} ids */
    function placedIds(body, ids) {
        return (ids || []).filter(function (/** @type {string} */ id) { return body.modulePositions[id]; });
    }

    /** @param {any} body @param {string[]} ids */
    function middleOf(body, ids) {
        return O.centroid(ids.map(function (id) { return body.modulePositions[id] && body.modulePositions[id].position; }).filter(Boolean));
    }

    /** A bus hub sits among the modules that use it. @param {any} body @param {any} bus */
    function placeBus(body, bus) {
        const members = placedIds(body, bus.moduleIds);
        const wanted = members.length ? middleOf(body, members) : body.bounds.center;
        return Object.assign({}, bus, { position: freePoint(body, wanted, busRadius((bus.subjects || []).length)) });
    }

    /** An outside peer sits outside the body, on the side of the modules it serves. */
    /** @param {any} body @param {any} ex */
    function placeExchange(body, ex) {
        const members = placedIds(body, ex.connectedModuleIds);
        if (!members.length || !ex.position) return ex;
        const center = body.bounds.center;
        const side = directionFrom(center, middleOf(body, members), { x: 0, y: 1, z: 0 });
        const reach = Math.max(body.bounds.radii.x, body.bounds.radii.y) + 10;
        const wanted = { x: center.x + side.x * reach, y: center.y + side.y * reach, z: center.z + side.z * reach * 0.4 };
        return Object.assign({}, ex, { position: freePoint(body, wanted, 2.4) });
    }

    /**
     * The model and layout of one arrangement. `organs` is the layout the app computed; the others move modules
     * (with their files and functions), then outside peers and buses follow the modules they touch.
     * `anatomy.regions` names the clusters of the arrangement, for labels.
     * @param {any} model
     * @param {any} layout
     * @param {string} mode
     */
    function arrangeLayout(model, layout, mode) {
        if (!model || !layout) return { model: model, layout: layout, mode: 'organs' };
        const anatomy = model.anatomy || null;
        if (mode === 'organs' || !anatomy || !O.ARRANGE_MODES.some(function (m) { return m.id === mode; })) {
            return organArrangement(model, layout);
        }

        const arranged = O.arrangeModules(model, layout, mode);
        const moved = moveModules(model, layout, arranged.positions);
        const body = { modulePositions: moved.modulePositions, occupied: moved.occupied, bounds: bodyBoundsOf(moved.occupied) };
        // Buses take their places first; the outside peers then keep clear of them.
        const buses = (anatomy.messageBuses || []).map(function (/** @type {any} */ bus) { return placeBus(body, bus); });
        const exchanges = (anatomy.externalExchanges || []).map(function (/** @type {any} */ ex) { return placeExchange(body, ex); });

        const nextAnatomy = Object.assign({}, anatomy, {
            externalExchanges: exchanges,
            messageBuses: buses,
            bodyBounds: body.bounds,
            spineAxis: [],
            noBody: true,
            regions: arranged.regions
        });
        return { model: Object.assign({}, model, { anatomy: nextAnatomy }), layout: moved.layout, mode: mode };
    }

    /** Radius of the hub drawn for a message bus; the app's layout uses the same rule. @param {number} subjectCount */
    function busRadius(subjectCount) {
        return Math.min(7.5, 3.2 + Math.log2(1 + Math.max(0, subjectCount)) * 0.55);
    }

    /**
     * The modules that talk through a bus, with what each does there.
     * @param {any} bus
     * @returns {Array<{ moduleId: string, publishes: number, subscribes: number }>}
     */
    function busMembers(bus) {
        /** @type {Map<string, { moduleId: string, publishes: number, subscribes: number }>} */
        const members = new Map();
        /** @param {string} id */
        function entry(id) {
            let m = members.get(id);
            if (!m) { m = { moduleId: id, publishes: 0, subscribes: 0 }; members.set(id, m); }
            return m;
        }
        ((bus && bus.moduleIds) || []).forEach(function (/** @type {string} */ id) { entry(id); });
        ((bus && bus.subjects) || []).forEach(function (/** @type {any} */ subject) {
            (subject.publishers || []).forEach(function (/** @type {any} */ ep) { entry(ep.moduleId).publishes += 1; });
            (subject.subscribers || []).forEach(function (/** @type {any} */ ep) { entry(ep.moduleId).subscribes += 1; });
        });
        return Array.from(members.values());
    }

    Object.assign(O, {
        arrangeLayout: arrangeLayout,
        busRadius: busRadius,
        busMembers: busMembers
    });
})();
