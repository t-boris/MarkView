// @ts-check
/* Living map, the deployment: the places a program is built on, kept in and runs on stand on the ground, what is
 * installed stands on its place, the routes fly over them, and an installed thing opens to its parts. Data: the
 * Deployment view of the X-Ray with the applications and services of the system map already merged into it
 * (ArchitectureStore.deployment(_:with:)), the system map itself for the lines of code behind a link, and the code
 * map of the Living form for the parts of an application. Nothing is drawn that these do not say: a thing whose place
 * no file states stands on "Place not stated", and a store nobody places stands in the outside world. */
(function () {
    'use strict';
    const A = window['MVArchitecture'];
    if (!A || !A.ready || !A.living) return;

    const ZONE = {
        build: { color: '#3a476b', edge: '#8fa2d8', title: 'BUILT ON' }, shelf: { color: '#6b531c', edge: '#e8c26a', title: 'KEPT IN' },
        run: { color: '#17523f', edge: '#5fd6a4', title: 'RUNS ON' }, idle: { color: '#3d3223', edge: '#a8834f', title: '' },
        client: { color: '#1d3f66', edge: '#6fb6ff', title: '' },
        // What a file declares for work on a person's machine or for tests: not a place the program is deployed to.
        lab: { color: '#33313f', edge: '#8d86a8', title: 'DEVELOPMENT AND TESTS' },
    };
    const STAGE = { development: 'local development', test: 'tests only' };
    const KIND = { builder: 'builder', app: 'application', service: 'service', datastore: 'data store', queue: 'queue', crate: 'package', outside: 'outside world', tool: 'program on the same machine' };
    const ITEM_COLOR = { builder: '#9fb0dc', app: '#6fb6ff', service: '#5fd6a4', datastore: '#f0a35c', queue: '#c79bff', crate: '#e8c26a', outside: '#8fa0bd', tool: '#8fa0bd' };
    /** What a caller meets, the logic, what reaches outward. */
    const PART_COLOR = ['#7fd1e8', '#6fb6ff', '#b9a2ff'];
    const WIRE = { builds: '#8792ad', 'published to': '#e8c26a', 'deployed to': '#5fd6a4', talks: '#6fa8ff', calls: '#5d6b88' };
    const LEGEND = [['pad', '#3a476b', 'built on'], ['pad', '#8a6b24', 'kept in'], ['pad', '#1f6d55', 'runs on'], ['pad', '#1d3f66', "runs on the user's device"],
        ['pad', '#5a4a33', 'declared, nothing deploys here'], ['pad', '#4a4660', 'development and tests only'], ['dot', '#f0a35c', 'data store'], ['line', '#8792ad', 'builds'], ['line', '#e8c26a', 'published to'],
        ['line', '#5fd6a4', 'deployed to'], ['dash', '#6fa8ff', 'talks to']];
    const RUNS = ['app', 'service', 'client'], DATA = ['datastore', 'queue'], PLACES = ['infra', 'device'], SHIPPED = ['published to', 'deployed to'];
    const MEDIUM = { http: 'HTTP', grpc: 'gRPC', sdk: 'SDK', websocket: 'WebSocket', messaging: 'messages', other: '' };
    const GAP = 52, LANE = 80;
    /** The things on one place stand in rows that go back, far enough apart for their names. */
    const GRID = [112, 68];
    /** How far apart the things of a place stand across: the longest name there has to fit between two of them,
     *  and so has the second line a store keeps in the view from afar. */
    const pitch = list => Math.min(190, Math.max(GRID[0], ...list.map(item => Math.max(item.name.length * 7.4, DATA.includes(item.kind) ? item.tech.length * 6.2 : 0) + 12)));
    /** Ways of reaching a program that only work on one machine. */
    const SAME_MACHINE = /^(process|spawns|starts|apple events?)$/i;
    /** The bit of a function's `touches` that says it writes files (`LivingResources.files`). */
    const FILES = 4;
    /** How many parts of an application stand in one column of its inside. */
    const PARTS = 5;

    /** @type {any} */
    let world = null;
    /** @type {any} */
    let model = null;
    /** The id the person clicked, and the installed thing whose inside is shown. */
    let chosen = null, inside = null, legend = null;

    const kit = () => A.living.kit;
    const element = (tag, parent, cls, text) => {
        const node = document.createElement(tag);
        if (cls) node.className = cls;
        if (text !== undefined) node.textContent = text;
        if (parent) parent.appendChild(node);
        return node;
    };
    const plural = (n, word) => n + ' ' + word + (n === 1 ? '' : 's');
    const busy = () => Boolean(A.ui && A.ui.payload && A.ui.payload.busy);
    const systemMap = () => A.ui && A.ui.payload && A.ui.payload.system || null;

    function graph() {
        const snapshot = A.ui && A.ui.payload && A.ui.payload.snapshot;
        return snapshot && snapshot.views.find(v => v.id === 'deployment') || null;
    }

    /** What is drawn follows these: the map, the applications behind it and whether the code map has arrived. */
    function key() {
        const living = kit().map();
        return JSON.stringify([graph(), systemMap(), busy(), living ? living.bricks.length : -1]);
    }

    // ---- the facts: places, what stands on them, the routes, who talks to whom ----

    /** How the application map says two things are joined, either way round. */
    function told(a, b) {
        const map = systemMap();
        if (!map || !a || !b || !a.system || !b.system) return [];
        return map.links.filter(link => (link.from === a.system && link.to === b.system) || (link.from === b.system && link.to === a.system));
    }
    const carrier = link => link.kind === 'starts' ? 'starts' : MEDIUM[link.medium] === undefined ? link.medium : MEDIUM[link.medium];

    function read() {
        const data = graph(), living = kit().map();
        /** @type {any[]} */
        const nodes = data ? data.nodes.filter(node => !['root', 'step', 'moduleRef'].includes(node.kind)) : [];
        const byId = new Map(nodes.map(node => [node.id, node]));
        /** @type {any[]} */
        const edges = (data && data.edges || []).filter(edge => byId.has(edge.source) && byId.has(edge.target) && edge.source !== edge.target);
        const kindOf = id => byId.get(id).kind;
        /** @type {Map<string, any>} */
        const sites = new Map();
        /** @type {Map<string, any>} */
        const index = new Map();
        const site = (id, zone, node, more) => {
            if (!sites.has(id)) {
                sites.set(id, Object.assign({ id, zone, node, client: false, stated: true, name: node ? node.name : '', sub: node && node.tech || '',
                    summary: node && node.summary || '', path: node && node.path || '', line: node && node.line || 0, items: [], shown: [], reached: true, stage: '',
                    x: 0, z: 0, wide: 0, deep: 0, cols: 1 }, more || {}));
            }
            return sites.get(id);
        };
        /** One node may be a place of two kinds (people build on the computer the program is installed on). */
        const siteFor = (node, zone, stage) => {
            const taken = sites.get(node.id);
            return site(taken && taken.zone !== zone ? node.id + '#' + zone : node.id, zone, node, { client: node.kind === 'device', stage: stage || '' });
        };
        const stageOf = node => { const tags = node && node.tags || []; return tags.includes('development') ? 'development' : tags.includes('test') ? 'test' : ''; };
        const thing = (node, kind, more) => Object.assign({ id: node.id, kind, node, name: node.name, tech: node.tech || '', summary: node.summary || '',
            path: node.path || '', line: node.line || 0, local: false, nearby: false, starter: '', stage: '', site: null, system: node.system || '', steps: [], x: 0, z: 0 }, more || {});
        const put = (where, entry) => { where.items.push(entry); entry.site = where; index.set(entry.id, entry); return entry; };
        /** The place of a thing: the nearest host, cluster, platform or device it stands in. */
        const placeOf = node => {
            let at = byId.get(node.parent);
            for (let n = 0; at && n < 50; n++) { if (PLACES.includes(at.kind)) return at; at = byId.get(at.parent); }
            return null;
        };

        const runsOn = new Map(edges.filter(edge => edge.label === 'runs on').map(edge => [edge.source, edge.target]));
        nodes.filter(node => node.kind === 'job').forEach(job => {
            const place = byId.get(runsOn.get(job.id));
            const where = place ? siteFor(place, 'build') : site('?build', 'build', null, { stated: false, name: 'Where it is built',
                sub: 'the files do not say', summary: 'The files of the project do not say where these are run.' });
            put(where, thing(job, 'builder', { steps: data.nodes.filter(node => node.parent === job.id && node.kind === 'step') }));
        });
        const unplaced = () => site('?run', 'run', null, { stated: false, name: 'Place not stated', sub: 'the files do not say where it runs',
            summary: 'No file of the project says where these run.' });
        const running = node => thing(node, node.kind === 'client' ? 'app' : node.kind);
        /** A thing on its place. What is there only for development or tests is not part of where the program runs:
         *  the helpers of a build (the test database of a workflow) stand with the builders, the rest in a zone of its own. */
        const settle = (place, entry) => {
            const stage = stageOf(entry.node) || stageOf(place);
            const building = stage ? Array.from(sites.values()).find(one => one.node === place && one.zone === 'build') : null;
            return put(building || siteFor(place, stage ? 'lab' : 'run', stage), Object.assign(entry, { stage }));
        };
        /** @type {any[]} */
        const adrift = [];
        nodes.filter(node => RUNS.includes(node.kind)).forEach(node => {
            const place = placeOf(node);
            if (place) settle(place, running(node)); else adrift.push(node);
        });
        // What a placed application starts as a process runs where that application runs.
        const map = systemMap();
        for (let pass = 0; map && pass < 4; pass++) {
            adrift.slice().forEach(node => {
                const starter = map.links.filter(link => link.kind === 'starts' && node.system && link.to === node.system)
                    .map(link => Array.from(index.values()).find(entry => entry.site && entry.system === link.from)).find(Boolean);
                if (!starter) return;
                put(starter.site, Object.assign(running(node), { starter: starter.name }));
                adrift.splice(adrift.indexOf(node), 1);
            });
        }
        adrift.forEach(node => put(unplaced(), running(node)));
        /** @type {any[]} */
        const outside = [];
        const beyond = entry => { outside.push(entry); index.set(entry.id, entry); };
        nodes.filter(node => DATA.includes(node.kind)).forEach(node => {
            const place = placeOf(node);
            if (place) { settle(place, thing(node, node.kind)); return; }
            // A store an application keeps for itself stands on the place of that application.
            const own = Boolean(node.tags && node.tags.includes('local'));
            const user = own ? edges.map(edge => edge.target === node.id ? index.get(edge.source) : null).find(entry => entry && entry.site) : null;
            if (user) put(user.site, thing(node, node.kind, { local: true, tech: 'local', summary: 'Kept by ' + user.name + ' where it runs.' }));
            else beyond(thing(node, node.kind, { tech: [node.tech, 'the files do not say where it is'].filter(Boolean).join(' · ') }));
        });

        const packs = nodes.filter(node => node.kind === 'artifact').map(node => { const entry = thing(node, 'crate'); index.set(entry.id, entry); return entry; });
        /** @type {any[]} */
        const ships = [];
        edges.filter(edge => SHIPPED.includes(edge.label) && ['artifact', 'job'].includes(kindOf(edge.source))).forEach(edge => {
            const target = byId.get(edge.target), entry = index.get(target.id);
            const pack = kindOf(edge.source) === 'artifact' ? edge.source : null, maker = pack ? null : edge.source;
            if (entry && entry.site) { ships.push({ pack, maker, to: entry.site.id, item: entry.id, verb: edge.label }); return; }
            if (entry || ['job', 'artifact'].includes(target.kind)) return;
            const runs = Array.from(sites.values()).find(one => one.node === target && one.zone === 'run');
            const where = runs || siteFor(target, edge.label === 'published to' ? 'shelf' : 'run');
            ships.push({ pack, maker, to: where.id, item: null, verb: edge.label });
        });
        const placed = node => Array.from(sites.values()).some(one => one.node === node);
        // A place nothing stands on is still a place when something is linked to it. Inside another place it is one of
        // the things there: a service of a cloud that holds nothing of the program (a scheduler that calls it).
        nodes.filter(node => PLACES.includes(node.kind) && !placed(node) && edges.some(edge => edge.source === node.id || edge.target === node.id)).forEach(node => {
            const around = placeOf(node);
            if (around) settle(around, thing(node, 'service')); else siteFor(node, stageOf(node) ? 'lab' : 'run', stageOf(node));
        });
        // A program the applications only start as a process runs on their machine, not somewhere on the network.
        const reaching = node => map && node.system ? map.links.filter(link => link.to === node.system).map(link => link.medium) : [];
        const drawnTo = node => edges.filter(edge => edge.target === node.id).map(edge => edge.label || '');
        const nearby = node => {
            const ways = reaching(node).length ? reaching(node) : drawnTo(node);
            return ways.length > 0 && ways.every(way => SAME_MACHINE.test(way));
        };
        /** @type {any[]} */
        const started = [];
        nodes.filter(node => node.kind === 'external' && !placed(node)).forEach(node => {
            // A service its provider runs stands on the provider's place.
            const provided = placeOf(node);
            if (provided) { settle(provided, thing(node, 'service')); return; }
            if (!nearby(node)) { beyond(thing(node, 'outside')); return; }
            // It stands where the applications that start it run, once on each such place.
            const users = Array.from(index.values()).filter(entry => entry.site && RUNS.includes(entry.node.kind)
                && (edges.some(edge => edge.source === entry.id && edge.target === node.id)
                    || Boolean(map && entry.system && node.system && map.links.some(link => link.from === entry.system && link.to === node.system))));
            if (!users.length) { beyond(thing(node, 'outside', { nearby: true })); return; }
            new Set(users.map(user => user.site)).forEach(where => {
                const id = node.id + '@' + where.id;
                put(where, thing(node, 'tool', { id, nearby: true, tech: 'program on this machine' }));
                users.filter(user => user.site === where).forEach(user => started.push({ from: user.id, to: id, label: '' }));
            });
        });

        const builds = edges.filter(edge => kindOf(edge.source) === 'job' && kindOf(edge.target) === 'artifact').map(edge => [edge.source, edge.target]);
        const known = id => index.has(id) || sites.has(id);
        /** @type {any[]} */
        const wires = [];
        edges.forEach(edge => {
            const shipping = SHIPPED.includes(edge.label) || edge.label === 'runs on' || (kindOf(edge.source) === 'job' && kindOf(edge.target) === 'artifact');
            if (shipping || !known(edge.source) || !known(edge.target) || wires.some(w => w.from === edge.source && w.to === edge.target)) return;
            const said = told(index.get(edge.source), index.get(edge.target)).filter(link => link.from === index.get(edge.source).system);
            const names = Array.from(new Set(said.map(carrier).filter(Boolean)));
            wires.push({ from: edge.source, to: edge.target, label: names.length ? names.join(' · ') : edge.label || '' });
        });
        wires.push(...started);

        // The files an application writes lie on the place it runs on. Reading a file keeps nothing there.
        if (living) {
            const filing = new Map();
            living.bricks.forEach(brick => {
                if (!(brick.touches >> FILES & 1)) return;
                const number = living.units[brick.unit].system;
                if (!filing.has(number)) filing.set(number, []);
                filing.get(number).push(brick);
            });
            // One thing for a place: the files of every application that runs there lie on the same disk.
            /** @type {Map<any, any[]>} */
            const disks = new Map();
            Array.from(index.values()).filter(entry => entry.site && RUNS.includes(entry.node.kind) && entry.system).forEach(entry => {
                const found = filing.get(living.systems.findIndex(system => system.name === entry.system));
                if (found) disks.set(entry.site, (disks.get(entry.site) || []).concat({ entry, found }));
            });
            disks.forEach((users, where) => {
                const all = users.flatMap(one => one.found), first = all.slice().sort((a, b) => b.branches - a.branches)[0];
                put(where, { id: 'files@' + where.id, kind: 'datastore', node: { kind: 'datastore' }, name: 'Files on disk', tech: 'local',
                    summary: 'What the code of ' + users.map(one => one.entry.name).join(', ') + ' writes as files (' + plural(all.length, 'function') + '), on the place it runs on.',
                    path: living.files[first.file], line: first.line, local: true, nearby: false, starter: '', stage: where.stage, site: null, system: '', steps: [], x: 0, z: 0 });
                users.forEach(one => wires.push({ from: one.entry.id, to: 'files@' + where.id, label: 'files' }));
            });
        }

        sites.forEach(one => {
            const lying = new Set(ships.filter(ship => ship.to === one.id && ship.pack).map(ship => ship.pack));
            one.shown = one.zone === 'shelf' ? Array.from(lying).map(pack => ({ id: one.id + '/' + pack, kind: 'crate', pack, name: index.get(pack).name,
                tech: index.get(pack).tech, x: 0, z: 0 })) : one.items;
            // A place that runs something and that no route reaches is only declared. Stores and queues are provisioned,
            // not deployed, and the user's device loads the program by itself.
            one.provider = Boolean(one.node && one.node.tags && one.node.tags.includes('provider'));
            one.reached = one.zone !== 'run' || one.client || one.provider || ships.some(ship => ship.to === one.id) || !one.items.some(item => RUNS.includes(item.kind));
        });
        return { sites: Array.from(sites.values()), packs, builds, ships, outside, wires, index, mapped: Boolean(data), empty: !nodes.length };
    }

    /** Where a thing is, as seen from a place: a store the application keeps for itself is local. */
    function whereIs(id, from) {
        const entry = model.index.get(id);
        if (entry && entry.nearby) return 'program on the same machine';
        if (!entry || !entry.site) return entry && DATA.includes(entry.kind) ? 'the files do not say where' : 'outside world';
        if (!entry.site.stated) return 'the files do not say where';
        return entry.local ? 'local · on ' + entry.site.name : entry.site === from ? 'on the same place, ' + entry.site.name : 'on ' + entry.site.name;
    }

    /** What a thing keeps, whom it calls outside, and what it talks to inside the system. */
    function facts(id) {
        const links = model.wires.filter(link => (link.from === id || link.to === id) && model.index.has(link.from === id ? link.to : link.from))
            .map(link => ({ other: link.from === id ? link.to : link.from, outward: link.from === id, label: link.label }));
        const kind = link => model.index.get(link.other).kind;
        const beyond = link => !model.index.get(link.other).site;
        const tool = link => model.index.get(link.other).nearby;
        return { data: links.filter(link => DATA.includes(kind(link))), outside: links.filter(link => beyond(link) && !DATA.includes(kind(link)) && !tool(link)),
                 tools: links.filter(tool), system: links.filter(link => !beyond(link) && !DATA.includes(kind(link)) && !tool(link)) };
    }

    // ---- the pieces every scene is made of ----

    function shape(T, kind) {
        if (kind === 'builder') return new T.OctahedronGeometry(5);
        if (kind === 'app') return new T.BoxGeometry(11, 8, 1.8);
        if (kind === 'service') return new T.CylinderGeometry(5, 5, 7, 6);
        if (kind === 'datastore') return new T.CylinderGeometry(4.6, 4.6, 6.5, 28);
        if (kind === 'queue') return new T.TorusGeometry(4, 1.4, 12, 28);
        if (kind === 'outside') return new T.SphereGeometry(5, 14, 10);
        if (kind === 'part') return new T.BoxGeometry(13, 5, 9);
        return new T.BoxGeometry(6.5, 6.5, 6.5);
    }

    function pieces() {
        const stage = kit().stage(), T = stage.T, dom = kit().dom();
        kit().clear();
        const group = stage.group = new T.Group();
        stage.scene.add(group);
        /** @type {Map<string, any>} */
        const things = new Map();
        /** @type {any[]} */
        const drawn = [], tags = [], wires = [], reach = [];
        const tag = (cls, at, title, sub, ids) => {
            const node = element('div', dom.labels, 'living-sign ' + cls);
            if (cls === 'zone' || cls === 'wire') node.textContent = title;
            else { element('b', node, '', title); if (sub) element('i', node, '', sub); }
            // A name stands above its thing, the name of a place below its front edge, the others on their point.
            const anchor = /^(item|part|near|shell)/.test(cls) ? -1 : cls.startsWith('site') ? 1 : 0;
            tags.push({ node, at, ids, size: null, fixed: cls === 'zone', anchor, wire: cls === 'wire', quiet: false });
            reach.push(at);
        };
        const solid = (geometry, color, at, id, opacity, flat) => {
            const mesh = new T.Mesh(geometry, new T.MeshPhongMaterial({ color, transparent: true, opacity: opacity || 1, shininess: 60 }));
            mesh.position.copy(at);
            if (!flat) mesh.scale.setScalar(1.25);
            mesh.userData = { id, opacity: opacity || 1 };
            group.add(mesh);
            drawn.push(mesh);
            return mesh;
        };
        const rimmed = (mesh, color, id) => {
            const rim = new T.LineSegments(new T.EdgesGeometry(mesh.geometry), new T.LineBasicMaterial({ color, transparent: true }));
            rim.position.copy(mesh.position);
            rim.userData = { id, opacity: 1 };
            group.add(rim);
            drawn.push(rim);
        };
        /** A platform on the ground with a bright rim. */
        const pad = (wide, deep, at, look, id, opacity) => {
            const mesh = solid(new T.BoxGeometry(wide, 2.4, deep), look.color, at.clone().setY(-1.2), id, opacity || .92, true);
            rimmed(mesh, look.edge, id);
            [-1, 1].forEach(a => [-1, 1].forEach(b => reach.push(new T.Vector3(at.x + a * wide / 2, 0, at.z + b * deep / 2))));
            return mesh;
        };
        /** A thing of its kind's shape at its spot. */
        const stand = (entry, spot) => {
            const beyond = entry.kind === 'outside' || entry.kind === 'tool';
            const mesh = solid(shape(T, entry.kind), ITEM_COLOR[entry.kind], spot, entry.id, beyond ? .85 : 1);
            if (beyond) mesh.material.wireframe = true;
            if (entry.kind === 'queue') mesh.rotation.y = Math.PI / 2;
            return mesh;
        };
        /** A line from one thing to another, with the beads that show which way it goes. */
        const wire = (from, to, kind, ids, lift, label) => {
            const a = things.get(from).at, b = things.get(to).at;
            const top = a.clone().lerp(b, .5);
            top.y = Math.max(a.y, b.y) + (lift === null ? 12 + a.distanceTo(b) * .16 : lift);
            const curve = new T.QuadraticBezierCurve3(a, top, b);
            const geometry = new T.BufferGeometry().setFromPoints(curve.getPoints(40));
            const dashed = kind === 'talks';
            const line = new T.Line(geometry, dashed ? new T.LineDashedMaterial({ color: WIRE[kind], dashSize: 3, gapSize: 2.2, transparent: true })
                : new T.LineBasicMaterial({ color: WIRE[kind], transparent: true }));
            if (dashed) line.computeLineDistances();
            group.add(line);
            const small = kind === 'talks' || kind === 'calls';
            const beads = [0, .5].map(start => {
                const bead = new T.Mesh(new T.SphereGeometry(small ? .9 : 1.25, 8, 6), new T.MeshBasicMaterial({ color: WIRE[kind], transparent: true }));
                group.add(bead);
                return { bead, start };
            });
            wires.push({ curve, line, beads, ids: new Set(ids), kind, from, to });
            // Named near the far end: the wires of one caller part there, so their names do not pile up beside it.
            if (label) tag('wire', curve.getPoint(.74).setY(curve.getPoint(.74).y + 4), label, null, [from, to]);
        };
        return { T, group, things, drawn, tags, wires, reach, tag, solid, rimmed, pad, stand, wire };
    }

    /** Rows of a list across a pad or a column: `across` in a row at most. With several rows every other column stands
     *  half a row back, so that the names of neighbours do not lie on one line. */
    function rows(list, across, stepX, stepZ, x, z) {
        const cols = Math.max(1, Math.min(list.length, across)), deep = Math.max(1, Math.ceil(list.length / cols));
        const shift = deep > 1 && cols > 1 ? stepZ / 2 : 0;
        list.forEach((one, n) => {
            one.x = x + (n % cols - (cols - 1) / 2) * stepX;
            one.z = z + (Math.floor(n / cols) - (deep - 1) / 2) * stepZ + (n % cols % 2 ? shift / 2 : -shift / 2);
        });
        return { wide: cols * stepX, deep: deep * stepZ + shift };
    }
    /** How many stand side by side: a few in one row, many in rows that go back. */
    const across = count => count <= 2 ? count : count <= 12 ? 2 : count <= 24 ? 3 : 4;

    // ---- the whole deployment: places, what is installed on them, the routes ----

    function build() {
        const k = pieces(), T = k.T, things = k.things;
        // Columns from left to right: where it is built, the packages, where they are kept, where it runs, the outside.
        // What is there for development and tests stands in front of the builders, under a title of its own.
        const lab = model.sites.filter(site => site.zone === 'lab');
        const zones = [model.sites.filter(site => site.zone === 'build').concat(lab)].concat(['shelf', 'run'].map(zone => model.sites.filter(site => site.zone === zone)));
        model.sites.forEach(site => {
            site.cols = Math.max(1, across(site.shown.length));
            const size = rows(site.shown, site.cols, pitch(site.shown), GRID[1], 0, 0);
            site.wide = size.wide + 14;
            site.deep = size.deep + 6;
        });
        // The first place of development and tests leaves room for that title behind it.
        const titled = site => site === lab[0] ? 26 : 0;
        const stack = list => {
            let z = -(list.reduce((sum, site) => sum + site.deep + titled(site), 0) + (list.length - 1) * LANE) / 2;
            list.forEach(site => { z += titled(site); site.z = z + site.deep / 2; z += site.deep + LANE; });
            return Math.max(0, ...list.map(site => site.wide));
        };
        const packs = [model.packs, model.packs.length <= 8 ? 1 : 2, 74, 62], outside = [model.outside, model.outside.length <= 9 ? 1 : model.outside.length <= 20 ? 2 : 3, 86, 50];
        /** @type {any} */
        const column = {};
        let x = 0;
        const next = (name, wide) => { if (!wide) return; column[name] = x + wide / 2; x += wide + GAP; };
        const widths = zones.map(stack);
        next('build', widths[0]);
        next('pack', model.packs.length ? rows(packs[0], packs[1], packs[2], packs[3], 0, 0).wide : 0);
        next('shelf', widths[1]);
        next('run', widths[2]);
        next('out', model.outside.length ? rows(outside[0], outside[1], outside[2], outside[3], 0, 0).wide : 0);
        if (model.packs.length) rows(packs[0], packs[1], packs[2], packs[3], column.pack, 0);
        if (model.outside.length) rows(outside[0], outside[1], outside[2], outside[3], column.out, 0);

        model.sites.forEach(site => {
            const look = !site.reached ? ZONE.idle : site.client ? ZONE.client : ZONE[site.zone];
            site.x = column[site.zone === 'lab' ? 'build' : site.zone];
            k.pad(site.wide, site.deep, new T.Vector3(site.x, 0, site.z), look, site.id);
            things.set(site.id, { id: site.id, type: 'site', name: site.name, site, at: new T.Vector3(site.x, 1, site.z) });
            const note = site.zone === 'lab' ? STAGE[site.stage] : site.reached || !site.stated ? '' : 'nothing deploys here';
            k.tag('site ' + site.zone + (site.reached ? '' : ' idle') + (site.client ? ' client' : ''), new T.Vector3(site.x, 0, site.z + site.deep / 2 + 3), site.name,
                  [site.sub, note].filter(Boolean).join(' · '), [site.id]);
            rows(site.shown, site.cols, pitch(site.shown), GRID[1], site.x, site.z);
            site.shown.forEach(item => {
                const spot = new T.Vector3(item.x, item.kind === 'queue' ? 6 : 5.4, item.z);
                k.stand(item, spot);
                things.set(item.id, { id: item.id, type: 'item', name: item.name, item, site, at: spot });
                k.tag('item' + (DATA.includes(item.kind) ? ' data' : ''), spot.clone().setY(spot.y + 9), item.name, ['crate', 'builder'].includes(item.kind) ? null : item.tech, [item.id, site.id]);
            });
        });
        model.packs.forEach(pack => {
            const spot = new T.Vector3(pack.x, 26, pack.z);
            k.stand(pack, spot).rotation.set(.3, .6, 0);
            things.set(pack.id, { id: pack.id, type: 'pack', name: pack.name, pack, at: spot });
            k.tag('item pack', spot.clone().setY(spot.y + 8), pack.name, pack.tech, [pack.id]);
        });
        model.outside.forEach(one => {
            const spot = new T.Vector3(one.x, 6, one.z);
            k.stand(one, spot);
            things.set(one.id, { id: one.id, type: 'outside', name: one.name, outside: one, at: spot });
            k.tag('item out' + (DATA.includes(one.kind) ? ' data' : ''), spot.clone().setY(spot.y + 8), one.name, one.nearby ? 'program on the same machine' : one.tech, [one.id]);
        });
        const far = Math.min(0, ...k.reach.map(point => point.z)) - 64;
        if (lab.length) k.tag('zone', new T.Vector3(lab[0].x, 0, lab[0].z - lab[0].deep / 2 - 16), ZONE.lab.title, null, []);
        [['build', ZONE.build.title], ['pack', 'PACKAGES'], ['shelf', ZONE.shelf.title], ['run', ZONE.run.title], ['out', 'OUTSIDE WORLD']].forEach(pair => {
            const empty = pair[0] === 'build' && !model.sites.some(site => site.zone === 'build');
            if (column[pair[0]] !== undefined && !empty) k.tag('zone', new T.Vector3(column[pair[0]], 0, far), pair[1], null, []);
        });

        // A route: the builder, its place, the package, where it goes and what it becomes there.
        const routes = model.ships.map(ship => ({ ship, makers: ship.pack ? model.builds.filter(pair => pair[1] === ship.pack).map(pair => pair[0]) : [ship.maker],
            end: ship.item || (ship.pack && things.has(ship.to + '/' + ship.pack) ? ship.to + '/' + ship.pack : ship.to) }));
        const chain = pack => {
            const ids = new Set([pack]);
            model.builds.filter(pair => pair[1] === pack).forEach(pair => { ids.add(pair[0]); ids.add(things.get(pair[0]).site.id); });
            routes.filter(route => route.ship.pack === pack).forEach(route => { ids.add(route.ship.to); ids.add(route.end); });
            return ids;
        };
        model.builds.forEach(pair => k.wire(pair[0], pair[1], 'builds', Array.from(chain(pair[1])), null, ''));
        routes.forEach(route => k.wire(route.ship.pack || route.ship.maker, route.end, route.ship.verb,
            [route.ship.pack, route.ship.to, route.end].concat(route.makers, route.makers.map(id => things.get(id).site.id)).filter(Boolean), null, ''));
        model.wires.forEach(link => {
            const ids = [link.from, link.to], a = things.get(link.from), b = things.get(link.to);
            [a, b].forEach(thing => { if (thing.site && thing.type !== 'site') ids.push(thing.site.id); });
            const near = a.site && a.site === b.site;
            k.wire(link.from, link.to, 'talks', ids, near ? 7 : 10, near ? '' : link.label);
        });
        world = Object.assign(k, { entry: null, site: null, routes, links: [], parts: [], hidden: 0 });
    }

    // ---- inside one installed thing: its parts, its data, whom each part calls and who calls it ----

    /** The parts of an application: the modules of its code, with the lines of the application map laid on them. */
    function anatomy(entry) {
        const living = kit().map(), map = systemMap();
        const number = living ? living.systems.findIndex(system => system.name === entry.system) : -1;
        if (number < 0) return null;
        const system = living.systems[number];
        /** @type {any[]} */
        const parts = system.modules.map((name, module) => ({ id: 'part:' + module, module, name, bricks: [], col: 1, meets: false, reaches: false, x: 0, z: 0 }));
        const owner = new Map();
        living.bricks.forEach((brick, at) => {
            const unit = living.units[brick.unit];
            if (unit.system !== number || !parts[unit.module]) return;
            parts[unit.module].bricks.push(at);
            owner.set(at, parts[unit.module]);
            if (brick.kind === 0) parts[unit.module].meets = true;
        });
        const file = new Map(living.files.map((path, at) => [path, at]));
        /** The part a line of code is in: the function around the line, or any function of that file. */
        const partAt = citation => {
            const at = citation && file.get(citation.path);
            if (at === undefined) return null;
            let best = null, span = Infinity, any = null;
            owner.forEach((part, index) => {
                const brick = living.bricks[index];
                if (brick.file !== at) return;
                any = any || part;
                if (brick.line <= citation.line && citation.line <= brick.end && brick.end - brick.line < span) { best = part; span = brick.end - brick.line; }
            });
            return best || any;
        };
        /** @type {any[]} */
        const links = [];
        const link = (from, to, label, cited) => {
            if (!links.some(one => one.from === from && one.to === to)) links.push({ from, to, label, cited: cited || null });
        };
        /** The thing of the scene a name of the application map is: this application's own store first. */
        const named = name => {
            const all = Array.from(model.index.values()).filter(one => one.system === name);
            return all.find(one => one.id.endsWith('@' + entry.system)) || all.find(one => !one.local) || null;
        };
        (map ? map.links : []).forEach(said => {
            if (said.from === entry.system) {
                const other = named(said.to);
                if (!other || other.id === entry.id) return;
                const makers = Array.from(new Set(said.evidence.map(partAt).filter(Boolean)));
                makers.forEach(part => { part.reaches = true; });
                (makers.length ? makers : [null]).forEach(part => link(part ? part.id : entry.id, other.id, carrier(said),
                    said.evidence.find(citation => partAt(citation) === part) || said.evidence[0]));
            } else if (said.to === entry.system) {
                const other = named(said.from);
                if (!other || other.id === entry.id) return;
                const doors = Array.from(new Set((map.doors[entry.system] || []).filter(door => door.medium === said.medium).map(partAt).filter(Boolean)));
                doors.forEach(part => { part.meets = true; });
                (doors.length ? doors : [null]).forEach(part => link(other.id, part ? part.id : entry.id, carrier(said), said.evidence[0]));
            }
        });
        // What the deployment files say and no line of the code shows starts at the thing itself.
        model.wires.filter(wire => wire.from === entry.id || wire.to === entry.id).forEach(wire => {
            const other = wire.from === entry.id ? wire.to : wire.from, files = other === 'files@' + entry.site.id;
            if (!model.index.has(other) || links.some(one => one.from === other || one.to === other)) return;
            if (files) parts.filter(part => part.bricks.some(at => living.bricks[at].touches >> FILES & 1)).forEach(part => { part.reaches = true; link(part.id, other, 'files', null); });
            else link(wire.from === entry.id ? entry.id : other, wire.from === entry.id ? other : entry.id, wire.label, null);
        });
        const linked = part => links.filter(one => one.from === part.id || one.to === part.id).length;
        const alive = parts.filter(part => part.bricks.length);
        alive.forEach(part => { part.col = part.meets && !part.reaches ? 0 : part.reaches && !part.meets ? 2 : part.meets ? 0 : 1; });
        const columns = [0, 1, 2].map(col => alive.filter(part => part.col === col).sort((a, b) => linked(b) - linked(a) || b.bricks.length - a.bricks.length).slice(0, PARTS));
        const shown = new Set(columns.flat().map(part => part.id));
        // The calls between the parts that are drawn.
        living.calls.forEach(call => {
            const from = owner.get(call.from), to = owner.get(call.to);
            if (from && to && from !== to && shown.has(from.id) && shown.has(to.id)) link(from.id, to.id, '', null);
        });
        const kept = links.filter(one => (!one.from.startsWith('part:') || shown.has(one.from)) && (!one.to.startsWith('part:') || shown.has(one.to)));
        return { number, columns, links: kept, hidden: alive.length - shown.size };
    }

    function buildInside(entry) {
        const found = anatomy(entry);
        if (!found) return false;
        const k = pieces(), T = k.T, things = k.things, site = entry.site;
        const isPart = id => id.startsWith('part:');
        /** @type {string[]} */
        const others = [];
        found.links.forEach(link => [link.from, link.to].forEach(id => { if (!isPart(id) && id !== entry.id && !others.includes(id)) others.push(id); }));
        const local = others.filter(id => model.index.get(id).site === site && DATA.includes(model.index.get(id).kind));
        const callers = others.filter(id => !local.includes(id) && found.links.some(link => link.from === id) && !found.links.some(link => link.to === id));
        const callees = others.filter(id => !local.includes(id) && !callers.includes(id));

        found.columns.forEach((list, col) => rows(list, 1, 0, 44, (col - 1) * 88, 0));
        const beside = local.map(id => model.index.get(id));
        rows(beside, 1, 0, 44, 204, 0);
        const deep = Math.max(...found.columns.map(list => list.length), local.length, 2) * 44 + 26;
        const floor = { left: -152, right: local.length ? 244 : 152 };
        k.pad(floor.right - floor.left, deep + 34, new T.Vector3((floor.left + floor.right) / 2, 0, 0), site.client ? ZONE.client : ZONE.run, null, .5);
        k.tag('site run' + (site.client ? ' client' : ''), new T.Vector3((floor.left + floor.right) / 2, 0, deep / 2 + 22), site.name, site.sub, []);
        // The thing itself: a raised plate its parts stand on.
        const plate = k.solid(new T.BoxGeometry(264, 1.6, deep), '#22324f', new T.Vector3(0, .8, 0), null, .95, true);
        k.rimmed(plate, ITEM_COLOR[entry.kind], null);
        k.tag('shell', new T.Vector3(0, 2, -deep / 2 - 4), entry.name, [KIND[entry.kind], entry.tech].filter(Boolean).join(' · '), []);
        things.set(entry.id, { id: entry.id, type: 'shell', name: entry.name, at: new T.Vector3(0, 1.8, deep / 2 - 6) });

        found.columns.forEach((list, col) => list.forEach(part => {
            const spot = new T.Vector3(part.x, 5.6, part.z);
            k.solid(shape(T, 'part'), PART_COLOR[col], spot, part.id);
            things.set(part.id, { id: part.id, type: 'part', name: part.name, part, at: spot });
            k.tag('item part', spot.clone().setY(spot.y + 7), part.name, plural(part.bricks.length, 'function'), [part.id]);
        }));
        const near = (one, x, z) => {
            const spot = new T.Vector3(x, one.kind === 'queue' ? 6 : 5.4, z);
            k.stand(one, spot);
            things.set(one.id, { id: one.id, type: 'near', name: one.name, entry: one, at: spot, where: whereIs(one.id, site) });
            k.tag('item near' + (DATA.includes(one.kind) ? ' data' : ''), spot.clone().setY(spot.y + 9), one.name, whereIs(one.id, site), [one.id]);
        };
        beside.forEach(one => near(one, one.x, one.z));
        const column = (ids, x, side, title) => {
            const list = ids.map(id => model.index.get(id));
            if (!list.length) return;
            const cols = Math.ceil(list.length / 8), size = rows(list, cols, 104, 46, x + side * (cols - 1) * 52, 0);
            list.forEach(one => near(one, one.x, one.z));
            k.tag('zone', new T.Vector3(x + side * (cols - 1) * 52, 0, Math.min(-size.deep / 2, -deep / 2) - 34), title, null, []);
        };
        column(callers, -232, -1, 'CALLS IT');
        column(callees, local.length ? 324 : 232, 1, 'IT CALLS');
        if (local.length) k.tag('zone', new T.Vector3(204, 0, -deep / 2 - 30), 'DATA ON THIS PLACE', null, []);

        found.links.forEach(link => {
            const within = isPart(link.from) && isPart(link.to);
            k.wire(link.from, link.to, within ? 'calls' : 'talks', [link.from, link.to], within ? 6 : 9, link.label);
        });
        world = Object.assign(k, { entry, site, routes: [], links: found.links, parts: found.columns.flat(), hidden: found.hidden, number: found.number });
        return true;
    }

    // ---- camera: everything in what the header, the panel and the legend leave free ----

    function fit() {
        const stage = kit().stage(), dom = kit().dom(), T = stage.T, camera = stage.camera;
        const box = dom.canvas.getBoundingClientRect(), width = box.width, height = box.height;
        if (!width || !height || !world.reach.length) return;
        camera.aspect = width / height;
        camera.updateProjectionMatrix();
        const covered = A.living.panels.covered();
        const top = Math.max(70, dom.verdict.getBoundingClientRect().bottom - box.top) + 30;
        const bottom = legend && legend.offsetHeight ? box.bottom - legend.getBoundingClientRect().top + 30 : 60;
        const free = { left: covered.left + 100, right: Math.max(covered.left + 300, width - covered.right - 110), top, bottom: Math.max(top + 160, height - bottom) };
        const corners = world.reach;
        const left = Math.min(...corners.map(point => point.x)), right = Math.max(...corners.map(point => point.x));
        const tilt = 50 * Math.PI / 180, turn = -.12;
        const middle = new T.Vector3((left + right) / 2, 0, 0);
        let distance = 600;
        const stand = () => {
            camera.position.set(middle.x + distance * Math.sin(turn) * Math.cos(tilt), distance * Math.sin(tilt), middle.z + distance * Math.cos(turn) * Math.cos(tilt));
            camera.lookAt(middle);
            camera.updateMatrixWorld();
        };
        // Seen from here, the corners of the scene take this much of the view.
        const seen = () => {
            const area = { left: Infinity, right: -Infinity, top: Infinity, bottom: -Infinity }, point = new T.Vector3();
            corners.forEach(corner => {
                point.copy(corner).project(camera);
                const x = (point.x + 1) / 2 * width, y = (1 - point.y) / 2 * height;
                area.left = Math.min(area.left, x); area.right = Math.max(area.right, x); area.top = Math.min(area.top, y); area.bottom = Math.max(area.bottom, y);
            });
            return area;
        };
        for (let pass = 0; pass < 8; pass++) {
            stand();
            const area = seen();
            // Nearer or farther until it fills the free part, then sideways until it stands in its middle.
            distance *= Math.max((area.right - area.left) / (free.right - free.left), (area.bottom - area.top) / (free.bottom - free.top), .05);
            stand();
            const now = seen(), unit = 2 * distance * Math.tan(camera.fov * Math.PI / 360) / height;
            const aside = ((now.left + now.right) / 2 - (free.left + free.right) / 2) * unit, down = ((now.top + now.bottom) / 2 - (free.top + free.bottom) / 2) * unit;
            const rightward = new T.Vector3().setFromMatrixColumn(camera.matrixWorld, 0), upward = new T.Vector3().setFromMatrixColumn(camera.matrixWorld, 1);
            middle.addScaledVector(rightward, aside).addScaledVector(upward, -down);
        }
        stand();
        stage.controls.target.copy(middle);
    }

    // ---- what is lit: the clicked thing and everything on its routes ----

    function lit() {
        const thing = chosen && world.things.get(chosen);
        if (!thing) return null;
        const ids = new Set([chosen]);
        const along = id => world.wires.forEach(wire => { if (wire.ids.has(id)) wire.ids.forEach(other => ids.add(other)); });
        along(chosen);
        if (thing.type === 'site') thing.site.shown.forEach(item => { ids.add(item.id); along(item.id); });
        if (thing.site && thing.type === 'item') ids.add(thing.site.id);
        return ids;
    }

    function light() {
        const ids = lit(), thing = chosen && world.things.get(chosen);
        const own = new Set(thing && thing.type === 'site' ? thing.site.shown.map(item => item.id).concat(chosen) : [chosen]);
        world.drawn.forEach(mesh => { mesh.material.opacity = mesh.userData.opacity * (!ids || mesh.userData.id === null || ids.has(mesh.userData.id) ? 1 : .13); });
        world.wires.forEach(wire => {
            const on = !ids || Array.from(own).some(id => wire.ids.has(id));
            // The calls between the parts stay quiet until a part is chosen.
            wire.line.material.opacity = on ? (wire.kind === 'calls' && !ids ? .45 : .9) : .06;
            wire.beads.forEach(one => { one.bead.material.opacity = on ? 1 : 0; });
        });
        // Many lines at once: what each carries is written when a thing is chosen, for its own lines.
        const crowded = world.tags.filter(one => one.wire).length > 6;
        world.tags.forEach(one => {
            const mine = one.ids.some(id => own.has(id));
            one.node.classList.toggle('dim', Boolean(ids) && one.ids.length > 0 && !(one.wire ? mine : one.ids.some(id => ids.has(id))));
            one.quiet = one.wire && crowded && !(ids && mine);
            one.node.classList.toggle('quiet', one.quiet);
        });
        kit().invalidate();
    }

    // ---- the panel: what the clicked thing is, how it gets there, what it keeps and whom it talks to ----

    const nameOf = id => world.things.has(id) ? world.things.get(id).name : model.index.has(id) ? model.index.get(id).name : id;

    function source(host, path, line) {
        if (!path) return;
        const node = element('small', host, 'living-source', path + (line ? ':' + line : ''));
        node.addEventListener('click', event => { event.stopPropagation(); A.post('openFile', line ? { path, line, endLine: line } : { path }); });
    }

    function title(host, name, kind, summary, path, line) {
        element('b', host, '', name);
        element('span', host, '', kind);
        if (summary) element('p', host, 'living-doc', summary);
        source(host, path, line);
    }

    /** One line of a list: a thing of the picture is chosen by a click on it. */
    function row(host, id, note, cited) {
        const here = world.things.has(id);
        const node = element('div', host, here ? 'living-hit' : 'living-row', nameOf(id));
        if (note) element('span', node, '', note);
        if (cited) source(node, cited.path, cited.line);
        if (here) node.addEventListener('click', () => choose(id));
    }

    function list(host, heading, items, none) {
        element('h4', host, '', heading);
        if (!items.length) { element('span', host, 'living-none', none); return; }
        items.forEach(item => row(host, item[0], item[1], item[2]));
    }

    /** One way something gets to a place. On the panel of the place it ends at the thing that is put there. */
    function routeLine(host, route, whole) {
        const node = element('div', host, 'living-route');
        if (!route.makers.length) element('span', node, 'living-missing', 'no builder found');
        route.makers.forEach((id, n) => {
            if (n) node.appendChild(document.createTextNode(' or '));
            node.appendChild(document.createTextNode(nameOf(id) + ' '));
            element('small', node, '', 'on ' + world.things.get(id).site.name);
        });
        if (route.ship.pack) { node.appendChild(document.createTextNode(' → ')); element('em', node, '', nameOf(route.ship.pack)); }
        node.appendChild(document.createTextNode(' → '));
        element('s', node, '', route.ship.verb);
        node.appendChild(document.createTextNode(' ' + nameOf(whole && route.ship.item ? route.ship.item : route.ship.to)));
    }

    const routesInto = (siteId, itemId) => world.routes.filter(route => route.ship.to === siteId && (!itemId || route.ship.item === itemId || route.end === itemId));

    /** The lines of code the application map has for a link between two things. */
    function cited(a, b) {
        const said = told(model.index.get(a), model.index.get(b))[0];
        return said && said.evidence[0] || null;
    }

    /** What something that runs keeps and whom it talks to; "nothing found" is said, not left out. */
    function keepsAndCalls(host, id, from) {
        const found = facts(id);
        const line = link => [link.other, [link.label, whereIs(link.other, from)].filter(Boolean).join(' · '), cited(id, link.other)];
        const way = link => [link.other, [link.outward ? 'calls it' : 'is called by it', link.label].filter(Boolean).join(' · '), cited(id, link.other)];
        list(host, 'Data', found.data.map(line), 'No data store found in its code.');
        if (found.tools.length) list(host, 'Programs on the same machine', found.tools.map(way), '');
        list(host, 'Outside calls', found.outside.map(way), 'No outside calls found in its code.');
        if (found.system.length) list(host, 'Inside the system', found.system.map(link => [link.other, way(link)[1] + ' · ' + whereIs(link.other, from), cited(id, link.other)]), '');
    }

    function usedBy(host, id) {
        const links = model.wires.filter(link => link.from === id || link.to === id);
        list(host, 'Used by', links.map(link => { const other = link.from === id ? link.to : link.from; return [other, link.label, cited(id, other)]; }),
             'Nothing in the code reads or writes it.');
    }

    function describeWhole(host) {
        const thing = chosen && world.things.get(chosen);
        if (!thing) {
            const of = zone => model.sites.filter(site => site.zone === zone);
            element('b', host, '', 'Deployment');
            element('span', host, '', 'From where to where: click a place, a thing on it, a package or a builder.');
            list(host, 'Runs on', of('run').map(site => [site.id, !site.stated ? site.shown.map(item => item.name).join(', ')
                : site.reached ? site.shown.map(item => item.name).join(', ') : 'declared, nothing deploys here']), 'No place where it runs was found.');
            list(host, 'Kept in', of('shelf').map(site => [site.id, site.shown.map(item => item.name).join(', ')]), 'No shelf found: nothing is published.');
            list(host, 'Built on', of('build').map(site => [site.id, site.items.map(item => item.name).join(', ')]), 'No builder found.');
            list(host, 'Outside world', model.outside.map(one => [one.id, one.tech]), 'No outside calls found.');
            if (of('lab').length) list(host, 'Development and tests', of('lab').map(site => [site.id, site.shown.map(item => item.name).join(', ')]), '');
            return;
        }
        if (thing.type === 'site') {
            const site = thing.site, into = routesInto(site.id);
            title(host, site.name, [site.client ? "Where it runs: the user's device" : { build: 'Where it is built', shelf: 'Where packages are kept', run: 'Where it runs', lab: 'Development and tests' }[site.zone],
                site.sub].filter(Boolean).join(' · '), site.summary, site.path, site.line);
            if (site.zone === 'lab') {
                element('p', host, 'living-doc', site.stage === 'test' ? 'It exists only while tests run. The program is not deployed here.'
                    : "It is for work on a person's machine. The program is not deployed here.");
            } else if (site.zone !== 'build') {
                element('h4', host, '', 'How it gets here');
                if (site.client) element('p', host, 'living-doc', 'Nothing is deployed to this place: it loads the program from where its files are served, every time it is opened.');
                else if (site.provider) element('p', host, 'living-doc', 'Nothing of the repository is deployed here: ' + site.name + ' provides what stands on it.');
                else if (into.length) into.forEach(route => routeLine(host, route, true));
                else if (site.items.some(item => RUNS.includes(item.kind))) {
                    element('span', host, 'living-missing', site.stated
                        ? 'Nothing in the repository deploys here: the place is declared, but no workflow or script that puts anything on it was found.'
                        : 'No file says where these run, and no workflow or script that deploys them was found.');
                } else element('span', host, '', 'Provisioned, not deployed: these are services of the platform.');
            }
            const helpers = site.zone === 'build' ? site.shown.filter(item => item.kind !== 'builder') : [];
            list(host, site.zone === 'build' ? 'Builders here' : site.zone === 'shelf' ? 'Lies here' : site.zone === 'lab' ? 'Started here' : 'Installed here',
                 site.shown.filter(item => !helpers.includes(item)).map(item => [item.id, item.tech]), 'Nothing.');
            if (helpers.length) list(host, 'Started for the tests', helpers.map(item => [item.id, item.tech]), '');
            return;
        }
        if (thing.type === 'pack') {
            const pack = thing.pack, goes = world.routes.filter(route => route.ship.pack === pack.id);
            title(host, pack.name, ['package', pack.tech].filter(Boolean).join(' · '), pack.summary, pack.path, pack.line);
            list(host, 'Built by', model.builds.filter(pair => pair[1] === pack.id).map(pair => [pair[0], 'on ' + world.things.get(pair[0]).site.name]), 'No builder found.');
            list(host, 'Goes to', goes.map(route => [route.ship.to, route.ship.verb + (route.ship.item ? ' · becomes ' + nameOf(route.ship.item) : '')]), 'It is published nowhere and deployed nowhere.');
            return;
        }
        if (thing.type === 'outside') {
            const one = thing.outside;
            title(host, one.name, [DATA.includes(one.kind) ? KIND[one.kind] + ' · the files do not say where it is' : 'outside world', one.node.tech].filter(Boolean).join(' · '), one.summary, one.path, one.line);
            usedBy(host, one.id);
            return;
        }
        const item = thing.item, pack = item.pack ? model.index.get(item.pack) : null, shown_ = pack || item;
        const staged = item.stage === 'test' ? 'It is started for the tests and gone when they end: it is not part of where the program runs.'
            : item.stage ? "It is for work on a person's machine: it is not part of where the program runs." : '';
        title(host, item.name, [KIND[item.kind], item.kind === 'tool' ? '' : item.tech, STAGE[item.stage], 'on ' + thing.site.name].filter(Boolean).join(' · '), shown_.summary, shown_.path, shown_.line);
        if (item.kind === 'builder') {
            element('h4', host, '', 'Steps');
            if (!item.steps.length) element('span', host, 'living-none', 'No command of it was read.');
            item.steps.forEach((step, n) => {
                const node = element('div', host, step.path ? 'living-hit' : 'living-row', (n + 1) + '. ' + step.name);
                if (step.summary) element('span', node, '', step.summary);
                if (step.path) node.addEventListener('click', () => A.post('openFile', step.line ? { path: step.path, line: step.line, endLine: step.line } : { path: step.path }));
            });
            list(host, 'Makes', model.builds.filter(pair => pair[0] === item.id).map(pair => [pair[1], world.routes.filter(route => route.ship.pack === pair[1])
                .map(route => route.ship.verb + ' ' + nameOf(route.ship.to)).join(' · ')]), 'No package of it was found.');
            const direct = world.routes.filter(route => route.ship.maker === item.id);
            if (direct.length) list(host, 'Deploys', direct.map(route => [route.end, route.ship.verb + ' ' + nameOf(route.ship.to)]), '');
        } else if (item.kind === 'crate') {
            list(host, 'Built by', model.builds.filter(pair => pair[1] === item.pack).map(pair => [pair[0], 'on ' + world.things.get(pair[0]).site.name]), 'No builder found.');
        } else if (item.kind === 'tool') {
            element('p', host, 'living-doc', 'A program on ' + thing.site.name + ' that the applications there start as a process. It is not a service on the network.');
            usedBy(host, item.id);
        } else if (DATA.includes(item.kind)) {
            element('p', host, 'living-doc', staged ? staged : item.local ? 'Local: it lives on ' + thing.site.name + ', beside the application that uses it. Nothing deploys it and there is no database server to reach.'
                : 'A service of the platform (' + thing.site.name + '): provisioned, not deployed.');
            usedBy(host, item.id);
        } else {
            const into = routesInto(thing.site.id, item.id);
            if (item.system && A.living.hasSystem(item.system)) {
                element('button', host, 'living-inside', 'Look inside →').addEventListener('click', () => enter(item.id));
            } else element('span', host, 'living-none', 'Its code was not found among the applications of the map, so it has no inside to show.');
            element('h4', host, '', 'How it gets here');
            if (into.length) into.forEach(route => routeLine(host, route));
            else if (thing.site.client) element('span', host, '', 'Loaded by ' + thing.site.name + ', every time it is opened.');
            else if (staged) element('span', host, '', staged);
            else if (item.starter) element('span', host, '', 'Started by ' + item.starter + ' as a process, so it runs where ' + item.starter + ' runs.');
            else element('span', host, 'living-missing', 'No workflow or script that puts it ' + (thing.site.stated ? 'on ' + thing.site.name : 'anywhere') + ' was found.');
            keepsAndCalls(host, item.id, thing.site);
        }
    }

    function describeInside(host) {
        const thing = chosen && world.things.get(chosen), entry = world.entry, living = kit().map();
        const calls = id => world.links.filter(link => link.from === id), calledBy = id => world.links.filter(link => link.to === id);
        const note = (other, label) => [label, world.things.get(other).where].filter(Boolean).join(' · ');
        if (!thing || thing.type === 'shell') {
            title(host, entry.name, ['inside', KIND[entry.kind], entry.tech, 'on ' + world.site.name].filter(Boolean).join(' · '), entry.summary, entry.path, entry.line);
            list(host, 'Parts', world.parts.map(part => [part.id, plural(part.bricks.length, 'function')]), 'No function of it was found.');
            if (world.hidden) element('span', host, 'living-none', plural(world.hidden, 'smaller part') + ' with fewer links ' + (world.hidden === 1 ? 'is' : 'are') + ' not drawn.');
            element('button', host, '', 'Open all its code in the Living form').addEventListener('click', () => kit().dive([world.number]));
            keepsAndCalls(host, entry.id, world.site);
            return;
        }
        if (thing.type === 'part') {
            const part = thing.part;
            element('b', host, '', part.name);
            element('span', host, '', 'part of ' + entry.name + ' · ' + plural(part.bricks.length, 'function'));
            const members = part.bricks.slice().sort((a, b) => living.bricks[b].branches - living.bricks[a].branches).slice(0, 60)
                .map(at => ({ path: living.files[living.bricks[at].file], line: living.bricks[at].line, end: living.bricks[at].end }));
            A.living.about(host, entry.name + ' / ' + part.name, members);
            element('button', host, '', 'Open it in the Living form').addEventListener('click', () => kit().dive([world.number, part.module]));
            list(host, 'Calls', calls(part.id).map(link => [link.to, world.things.get(link.to).where ? note(link.to, link.label) : link.label, link.cited]), 'It calls nothing outside itself.');
            list(host, 'Is called by', calledBy(part.id).map(link => [link.from, world.things.get(link.from).where ? note(link.from, link.label) : link.label, link.cited]), 'Nothing calls it here.');
            return;
        }
        const one = thing.entry, links = world.links.filter(link => link.from === thing.id || link.to === thing.id);
        title(host, one.name, [KIND[one.kind], one.tech, thing.where].filter(Boolean).join(' · '), one.summary, one.path, one.line);
        list(host, entry.name + ' reaches it through', links.map(link => [link.from === thing.id ? link.to : link.from, link.label, link.cited]), '');
    }

    function panel(host) {
        if (!model || !world) { element('b', host, '', 'Deployment'); return; }
        if (model.empty) {
            element('b', host, '', 'Deployment');
            element('span', host, '', model.mapped ? 'The deployment map says nothing about how this program is built, shipped and run.'
                : 'How this program is built, shipped and run is not mapped yet.');
            const run = element('button', host, '', busy() ? 'Analysis is running…' : 'Run analysis');
            run.disabled = busy();
            run.addEventListener('click', () => { run.disabled = true; run.textContent = 'Analysis is running…'; A.post('analyze'); });
            return;
        }
        // The panel may cover the empty ground a click on which lets go of what is chosen.
        if (chosen && world.things.has(chosen) && world.things.get(chosen).type !== 'shell') {
            element('button', host, 'living-all', world.entry ? '← ' + world.entry.name : '← All places').addEventListener('click', () => choose(null));
        }
        if (world.entry) describeInside(host); else describeWhole(host);
    }

    /** The sentence above the picture: where the program ends up, where its data is, whom it calls. */
    function verdict(host) {
        host.textContent = '';
        if (!model || model.empty || !world) return;
        const say = text => host.appendChild(document.createTextNode(text));
        const names = ids => ids.map(nameOf).join(', ');
        if (world.entry) {
            const found = facts(world.entry.id), local = found.data.filter(link => model.index.get(link.other).local), away = found.data.filter(link => !local.includes(link));
            say('Inside '); element('b', host, '', world.entry.name); say(' on '); element('b', host, '', world.site.name);
            say(': ' + plural(world.parts.length + world.hidden, 'part') + '.');
            if (!found.data.length) element('span', host, 'living-missing', ' No data store found in its code.');
            else say(' Data: ' + [local.length ? names(local.map(link => link.other)) + ' (local, on this place)' : '', away.length ? away.map(link => nameOf(link.other) + ' (' + whereIs(link.other, world.site) + ')').join(', ') : ''].filter(Boolean).join('; ') + '.');
            if (found.data.length && !away.length) say(' No database server.');
            if (found.tools.length) say(' Starts programs on the same machine: ' + names(found.tools.map(link => link.other)) + '.');
            say(found.outside.length ? ' Outside calls: ' + names(found.outside.map(link => link.other)) + '.' : ' No outside calls found in its code.');
            return;
        }
        // The provider of a database is where the data is, not where the program ends up.
        const run = model.sites.filter(site => site.zone === 'run'), live = run.filter(site => site.reached && site.stated && !site.provider);
        const idle = run.filter(site => !site.reached && site.stated), vague = run.find(site => !site.stated), shelf = model.sites.filter(site => site.zone === 'shelf');
        say('Ends up in ' + plural(live.length, 'place') + (live.length ? ': ' : ''));
        live.forEach((site, n) => { if (n) say(', '); element('b', host, '', site.name); });
        say('.');
        if (shelf.length) say(' Packages are kept in ' + shelf.map(site => site.name).join(' and ') + '.');
        const stores = run.map(site => ({ site, items: site.items.filter(item => DATA.includes(item.kind)) })).filter(one => one.items.length);
        const adrift = model.outside.filter(one => DATA.includes(one.kind));
        if (!stores.length && !adrift.length) say(' No data store found.');
        const placed = (one, local) => { const found_ = Array.from(new Set(one.items.filter(item => item.local === local).map(item => item.name))); return found_.length ? found_.join(', ') + (local ? ' local on ' : ' on ') + one.site.name : ''; };
        if (stores.length) say(' Data: ' + stores.flatMap(one => [placed(one, true), placed(one, false)]).filter(Boolean).join('; ') + '.');
        if (stores.length && !adrift.length && stores.every(one => one.items.every(item => item.local))) say(' No database server.');
        if (adrift.length) say(' ' + adrift.map(one => one.name).join(', ') + ': the files do not say where ' + (adrift.length === 1 ? 'it is' : 'they are') + '.');
        const callers = model.outside.filter(one => !DATA.includes(one.kind) && !one.nearby);
        const tools = Array.from(new Set(Array.from(model.index.values()).filter(entry => entry.nearby && !entry.stage).map(entry => entry.name)));
        if (tools.length) say(' Starts programs on the same machine: ' + tools.slice(0, 8).join(', ') + (tools.length > 8 ? ' and ' + (tools.length - 8) + ' more' : '') + '.');
        say(callers.length ? ' Talks to the outside: ' + callers.slice(0, 8).map(one => one.name).join(', ') + (callers.length > 8 ? ' and ' + (callers.length - 8) + ' more' : '') + '.' : ' No outside calls found.');
        if (idle.length) element('span', host, 'living-missing', ' ' + plural(idle.length, 'place') + (idle.length === 1 ? ' is' : ' are') + ' declared, but nothing in the repository deploys there: ' + idle.map(site => site.name).join(', ') + '.');
        if (vague) element('span', host, 'living-missing', ' The files do not say where ' + vague.items.map(item => item.name).join(', ') + (vague.items.length === 1 ? ' runs.' : ' run.'));
    }

    /** The way back from the inside of a thing. */
    function crumbs(host) {
        if (!world || !world.entry) return;
        element('button', host, '', '← Whole deployment').addEventListener('click', leave);
        element('button', host, 'on', world.site.name + '  ▸  ' + world.entry.name);
    }

    // ---- what the person does ----

    function choose(id) {
        chosen = id;
        light();
        A.living.redraw();
    }

    function draw(moveCamera) {
        const dom = kit().dom();
        model = read();
        const entry = inside ? model.index.get(inside) : null;
        if (!entry || !entry.site || !buildInside(entry)) { inside = null; build(); }
        if (chosen && !world.things.has(chosen)) chosen = null;
        if (!legend) {
            legend = element('div', dom.host, 'living-ground');
            LEGEND.forEach(([mark, color, name]) => {
                const item = element('span', legend), sign = element('i', item, mark);
                sign.style.borderColor = color;
                if (mark === 'pad' || mark === 'dot') sign.style.background = color;
                item.appendChild(document.createTextNode(name));
            });
        }
        light();
        // The header is written before the camera stands: the picture fits under what it says.
        A.living.redraw();
        if (moveCamera) fit();
        kit().invalidate();
    }

    /** Into an installed thing whose code the map knows, and back out to the whole deployment. */
    function enter(id) {
        const entry = model.index.get(id);
        if (!entry || !entry.site || !entry.system || !A.living.hasSystem(entry.system)) return;
        inside = id;
        chosen = null;
        draw(true);
    }

    function leave() {
        const was = inside;
        inside = null;
        chosen = was;
        draw(true);
    }

    function at(event) {
        const stage = kit().stage();
        if (!world || !stage) return null;
        const box = stage.renderer.domElement.getBoundingClientRect();
        stage.mouse.set((event.clientX - box.left) / box.width * 2 - 1, -(event.clientY - box.top) / box.height * 2 + 1);
        stage.ray.setFromCamera(stage.mouse, stage.camera);
        const hit = stage.ray.intersectObjects(world.drawn.filter(mesh => mesh.isMesh && mesh.userData.id), false)[0];
        return hit ? hit.object.userData.id : null;
    }

    /** A click on a thing chooses it, a click on the empty ground lets go of it. */
    function click(event) {
        const id = at(event);
        if (id !== chosen) choose(id);
    }

    function open(event) {
        const id = at(event);
        if (id && !world.entry) enter(id);
    }

    /** The beads travel along their lines; says whether anything moves. */
    function frame(now) {
        if (!world) return false;
        world.wires.forEach(wire => wire.beads.forEach(one => one.bead.position.copy(wire.curve.getPoint((now * (wire.kind === 'talks' ? .00022 : .00016) + one.start) % 1))));
        return world.wires.length > 0;
    }

    /** Every name stands at its thing, and one that would lie over another moves above or below it. When the scene is
     *  seen from far, only the names are written: what a thing is made with is in the panel. */
    function labels(width, height) {
        if (!world) return;
        const stage = kit().stage(), camera = stage.camera, point = new world.T.Vector3(), host = kit().dom().labels;
        const scale = height / (2 * camera.position.distanceTo(stage.controls.target) * Math.tan(camera.fov * Math.PI / 360));
        const far = scale < 1.3;
        if (far !== host.classList.contains('living-far')) {
            host.classList.toggle('living-far', far);
            world.tags.forEach(one => { one.size = null; });
        }
        /** @type {any[]} */
        const taken = [];
        // The titles of the columns first: the names keep clear of them.
        // Then the captions of the places, which belong to a pad; the names of things move around them.
        if (!world.order) world.order = [one => one.fixed, one => !one.fixed && one.anchor === 1, one => !one.fixed && one.anchor !== 1].flatMap(is => world.tags.filter(is));
        world.order.forEach(one => {
            point.copy(one.at).project(camera);
            if (point.z > 1) { one.node.style.display = 'none'; return; }
            one.node.style.display = '';
            // Measured once: asking the page for a size on every frame makes it lay itself out again each time.
            // A name that is not laid out yet has no size; it is asked again on the next frame.
            if (!one.size) {
                const wide = one.node.offsetWidth;
                if (wide) one.size = [wide + 6, one.node.offsetHeight + 2];
            }
            const [w, h] = one.size || [0, 0], x = (point.x + 1) / 2 * width, stands = (1 - point.y) / 2 * height;
            const home = stands + one.anchor * h / 2, free = at => !taken.some(o => Math.abs(o.x - x) < (o.w + w) / 2 && Math.abs(o.y - at) < (o.h + h) / 2);
            // The nearest free line above or below; a name that finds none stays where its thing is.
            const step = [0, -1, 1, -2, 2].find(n => free(home + n * (h + 1)));
            const y = one.fixed || one.quiet || step === undefined ? home : home + step * (h + 1);
            if (!one.quiet) taken.push({ x, y, w: one.fixed ? w + 16 : w, h: one.fixed ? h + 8 : h });
            one.node.style.left = x.toFixed(1) + 'px';
            one.node.style.top = (y - one.anchor * h / 2).toFixed(1) + 'px';
        });
    }

    /** Another project: nothing of the last one is chosen or open. */
    function forget() {
        world = null;
        model = null;
        chosen = null;
        inside = null;
    }

    A.living.deployment = { draw, key, panel, verdict, crumbs, click, open, at, frame, labels, forget };
})();
