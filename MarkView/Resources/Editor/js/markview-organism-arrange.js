/*
 * Code Organism: where things are.
 *
 * Pure functions added to `window.MVOrganism` (no DOM, no Three.js): module positions by system or by one kind
 * of link (links come from `markview-organism-signal.js`). `markview-organism-arrange-layout.js` applies them.
 */
(function () {
    'use strict';

    /** @type {any} */
    const O = window['MVOrganism'];
    if (!O) return;

    // ------------------------------------------------------------------ Arrangements

    const ARRANGE_MODES = [
        { id: 'organs', label: 'Organs', title: 'Modules of one component stay together, whatever system each belongs to' },
        { id: 'systems', label: 'Systems', title: 'Group cooperating organs by runtime system. Use physiological roles for unassigned modules.' },
        { id: 'static', label: 'Static links', title: 'Modules that import each other sit close; the rest moves to the outside' },
        { id: 'runtime', label: 'Runtime calls', title: 'Modules that call each other at run time (calls, gRPC, HTTP, IPC, storage) sit close' },
        { id: 'events', label: 'Events', title: 'Modules that exchange messages over a bus sit close; the rest moves to the outside' }
    ];

    const SYSTEM_ORDER = ['sensory', 'nervous', 'circulatory', 'digestive', 'muscular', 'respiratory', 'immune', 'connective', 'skeletal'];
    const GOLDEN_ANGLE = 2.399963229728653;
    const MODULE_CLEARANCE = 4.4;
    const CLUSTER_CLEARANCE = 14;

    /** @param {Array<{ x: number, y: number, z: number }>} points */
    function centroid(points) {
        if (!points.length) return { x: 0, y: 0, z: 0 };
        let x = 0, y = 0, z = 0;
        points.forEach(function (p) { x += p.x; y += p.y; z += p.z; });
        return { x: x / points.length, y: y / points.length, z: z / points.length };
    }

    /**
     * Push one pair of spheres apart when they are too close.
     * @param {{ positions: Array<{ x: number, y: number, z: number }>, radii: number[], clearance: number }} spheres
     * @param {number} i
     * @param {number} j
     * @returns {boolean} whether they moved
     */
    function pushPairApart(spheres, i, j) {
        const positions = spheres.positions;
        let dx = positions[j].x - positions[i].x;
        let dy = positions[j].y - positions[i].y;
        let dz = positions[j].z - positions[i].z;
        let dist = Math.sqrt(dx * dx + dy * dy + dz * dz);
        const minDist = spheres.radii[i] + spheres.radii[j] + spheres.clearance;
        if (dist >= minDist - 1e-6) return false;
        if (dist < 1e-6) {
            const a = (i * 7 + j * 13) * GOLDEN_ANGLE;
            dx = Math.cos(a); dy = Math.sin(a * 0.7); dz = Math.sin(a);
            dist = Math.sqrt(dx * dx + dy * dy + dz * dz) || 1;
        }
        const push = (minDist - dist) * 0.52 / dist;
        positions[i].x -= dx * push; positions[i].y -= dy * push; positions[i].z -= dz * push;
        positions[j].x += dx * push; positions[j].y += dy * push; positions[j].z += dz * push;
        return true;
    }

    /**
     * Push spheres apart until no two are closer than their radii plus `clearance`.
     * @param {Array<{ x: number, y: number, z: number }>} positions
     * @param {number[]} radii
     * @param {number} clearance
     */
    function separateSpheres(positions, radii, clearance) {
        const spheres = { positions: positions, radii: radii, clearance: clearance };
        const n = positions.length;
        for (let pass = 0; pass < 80; pass++) {
            let moved = false;
            for (let i = 0; i < n; i++) {
                for (let j = i + 1; j < n; j++) {
                    if (pushPairApart(spheres, i, j)) moved = true;
                }
            }
            if (!moved) break;
        }
    }

    /**
     * Move the spheres so their middle is at the origin.
     * @param {Array<{ x: number, y: number, z: number }>} positions
     * @param {number[]} radii
     * @returns {number} how far from the origin they reach
     */
    function recentre(positions, radii) {
        const mid = centroid(positions);
        let reach = 0;
        positions.forEach(function (p, i) {
            p.x -= mid.x; p.y -= mid.y; p.z -= mid.z;
            reach = Math.max(reach, Math.sqrt(p.x * p.x + p.y * p.y + p.z * p.z) + radii[i]);
        });
        return reach;
    }

    /**
     * Pack spheres into one compact cluster around the origin, in the given order.
     * @param {number[]} radii
     * @param {number} clearance
     */
    function packCluster(radii, clearance) {
        const n = radii.length;
        let volume = 0;
        radii.forEach(function (r) { volume += Math.pow(r + clearance * 0.5, 3); });
        const spread = Math.cbrt(volume) * 1.25;
        /** @type {Array<{ x: number, y: number, z: number }>} */
        const positions = [];
        for (let i = 0; i < n; i++) {
            const u = (i + 0.5) / n;
            const radial = spread * Math.cbrt(u);
            const y = 1 - 2 * ((i * 0.618033988749895) % 1);
            const rXY = Math.sqrt(Math.max(0, 1 - y * y));
            const theta = i * GOLDEN_ANGLE;
            positions.push({ x: radial * rXY * Math.cos(theta), y: radial * y, z: radial * rXY * Math.sin(theta) * 0.75 });
        }
        separateSpheres(positions, radii, clearance);
        return { positions: positions, radius: recentre(positions, radii) };
    }

    /** The order of modules in a cluster: organ by organ, the larger first. @param {Record<string, any>} organs */
    function byOrganThenSize(organs) {
        /** @param {string} id */
        function groupOf(id) {
            return (organs[id] && organs[id].groupId) || '';
        }
        return function (/** @type {any} */ a, /** @type {any} */ b) {
            const ga = groupOf(a.id);
            const gb = groupOf(b.id);
            if (ga !== gb) return ga < gb ? -1 : 1;
            return (b.loc || 0) - (a.loc || 0) || (a.id < b.id ? -1 : 1);
        };
    }

    /** What every arrangement starts from: the modules with their radius and current place. */
    /** @param {any} model @param {any} layout */
    function arrangementInput(model, layout) {
        const modules = (model.modules || []).slice();
        const organs = (model.anatomy && model.anatomy.organs) || {};
        /** @type {Map<string, number>} */ const radiusOf = new Map();
        /** @type {Map<string, { x: number, y: number, z: number }>} */ const original = new Map();
        modules.forEach(function (/** @type {any} */ m) {
            const tf = O.resolveNodeTransform(m, 'module', model, layout, null);
            radiusOf.set(m.id, tf.radius);
            original.set(m.id, tf.position);
        });
        return { model: model, modules: modules, organs: organs, radiusOf: radiusOf, original: original };
    }

    /** One packed cluster per system that has modules. @param {any} input result of `arrangementInput` */
    function systemClusters(input) {
        const organs = input.organs;
        /** @type {Array<{ system: string, name?: string, modules: any[], packed: any }>} */ const clusters = [];
        const assigned = new Map(), runtime = new Map();
        for (const group of input.model.anatomy?.organGroups || []) {
            if (!group.runtimeSystem) continue;
            for (const id of group.moduleIds) assigned.set(id, group.runtimeSystem);
        }
        for (const module of input.modules) {
            const name = assigned.get(module.id);
            if (!name) continue;
            if (!runtime.has(name)) runtime.set(name, []);
            runtime.get(name).push(module);
        }
        for (const name of [...runtime.keys()].sort()) {
            const members = runtime.get(name).sort(byOrganThenSize(organs));
            const packed = packCluster(members.map(m => input.radiusOf.get(m.id) || 1), MODULE_CLEARANCE);
            const system = organs[members[0].id]?.system || 'nervous';
            clusters.push({ system, name, modules: members, packed });
        }
        SYSTEM_ORDER.forEach(function (system) {
            const members = input.modules.filter(function (/** @type {any} */ m) {
                return !assigned.has(m.id) && ((organs[m.id] && organs[m.id].system) || 'nervous') === system;
            }).sort(byOrganThenSize(organs));
            if (!members.length) return;
            const packed = packCluster(members.map(function (/** @type {any} */ m) { return input.radiusOf.get(m.id) || 1; }), MODULE_CLEARANCE);
            clusters.push({ system: system, modules: members, packed: packed });
        });
        return clusters;
    }

    /** Clusters on a ring, wide enough for the largest neighbours. @param {Array<{ packed: any }>} clusters */
    function ringCenters(clusters) {
        let circumference = 0;
        clusters.forEach(function (c) { circumference += c.packed.radius * 2 + CLUSTER_CLEARANCE; });
        const ring = clusters.length > 1 ? Math.max(circumference / (2 * Math.PI), 1) : 0;
        const centers = clusters.map(function (c, i) {
            const angle = Math.PI / 2 - (i / clusters.length) * Math.PI * 2;
            return { x: Math.cos(angle) * ring, y: Math.sin(angle) * ring, z: 0 };
        });
        separateSpheres(centers, clusters.map(function (c) { return c.packed.radius; }), CLUSTER_CLEARANCE);
        return centers;
    }

    /** @param {{ system: string, name?: string, modules: any[], packed: any }} cluster @param {{ x: number, y: number, z: number }} center */
    function systemRegion(cluster, center) {
        const pal = O.systemPalette(cluster.system, true);
        const palLight = O.systemPalette(cluster.system, false);
        return {
            id: cluster.name ? 'runtime:' + cluster.name : 'system:' + cluster.system,
            kind: 'system',
            name: cluster.name || pal.label,
            moduleIds: cluster.modules.map(function (/** @type {any} */ m) { return m.id; }),
            center: center,
            radius: cluster.packed.radius,
            colorDark: pal.membrane,
            colorLight: palLight.membrane
        };
    }

    /** @param {any} input */
    function arrangeBySystem(input) {
        /** @type {Map<string, { x: number, y: number, z: number }>} */ const positions = new Map();
        /** @type {any[]} */ const regions = [];
        const clusters = systemClusters(input);
        const centers = ringCenters(clusters);
        clusters.forEach(function (c, i) {
            c.modules.forEach(function (/** @type {any} */ m, /** @type {number} */ k) {
                const p = c.packed.positions[k];
                positions.set(m.id, { x: centers[i].x + p.x, y: centers[i].y + p.y, z: centers[i].z + p.z });
            });
            regions.push(systemRegion(c, centers[i]));
        });
        return { positions: positions, regions: regions };
    }

    /** The kinds of link that pull modules together in a link arrangement. @param {string} mode */
    function pullingKinds(mode) {
        if (mode === 'static') return new Set(['imports']);
        if (mode === 'events') return new Set(['events']);
        return new Set(['calls', 'grpc', 'http', 'bridge', 'ipc', 'storage']);
    }

    /**
     * How many wanted links join each pair of modules (keyed `a|b`), and which modules have any.
     * @param {any} input
     * @param {Set<string>} wanted
     */
    function linkWeights(input, wanted) {
        /** @type {Map<string, number>} */ const weight = new Map();
        /** @type {Set<string>} */ const linked = new Set();
        O.buildSignalGraph(input.model).edges.forEach(function (/** @type {any} */ e) {
            if (!wanted.has(e.kind) || e.sourceModuleId === e.targetModuleId) return;
            if (!input.radiusOf.has(e.sourceModuleId) || !input.radiusOf.has(e.targetModuleId)) return;
            const key = e.sourceModuleId < e.targetModuleId ? e.sourceModuleId + '|' + e.targetModuleId : e.targetModuleId + '|' + e.sourceModuleId;
            weight.set(key, (weight.get(key) || 0) + 1);
            linked.add(e.sourceModuleId);
            linked.add(e.targetModuleId);
        });
        return { weight: weight, linked: linked };
    }

    /**
     * Start from where the modules are now, drawn towards the middle, so the result keeps the familiar sides.
     * @param {any} input
     * @param {any[]} inside
     */
    function startingPositions(input, inside) {
        const startMid = centroid(inside.map(function (/** @type {any} */ m) { return input.original.get(m.id) || { x: 0, y: 0, z: 0 }; }));
        return inside.map(function (/** @type {any} */ m, /** @type {number} */ i) {
            const p = input.original.get(m.id) || { x: 0, y: 0, z: 0 };
            const jitter = i * GOLDEN_ANGLE;
            return { x: (p.x - startMid.x) * 0.45 + Math.cos(jitter) * 0.2, y: (p.y - startMid.y) * 0.45 + Math.sin(jitter) * 0.2, z: (p.z - startMid.z) * 0.3 };
        });
    }

    /** One spring per linked pair, stronger for more links. @param {any[]} inside @param {Map<string, number>} weight */
    function springsBetween(inside, weight) {
        /** @type {Map<string, number>} */ const indexOf = new Map();
        inside.forEach(function (/** @type {any} */ m, /** @type {number} */ i) { indexOf.set(m.id, i); });
        /** @type {Array<{ a: number, b: number, strength: number }>} */ const springs = [];
        weight.forEach(function (w, key) {
            const parts = key.split('|');
            const a = indexOf.get(parts[0]);
            const b = indexOf.get(parts[1]);
            if (a === undefined || b === undefined) return;
            springs.push({ a: a, b: b, strength: Math.min(1, 0.3 + Math.log2(1 + w) * 0.18) });
        });
        return springs;
    }

    /**
     * Add the force that keeps one pair of modules from crowding each other.
     * @param {{ pos: Array<{ x: number, y: number, z: number }>, radii: number[], force: Array<{ x: number, y: number, z: number }> }} cloud
     * @param {number} i
     * @param {number} j
     */
    function repelPair(cloud, i, j) {
        const pos = cloud.pos, force = cloud.force;
        const dx = pos[j].x - pos[i].x, dy = pos[j].y - pos[i].y, dz = pos[j].z - pos[i].z;
        const dist = Math.sqrt(dx * dx + dy * dy + dz * dz) || 1e-3;
        const minDist = (cloud.radii[i] + cloud.radii[j] + MODULE_CLEARANCE) * 1.5;
        if (dist >= minDist) return;
        const push = (minDist - dist) * 0.5 / dist;
        force[i].x -= dx * push; force[i].y -= dy * push; force[i].z -= dz * push;
        force[j].x += dx * push; force[j].y += dy * push; force[j].z += dz * push;
    }

    /** @param {any} cloud @param {{ a: number, b: number, strength: number }} s */
    function pullSpring(cloud, s) {
        const pos = cloud.pos, force = cloud.force;
        const dx = pos[s.b].x - pos[s.a].x, dy = pos[s.b].y - pos[s.a].y, dz = pos[s.b].z - pos[s.a].z;
        const dist = Math.sqrt(dx * dx + dy * dy + dz * dz) || 1e-3;
        const ideal = cloud.radii[s.a] + cloud.radii[s.b] + MODULE_CLEARANCE * 1.6;
        if (dist <= ideal) return;
        const pull = ((dist - ideal) / dist) * 0.07 * s.strength;
        force[s.a].x += dx * pull; force[s.a].y += dy * pull; force[s.a].z += dz * pull;
        force[s.b].x -= dx * pull; force[s.b].y -= dy * pull; force[s.b].z -= dz * pull;
    }

    /** Move every module by its force, with a weak pull to the middle and a step limit. */
    /** @param {any} cloud @param {number} cooling */
    function applyForces(cloud, cooling) {
        const pos = cloud.pos, force = cloud.force;
        for (let i = 0; i < pos.length; i++) {
            force[i].x -= pos[i].x * 0.012; force[i].y -= pos[i].y * 0.012; force[i].z -= pos[i].z * 0.03;
            const len = Math.sqrt(force[i].x * force[i].x + force[i].y * force[i].y + force[i].z * force[i].z);
            const limit = 6 * cooling;
            const scale = len > limit ? limit / len : 1;
            pos[i].x += force[i].x * scale; pos[i].y += force[i].y * scale; pos[i].z += force[i].z * scale;
        }
    }

    /** @param {number} count */
    function zeroForces(count) {
        return Array.from({ length: count }, function () { return { x: 0, y: 0, z: 0 }; });
    }

    /** @param {any} cloud */
    function repelAll(cloud) {
        const n = cloud.pos.length;
        for (let i = 0; i < n; i++) {
            for (let j = i + 1; j < n; j++) repelPair(cloud, i, j);
        }
    }

    /**
     * Force layout of the linked modules, in place.
     * @param {Array<{ x: number, y: number, z: number }>} pos
     * @param {number[]} radii
     * @param {Array<{ a: number, b: number, strength: number }>} springs
     */
    function relax(pos, radii, springs) {
        const iterations = 140;
        for (let iter = 0; iter < iterations; iter++) {
            const cooling = 1 - (iter / iterations) * 0.85;
            const cloud = { pos: pos, radii: radii, force: zeroForces(pos.length) };
            repelAll(cloud);
            springs.forEach(function (s) { pullSpring(cloud, s); });
            applyForces(cloud, cooling);
        }
    }

    /**
     * Where one ring ends: as many modules from `startAt` as fit on its circumference, at least one.
     * @param {number[]} radii
     * @param {number} startAt
     * @param {number} capacity
     */
    function fillRing(radii, startAt, capacity) {
        let used = 0;
        let end = startAt;
        while (end < radii.length && (used + radii[end] * 2 + MODULE_CLEARANCE <= capacity || end === startAt)) {
            used += radii[end] * 2 + MODULE_CLEARANCE;
            end++;
        }
        return { end: end, used: used };
    }

    /**
     * Flat rings around the linked modules: as many as the modules need, so no ring is longer than its circumference.
     * @param {any[]} outside
     * @param {number[]} radii
     * @param {{ base: number, step: number }} rings radius of the first ring and the distance between rings
     * @param {Map<string, { x: number, y: number, z: number }>} positions receives the places
     * @returns {number} how many rings were used
     */
    function placeRings(outside, radii, rings, positions) {
        let placed = 0;
        let ringIndex = 0;
        while (placed < outside.length) {
            const ringRadius = rings.base + ringIndex * rings.step;
            const ring = fillRing(radii, placed, 2 * Math.PI * ringRadius);
            let cursor = 0;
            for (let k = placed; k < ring.end; k++) {
                const span = radii[k] * 2 + MODULE_CLEARANCE;
                const angle = Math.PI / 2 - ((cursor + span * 0.5) / Math.max(ring.used, 1e-6)) * Math.PI * 2;
                positions.set(outside[k].id, { x: Math.cos(angle) * ringRadius, y: Math.sin(angle) * ringRadius, z: 0 });
                cursor += span;
            }
            placed = ring.end;
            ringIndex++;
        }
        return ringIndex;
    }

    /**
     * The modules without such links form a flat ring around the linked ones, organ by organ.
     * @param {any} input
     * @param {any[]} outside
     * @param {{ innerRadius: number, mode: string, label: string }} core the linked cluster they surround
     * @param {Map<string, { x: number, y: number, z: number }>} positions
     */
    function ringUnlinked(input, outside, core, positions) {
        let circumference = 0;
        const radii = outside.map(function (/** @type {any} */ m) { return input.radiusOf.get(m.id) || 1; });
        let largest = 0;
        radii.forEach(function (r) { circumference += r * 2 + MODULE_CLEARANCE; largest = Math.max(largest, r); });
        const rings = { base: core.innerRadius + CLUSTER_CLEARANCE + largest, step: largest * 2 + MODULE_CLEARANCE + 2 };
        const ringCount = placeRings(outside, radii, rings, positions);
        return {
            id: 'unlinked:' + core.mode, kind: 'unlinked', name: 'No ' + core.label.toLowerCase(),
            moduleIds: outside.map(function (/** @type {any} */ m) { return m.id; }),
            center: { x: 0, y: rings.base + (ringCount - 1) * rings.step, z: 0 }, radius: largest,
            colorDark: '#94a3b8', colorLight: '#64748b', isRing: true
        };
    }

    /** Link arrangements: modules joined by the chosen kind of link pull together. @param {any} input @param {string} mode */
    function arrangeByLinks(input, mode) {
        /** @type {Map<string, { x: number, y: number, z: number }>} */ const positions = new Map();
        /** @type {any[]} */ const regions = [];
        const links = linkWeights(input, pullingKinds(mode));
        const order = byOrganThenSize(input.organs);
        const inside = input.modules.filter(function (/** @type {any} */ m) { return links.linked.has(m.id); }).sort(order);
        const outside = input.modules.filter(function (/** @type {any} */ m) { return !links.linked.has(m.id); }).sort(order);

        const radii = inside.map(function (/** @type {any} */ m) { return input.radiusOf.get(m.id) || 1; });
        const pos = startingPositions(input, inside);
        relax(pos, radii, springsBetween(inside, links.weight));
        separateSpheres(pos, radii, MODULE_CLEARANCE);
        const innerRadius = recentre(pos, radii);
        pos.forEach(function (p, i) { positions.set(inside[i].id, p); });
        const label = (ARRANGE_MODES.find(function (m) { return m.id === mode; }) || ARRANGE_MODES[0]).label;
        if (inside.length) {
            regions.push({
                id: 'linked:' + mode, kind: 'linked', name: 'Linked by ' + label.toLowerCase(),
                moduleIds: inside.map(function (/** @type {any} */ m) { return m.id; }),
                center: { x: 0, y: 0, z: 0 }, radius: innerRadius, colorDark: '#e8f1fb', colorLight: '#1e293b'
            });
        }
        if (outside.length) {
            regions.push(ringUnlinked(input, outside, { innerRadius: innerRadius, mode: mode, label: label }, positions));
        }
        return { positions: positions, regions: regions };
    }

    /**
     * Module positions for one arrangement, keyed by module id.
     * @param {any} model
     * @param {any} layout
     * @param {string} mode
     * @returns {{ positions: Map<string, { x: number, y: number, z: number }>, regions: any[] }}
     */
    function arrangeModules(model, layout, mode) {
        const input = arrangementInput(model, layout);
        return mode === 'systems' ? arrangeBySystem(input) : arrangeByLinks(input, mode);
    }

    Object.assign(O, {
        ARRANGE_MODES: ARRANGE_MODES,
        arrangeModules: arrangeModules,
        centroid: centroid
    });
})();
