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
        const started = new Set(data.commands || []);
        data.bricks.forEach((brick, index) => {
            if (started.has(brick.file) && !called.has(index)) run.add(index);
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

    /** How far outside the parts the ends of the program stand, and the room their names take beyond them. */
    const END_OUT = 46, END_NAMES = 52;

    /** How many bodies a picture holds at its full spacing. A level that holds more stands closer, so that its bodies
     *  are drawn as large as the room allows; the names that no longer have room are shown under the pointer. */
    const ROOMY = 40;

    /** Parts that mostly call stand on the left, parts that are mostly called on the right, shared ones below.
     *  `aspect` is the room's width over its height: the rows stand as far apart as that room allows, so the picture
     *  fills it instead of lying as a band across its middle. */
    function layout(T, bodies, links, aspect) {
        bodies.forEach(body => {
            body.radius = Math.min(22, 4.5 + Math.sqrt(body.bricks.length) * .55);
            body.out = 0; body.into = 0;
            body.tone = kit().depth() === 0 ? body.key : body.index;
        });
        links.forEach(link => { bodies[link.from].out += link.count; bodies[link.to].into += link.count; });
        const flow = body => (body.into - body.out) / (body.into + body.out + 1);
        const main = bodies.filter(body => !body.service).sort((a, b) => flow(a) - flow(b) || a.index - b.index);
        const services = bodies.filter(body => body.service);
        const widest = main.reduce((r, body) => Math.max(r, body.radius), 5);
        const tight = Math.min(1, Math.sqrt(ROOMY / Math.max(1, main.length)));
        const dx = Math.max(96 * tight, widest * 4.2), low = Math.max(48 * tight, widest * 2.4);
        const spanOf = columns => Math.max((columns - 1) * dx + widest * 2, services.length * 46, 100);
        // The height of a room as wide as the picture with its ends, less the shared parts and the margins.
        const tallOf = columns => (spanOf(columns) + 2 * (END_OUT + END_NAMES)) / aspect - (services.length ? 78 : 20);
        // About three columns for five rows, and one more while the rows do not fit the room: a level of two hundred
        // bodies is as wide as the room, not a band down its middle.
        let cols = Math.max(1, Math.ceil(Math.sqrt(main.length * .6)));
        while (cols < main.length && Math.ceil(main.length / cols) * low > tallOf(cols)) cols++;
        const rows = Math.max(1, Math.ceil(main.length / cols));
        const span = spanOf(cols);
        const dy = Math.max(low, Math.min(dx * 1.1, tallOf(cols) / rows)), height = rows * dy;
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

    /** Places the bodies, their functions and the ends of the program in a room of the shape `aspect`. Returns where
     *  every function stands. */
    function build(T, group, bodies, owner, aspect) {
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
        const room = layout(T, bodies, links, aspect);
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
        const x = room.width / 2 + END_OUT;
        ['in', 'out'].forEach(side => {
            const own = ends.filter(end => end.side === side);
            own.forEach((end, k) => {
                const gap = Math.min(46, (room.top - room.bottom) / Math.max(1, own.length));
                end.at = new T.Vector3(side === 'in' ? -x : x, ((own.length - 1) / 2 - k) * gap, 10);
                end.mesh = new T.Mesh(shapeOf(T, end.shape), new T.MeshPhongMaterial({ color: end.color, transparent: true, opacity: .92 }));
                end.mesh.position.copy(end.at);
                end.mesh.userData = { end: end.key };
                group.add(end.mesh);
            });
        });
        const top = Math.max(room.top, ...ends.map(end => end.at.y + 14));
        const bottom = Math.min(room.bottom, ...ends.map(end => end.at.y - 16));
        scene = { T, group, bodies, owner, links, ends, shells, position, lines: null, flight: null,
                  services: shared(), batches: new Map(), arrows: [], packets: [], beads: null, lit: null, glow: null, half: { width: x + END_NAMES, height: (top - bottom) / 2 + 6, middle: (top + bottom) / 2 } };
        return { position, links };
    }

    /** How far the camera stands to have everything on screen in a room `aspect` times as wide as it is high. */
    function reach(camera, aspect) {
        return Math.max(scene.half.height, scene.half.width / aspect) / Math.tan(camera.fov * Math.PI / 360) * 1.04;
    }

    /** Stands the camera so that everything is on screen, in the part of the view that is `aspect` times as wide as
     *  it is high and `share` of the view's height. */
    function frameCamera(camera, controls, aspect, share) {
        const far = reach(camera, aspect) / share, middle = scene.half.middle;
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

    /** Lines of one colour and strength share one geometry: thousands of dashes cost a handful of draw calls. */
    function into(color, opacity) {
        const key = color + '|' + opacity;
        let batch = scene.batches.get(key);
        if (!batch) { batch = { color, opacity, points: [], faces: [] }; scene.batches.set(key, batch); }
        return batch;
    }

    function append(batch, geometry, matrix) {
        const points = geometry.getAttribute('position'), base = batch.points.length / 3, v = new scene.T.Vector3();
        for (let i = 0; i < points.count; i++) {
            v.fromBufferAttribute(points, i);
            if (matrix) v.applyMatrix4(matrix);
            batch.points.push(v.x, v.y, v.z);
        }
        const faces = geometry.index;
        if (faces) for (let i = 0; i < faces.count; i++) batch.faces.push(base + faces.getX(i));
        else for (let i = 0; i < points.count; i++) batch.faces.push(base + i);
        geometry.dispose();
    }

    /** A thin prism along the points; four sides are enough at this width. */
    function ribbon(batch, points, width) {
        const T = scene.T, base = batch.points.length / 3, side = new T.Vector3(), up = new T.Vector3(), forward = new T.Vector3();
        points.forEach((point, i) => {
            forward.copy(points[Math.min(points.length - 1, i + 1)]).sub(points[Math.max(0, i - 1)]).normalize();
            side.set(0, 0, 1).cross(forward).normalize();
            up.copy(forward).cross(side);
            [[1, 0], [0, 1], [-1, 0], [0, -1]].forEach(([a, b]) => batch.points.push(
                point.x + (side.x * a + up.x * b) * width, point.y + (side.y * a + up.y * b) * width, point.z + (side.z * a + up.z * b) * width));
        });
        for (let i = 0; i + 1 < points.length; i++) {
            for (let k = 0; k < 4; k++) {
                const a = base + i * 4 + k, b = base + i * 4 + (k + 1) % 4;
                batch.faces.push(a, b, a + 4, b, b + 4, a + 4);
            }
        }
    }

    function flush() {
        const T = scene.T;
        scene.batches.forEach(batch => {
            const geometry = new T.BufferGeometry();
            geometry.setAttribute('position', new T.Float32BufferAttribute(batch.points, 3));
            geometry.setIndex(batch.faces);
            const mesh = new T.Mesh(geometry, new T.MeshBasicMaterial({ color: batch.color, transparent: true, opacity: batch.opacity, depthWrite: false, side: T.DoubleSide }));
            mesh.frustumCulled = false;
            scene.lines.add(mesh);
        });
        scene.batches.clear();
    }

    /** One arrow: its colour and dashes say what travels, its head where to. `data` makes it selectable.
     *  @param {any} curve @param {number} channel @param {{color?: string | null, width?: number, opacity?: number, data?: any, packets?: number}} [options] */
    function arrow(curve, channel, { color = null, width = .07, opacity = .9, data = null, packets = 1 } = {}) {
        const T = scene.T, style = STYLE[channel], shade = color || kit().channels[channel][1];
        const batch = into(shade, opacity), samples = curve.getSpacedPoints(40), length = curve.getLength(), step = length / 40;
        if (!style.dash) ribbon(batch, samples, width);
        else {
            for (let at = 0, n = 0; at < length && n < 400; n++) {
                const run = style.dash[n % style.dash.length];
                if (n % 2 === 0) {
                    const from = at / length, to = Math.min(length, at + run) / length, pieces = Math.max(1, Math.ceil(run / step));
                    ribbon(batch, Array.from({ length: pieces + 1 }, (_, i) => curve.getPointAt(Math.min(1, from + (to - from) * i / pieces))), width);
                }
                at += run;
            }
        }
        const head = style.head === 'cone' ? new T.ConeGeometry(.55, 1.9, 8) : style.head === 'ring' ? new T.TorusGeometry(.65, .17, 6, 12)
            : new T.OctahedronGeometry(.75);
        const way = curve.getTangent(1);
        const turn = new T.Quaternion().setFromUnitVectors(new T.Vector3(0, style.head === 'ring' ? 0 : 1, style.head === 'ring' ? 1 : 0), way);
        append(batch, head, new T.Matrix4().compose(curve.getPoint(1).addScaledVector(way, -.8), turn, new T.Vector3(1, 1, 1)));
        scene.arrows.push({ samples, data, width });
        for (let n = 0; n < packets; n++) scene.packets.push({ samples, color: shade, phase: (n / packets + scene.arrows.length * .137) % 1,
            size: packets > 1 ? .75 : .42 });
    }

    /** What travels: one bead per arrow, several on a chosen one, all one draw call. */
    function beads() {
        const T = scene.T, packets = scene.packets.slice(0, 500);
        scene.beads = null;
        if (!packets.length) return;
        const mesh = new T.InstancedMesh(new T.SphereGeometry(1, 8, 6), new T.MeshBasicMaterial(), packets.length);
        const color = new T.Color();
        packets.forEach((packet, i) => mesh.setColorAt(i, color.set(packet.color).lerp(new T.Color('#ffffff'), .5)));
        mesh.frustumCulled = false;
        scene.lines.add(mesh);
        scene.beads = { mesh, packets };
        travel(performance.now());
    }

    function travel(now) {
        const { mesh, packets } = scene.beads, matrix = new scene.T.Matrix4(), at = new scene.T.Vector3();
        packets.forEach((packet, i) => {
            const t = (now / 2600 + packet.phase) % 1 * (packet.samples.length - 1), k = Math.floor(t);
            at.lerpVectors(packet.samples[k], packet.samples[Math.min(packet.samples.length - 1, k + 1)], t - k);
            mesh.setMatrixAt(i, matrix.makeScale(packet.size, packet.size, packet.size).setPosition(at.x, at.y, at.z));
        });
        mesh.instanceMatrix.needsUpdate = true;
    }

    /** The arrow nearest to the pointer, within a finger's width on screen. */
    function lineAt(camera, x, y, width, height) {
        const point = new scene.T.Vector3();
        let best = null, nearest = 9;
        scene.arrows.forEach(item => {
            if (!item.data) return;
            let last = null;
            item.samples.forEach(sample => {
                point.copy(sample).project(camera);
                const here = [(point.x + 1) / 2 * width, (1 - point.y) / 2 * height];
                if (last) {
                    const dx = here[0] - last[0], dy = here[1] - last[1];
                    const t = Math.max(0, Math.min(1, ((x - last[0]) * dx + (y - last[1]) * dy) / (dx * dx + dy * dy || 1)));
                    const far = Math.hypot(x - last[0] - dx * t, y - last[1] - dy * t);
                    if (far < nearest) { nearest = far; best = item; }
                }
                last = here;
            });
        });
        return best;
    }

    /** Lights the arrow under the pointer. */
    function light(item) {
        if (scene.lit === item) return;
        if (scene.glow) { scene.group.remove(scene.glow); scene.glow.geometry.dispose(); scene.glow.material.dispose(); scene.glow = null; }
        scene.lit = item;
        if (item) {
            const T = scene.T, batch = { points: [], faces: [] };
            ribbon(batch, item.samples, .3);
            const geometry = new T.BufferGeometry();
            geometry.setAttribute('position', new T.Float32BufferAttribute(batch.points, 3));
            geometry.setIndex(batch.faces);
            scene.glow = new T.Mesh(geometry, new T.MeshBasicMaterial({ color: '#ffffff', transparent: true, opacity: .55, depthWrite: false, side: T.DoubleSide }));
            scene.group.add(scene.glow);
        }
        kit().invalidate();
    }

    /** What a call or a signal says: its name and what it is given. */
    const says = wire => (wire.name ? wire.name + ' · ' : '') + map().bricks[wire.to].name + '(' + passes(wire.to) + ')';

    /** What an arrow is, in words, for the pointer. */
    function describe(data) {
        if (data.message) return { title: says(data.message), lines: [full(data.message.from) + ' → ' + full(data.message.to), firstSentence(data.message.to)] };
        if (data.edge) {
            const link = scene.links.find(item => item.from === data.edge[0] && item.to === data.edge[1]);
            const wires = link.wires.filter(wire => kit().channelOn(wire.channel));
            return { title: scene.bodies[link.from].name + ' → ' + scene.bodies[link.to].name,
                     lines: [wires.length + ' messages'].concat(Array.from(new Set(wires.map(says))).slice(0, 5)) };
        }
        const end = scene.ends.find(item => item.key === data.end);
        const users = end.users[data.from];
        return { title: end.side === 'in' ? end.name + ' → ' + scene.bodies[data.from].name : scene.bodies[data.from].name + ' → ' + end.name,
                 lines: [users.length + ' functions'].concat(users.slice(0, 5).map(index => full(index))) };
    }

    const firstSentence = index => {
        const doc = map().bricks[index].doc;
        return doc ? doc.split(/(?<=[.!?])\s/)[0].slice(0, 160) : 'No comment in the code; click to have it read.';
    };

    const bodyCurve = (from, to, bend) => {
        const a = scene.bodies[from], b = scene.bodies[to];
        return between(a.at, b.at, a.radius * 1.1, b.radius * 1.15, bend);
    };
    const endCurve = (end, body) => {
        const part = scene.bodies[body];
        return end.side === 'in' ? between(end.at, part.at, 4.8, part.radius * 1.1, 0) : between(part.at, end.at, part.radius * 1.1, 4.8, 0);
    };

    // ---- what is drawn again with every choice ----

    /** When a label is given its place. What must be read comes first and steps aside for its neighbours; the name
     *  of a body, and after the names the number on a line, is drawn only where room is left for it. */
    const MUST = 0, NAME = 1, NUMBER = 2;

    /** A label of the picture, placed in its `turn`. */
    function labelAt(at, cls, text, run, turn = MUST) {
        const node = document.createElement('div');
        node.className = 'living-label ' + cls;
        if (text) node.textContent = text;
        if (run) node.addEventListener('click', event => { event.stopPropagation(); run(); });
        kit().dom().labels.appendChild(node);
        kit().view().labels.push({ node, at, turn });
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
        light(null);
        scene.batches = new Map();
        scene.arrows = [];
        scene.packets = [];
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
            // With a search on, the lines between the bodies that are about it are the ones kept.
            const isAbout = i => { const about = kit().relevance(scene.bodies[i]); return !about || about.value > 0; };
            const strong = new Set(scene.links.filter(link => !scene.bodies[link.from].service && !scene.bodies[link.to].service)
                .sort((a, b) => b.count - a.count).slice(0, 14));
            if (chosen !== null) linked.add(chosen);
            scene.links.forEach(link => {
                const on = edgeOn(link);
                if (focus ? !on : !(strong.has(link) || service(link))) return;
                if (!focus && !(isAbout(link.from) && isAbout(link.to))) return;
                const wires = link.wires.filter(wireShown);
                if (!wires.length) return;
                linked.add(link.from); linked.add(link.to);
                const faint = !on && service(link);
                Array.from(new Set(wires.map(wire => wire.channel))).forEach((channel, n) => {
                    const own = wires.filter(wire => wire.channel === channel), curve = bodyCurve(link.from, link.to, n);
                    arrow(curve, channel, { color: safety ? guardColor(own.map(wire => wire.to)) : faint ? '#7686a8' : null,
                        width: faint ? .03 : .05 + Math.min(.11, Math.log2(1 + own.length) * .018),
                        opacity: on ? .95 : faint ? .34 : .62, data: { edge: [link.from, link.to] }, packets: focus && focus.edge ? 4 : 1 });
                    if (on && focus.edge) {
                        // The messages themselves, spread along the arrow; each opens its description.
                        const messages = Array.from(new Map(own.map(wire => [says(wire), wire]))).slice(0, 8);
                        messages.forEach(([text, wire], k) => labelAt(curve.getPoint(.14 + .72 * (k + .5) / messages.length),
                            'living-tag living-message-tag', text, () => kit().pick({ message: wire })));
                    } else if (on) labelAt(curve.getPoint(chosen === link.to ? .3 : .7), 'living-tag', own.length.toLocaleString('en') + ' ✉',
                        () => kit().pick({ edge: [link.from, link.to] }), NUMBER);
                });
            });
            scene.ends.forEach(end => scene.bodies.forEach((body, i) => {
                const users = end.users[i].filter(index => kit().visible(index));
                if (!users.length) return;
                const mine = focus && (focus.end ? focus.end === end.key && (focus.body === null || focus.body === undefined || focus.body === i)
                    : chosen === i);
                if (focus ? !mine : !isAbout(i)) return;
                const curve = endCurve(end, i);
                if (mine) linked.add(i);
                arrow(curve, end.key === 'http' ? 1 : end.key === 'ai' || end.side === 'out' ? 4 : 6,
                    { color: guardColor(users) || end.color, width: mine ? .09 : .03, opacity: mine ? .9 : .28, data: { end: end.key, from: i }, packets: mine ? 3 : 1 });
                if (mine) labelAt(curve.getPoint(.5), 'living-tag', users.length.toLocaleString('en'), () => kit().pick({ end: end.key, from: i }), NUMBER);
            }));
            // The modules or classes of the chosen body, named where their blocks are.
            if (chosen !== null && !focus.end) scene.bodies[chosen].parts.slice(0, 10).forEach(part => {
                if (scene.bodies[chosen].parts.length > 1) labelAt(part.at, 'living-tag living-part', part.name + ' ' + part.bricks.length,
                    () => kit().pick({ brick: part.bricks[0] }));
            });
        }
        flush();
        beads();
        names(focus || scenario ? linked : null);
        scene.ends.forEach(end => {
            end.mesh.material.opacity = focus && !(focus.end === end.key) ? .4 : .92;
            // The number is the one the list beside the picture gives this end: its lines, not the functions behind them.
            const lines = itemsOf(end).length;
            const tag = labelAt(end.at.clone().add(new T.Vector3(0, -8, 0)), 'living-end living-action', end.name + ' · ' + lines.toLocaleString('en'),
                () => kit().pick({ end: end.key, from: null }));
            tag.title = counted(end, lines);
            tag.style.color = end.color;
        });
        ['in', 'out'].forEach(side => {
            const own = scene.ends.filter(end => end.side === side);
            if (own.length) labelAt(own[0].at.clone().add(new T.Vector3(0, 12, 0)), 'living-side', side === 'in' ? 'IN' : 'OUT');
        });
        kit().invalidate();
    }

    /** The names of the bodies, with what comes into each and, for the chosen one, what goes out of it. */
    function names(linked) {
        const picked = kit().picked(), view = kit().view(), data = map();
        const chosen = picked && (picked.body !== undefined || picked.brick !== undefined) && view.owner[picked.body ?? picked.brick];
        const weight = body => { const about = kit().relevance(body); return about ? about.value : body.bricks.length; };
        const T = scene.T, pointed = picked ? null : kit().hovered();
        // The heaviest bodies are named first: a name is drawn only where the names before it left room.
        const order = scene.bodies.map((_, i) => i).sort((a, b) => weight(scene.bodies[b]) - weight(scene.bodies[a]) || a - b);
        order.forEach(i => {
            const body = scene.bodies[i];
            const found = kit().relevance(body);
            const dim = linked ? !linked.has(i) : Boolean(found && !found.value);
            const count = body.bricks.filter(index => kit().visible(index)).length;
            scene.shells[i].visible = count > 0;
            // With a search on, a body is as solid and as large as it is about it.
            const strong = found ? kit().strength(body) : 0;
            scene.shells[i].material.opacity = found ? (strong ? .08 + .6 * strong : .02) : dim ? .04 : chosen === body ? .14 : .2;
            scene.shells[i].scale.setScalar(!found ? 1 : strong ? .75 + .5 * strong : .6);
            if (!count || (found && !kit().named(body) && chosen !== body)) return;
            // With a part chosen, the names are those of the part and of what it is linked with.
            if (chosen && dim) return;
            const node = labelAt(body.at.clone().add(new T.Vector3(0, -body.radius * (chosen === body ? 1.15 : .15), body.radius)),
                'living-organ living-action' + (dim ? ' faded' : ''), '', null, chosen === body || pointed === i ? MUST : NAME);
            const title = document.createElement('b');
            title.textContent = body.name + (found ? ' · ' + kit().badge(found) : '');
            node.appendChild(title);
            if (found) title.style.fontSize = 11 + Math.round(6 * strong) + 'px';
            const about = document.createElement('span');
            about.textContent = found ? '' : body.service ? 'shared service · used by ' + scene.services.get(data.bricks[body.bricks[0]].unit) + ' parts'
                : kit().depth() === 3 ? '' : count.toLocaleString('en') + ' functions';
            node.appendChild(about);
            node.addEventListener('click', () => kit().pick({ body: body.bricks[0] }));
            node.addEventListener('dblclick', () => kit().open(body.bricks[0]));
            if (dim || body.service || chosen !== body) return;
            const chips = document.createElement('div');
            node.appendChild(chips);
            scene.ends.filter(end => end.users[i].length).forEach(end => {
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
        const inside = /\((.*)/.exec(map().bricks[index].signature);
        if (!inside) return '';
        return Array.from(inside[1].matchAll(/(?:^|[,{(])\s*(\w+)\??\s*(?=[:,)=}]|$)/g), found => found[1]).slice(0, 4).join(', ');
    }

    /** Moves what travels. True while there is something moving, so the picture has to be drawn again. */
    function frame(now) {
        if (!scene) return false;
        if (scene.beads) travel(now);
        const flight = scene.flight;
        if (flight) {
            const at = flight.curve.getPoint(Math.min(1, (now - flight.started) / 900));
            flight.dot.position.copy(at);
            flight.at.copy(at).y += 3.5;
        }
        return Boolean(scene.beads || flight);
    }

    /** What is under the pointer. A function is picked inside a chosen body; before that a click chooses the body.
     *  @param {any} ray @param {any} camera @param {{x: number, y: number, width: number, height: number}} pointer */
    function under(ray, camera, pointer) {
        if (!scene || !scene.lines) return null;
        const view = kit().view(), picked = kit().picked();
        const inside = kit().scenario() || (picked && (picked.body !== undefined || picked.brick !== undefined || picked.message)) || kit().depth() === 3;
        if (inside) {
            const chosen = picked && view.owner[picked.body ?? picked.brick];
            const cell = ray.intersectObjects(view.meshes).find(hit => !chosen || view.owner[hit.object.userData.shown[hit.instanceId]] === chosen);
            if (cell) { light(null); return { brick: cell.object.userData.shown[cell.instanceId] }; }
        }
        const line = lineAt(camera, pointer.x, pointer.y, pointer.width, pointer.height);
        light(line);
        if (line) return line.data;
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
        if (to.doc) element('p', container, 'living-doc', to.doc);
        else kit().about(container, from.name + ' calls ' + to.name, [{ path: data.files[to.file], line: to.line, end: to.end }]);
        element('code', container, '', to.signature);
        const returns = /\)\s*:\s*([^{]+)/.exec(to.signature);
        if (returns) { element('h4', container, '', 'Returns'); element('code', container, '', returns[1].trim()); }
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
            kit().about(container, scene.bodies[from].name + ' to ' + scene.bodies[to].name,
                wires.slice(0, 30).map(wire => ({ path: data.files[data.bricks[wire.to].file], line: data.bricks[wire.to].line, end: data.bricks[wire.to].end })));
            element('h4', container, '', wires.length.toLocaleString('en') + ' messages');
            wires.slice(0, 80).forEach(wire => row(container, says(wire), firstSentence(wire.to) + ' — ' + full(wire.from) + ' → ' + full(wire.to)
                + ' · ' + kit().channels[wire.channel][0] + ' · ' + guardLine(wire.to), wire.to, () => kit().pick({ message: wire })));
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

    /** The file a screen or a route lives in says where a person or a request arrives. */
    function entranceName(index) {
        const data = map(), brick = data.bricks[index], file = data.files[brick.file];
        const route = /(?:^|\/)app\/(.*?)\/?(page|route)\.[jt]sx?$/.exec(file);
        if (route) return (route[2] === 'page' ? 'Page /' : brick.name + ' /') + route[1].replace(/\([^)]*\)\/?/g, '');
        return full(index);
    }

    /** Whether the lines of an end are its entrances, one function each; else they are the classes and files that keep
     *  or call. */
    const byEntrance = end => end.side === 'in' && !end.key.startsWith('outside');

    /** What the number of an end counts, in words. */
    function counted(end, lines) {
        const functions = end.users.flat().filter(index => kit().visible(index)).length;
        return byEntrance(end) ? lines.toLocaleString('en') + (lines === 1 ? ' entrance' : ' entrances')
            : lines.toLocaleString('en') + (lines === 1 ? ' class or file' : ' classes and files') + ', ' + functions.toLocaleString('en')
                + (functions === 1 ? ' function' : ' functions');
    }

    /** What an end is made of, as lines a person can read: an entrance each, or who keeps and calls. */
    function itemsOf(end) {
        const data = map(), members = end.users.flat().filter(index => kit().visible(index));
        if (byEntrance(end)) {
            // A screen part called by another part of the screen is not an entrance of its own.
            const called = end.key === 'person' ? new Set(data.wires.filter(wire => data.bricks[wire.from].kind === 0).map(wire => wire.to)) : new Set();
            return members.filter(index => !called.has(index)).map(index => ({
                name: entranceName(index), detail: passes(index) ? 'takes ' + passes(index) : '', bricks: [index] }))
                .sort((a, b) => a.name.localeCompare(b.name));
        }
        const units = new Map();
        members.forEach(index => {
            const number = data.bricks[index].unit;
            if (!units.has(number)) units.set(number, []);
            units.get(number).push(index);
        });
        return Array.from(units, ([number, bricks]) => ({ name: serviceName(number), bricks,
            detail: Array.from(new Set(bricks.flatMap(index => end.key === 'ai' && data.bricks[index].aiSettings.length ? data.bricks[index].aiSettings
                : data.bricks[index].touchSigns))).slice(0, 2).join(' · ') })).sort((a, b) => b.bricks.length - a.bricks.length);
    }

    /** What the person has folded away, and the lists they asked to see whole. */
    const folded = new Set(), whole = new Set();

    /** The system's inputs and outputs, listed, as a card of their own. */
    function card(container) {
        container.textContent = '';
        if (!scene) return;
        const picked = kit().picked();
        ['in', 'out'].forEach(side => {
            const own = scene.ends.filter(end => end.side === side);
            if (!own.length) return;
            element('h3', container, 'living-io-' + side, side === 'in' ? '↘ IN' : '↗ OUT');
            own.forEach(end => {
                const items = itemsOf(end);
                const box = element('details', container);
                box.open = !folded.has(end.key);
                box.addEventListener('toggle', () => { if (box.open) folded.delete(end.key); else folded.add(end.key); });
                const head = element('summary', box, picked && picked.end === end.key ? 'on' : '');
                element('i', head, '').style.background = end.color;
                element('b', head, '', end.name);
                element('span', head, '', items.length.toLocaleString('en')).title = counted(end, items.length);
                const show = element('button', head, '', 'show');
                show.title = 'Show on the picture';
                show.addEventListener('click', event => { event.preventDefault(); kit().pick({ end: end.key, from: null }); });
                const listed = whole.has(end.key) ? items : items.slice(0, 5);
                listed.forEach(item => {
                    const node = row(box, item.name, item.detail || (item.bricks.length > 1 ? item.bricks.length + ' functions' : ''), item.bricks[0],
                        () => kit().pick({ brick: item.bricks[0] }));
                    if (end.key === 'http') node.title = guardLine(item.bricks[0]);
                });
                if (items.length > listed.length) element('div', box, 'living-hit living-more', 'Show all ' + items.length.toLocaleString('en'))
                    .addEventListener('click', () => { whole.add(end.key); card(container); });
            });
        });
    }

    A.living.form = {
        card, describe, light: () => light(null),
        build, draw, frame, under, panel, message, frameCamera, reach, shared, unitName, serviceName, protection, guardLine, colorFor,
        ends: ENDS, bodyColor: colorOf,
    };
})();
