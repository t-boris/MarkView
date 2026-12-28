// @ts-check
/* The deployment as its two drawings read it, the Deployment tab of the X-Ray and the Deployment scene of the Living
 * map: the places a program is built on, kept in and runs on, what stands on each, the routes between them and who
 * talks to whom. Worked out once here, so the two drawings cannot say different things. Nothing is in it that the
 * maps do not say: a thing whose place no file states stands on "Place not stated", and a store nobody places stands
 * in the outside world. A place and a thing also carry the room a drawing lays them out in (`x`, `z`, `wide`...). */
(function () {
    'use strict';
    const A = window['MVArchitecture'];
    if (!A || !A.ready) return;

    const STAGE = { development: 'local development', test: 'tests only' };
    const RUNS = ['app', 'service', 'client'], DATA = ['datastore', 'queue'], PLACES = ['infra', 'device'], SHIPPED = ['published to', 'deployed to'];
    const MEDIUM = { http: 'HTTP', grpc: 'gRPC', sdk: 'SDK', websocket: 'WebSocket', messaging: 'messages', other: '' };
    /** Ways of reaching a program that only work on one machine. */
    const SAME_MACHINE = /^(process|spawns|starts|apple events?)$/i;
    /** The bit of a function's `touches` that says it writes files (`LivingResources.files`). */
    const FILES = 4;
    const plural = (n, word) => n + ' ' + word + (n === 1 ? '' : 's');

    /** How the application map says two things are joined, either way round. */
    function told(map, a, b) {
        if (!map || !a || !b || !a.system || !b.system) return [];
        return map.links.filter(link => (link.from === a.system && link.to === b.system) || (link.from === b.system && link.to === a.system));
    }
    const carrier = link => link.kind === 'starts' ? 'starts' : MEDIUM[link.medium] === undefined ? link.medium : MEDIUM[link.medium];

    /** `data`: the Deployment view with the applications and services merged into it. `map`: the application map.
     *  `living`: the code map, for the files an application writes; without it no "Files on disk" is known. */
    function read(data, map, living) {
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
            const said = told(map, index.get(edge.source), index.get(edge.target)).filter(link => link.from === index.get(edge.source).system);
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

    A.deploymentModel = { read, told, carrier, plural, STAGE, RUNS, DATA, FILES };
})();
