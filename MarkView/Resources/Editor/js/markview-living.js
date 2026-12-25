/* Living map: every function is one block. Blocks are put together into systems, layers or running programs, and the
 * reader dives organism > system > module > class > function. Data: LivingMap (Core), sent by window.setLivingMap. */
(function () {
    'use strict';
    const A = window['MVArchitecture'] || (window['MVArchitecture'] = {});
    const KINDS = ['screens & input', 'talks to the web page', 'logic', 'data', 'outside world', 'asks AI', 'no link found yet'];
    const COLORS = ['#ffab4a', '#ffe066', '#8f86ff', '#3ee08f', '#ff5d73', '#35d6ff', '#77839a'];
    const MODES = ['Living form', 'Layers', 'Deployment'];
    const HINTS = [
        'Every block is one function. A body’s floors show what it is made of. Lines are calls between bodies. Click to dive in.',
        'The same blocks pulled apart into floors. A body keeps its place on every floor. Point at a block to light up its file.',
        'Which program entry point leads to each block, and what those programs touch outside themselves.'
    ];
    const FLOOR = 34;

    let root = null, map = null, mode = 0, focus = [], view = null, stage = null, loading = false, visible = false, three = null;
    let dom = null;

    const element = (tag, parent, cls, text) => {
        const node = document.createElement(tag);
        if (cls) node.className = cls;
        if (text !== undefined) node.textContent = text;
        if (parent) parent.appendChild(node);
        return node;
    };

    function loadThree() {
        if (window['MVThree']) return Promise.resolve(window['MVThree']);
        if (!three) {
            three = new Promise((resolve, reject) => {
                const script = element('script', document.head);
                script.onload = () => resolve(window['MVThree']);
                script.onerror = () => { three = null; reject(new Error('The 3D library did not load.')); };
                script.src = 'vendor/js/three.bundle.js';
            });
        }
        return three;
    }

    function mount() {
        const host = document.getElementById('arch-living');
        if (!host) return null;
        if (dom) return dom;
        const canvas = element('div', host, 'living-canvas');
        const labels = element('div', host, 'living-labels');
        const head = element('header', host, 'living-head');
        const crumbs = element('nav', head, 'living-crumbs');
        const hint = element('p', head);
        const modes = element('nav', host, 'living-modes');
        MODES.forEach((name, index) => {
            element('button', modes, '', name).addEventListener('click', () => { mode = index; rebuild(true); });
        });
        const legend = element('div', host, 'living-legend');
        KINDS.forEach((name, index) => {
            const row = element('span', legend);
            element('i', row).style.background = COLORS[index];
            row.appendChild(document.createTextNode(name));
        });
        dom = { host, canvas, labels, crumbs, hint, modes, legend, tip: element('div', host, 'living-tip'),
                panel: element('aside', host, 'living-panel'), message: element('div', host, 'living-message') };
        return dom;
    }

    function say(text) {
        if (!dom) return;
        dom.message.textContent = text || '';
        dom.message.hidden = !text;
    }

    // ---- what is on screen: the bodies of the current level, their blocks and the calls between them ----

    /** The body a unit belongs to at the current depth, or -1 when the unit is outside the opened body. */
    function bodyOfUnit(unit) {
        if (focus.length > 0 && unit.system !== focus[0]) return -1;
        if (focus.length > 1 && unit.module !== focus[1]) return -1;
        if (focus.length > 2) return -1;
        return focus.length === 0 ? unit.system : focus.length === 1 ? unit.module : -2;
    }

    function compose() {
        const bodies = new Map();
        const owner = new Array(map.bricks.length).fill(null);
        const body = (key, name, detail) => {
            let found = bodies.get(key);
            if (!found) { found = { key, name, detail, bricks: [] }; bodies.set(key, found); }
            return found;
        };
        map.bricks.forEach((brick, index) => {
            const unit = map.units[brick.unit];
            let target = null;
            if (focus.length === 3) {
                if (brick.unit === focus[2]) target = body(index, brick.name, map.files[brick.file] + ':' + brick.line);
            } else if (focus.length === 2) {
                if (bodyOfUnit({ system: unit.system, module: unit.module }) === -2) target = body(brick.unit, unit.name, unit.isClass ? 'class' : 'free functions');
            } else {
                const key = bodyOfUnit(unit);
                if (key >= 0) target = body(key, focus.length ? map.systems[focus[0]].modules[key] : map.systems[key].name, '');
            }
            if (target) { target.bricks.push(index); owner[index] = target; }
        });
        const list = Array.from(bodies.values()).sort((a, b) => b.bricks.length - a.bricks.length || a.key - b.key);
        list.forEach((item, index) => { item.index = index; });

        const links = new Map();
        const add = (a, b, count) => {
            if (a === undefined || b === undefined || a === b) return;
            const key = a < b ? a + ':' + b : b + ':' + a;
            links.set(key, (links.get(key) || 0) + count);
        };
        if (focus.length === 3) {
            map.calls.forEach(call => add(owner[call.from] && owner[call.from].index, owner[call.to] && owner[call.to].index, call.count));
        } else {
            const unitBody = new Map();
            owner.forEach((item, index) => { if (item) unitBody.set(map.bricks[index].unit, item.index); });
            map.links.forEach(link => add(unitBody.get(link.from), unitBody.get(link.to), link.count));
        }
        return {
            bodies: list, owner,
            links: Array.from(links, ([key, count]) => { const [a, b] = key.split(':').map(Number); return { a, b, count }; })
                .sort((x, y) => y.count - x.count)
        };
    }

    /** Linked bodies pull together, none overlap. The same input gives the same picture. */
    function arrange(bodies, links) {
        let seed = 7;
        const random = () => (seed = (seed * 16807) % 2147483647) / 2147483647;
        const radius = bodies.map(b => Math.sqrt(b.bricks.length * 0.55 / (Math.PI * 3)) * 2.1 + 4);
        const spread = Math.sqrt(radius.reduce((sum, r) => sum + r * r, 0)) * 2 + 20;
        const at = bodies.map(() => [(random() - 0.5) * spread, (random() - 0.5) * spread * 0.7]);
        const strongest = links.length ? links[0].count : 1;
        const rounds = bodies.length > 120 ? 250 : 900;
        for (let round = 0; round < rounds; round++) {
            const heat = 1 - round / rounds;
            const move = at.map(p => [-p[0] * 0.01, -p[1] * 0.016]);
            for (let i = 0; i < at.length; i++) {
                for (let j = i + 1; j < at.length; j++) {
                    const dx = at[i][0] - at[j][0], dz = at[i][1] - at[j][1], length = Math.hypot(dx, dz) || 0.1;
                    const force = Math.max(0, radius[i] + radius[j] + 7 - length) * 0.5 + 60 / (length * length + 1);
                    move[i][0] += dx / length * force; move[i][1] += dz / length * force;
                    move[j][0] -= dx / length * force; move[j][1] -= dz / length * force;
                }
            }
            links.forEach(link => {
                const dx = at[link.b][0] - at[link.a][0], dz = at[link.b][1] - at[link.a][1], length = Math.hypot(dx, dz) || 0.1;
                const force = Math.max(0, length - radius[link.a] - radius[link.b]) * 0.02 * Math.pow(link.count / strongest, 0.4);
                move[link.a][0] += dx / length * force; move[link.a][1] += dz / length * force;
                move[link.b][0] -= dx / length * force; move[link.b][1] -= dz / length * force;
            });
            at.forEach((p, i) => {
                const length = Math.hypot(move[i][0], move[i][1]) || 1e-6, step = Math.min(length, 3 * heat + 0.15);
                p[0] += move[i][0] / length * step; p[1] += move[i][1] / length * step;
            });
        }
        const middle = axis => (Math.max(...at.map(p => p[axis])) + Math.min(...at.map(p => p[axis]))) / 2;
        const cx = middle(0), cz = middle(1);
        bodies.forEach((body, i) => { body.x = at[i][0] - cx; body.z = at[i][1] - cz; body.radius = radius[i]; });
    }

    /** Boxes of the deployment arrangement: the programs that hold shown blocks, and what those blocks touch. */
    function hosts(shown) {
        const programs = new Map();
        shown.forEach(index => {
            const run = map.runs[map.bricks[index].file];
            if (!programs.has(run)) programs.set(run, []);
            programs.get(run).push(index);
        });
        const list = Array.from(programs, ([run, bricks]) => {
            const entry = map.programs[run];
            const file = entry.split('/').pop().replace(/\.\w+$/, '');
            return { name: entry.includes('/') ? file : entry, detail: entry.includes('/') ? entry : '', bricks, outside: false };
        })
            .sort((a, b) => b.bricks.length - a.bricks.length);
        const outside = [[0, 'The person', 'screens and input'], [3, 'Files and databases', 'read and written'],
                         [4, 'Network and other programs', 'requests and processes'], [5, 'AI assistants', 'asked']];
        const channels = [];
        const boxes = list.map((host, i) => {
            const width = Math.max(24, Math.sqrt(host.bricks.length) * 0.9);
            return Object.assign(host, { width, x: 0, z: i * 0 });
        });
        let x = 0;
        boxes.forEach(box => { box.x = x + box.width / 2; x += box.width + 24; });
        boxes.forEach(box => { box.x -= x / 2; });
        outside.forEach(([kind, name, detail], i) => {
            const users = boxes.map(box => [box, box.bricks.filter(b => map.bricks[b].kind === kind).length]).filter(u => u[1] > 0);
            if (!users.length) return;
            const target = { name, detail, outside: true, bricks: [], width: 30, x: (i - 1.5) * Math.max(52, x / 4), z: 90 };
            users.forEach(([box, count]) => channels.push({ from: box, to: target, label: count + ' functions' }));
            boxes.push(target);
        });
        return { boxes, channels };
    }

    // ---- the scene ----

    function createStage(T) {
        const renderer = new T.WebGLRenderer({ antialias: true });
        renderer.setPixelRatio(Math.min(window.devicePixelRatio, 2));
        dom.canvas.appendChild(renderer.domElement);
        const scene = new T.Scene();
        scene.background = new T.Color('#0a0d13');
        const camera = new T.PerspectiveCamera(36, 1, 1, 20000);
        scene.add(new T.HemisphereLight('#ffffff', '#252c3d', 2.1));
        const sun = new T.DirectionalLight('#ffffff', 1.3);
        sun.position.set(80, 160, 100);
        scene.add(sun);
        const controls = new T.OrbitControls(camera, renderer.domElement);
        controls.enableDamping = true;
        const made = { T, renderer, scene, camera, controls, group: null, ray: new T.Raycaster(), mouse: new T.Vector2(), size: [0, 0] };
        const canvas = renderer.domElement;
        let pressed = null;
        canvas.addEventListener('pointerdown', e => { pressed = [e.clientX, e.clientY]; });
        canvas.addEventListener('pointerup', e => {
            if (pressed && Math.hypot(e.clientX - pressed[0], e.clientY - pressed[1]) < 5) open(pick(e));
            pressed = null;
        });
        canvas.addEventListener('pointermove', e => { if (!pressed) hover(e); });
        canvas.addEventListener('pointerleave', () => hover(null));
        return made;
    }

    function pick(event) {
        if (!view || !view.mesh) return null;
        const box = stage.renderer.domElement.getBoundingClientRect();
        stage.mouse.set((event.clientX - box.left) / box.width * 2 - 1, -(event.clientY - box.top) / box.height * 2 + 1);
        stage.ray.setFromCamera(stage.mouse, stage.camera);
        view.mesh.computeBoundingSphere();
        const hit = stage.ray.intersectObject(view.mesh)[0];
        return hit ? view.shown[hit.instanceId] : null;
    }

    function open(brick) {
        if (brick === null || brick === undefined) return;
        const item = view.owner[brick];
        if (focus.length === 3) {
            const found = map.bricks[brick];
            A.post('openFile', { path: map.files[found.file], line: found.line, endLine: found.end });
            return;
        }
        focus = focus.concat(item.key);
        // A system with a single module, or a module with a single class, shows nothing new: go one step deeper.
        const next = compose();
        if (next.bodies.length === 1 && focus.length < 3) focus = focus.concat(next.bodies[0].key);
        rebuild(true);
    }

    function paint(body, file) {
        const color = new stage.T.Color();
        view.shown.forEach((index, i) => {
            const brick = map.bricks[index];
            color.set(COLORS[brick.kind]);
            if (file !== null) {
                if (brick.file !== file) color.multiplyScalar(view.owner[index] === body ? 0.4 : 0.13);
                else color.lerp(new stage.T.Color('#ffffff'), 0.45);
            } else if (body && view.owner[index] !== body) {
                color.multiplyScalar(0.16);
            }
            view.mesh.setColorAt(i, color);
        });
        if (view.mesh.instanceColor) view.mesh.instanceColor.needsUpdate = true;
        view.vessels.forEach(vessel => {
            const on = body && (vessel.a === body.index || vessel.b === body.index);
            vessel.material.opacity = !body ? vessel.rest : on ? 0.95 : 0.03;
        });
        view.lit = body;
    }

    function hover(event) {
        const brick = event ? pick(event) : null;
        if (!view || !view.mesh) return;
        if (brick === null) {
            if (view.lit) paint(null, null);
            dom.tip.style.display = 'none';
            return;
        }
        const found = map.bricks[brick], unit = map.units[found.unit], body = view.owner[brick];
        paint(body, mode === 1 ? found.file : null);
        dom.tip.textContent = '';
        element('b', dom.tip, '', body.name);
        element('span', dom.tip, '', unit.name + '.' + found.name + ' — ' + KINDS[found.kind]);
        element('span', dom.tip, '', map.files[found.file] + ':' + found.line);
        const near = view.links.filter(l => l.a === body.index || l.b === body.index).slice(0, 5)
            .map(l => view.bodies[l.a === body.index ? l.b : l.a].name + ' (' + l.count + ')');
        element('span', dom.tip, '', near.length ? 'calls with: ' + near.join(', ') : 'no calls found here');
        element('span', dom.tip, 'living-go', focus.length === 3 ? 'click to open the code' : 'click to dive in');
        dom.tip.style.display = 'block';
        const host = dom.host.getBoundingClientRect();
        dom.tip.style.left = Math.min(event.clientX - host.left + 14, host.width - 380) + 'px';
        dom.tip.style.top = Math.min(event.clientY - host.top + 14, host.height - 140) + 'px';
    }

    function clearScene() {
        if (!stage || !stage.group) return;
        stage.group.traverse(node => {
            if (node.geometry) node.geometry.dispose();
            if (node.material) node.material.dispose();
        });
        stage.scene.remove(stage.group);
        stage.group = null;
    }

    function rebuild(moveCamera) {
        renderChrome();
        if (!map || !stage) return;
        const T = stage.T;
        clearScene();
        const group = stage.group = new T.Group();
        stage.scene.add(group);
        dom.labels.textContent = '';
        dom.tip.style.display = 'none';
        const next = compose();
        if (!next.bodies.length) { view = null; say('No functions were found here.'); return; }
        say('');
        arrange(next.bodies, next.links);
        const shown = [];
        next.bodies.forEach(body => shown.push(...body.bricks));
        const V = (x, y, z) => new T.Vector3(x, y, z);
        const big = focus.length === 3;
        const size = big ? 3.2 : 0.92;
        const position = new Map();
        const labels = [], vessels = [];
        const label = (at, name, detail, cls, run) => {
            const node = element('div', dom.labels, 'living-label' + (cls ? ' ' + cls : ''));
            element('b', node, '', name);
            if (detail) element('span', node, '', detail);
            if (run) { node.classList.add('living-action'); node.addEventListener('click', run); }
            labels.push({ node, at });
        };
        const floorY = kind => (3 - kind) * FLOOR;
        let reach = 40;

        if (mode === 2) {
            const plan = hosts(shown);
            plan.boxes.forEach(box => {
                const slab = new T.BoxGeometry(box.width, 0.8, box.width * 0.7);
                const edges = new T.LineSegments(new T.EdgesGeometry(slab),
                    box.outside ? new T.LineDashedMaterial({ color: '#7d8aa3', dashSize: 2, gapSize: 1.5 }) : new T.LineBasicMaterial({ color: '#9db8ee' }));
                edges.computeLineDistances();
                const fill = new T.Mesh(slab, new T.MeshBasicMaterial({ color: box.outside ? '#1b2130' : '#1f2b47', transparent: true, opacity: box.outside ? 0.35 : 0.8 }));
                edges.position.set(box.x, -1, box.z); fill.position.set(box.x, -1.2, box.z);
                group.add(edges, fill);
                box.bricks.sort((a, b) => map.bricks[a].kind - map.bricks[b].kind || map.bricks[a].unit - map.bricks[b].unit);
                const side = Math.max(4, Math.ceil(Math.cbrt(box.bricks.length * 3)));
                const step = Math.min(1.5, (box.width - 4) / side);
                box.bricks.forEach((index, i) => {
                    position.set(index, V(box.x + (i % side - side / 2) * step, 0.5 + Math.floor(i / (side * side)) * step,
                                          box.z + (Math.floor(i / side) % side - side / 2) * step * 0.65));
                });
                label(V(box.x, -2, box.z + box.width * 0.35 + 6), box.name,
                      box.outside ? box.detail : [box.detail, box.bricks.length.toLocaleString('en') + ' functions'].filter(Boolean).join(' · '), 'living-big');
                reach = Math.max(reach, Math.abs(box.x) + box.width, Math.abs(box.z) + box.width);
            });
            plan.channels.forEach(channel => {
                const from = V(channel.from.x, 0, channel.from.z), to = V(channel.to.x, 0, channel.to.z);
                const middle = from.clone().add(to).multiplyScalar(0.5);
                middle.y = 14 + from.distanceTo(to) * 0.12;
                const curve = new T.QuadraticBezierCurve3(from, middle, to);
                group.add(new T.Mesh(new T.TubeGeometry(curve, 24, 0.4, 5),
                    new T.MeshBasicMaterial({ color: '#8fb0ee', transparent: true, opacity: 0.55 })));
                label(curve.getPoint(0.6), channel.label, '', 'living-way');
            });
        } else {
            next.bodies.forEach(body => {
                const floors = KINDS.map((kind, k) => body.bricks.filter(i => map.bricks[i].kind === k)
                    .sort((a, b) => map.bricks[a].file - map.bricks[b].file));
                const rows = floors.map(list => list.length ? Math.max(1, Math.min(4, Math.round(Math.cbrt(list.length) / 2.6))) : 0);
                let y = rows.reduce((sum, r) => sum + (r ? r * 1.1 + 0.9 : 0), 0) / 2;
                body.top = y;
                floors.forEach((list, k) => {
                    if (!list.length) return;
                    const per = Math.ceil(list.length / rows[k]), ring = Math.sqrt(per / Math.PI) * 1.12 * (big ? 3 : 1);
                    list.forEach((index, i) => {
                        const row = Math.floor(i / per), m = i % per, angle = m * 2.399963;
                        const out = big && list.length === 1 ? 0 : ring * Math.sqrt((m + 0.5) / per) * (1 + 0.2 * Math.sin(3 * angle + body.index) + 0.1 * Math.sin(5 * angle + body.index * 2));
                        const x = body.x + Math.cos(angle) * out, z = body.z + Math.sin(angle) * out;
                        position.set(index, mode === 0 ? V(x, y - row * 1.1, z) : V(x, floorY(k) + row * 1.1, z));
                    });
                    y -= rows[k] * 1.1 + 0.9;
                });
                reach = Math.max(reach, Math.abs(body.x) + body.radius, Math.abs(body.z) + body.radius);
            });
            if (mode === 1) {
                KINDS.forEach((name, k) => {
                    const plane = new T.PlaneGeometry(reach * 2.2, reach * 1.8);
                    plane.rotateX(-Math.PI / 2);
                    plane.translate(0, floorY(k) - 1, 0);
                    group.add(new T.Mesh(plane, new T.MeshBasicMaterial({ color: COLORS[k], transparent: true, opacity: 0.055, depthWrite: false, side: T.DoubleSide })));
                    group.add(new T.LineSegments(new T.EdgesGeometry(plane), new T.LineBasicMaterial({ color: COLORS[k], transparent: true, opacity: 0.4 })));
                    label(V(-reach * 1.25, floorY(k), reach * 0.3), name, '', 'living-big');
                });
                next.bodies.forEach(body => {
                    const used = body.bricks.map(i => map.bricks[i].kind);
                    group.add(new T.Line(new T.BufferGeometry().setFromPoints([V(body.x, floorY(Math.min(...used)), body.z), V(body.x, floorY(Math.max(...used)), body.z)]),
                        new T.LineBasicMaterial({ color: '#cfdcf5', transparent: true, opacity: 0.16 })));
                });
            }
            const strongest = next.links.length ? next.links[0].count : 1;
            next.links.slice(0, 600).forEach(link => {
                const from = next.bodies[link.a], to = next.bodies[link.b];
                const height = mode === 1 ? floorY(2) : 0;
                const a = V(from.x, height, from.z), b = V(to.x, height, to.z);
                const middle = a.clone().add(b).multiplyScalar(0.5);
                middle.y += -6 - a.distanceTo(b) * 0.12;
                const material = new T.MeshBasicMaterial({ color: '#8fb0ee', transparent: true, depthWrite: false });
                const rest = mode === 1 ? 0.03 : Math.min(0.55, 0.1 + 0.45 * link.count / strongest);
                material.opacity = rest;
                group.add(new T.Mesh(new T.TubeGeometry(new T.QuadraticBezierCurve3(a, middle, b), 20, 0.1 + Math.sqrt(link.count / strongest) * 0.9, 5), material));
                vessels.push({ a: link.a, b: link.b, material, rest });
            });
            next.bodies.forEach((body, i) => {
                if (i >= (big ? 60 : 26)) return;
                const y = mode === 1 ? floorY(2) + 9 : body.top + (big ? 6 : 5);
                label(V(body.x, y, body.z), body.name, big ? '' : body.bricks.length.toLocaleString('en'), '',
                      () => open(body.bricks[0]));
            });
        }

        const mesh = new T.InstancedMesh(new T.BoxGeometry(1, 1, 1), new T.MeshLambertMaterial(), shown.length);
        mesh.frustumCulled = false;
        const matrix = new T.Matrix4();
        const scale = mode === 2 ? Math.min(1, size) : size;
        shown.forEach((index, i) => {
            const at = position.get(index);
            mesh.setMatrixAt(i, matrix.makeScale(scale, scale, scale).setPosition(at.x, at.y, at.z));
        });
        group.add(mesh);
        view = { bodies: next.bodies, links: next.links, owner: next.owner, shown, mesh, vessels, labels, lit: null };
        paint(null, null);
        if (moveCamera) {
            const far = reach * (mode === 1 ? 3.4 : 2.6);
            stage.camera.position.set(0, mode === 1 ? far * 0.42 : far * 0.66, far * (mode === 1 ? 0.94 : 0.76));
            stage.controls.target.set(mode === 1 ? -reach * 0.1 : 0, mode === 1 ? -8 : 0, 0);
        }
    }

    function renderChrome() {
        if (!dom || !map) return;
        Array.from(dom.modes.children).forEach((button, i) => button.classList.toggle('on', i === mode));
        dom.hint.textContent = HINTS[mode];
        dom.crumbs.textContent = '';
        const names = ['Whole program'];
        if (focus.length > 0) names.push(map.systems[focus[0]].name);
        if (focus.length > 1) names.push(map.systems[focus[0]].modules[focus[1]]);
        if (focus.length > 2) names.push(map.units[focus[2]].name);
        names.forEach((name, depth) => {
            const button = element('button', dom.crumbs, depth === names.length - 1 ? 'on' : '', name);
            button.addEventListener('click', () => { focus = focus.slice(0, depth); rebuild(true); });
        });
        renderPanel();
    }

    /** An opened class is an object: what it keeps, what it is, and what it holds. */
    function renderPanel() {
        dom.panel.textContent = '';
        dom.panel.hidden = focus.length !== 3;
        if (dom.panel.hidden) return;
        const unit = map.units[focus[2]];
        element('b', dom.panel, '', unit.name);
        element('span', dom.panel, '', (unit.isClass ? 'class' : 'free functions') + ' · ' + map.files[unit.file]);
        const section = (title, names) => {
            if (!names.length) return;
            element('h4', dom.panel, '', title);
            names.forEach(name => element('div', dom.panel, '', name));
        };
        section('State', unit.state);
        section('Is a', unit.inherits.map(i => map.units[i].name).concat(unit.bases));
        section('Holds', unit.holds.map(i => map.units[i].name));
    }

    function frame() {
        if (!visible || !stage) return;
        const width = dom.host.clientWidth, height = dom.host.clientHeight;
        if (width && height && (stage.size[0] !== width || stage.size[1] !== height)) {
            stage.size = [width, height];
            stage.renderer.setSize(width, height);
            stage.camera.aspect = width / height;
            stage.camera.updateProjectionMatrix();
        }
        stage.controls.update();
        stage.renderer.render(stage.scene, stage.camera);
        if (!view) return;
        const taken = [], point = new stage.T.Vector3();
        view.labels.forEach(({ node, at }) => {
            point.copy(at).project(stage.camera);
            if (point.z > 1) { node.style.display = 'none'; return; }
            node.style.display = '';
            const x = (point.x + 1) / 2 * width;
            let y = (1 - point.y) / 2 * height;
            const w = node.offsetWidth + 6, h = node.offsetHeight + 2;
            for (let attempt = 0; attempt < 20; attempt++) {
                const other = taken.find(o => Math.abs(o.x - x) < (o.w + w) / 2 && Math.abs(o.y - y) < (o.h + h) / 2);
                if (!other) break;
                const side = y < other.y ? -1 : 1;
                y = other.y + side * (other.h + h) / 2 + side;
            }
            taken.push({ x, y, w, h });
            node.style.left = x + 'px';
            node.style.top = y + 'px';
        });
    }

    function start() {
        visible = true;
        stage.renderer.setAnimationLoop(frame);
    }

    function show(projectRoot) {
        if (!mount()) return;
        dom.host.hidden = false;
        if (projectRoot !== root) { root = projectRoot; map = null; focus = []; view = null; clearScene(); dom.labels.textContent = ''; }
        loadThree().then(T => {
            if (dom.host.hidden) return;
            if (!stage) stage = createStage(T);
            start();
            if (map) rebuild(!view);
            else if (!loading) refresh();
        }).catch(error => say(error.message));
    }

    function refresh() {
        if (!mount()) return;
        loading = true;
        say('Reading the code…');
        A.post('livingBuild', {});
    }

    function hide() {
        visible = false;
        if (stage) stage.renderer.setAnimationLoop(null);
        if (dom) dom.host.hidden = true;
    }

    window['setLivingMap'] = function (projectRoot, payload) {
        if (!mount() || (root !== null && projectRoot !== root)) return;
        root = projectRoot;
        loading = false;
        if (payload.error) { map = null; view = null; clearScene(); dom.labels.textContent = ''; say(payload.error); return; }
        map = payload.map;
        focus = [];
        rebuild(true);
    };

    A.living = { show, hide, refresh, fit: () => rebuild(true) };
})();
