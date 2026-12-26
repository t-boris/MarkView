// @ts-check
/* The living form: every part of the program is a body that holds its functions; what comes into the program stands
 * on the left, what it keeps and calls on the right, and what many parts share stands below. markview-living.js owns
 * the stage, the data and the panel; it calls this through window.MVArchitecture.living.form. */
(function () {
    const A = window['MVArchitecture'];
    if (!A || !A.ready || !A.living) return;

    const PROTECTION = ['#ff4d5e', '#ffc247', '#4ed18a'];
    const PROTECTION_NAMES = ['no check found', 'check one call away', 'checked here'];
    /** Line structure of each channel: dash lengths (empty is solid) and the head at the receiving end. */
    const STYLE = [
        { dash: [3, 1], head: 'ring' }, { dash: [2.6, 1.3], head: 'cone' }, { dash: [4, 1, 1, 1], head: 'ring' },
        { dash: [5, 1.6], head: 'diamond' }, { dash: [1, .7], head: 'diamond' }, { dash: [1.6, 1.6], head: 'cone' },
        { dash: null, head: 'cone' }, { dash: [.35, .9], head: 'ring' }, { dash: [.9, .9], head: 'diamond' },
        { dash: [2, .5, .35, .5], head: 'ring' }];
    const touches = bit => index => Boolean(map().bricks[index].touches >> bit & 1);
    const kindIs = kind => index => map().bricks[index].kind === kind;
    /** What comes into the program and where it goes. A function belongs to every end its code reaches. */
    const ENDS = [
        { key: 'person', side: 'in', name: 'The person', color: '#22d3ee', shape: 'sphere', has: kindIs(0) },
        { key: 'http', side: 'in', name: 'HTTP requests', color: '#ffc247', shape: 'cone', has: index => routes().has(index) },
        { key: 'commands', side: 'in', name: 'Commands', color: '#94a3b8', shape: 'slab', has: index => commands().has(index) },
        { key: 'outside-in', side: 'in', name: 'Rest of the program', color: '#8fa8d8', shape: 'slab', has: () => false },
        { key: 'database', side: 'out', name: 'Database', color: '#ff9f43', shape: 'drum', has: touches(0) },
        { key: 'cache', side: 'out', name: 'Cache', color: '#ffd166', shape: 'ring', has: touches(1) },
        { key: 'files', side: 'out', name: 'Data and files', color: '#a3e635', shape: 'sheet', has: kindIs(3) },
        { key: 'network', side: 'out', name: 'Network and processes', color: '#38bdf8', shape: 'net', has: kindIs(4) },
        { key: 'page', side: 'out', name: 'Web page', color: '#ffe066', shape: 'slab', has: kindIs(1) },
        { key: 'ai', side: 'out', name: 'AI', color: '#f472b6', shape: 'gem', has: touches(3) },
        { key: 'outside-out', side: 'out', name: 'Rest of the program', color: '#8fa8d8', shape: 'slab', has: () => false }];

    const kit = () => A.living.kit;
    const map = () => kit().map();

    // ---- facts read from the map, once per map ----

    let facts = null;
    function read() {
        const data = map();
        if (facts && facts.map === data) return facts;
        const guards = new Map(), near = new Map(), called = new Set(), routed = new Set(), run = new Set();
        ((data.security && data.security.controls) || []).forEach(control => control.bricks.forEach(index => {
            if (!guards.has(index)) guards.set(index, []);
            guards.get(index).push(control.title);
        }));
        data.wires.forEach(wire => {
            [[wire.from, wire.to], [wire.to, wire.from]].forEach(([a, b]) => {
                if (!near.has(a)) near.set(a, []);
                near.get(a).push(b);
            });
            called.add(wire.to);
        });
        ((data.security && data.security.boundaries) || []).forEach(boundary => {
            if (boundary.takes.startsWith('receives HTTP')) routed.add(boundary.brick);
        });
        data.bricks.forEach((brick, index) => {
            if (data.files[brick.file].startsWith('scripts/') && !called.has(index)) run.add(index);
        });
        facts = { map: data, guards, near, routed, run };
        return facts;
    }
    const routes = () => read().routed;
    const commands = () => read().run;

    /** How well a function is guarded as far as the words of the code say: 2 here, 1 one call away, 0 not found. */
    function protection(index) {
        const { guards, near } = read();
        if (guards.has(index)) return { status: 2, guards: guards.get(index) };
        const found = new Set();
        (near.get(index) || []).forEach(other => (guards.get(other) || []).forEach(title => found.add(title)));
        return { status: found.size ? 1 : 0, guards: Array.from(found) };
    }
    const worst = list => list.reduce((low, index) => Math.min(low, protection(index).status), 2);

    /** The classes and files that four or more systems call: nobody's own, they stand on their own. */
    function shared() {
        const data = map(), callers = new Map();
        data.wires.forEach(wire => {
            const from = data.units[data.bricks[wire.from].unit].system, unit = data.bricks[wire.to].unit;
            if (from === data.units[unit].system) return;
            if (!callers.has(unit)) callers.set(unit, new Set());
            callers.get(unit).add(from);
        });
        return new Map(Array.from(callers).filter(([, systems]) => systems.size >= 4)
            .sort((a, b) => b[1].size - a[1].size).slice(0, 8).map(([unit, systems]) => [unit, systems.size]));
    }

    /** A file is a better name than "page" or "route", which every screen of a web app has. */
    function unitName(number) {
        const unit = map().units[number];
        if (!['page', 'route', 'layout', 'index'].includes(unit.name)) return unit.name;
        return map().files[unit.file].split('/').slice(-2).join('/').replace(/\.\w+$/, '');
    }

    /** A shared part is told by the folder and the file it lives in: many are called "service" or "client". */
    function serviceName(number) {
        const unit = map().units[number];
        return unit.isClass ? unit.name : map().files[unit.file].split('/').slice(-2).join('/').replace(/\.\w+$/, '');
    }

    // ---- layout ----

    const tone = number => `hsl(${number * 47 % 360}, 62%, 58%)`;
    const colorOf = body => body.service ? '#c3cfe6' : tone(body.tone);

    /** Parts that mostly call stand on the left, parts that are mostly called on the right, shared ones below. */
    function layout(T, bodies, links) {
        bodies.forEach(body => {
            body.radius = Math.min(22, 4.5 + Math.sqrt(body.bricks.length) * .55);
            body.out = 0; body.into = 0;
            body.tone = kit().depth() === 0 ? body.key : body.index;
        });
        links.forEach(link => { bodies[link.from].out += link.count; bodies[link.to].into += link.count; });
        const flow = body => (body.into - body.out) / (body.into + body.out + 1);
        const main = bodies.filter(body => !body.service).sort((a, b) => flow(a) - flow(b) || a.index - b.index);
        const services = bodies.filter(body => body.service);
        const cols = Math.max(1, Math.min(6, Math.ceil(Math.sqrt(main.length * .9))));
        const rows = Math.max(1, Math.ceil(main.length / cols));
        const widest = main.reduce((r, body) => Math.max(r, body.radius), 5);
        const dx = Math.max(56, widest * 2.7), dy = Math.max(40, widest * 2.2), height = rows * dy;
        const columns = Array.from({ length: cols }, (_, c) => main.slice(Math.floor(c * main.length / cols), Math.floor((c + 1) * main.length / cols)));
        const place = () => columns.forEach((list, c) => list.forEach((body, i) => {
            body.at = new T.Vector3((c - (cols - 1) / 2) * dx, height * (.5 - (i + .5) / list.length) + (c % 2 ? -3 : 3), ((body.index * 7) % 5 - 2) * 6);
        }));
        place();
        // Linked parts move to the same height, so lines cross less.
        for (let pass = 0; pass < 6; pass++) {
            columns.forEach(list => {
                const bar = body => {
                    let sum = 0, weight = 0;
                    links.forEach(link => {
                        const other = link.from === body.index ? link.to : link.to === body.index ? link.from : -1;
                        if (other >= 0 && bodies[other].at) { sum += bodies[other].at.y * link.count; weight += link.count; }
                    });
                    return weight ? sum / weight : body.at.y;
                };
                list.map(body => [bar(body), body]).sort((a, b) => b[0] - a[0]).forEach((pair, i) => { list[i] = pair[1]; });
            });
            place();
        }
        const span = Math.max((cols - 1) * dx + widest * 2, services.length * 46, 100);
        const floor = -height / 2 - 28;
        services.forEach((body, i) => {
            body.at = new T.Vector3((i - (services.length - 1) / 2) * (span / Math.max(1, services.length - 1)), floor - (i % 2) * 13, 6);
        });
        return { width: span, top: height / 2 + 8, bottom: services.length ? floor - 30 : -height / 2 - 12 };
    }

    // ---- what is drawn once per level ----

    /** @type {any} */ let scene = null;

    function shapeOf(T, name) {
        if (name === 'sphere') return new T.SphereGeometry(4.4, 20, 14);
        if (name === 'cone') return new T.ConeGeometry(4.2, 7, 4);
        if (name === 'drum') return new T.CylinderGeometry(4, 4, 5, 28);
        if (name === 'ring') return new T.TorusGeometry(3.4, 1.1, 12, 28);
        if (name === 'sheet') return new T.BoxGeometry(5.5, 6.5, 1.6);
        if (name === 'net') return new T.IcosahedronGeometry(4.2, 0);
        if (name === 'gem') return new T.OctahedronGeometry(4.6);
        return new T.BoxGeometry(6.5, 4.5, 2);
    }

    /** Places the bodies, their functions and the ends of the program. Returns where every function stands. */
    function build(T, group, bodies, owner) {
        const data = map(), position = new Map(), links = [];
        const byPair = new Map();
        data.wires.forEach(wire => {
            const a = owner[wire.from], b = owner[wire.to];
            if (!a || !b || a === b) return;
            const key = a.index + ':' + b.index;
            if (!byPair.has(key)) { byPair.set(key, { from: a.index, to: b.index, count: 0, wires: [] }); links.push(byPair.get(key)); }
            const link = byPair.get(key);
            link.count++;
            link.wires.push(wire);
        });
        const room = layout(T, bodies, links);
        let seed = 7;
        const random = () => (seed = (seed * 16807) % 2147483647) / 2147483647;
        const depth = kit().depth();
        const shells = bodies.map(body => {
            const R = body.radius;
            const geometry = body.service ? new T.CylinderGeometry(R * .85, R * .85, R * .9, 6, 1) : new T.IcosahedronGeometry(R, 5);
            if (!body.service) {
                const points = geometry.getAttribute('position'), v = new T.Vector3();
                for (let k = 0; k < points.count; k++) {
                    v.fromBufferAttribute(points, k);
                    const d = v.clone().normalize();
                    v.multiplyScalar(1 + .1 * Math.sin(d.x * 3 + body.index) + .08 * Math.sin(d.y * 4 + body.index * 2) + .07 * Math.sin(d.z * 5));
                    points.setXYZ(k, v.x * 1.2, v.y * .88, v.z);
                }
            }
            geometry.computeVertexNormals();
            const shell = new T.Mesh(geometry, new T.MeshPhongMaterial({ color: colorOf(body), transparent: true, opacity: .2, shininess: 90,
                depthWrite: false, side: T.DoubleSide }));
            shell.position.copy(body.at);
            shell.userData = { body: body.index };
            group.add(shell);
            // Inside a body its functions gather by what they belong to one level down.
            const parts = new Map();
            body.bricks.forEach(index => {
                const number = data.bricks[index].unit, unit = data.units[number];
                const key = depth === 0 && !body.service ? unit.module : depth === 3 ? index : number;
                if (!parts.has(key)) parts.set(key, { key, bricks: [], name: depth === 0 && !body.service ? data.systems[unit.system].modules[unit.module] : unitName(number) });
                parts.get(key).bricks.push(index);
            });
            body.parts = Array.from(parts.values()).sort((a, b) => b.bricks.length - a.bricks.length);
            body.parts.forEach((part, u) => {
                const y = 1 - 2 * (u + .5) / body.parts.length, s = Math.sqrt(1 - y * y), angle = u * 2.39996, d = R * (body.parts.length > 1 ? .66 : 0);
                const hub = new T.Vector3(Math.cos(angle) * s * d * 1.2, y * d * .88, Math.sin(angle) * s * d);
                const spread = Math.min(R * .3, .5 * Math.cbrt(part.bricks.length) + .2);
                part.bricks.forEach(index => position.set(index, hub.clone().add(new T.Vector3(random() - .5, random() - .5, random() - .5).multiplyScalar(spread * 2)).add(body.at)));
                part.at = hub.add(body.at);
                part.body = body.index;
            });
            return shell;
        });

        // The ends of the program, and below the top level what the opened part has to do with the rest of it.
        const hidden = kit().hiddenEnds();
        const crossing = { 'outside-in': new Set(), 'outside-out': new Set() };
        if (depth) data.wires.forEach(wire => {
            if (owner[wire.to] && !owner[wire.from]) crossing['outside-in'].add(wire.to);
            if (owner[wire.from] && !owner[wire.to]) crossing['outside-out'].add(wire.from);
        });
        const ends = ENDS.map(end => {
            const has = crossing[end.key] ? index => crossing[end.key].has(index) : end.has;
            const users = bodies.map(body => body.bricks.filter(index => has(index) && kit().visible(index)));
            return Object.assign({ users, total: users.reduce((sum, list) => sum + list.length, 0) }, end);
        }).filter(end => end.total && !hidden.has(end.key));
        const x = room.width / 2 + 46;
        ['in', 'out'].forEach(side => {
            const own = ends.filter(end => end.side === side);
            own.forEach((end, k) => {
                const gap = Math.min(34, (room.top - room.bottom) / Math.max(1, own.length));
                end.at = new T.Vector3(side === 'in' ? -x : x, ((own.length - 1) / 2 - k) * gap, 10);
                end.mesh = new T.Mesh(shapeOf(T, end.shape), new T.MeshPhongMaterial({ color: end.color, transparent: true, opacity: .92 }));
                end.mesh.position.copy(end.at);
                end.mesh.userData = { end: end.key };
                group.add(end.mesh);
            });
        });
        const top = Math.max(room.top, ...ends.map(end => end.at.y + 14));
        const bottom = Math.min(room.bottom, ...ends.map(end => end.at.y - 16));
        scene = { T, group, bodies, owner, links, ends, shells, position, lines: null, hits: [], flight: null,
                  services: shared(), half: { width: x + 52, height: (top - bottom) / 2 + 6, middle: (top + bottom) / 2 } };
        return { position, links };
    }

    /** Stands the camera so that everything is on screen. */
    function frameCamera(camera, controls) {
        const { width, height, middle } = scene.half;
        const tan = Math.tan(camera.fov * Math.PI / 360);
        const far = Math.max(height / tan, width / tan / camera.aspect) * 1.04;
        camera.position.set(-far * .14, middle + far * .12, far * .98);
        controls.target.set(0, middle, 0);
    }

    // ---- lines ----

    function between(p, q, rp, rq, bend) {
        const T = scene.T;
        const way = q.clone().sub(p).normalize(), from = p.clone().addScaledVector(way, rp), to = q.clone().addScaledVector(way, -rq);
        const middle = from.clone().add(to).multiplyScalar(.5), side = new T.Vector3().crossVectors(way, new T.Vector3(0, 0, 1)).normalize();
        middle.addScaledVector(side, from.distanceTo(to) * (.07 + bend * .06));
        middle.z += 6 + bend * 5;
        return new T.QuadraticBezierCurve3(from, middle, to);
    }

    /** One arrow: its colour and dashes say what travels, its head where to. `data` makes it selectable.
     *  @param {any} curve @param {number} channel @param {{color?: string | null, width?: number, opacity?: number, data?: any}} [options] */
    function arrow(curve, channel, { color = null, width = .07, opacity = .9, data = null } = {}) {
        const T = scene.T, style = STYLE[channel];
        const material = new T.MeshBasicMaterial({ color: color || kit().channels[channel][1], transparent: true, opacity, depthWrite: false });
        const length = curve.getLength();
        if (!style.dash) scene.lines.add(new T.Mesh(new T.TubeGeometry(curve, 40, width, 5), material));
        else {
            for (let at = 0, n = 0; at < length && n < 400; n++) {
                const run = style.dash[n % style.dash.length];
                if (n % 2 === 0) {
                    const from = at / length, to = Math.min(length, at + run) / length;
                    const points = [0, 1, 2, 3, 4].map(s => curve.getPointAt(Math.min(1, from + (to - from) * s / 4)));
                    scene.lines.add(new T.Mesh(new T.TubeGeometry(new T.CatmullRomCurve3(points), 4, width, 5), material));
                }
                at += run;
            }
        }
        const head = new T.Mesh(style.head === 'cone' ? new T.ConeGeometry(.55, 1.9, 10) : style.head === 'ring' ? new T.TorusGeometry(.65, .17, 8, 16)
            : new T.OctahedronGeometry(.75), material);
        const way = curve.getTangent(1);
        head.position.copy(curve.getPoint(1)).addScaledVector(way, -.8);
        head.quaternion.setFromUnitVectors(new T.Vector3(0, style.head === 'ring' ? 0 : 1, style.head === 'ring' ? 1 : 0), way);
        scene.lines.add(head);
        if (data) {
            const hit = new T.Mesh(new T.TubeGeometry(curve, 20, 1.2, 5), new T.MeshBasicMaterial({ visible: false }));
            hit.userData = data;
            scene.lines.add(hit);
            scene.hits.push(hit);
        }
    }

    const bodyCurve = (from, to, bend) => {
        const a = scene.bodies[from], b = scene.bodies[to];
        return between(a.at, b.at, a.radius * 1.1, b.radius * 1.15, bend);
    };
    const endCurve = (end, body) => {
        const part = scene.bodies[body];
        return end.side === 'in' ? between(end.at, part.at, 4.8, part.radius * 1.1, 0) : between(part.at, end.at, part.radius * 1.1, 4.8, 0);
    };

    // ---- what is drawn again with every choice ----

    function labelAt(at, cls, text, run) {
        const node = document.createElement('div');
        node.className = 'living-label ' + cls;
        if (text) node.textContent = text;
        if (run) node.addEventListener('click', event => { event.stopPropagation(); run(); });
        kit().dom().labels.appendChild(node);
        kit().view().labels.push({ node, at });
        return node;
    }

    /** What the eye is on: the choice, or while nothing is chosen the body under the pointer. */
    function focused() {
        const picked = kit().picked(), view = kit().view();
        if (picked) {
            if (picked.brick !== undefined) return { brick: picked.brick, body: view.owner[picked.brick] && view.owner[picked.brick].index };
            if (picked.body !== undefined) return { body: view.owner[picked.body] && view.owner[picked.body].index };
            if (picked.edge) return { edge: picked.edge };
            if (picked.end) return { end: picked.end, body: picked.from };
            if (picked.message) return { message: picked.message };
        }
        const over = kit().hovered();
        return over === null ? null : { body: over };
    }

    function draw() {
        if (!scene || !kit().view()) return;
        const T = scene.T, view = kit().view(), data = map(), safety = kit().security();
        if (scene.lines) {
            scene.lines.traverse(node => { if (node.geometry) node.geometry.dispose(); if (node.material) node.material.dispose(); });
            scene.group.remove(scene.lines);
        }
        scene.lines = new T.Group();
        scene.group.add(scene.lines);
        scene.hits = [];
        scene.flight = null;
        kit().dom().labels.textContent = '';
        view.labels = [];
        const scenario = kit().scenario(), focus = scenario ? null : focused();
        const wireShown = wire => kit().channelOn(wire.channel) && kit().visible(wire.from) && kit().visible(wire.to);
        const guardColor = indexes => safety ? PROTECTION[worst(indexes)] : null;
        const linked = new Set();
        if (scenario) playback(scenario, linked);
        else if (focus && (focus.brick !== undefined || focus.message)) {
            // The calls of one function, or the one message, block to block.
            const wires = focus.message ? [focus.message] : data.wires.filter(wire => wire.from === focus.brick || wire.to === focus.brick);
            const names = new Set();
            wires.filter(wire => focus.message || wireShown(wire)).slice(0, 60).forEach(wire => {
                const a = view.position.get(wire.from), b = view.position.get(wire.to);
                [wire.from, wire.to].forEach(index => { if (view.owner[index]) { linked.add(view.owner[index].index); names.add(index); } });
                if (a && b) arrow(between(a, b, .9, 1.1, 0), wire.channel === undefined ? 6 : wire.channel,
                    { color: safety ? guardColor([wire.to]) : null, width: .06, data: { message: wire } });
            });
            if (focus.brick !== undefined) names.add(focus.brick);
            if (names.size <= 16) names.forEach(index => {
                const at = view.position.get(index);
                if (at) labelAt(at.clone().add(new T.Vector3(0, 1.8, 0)), 'living-tag', data.bricks[index].name, () => kit().pick({ brick: index }));
            });
        } else {
            const chosen = focus && focus.body !== undefined ? focus.body : null;
            const edgeOn = link => focus && ((chosen !== null && !focus.end && (link.from === chosen || link.to === chosen))
                || (focus.edge && link.from === focus.edge[0] && link.to === focus.edge[1]));
            const service = link => scene.bodies[link.to].service && !scene.bodies[link.from].service;
            const strong = new Set(scene.links.filter(link => !scene.bodies[link.from].service && !scene.bodies[link.to].service)
                .sort((a, b) => b.count - a.count).slice(0, 14));
            if (chosen !== null) linked.add(chosen);
            scene.links.forEach(link => {
                const on = edgeOn(link);
                if (focus ? !on : !(strong.has(link) || service(link))) return;
                const wires = link.wires.filter(wireShown);
                if (!wires.length) return;
                linked.add(link.from); linked.add(link.to);
                const faint = !on && service(link);
                Array.from(new Set(wires.map(wire => wire.channel))).forEach((channel, n) => {
                    const own = wires.filter(wire => wire.channel === channel), curve = bodyCurve(link.from, link.to, n);
                    arrow(curve, channel, { color: safety ? guardColor(own.map(wire => wire.to)) : faint ? '#7686a8' : null,
                        width: faint ? .03 : .05 + Math.min(.11, Math.log2(1 + own.length) * .018),
                        opacity: on ? .95 : faint ? .34 : .62, data: { edge: [link.from, link.to] } });
                    if (on) labelAt(curve.getPoint(chosen === link.to ? .3 : .7), 'living-tag', own.length.toLocaleString('en'),
                        () => kit().pick({ edge: [link.from, link.to] }));
                });
            });
            scene.ends.forEach(end => scene.bodies.forEach((body, i) => {
                const users = end.users[i].filter(index => kit().visible(index));
                if (!users.length) return;
                const mine = focus && (focus.end ? focus.end === end.key && (focus.body === null || focus.body === undefined || focus.body === i)
                    : chosen === i);
                if (focus && !mine) return;
                const curve = endCurve(end, i);
                if (mine) linked.add(i);
                arrow(curve, end.key === 'http' ? 1 : end.key === 'ai' || end.side === 'out' ? 4 : 6,
                    { color: guardColor(users) || end.color, width: mine ? .09 : .03, opacity: mine ? .9 : .28, data: { end: end.key, from: i } });
                if (mine) labelAt(curve.getPoint(.5), 'living-tag', users.length.toLocaleString('en'), () => kit().pick({ end: end.key, from: i }));
            }));
            // The modules or classes of the chosen body, named where their blocks are.
            if (chosen !== null && !focus.end) scene.bodies[chosen].parts.slice(0, 10).forEach(part => {
                if (scene.bodies[chosen].parts.length > 1) labelAt(part.at, 'living-tag living-part', part.name + ' ' + part.bricks.length,
                    () => kit().pick({ brick: part.bricks[0] }));
            });
        }
        names(focus || scenario ? linked : null);
        scene.ends.forEach(end => {
            end.mesh.material.opacity = focus && !(focus.end === end.key) ? .4 : .92;
            const tag = labelAt(end.at.clone().add(new T.Vector3(0, -8, 0)), 'living-end living-action', end.name + ' · ' + end.total.toLocaleString('en'),
                () => kit().pick({ end: end.key, from: null }));
            tag.style.color = end.color;
        });
        ['in', 'out'].forEach(side => {
            const own = scene.ends.filter(end => end.side === side);
            if (own.length) labelAt(own[0].at.clone().add(new T.Vector3(0, 12, 0)), 'living-side', side === 'in' ? 'IN' : 'OUT');
        });
    }

    /** The names of the bodies, with what comes into each and, for the chosen one, what goes out of it. */
    function names(linked) {
        const picked = kit().picked(), view = kit().view(), data = map();
        const chosen = picked && (picked.body !== undefined || picked.brick !== undefined) && view.owner[picked.body ?? picked.brick];
        const listed = scene.bodies.length <= 40 ? scene.bodies : scene.bodies.slice().sort((a, b) => b.bricks.length - a.bricks.length).slice(0, 40);
        const T = scene.T;
        scene.bodies.forEach((body, i) => {
            const dim = linked && !linked.has(i);
            const count = body.bricks.filter(index => kit().visible(index)).length;
            scene.shells[i].visible = count > 0;
            scene.shells[i].material.opacity = dim ? .04 : chosen === body ? .14 : .2;
            if (!count || !listed.includes(body)) return;
            const node = labelAt(body.at.clone().add(new T.Vector3(0, -body.radius * (chosen === body ? 1.15 : .15), body.radius)),
                'living-organ living-action' + (dim ? ' faded' : ''), '');
            const title = document.createElement('b');
            title.textContent = body.name;
            node.appendChild(title);
            const about = document.createElement('span');
            about.textContent = body.service ? 'shared service · used by ' + scene.services.get(data.bricks[body.bricks[0]].unit) + ' parts'
                : kit().depth() === 3 ? '' : count.toLocaleString('en') + ' functions';
            node.appendChild(about);
            node.addEventListener('click', () => kit().pick({ body: body.bricks[0] }));
            node.addEventListener('dblclick', () => kit().open(body.bricks[0]));
            if (dim || body.service) return;
            const chips = document.createElement('div');
            node.appendChild(chips);
            scene.ends.filter(end => (end.side === 'in' || chosen === body) && end.users[i].length).forEach(end => {
                const users = end.users[i].filter(index => kit().visible(index));
                if (!users.length) return;
                const chip = document.createElement('i');
                if (kit().security() || end.key === 'http') {
                    const dot = document.createElement('u');
                    dot.style.background = PROTECTION[worst(users)];
                    chip.appendChild(dot);
                }
                chip.appendChild(document.createTextNode((end.side === 'in' ? '→ ' : '') + end.name + ' ' + users.length));
                chip.addEventListener('click', event => { event.stopPropagation(); kit().pick({ end: end.key, from: i }); });
                chips.appendChild(chip);
            });
        });
    }

    /** The scenario on the picture: the calls taken so far, the current one with the message travelling along it. */
    function playback(scenario, linked) {
        const T = scene.T, view = kit().view(), data = map();
        const place = index => view.position.get(index);
        const mark = index => { if (view.owner[index]) linked.add(view.owner[index].index); };
        mark(scenario.start);
        const taken = scenario.steps.slice(0, scenario.step);
        taken.forEach((step, i) => {
            mark(step.from); mark(step.to);
            const a = place(step.from), b = place(step.to);
            if (!a || !b) return;
            const now = i === taken.length - 1;
            const curve = between(a, b, .9, 1.1, 0);
            const color = kit().security() ? PROTECTION[protection(step.to).status] : '#ffd76a';
            arrow(curve, 6, { color: now ? color : null, width: now ? .12 : .035, opacity: now ? 1 : .3,
                data: { message: step } });
            if (!now) return;
            const dot = new T.Mesh(new T.SphereGeometry(1, 18, 12), new T.MeshBasicMaterial({ color }));
            scene.lines.add(dot);
            const bubble = labelAt(curve.getPoint(0), 'living-bubble living-action', data.bricks[step.to].name + '(' + passes(step.to) + ')',
                () => kit().pick({ message: step }));
            bubble.style.borderColor = color;
            scene.flight = { curve, dot, at: view.labels[view.labels.length - 1].at, started: performance.now() };
        });
    }

    /** The names of what a function is given, as its declaration writes them. */
    function passes(index) {
        const inside = /\((.*)\)/.exec(map().bricks[index].signature);
        if (!inside) return '';
        return Array.from(inside[1].matchAll(/(?:^|[,{(])\s*(\w+)\??\s*(?=[:,)=}]|$)/g), found => found[1]).slice(0, 4).join(', ');
    }

    /** Moves the travelling message; called every frame. */
    function frame(now) {
        const flight = scene && scene.flight;
        if (!flight) return;
        const at = flight.curve.getPoint(Math.min(1, (now - flight.started) / 900));
        flight.dot.position.copy(at);
        flight.at.copy(at).y += 3.5;
    }

    /** What is under the pointer. A function is picked inside a chosen body; before that a click chooses the body. */
    function under(ray) {
        if (!scene || !scene.lines) return null;
        const view = kit().view(), picked = kit().picked();
        const inside = kit().scenario() || (picked && (picked.body !== undefined || picked.brick !== undefined || picked.message)) || kit().depth() === 3;
        if (inside) {
            const chosen = picked && view.owner[picked.body ?? picked.brick];
            view.meshes.forEach(mesh => mesh.computeBoundingSphere());
            const cell = ray.intersectObjects(view.meshes).find(hit => !chosen || view.owner[hit.object.userData.shown[hit.instanceId]] === chosen);
            if (cell) return { brick: cell.object.userData.shown[cell.instanceId] };
        }
        const line = ray.intersectObjects(scene.hits)[0];
        if (line) return line.object.userData;
        const end = ray.intersectObjects(scene.ends.map(item => item.mesh))[0];
        if (end) return { end: end.object.userData.end, from: null };
        const shell = ray.intersectObjects(scene.shells.filter(item => item.visible))[0];
        return shell ? { body: scene.bodies[shell.object.userData.body].bricks[0] } : null;
    }

    // ---- the panel of what only this picture shows: a connection, an end, a message ----

    const element = (tag, parent, cls, text) => {
        const node = document.createElement(tag);
        if (cls) node.className = cls;
        if (text !== undefined) node.textContent = text;
        parent.appendChild(node);
        return node;
    };

    function row(parent, title, detail, index, run) {
        const node = element('div', parent, 'living-hit', title);
        if (detail) element('span', node, '', detail);
        node.style.borderLeft = '3px solid ' + (kit().security() ? PROTECTION[protection(index).status] : colorFor(index));
        node.style.paddingLeft = '7px';
        node.addEventListener('click', run);
        return node;
    }

    /** The colour of the body a function stands in, so the panel and the picture can be read together. */
    function colorFor(index) {
        const view = kit().view(), body = view && view.owner && view.owner[index];
        return body ? colorOf(body) : tone(map().units[map().bricks[index].unit].system);
    }

    const full = index => unitName(map().bricks[index].unit) + '.' + map().bricks[index].name;
    const where = index => map().files[map().bricks[index].file] + ':' + map().bricks[index].line;
    const guardLine = index => {
        const found = protection(index);
        return PROTECTION_NAMES[found.status] + (found.guards.length ? ': ' + found.guards.join(', ') : '');
    };

    /** One call: who sends it, what it carries, what the receiver does with it and how it is guarded. */
    function message(container, call) {
        const data = map(), from = data.bricks[call.from], to = data.bricks[call.to];
        element('b', container, '', from.name + ' → ' + to.name);
        element('span', container, '', (call.channel === undefined ? 'Calls' : kit().channels[call.channel][0]) + (call.name ? ' · ' + call.name : '')
            + (call.line ? ' · line ' + call.line : '') + (call.condition ? ' · only ' + call.condition : ''));
        element('h4', container, '', 'Passes');
        element('code', container, '', passes(call.to) || 'nothing');
        element('h4', container, '', 'What the receiver does');
        element('p', container, 'living-doc', to.doc || 'Its code has no comment that says.');
        element('code', container, '', to.signature);
        element('h4', container, '', 'Protection of the receiver');
        element('span', container, '', guardLine(call.to));
        element('h4', container, '', 'Sender and receiver');
        [[call.from, 'from'], [call.to, 'to']].forEach(([index, word]) => {
            row(container, word + ': ' + full(index), (data.bricks[index].doc ? data.bricks[index].doc + ' · ' : '') + where(index), index,
                () => kit().pick({ brick: index }));
        });
        kit().source(container, call.to);
    }

    /** Fills the panel for a connection, an end or a message. */
    function panel(container, picked) {
        const data = map(), view = kit().view();
        const close = () => element('button', container, '', 'Close').addEventListener('click', () => kit().pick(null));
        if (picked.message) { close(); message(container, picked.message); return; }
        if (!scene || !view) return;
        if (picked.edge) {
            const [from, to] = picked.edge;
            const link = scene.links.find(item => item.from === from && item.to === to);
            if (!link) return;
            element('b', container, '', scene.bodies[from].name + ' → ' + scene.bodies[to].name);
            close();
            const wires = link.wires.filter(wire => kit().channelOn(wire.channel)).sort((a, b) => protection(a.to).status - protection(b.to).status);
            element('h4', container, '', wires.length.toLocaleString('en') + ' calls and messages');
            wires.slice(0, 80).forEach(wire => row(container, full(wire.from) + ' → ' + data.bricks[wire.to].name,
                kit().channels[wire.channel][0] + (wire.name ? ' ' + wire.name : '') + ' · ' + guardLine(wire.to) + ' · ' + where(wire.to),
                wire.to, () => kit().pick({ message: wire })));
            return;
        }
        const end = scene.ends.find(item => item.key === picked.end);
        if (!end) return;
        element('b', container, '', (picked.from === null ? '' : scene.bodies[picked.from].name + ': ') + end.name);
        element('span', container, '', end.side === 'in' ? 'Comes into the program' : 'The program keeps or calls it');
        close();
        scene.bodies.forEach((body, i) => {
            const users = end.users[i].filter(index => kit().visible(index));
            if (!users.length || (picked.from !== null && picked.from !== i)) return;
            element('h4', container, '', body.name + ' · ' + users.length).style.color = colorOf(body);
            users.sort((a, b) => protection(a).status - protection(b).status).slice(0, 80)
                .forEach(index => row(container, full(index), guardLine(index) + ' · ' + where(index), index, () => kit().pick({ brick: index })));
        });
    }

    A.living.form = {
        build, draw, frame, under, panel, message, frameCamera, shared, unitName, serviceName, protection, guardLine, colorFor,
        ends: ENDS, bodyColor: colorOf,
    };
})();
